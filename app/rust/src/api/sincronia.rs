//! Sincronizzazione dei dati fra i PC dell'utente (R09), verso Dart. Unione, cifratura e GitHub stanno in
//! `osf-sincronia`; qui si leggono e scrivono i file accanto all'archivio e si raccontano i conflitti.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{anyhow, bail, Context, Result};
use flutter_rust_bridge::{frb, DartFnFuture};
use osf_core::archivio;
use osf_core::comandi::Insiemi;
use osf_core::impronte;
use osf_core::profili::Profili;
use osf_sincronia::cassa;
use osf_sincronia::chiave::Chiave;
use osf_sincronia::deposito::{Deposito, ErroreDeposito};
use osf_sincronia::foto::{proprieta_del_campo, Dati, Foto};
use osf_sincronia::giro::{ErroreGiro, Giro, Locale, Memoria, Passaggio};
use osf_sincronia::github::{GitHub, Repo};
use osf_sincronia::unione::{Avviso, Conflitto, Scelta};
use osf_sincronia::ErroreSincronia;
use osf_vault::{Ambito, Segreto, Sincronia, Vault};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use zeroize::Zeroizing;

use super::albero::{file_impronte, file_profili, nome_proprieta, percorso_archivio, Archivio};
use super::blocco::con_principale;
use super::vault::{carica_albero, con_vault, file_vault};

const VERSIONE: u32 = 1;

/// Cio' che serve per collegarsi, in memoria da quando il vault si apre finche' l'app si chiude o si blocca.
struct Collegamento {
    archivio: PathBuf,
    codice: Zeroizing<String>,
    github: GitHub,
}

/// Dati pronti da salvare, in attesa che l'interfaccia chiami [`Archivio::applica_sincronia`].
struct Pronti {
    archivio: PathBuf,
    prima: Dati,
    dopo: Dati,
    profili: BTreeMap<String, String>,
    memoria: Memoria,
    esito: Option<Result<bool, String>>,
}

static COLLEGAMENTO: Mutex<Option<Arc<Collegamento>>> = Mutex::new(None);
static PRONTI: Mutex<Option<Pronti>> = Mutex::new(None);
/// Un giro alla volta.
static GIRO: Mutex<()> = Mutex::new(());
static SERVER_DI_PROVA: Mutex<Option<String>> = Mutex::new(None);

fn prendi<T>(m: &'static Mutex<T>) -> MutexGuard<'static, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

fn semplice(e: impl std::fmt::Display) -> anyhow::Error {
    anyhow!("{e}")
}

/// `sincronia.json` accanto all'archivio. Nessun segreto: chiave e token stanno nel vault.
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct File {
    versione: u32,
    repo: String,
    dispositivo: String,
    /// Secondi dal 1970 dell'ultimo giro riuscito, 0 = mai.
    ultimo: i64,
    /// Giorno in cui scade il token, `AAAA-MM-GG`.
    scadenza: Option<String>,
    memoria: Memoria,
}

fn percorso(archivio: &Path) -> PathBuf {
    archivio.with_file_name("sincronia.json")
}

impl File {
    fn carica(archivio: &Path) -> Result<Option<Self>> {
        let dati = match std::fs::read(percorso(archivio)) {
            Ok(d) => d,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
            Err(e) => return Err(e.into()),
        };
        let f: Self = serde_json::from_slice(&dati).context("sincronia.json non leggibile")?;
        if f.versione > VERSIONE {
            bail!("sincronia.json viene da una versione più recente dell'app");
        }
        Ok(Some(f))
    }

    fn salva(&self, archivio: &Path) -> Result<()> {
        let file = percorso(archivio);
        let tmp = file.with_extension("json.tmp");
        std::fs::write(&tmp, serde_json::to_vec(self)?)?;
        Ok(std::fs::rename(tmp, file)?)
    }
}

fn adesso() -> i64 {
    let da = SystemTime::now().duration_since(UNIX_EPOCH);
    da.map(|d| d.as_secs() as i64).unwrap_or(0)
}

fn leggi_dati(archivio: &Path) -> Result<Dati> {
    let nome = Some(archivio.to_string_lossy().into_owned());
    Ok(Dati {
        albero: carica_albero(archivio)?,
        profili: Profili::carica(&file_profili(nome.clone())?).map_err(semplice)?,
        insiemi: Insiemi::carica(&super::comandi::file(nome.clone())?).map_err(semplice)?,
        impronte: impronte::leggi_tutte(&file_impronte(nome)?)?,
    })
}

/// Com'e' configurata la sincronizzazione; `None` se non e' attiva.
pub struct ConfigSincronia {
    pub repo: String,
    pub dispositivo: String,
    /// Secondi dal 1970, 0 = mai.
    pub ultimo: i64,
    pub scadenza: Option<String>,
    /// Chiave e token sono in memoria: si puo' sincronizzare anche a vault chiuso.
    pub pronta: bool,
}

#[frb(sync)]
pub fn config_sincronia(archivio: Option<String>) -> Result<Option<ConfigSincronia>> {
    let p = percorso_archivio(archivio)?;
    let pronta = prendi(&COLLEGAMENTO)
        .as_ref()
        .is_some_and(|c| c.archivio == p);
    Ok(File::carica(&p)?.map(|f| ConfigSincronia {
        repo: f.repo,
        dispositivo: f.dispositivo,
        ultimo: f.ultimo,
        scadenza: f.scadenza,
        pronta,
    }))
}

/// Pagina di GitHub per creare il repo dei dati, gia' privato.
#[frb(sync)]
pub fn pagina_nuovo_repo() -> String {
    "https://github.com/new?name=osf-dati&visibility=private".into()
}

/// Pagina di GitHub per creare il token, con permesso e scadenza gia' scelti.
#[frb(sync)]
pub fn pagina_nuovo_token(dispositivo: String) -> String {
    let nome: String = dispositivo
        .chars()
        .filter(char::is_ascii_alphanumeric)
        .take(20)
        .collect();
    format!("https://github.com/settings/personal-access-tokens/new?name=osf-{nome}&expires_in=365&contents=write")
}

/// Apre una pagina di GitHub nel browser dell'utente.
pub fn apri_pagina_github(indirizzo: String) -> Result<()> {
    if !indirizzo.starts_with("https://github.com/") {
        bail!("indirizzo non previsto");
    }
    // Il primo non passa da una shell: `&` nell'indirizzo resta com'e'.
    let (programma, prima): (&str, &[&str]) = if cfg!(windows) {
        ("rundll32", &["url.dll,FileProtocolHandler"])
    } else {
        ("xdg-open", &[])
    };
    let stato = std::process::Command::new(programma)
        .args(prima)
        .arg(&indirizzo)
        .status();
    if !stato.is_ok_and(|s| s.success()) {
        bail!("Browser non trovato. Apri tu {indirizzo}");
    }
    Ok(())
}

/// Solo per le prove automatiche, nelle build di debug: usa `server` al posto di GitHub.
#[frb(sync)]
pub fn github_di_prova(server: String) -> Result<()> {
    if !cfg!(debug_assertions) {
        bail!("solo nelle build di prova");
    }
    *prendi(&SERVER_DI_PROVA) = Some(server);
    Ok(())
}

fn collega(repo: &str, token: &str) -> Result<GitHub> {
    let repo = Repo::leggi(repo)
        .context("scrivi il repo come proprietario/nome, o incolla il suo indirizzo")?;
    match &*prendi(&SERVER_DI_PROVA) {
        Some(server) => GitHub::con_api(server, false, repo, token),
        None => GitHub::nuovo(repo, token),
    }
    .map_err(semplice)
}

/// Il nome del repo scritto dall'utente, `proprietario/nome`.
#[frb(sync)]
pub fn nome_repo(testo: String) -> Option<String> {
    Repo::leggi(&testo).map(|r| r.nome().to_owned())
}

/// Prova repo e token. Vero se nel repo ci sono gia' dati.
pub fn prova_repo(repo: String, token: String) -> Result<bool> {
    let token = Zeroizing::new(token);
    let letto = collega(&repo, &token)?.leggi().map_err(semplice)?;
    Ok(letto.is_some())
}

/// Codice di recupero di una chiave nuova. L'unico segreto che va a Dart: l'utente deve salvarlo.
#[frb(sync)]
pub fn nuovo_codice() -> Result<String> {
    Ok(Chiave::casuale().map_err(semplice)?.codice().to_string())
}

/// Attiva la sincronizzazione su questo PC: copia i dati di adesso, mette chiave e token nel vault (aperto) e
/// ricorda il repo. Se nel repo ci sono dati il codice deve aprirli. Non sincronizza ancora.
pub fn attiva_sincronia(
    archivio: Option<String>,
    repo: String,
    dispositivo: String,
    token: String,
    codice: String,
) -> Result<()> {
    let (token, codice) = (Zeroizing::new(token), Zeroizing::new(codice));
    let p = percorso_archivio(archivio.clone())?;
    let chiave = Chiave::da_codice(&codice).map_err(semplice)?;
    let github = collega(&repo, &token)?;
    if let Some(letto) = github.leggi().map_err(semplice)? {
        cassa::apri(&chiave, &letto.file, None).map_err(|e| match e {
            ErroreSincronia::NonApribile => anyhow!("questo codice non apre i dati nel repo"),
            e => semplice(e),
        })?;
    }
    copia_prima(archivio.clone(), &p)?;
    con_vault(archivio, |v| {
        v.salva_sincronia(Sincronia::Chiave, &Segreto::new(chiave.codice().as_str()))?;
        v.salva_sincronia(Sincronia::Token, &Segreto::new(token.trim()))
    })?;
    File {
        versione: VERSIONE,
        repo: Repo::leggi(&repo).context("repo")?.nome().to_owned(),
        dispositivo: dispositivo.trim().to_owned(),
        ultimo: 0,
        scadenza: github.scadenza(),
        memoria: Memoria::default(),
    }
    .salva(&p)?;
    *prendi(&COLLEGAMENTO) = Some(Arc::new(Collegamento {
        archivio: p,
        codice: chiave.codice(),
        github,
    }));
    Ok(())
}

/// Copia i file dei dati, vault cifrato compreso, in una cartella accanto.
fn copia_prima(archivio: Option<String>, p: &Path) -> Result<()> {
    let cartella = p.with_file_name(format!("copia-prima-sincronia-{}", adesso()));
    std::fs::create_dir_all(&cartella)?;
    for f in [
        p.to_path_buf(),
        file_profili(archivio.clone())?,
        super::comandi::file(archivio.clone())?,
        file_impronte(archivio.clone())?,
        file_vault(archivio)?,
    ] {
        if let (true, Some(nome)) = (f.exists(), f.file_name()) {
            std::fs::copy(&f, cartella.join(nome))
                .context("copia dei dati prima di sincronizzare")?;
        }
    }
    Ok(())
}

/// Sostituisce il token, scaduto o in scadenza. Richiede il vault aperto.
pub fn rinnova_token(archivio: Option<String>, token: String) -> Result<()> {
    let token = Zeroizing::new(token);
    let p = percorso_archivio(archivio.clone())?;
    let mut f = File::carica(&p)?.context("sincronizzazione non attiva")?;
    let github = collega(&f.repo, &token)?;
    github.controlla().map_err(semplice)?;
    con_vault(archivio.clone(), |v| {
        v.salva_sincronia(Sincronia::Token, &Segreto::new(token.trim()))
    })?;
    f.scadenza = github.scadenza();
    f.salva(&p)?;
    dimentica_sincronia();
    prepara_sincronia(archivio)?;
    Ok(())
}

/// Spegne la sincronizzazione su questo PC: dimentica repo, chiave e token. Dati locali e repo restano.
#[frb(sync)]
pub fn disattiva_sincronia(archivio: Option<String>) -> Result<()> {
    let p = percorso_archivio(archivio.clone())?;
    con_vault(archivio, |v| {
        v.elimina(&Ambito::Sincronia(Sincronia::Chiave))?;
        v.elimina(&Ambito::Sincronia(Sincronia::Token)).map(|_| ())
    })?;
    dimentica_sincronia();
    match std::fs::remove_file(percorso(&p)) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.into()),
        _ => Ok(()),
    }
}

/// Il codice di recupero, da mostrare di nuovo. Chiede ancora la password principale: chi ha il codice legge
/// tutti i dati nel repo.
pub fn codice_di_recupero(archivio: Option<String>, principale: String) -> Result<String> {
    let principale = Segreto::new(principale);
    let file = file_vault(archivio)?;
    con_principale(|| {
        let mut v = Vault::carica(&file)?;
        v.sblocca(&principale)?;
        Ok(v.sincronia(Sincronia::Chiave)?.esponi().to_owned())
    })
}

/// Con il vault aperto prende chiave e token. Vero se si puo' sincronizzare.
#[frb(sync)]
pub fn prepara_sincronia(archivio: Option<String>) -> Result<bool> {
    let p = percorso_archivio(archivio.clone())?;
    if prendi(&COLLEGAMENTO)
        .as_ref()
        .is_some_and(|c| c.archivio == p)
    {
        return Ok(true);
    }
    let Some(f) = File::carica(&p)? else {
        return Ok(false);
    };
    if !super::vault::stato_vault(archivio.clone())?.aperto {
        return Ok(false);
    }
    let (codice, token) = con_vault(archivio, |v| {
        Ok((
            v.sincronia(Sincronia::Chiave)?,
            v.sincronia(Sincronia::Token)?,
        ))
    })
    .context("chiave e token non sono nel vault: attiva di nuovo la sincronizzazione")?;
    let github = collega(&f.repo, token.esponi())?;
    *prendi(&COLLEGAMENTO) = Some(Arc::new(Collegamento {
        archivio: p,
        codice: Zeroizing::new(codice.esponi().to_owned()),
        github,
    }));
    Ok(true)
}

/// Toglie chiave e token dalla memoria: l'app si blocca.
#[frb(sync)]
pub fn dimentica_sincronia() {
    *prendi(&COLLEGAMENTO) = None;
}

/// Perche' un giro non e' riuscito, per scegliere cosa proporre all'utente.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProblemaSincronia {
    /// Si riprova da soli.
    Rete,
    /// Token scaduto, revocato o senza il permesso di scrivere.
    Token,
    RepoAssente,
    RepoPubblico,
    /// Nel repo c'e' un file piu' vecchio dell'ultimo visto, o non c'e' piu'.
    Superato,
    /// Chiave sbagliata o file alterato.
    NonApribile,
    AppVecchia,
    /// Manca il vault aperto.
    VaultChiuso,
    Altro,
}

/// Cosa c'e' da unire la prima volta.
pub struct PrimaUnione {
    pub uguali: u32,
    pub in_arrivo: u32,
    pub in_partenza: u32,
    pub diversi: u32,
}

/// Una domanda per l'utente.
pub struct ConflittoSincronia {
    /// Da ripetere in [`SceltaSincronia`].
    pub id: String,
    pub titolo: String,
    pub dettaglio: String,
    pub qui: String,
    pub altrove: String,
    /// L'impronta di un server: non si sceglie mai insieme alle altre.
    pub impronta: bool,
}

pub struct SceltaSincronia {
    pub id: String,
    /// Vale questo PC; falso = vale l'altro.
    pub qui: bool,
}

#[derive(Default)]
pub struct EsitoSincronia {
    pub problema: Option<ProblemaSincronia>,
    /// Il problema a parole.
    pub testo: String,
    /// Niente e' cambiato: serve la conferma dell'utente.
    pub da_confermare: Option<PrimaUnione>,
    pub conflitti: Vec<ConflittoSincronia>,
    pub avvisi: Vec<String>,
    pub ricevuto: bool,
    /// Dispositivo che ha scritto l'ultima versione scaricata.
    pub da: Option<String>,
}

fn fallito(problema: ProblemaSincronia, testo: impl std::fmt::Display) -> EsitoSincronia {
    EsitoSincronia {
        problema: Some(problema),
        testo: testo.to_string(),
        ..EsitoSincronia::default()
    }
}

fn problema(e: &ErroreGiro) -> ProblemaSincronia {
    use ProblemaSincronia as P;
    match e {
        ErroreGiro::Deposito(d) => match d {
            ErroreDeposito::Irraggiungibile(_)
            | ErroreDeposito::TroppeRichieste
            | ErroreDeposito::Cambiato
            | ErroreDeposito::Stato(500..) => P::Rete,
            ErroreDeposito::TokenRifiutato | ErroreDeposito::SolaLettura => P::Token,
            ErroreDeposito::RepoAssente => P::RepoAssente,
            ErroreDeposito::RepoPubblico => P::RepoPubblico,
            _ => P::Altro,
        },
        ErroreGiro::Dati(ErroreSincronia::Superato { .. }) | ErroreGiro::FileSparito => P::Superato,
        ErroreGiro::Dati(ErroreSincronia::NonApribile) => P::NonApribile,
        ErroreGiro::Dati(ErroreSincronia::AppVecchia(_)) => P::AppVecchia,
        ErroreGiro::Conteso => P::Rete,
        _ => P::Altro,
    }
}

struct Disco<'a> {
    archivio: PathBuf,
    applica: &'a dyn Fn() -> DartFnFuture<()>,
}

impl Locale for Disco<'_> {
    fn leggi(&mut self) -> Result<Dati, String> {
        leggi_dati(&self.archivio).map_err(|e| e.to_string())
    }

    fn salva(
        &mut self,
        prima: &Dati,
        dopo: &Dati,
        profili: &BTreeMap<String, String>,
        memoria: &Memoria,
    ) -> Result<bool, String> {
        if prima == dopo {
            // Solo la memoria, che parla di cio' che c'e' nel repo: vale anche se intanto i dati sono cambiati.
            return ricorda(&self.archivio, memoria)
                .map(|()| true)
                .map_err(|e| e.to_string());
        }
        *prendi(&PRONTI) = Some(Pronti {
            archivio: self.archivio.clone(),
            prima: prima.clone(),
            dopo: dopo.clone(),
            profili: profili.clone(),
            memoria: memoria.clone(),
            esito: None,
        });
        futures::executor::block_on((self.applica)());
        // Senza esito l'interfaccia era occupata: come se i dati fossero cambiati.
        let pronti = prendi(&PRONTI).take();
        pronti.and_then(|p| p.esito).unwrap_or(Ok(false))
    }
}

fn ricorda(archivio: &Path, memoria: &Memoria) -> Result<()> {
    let mut f = File::carica(archivio)?.context("sincronizzazione non attiva")?;
    f.memoria = memoria.clone();
    f.salva(archivio)
}

/// Sincronizza. Alla prima unione con dati gia' nel repo si ferma e dice cosa farebbe, se non e' `confermato`.
/// Quando ci sono dati da salvare chiama `applica`, che nel thread dell'interfaccia deve chiamare
/// [`Archivio::applica_sincronia`]; se non lo fa si riprova.
pub fn sincronizza(
    archivio: Option<String>,
    confermato: bool,
    scelte: Vec<SceltaSincronia>,
    applica: impl Fn() -> DartFnFuture<()> + Send + Sync + 'static,
) -> Result<EsitoSincronia> {
    let _uno = prendi(&GIRO);
    let p = percorso_archivio(archivio)?;
    let Some(mut file) = File::carica(&p)? else {
        bail!("sincronizzazione non attiva");
    };
    let Some(c) = prendi(&COLLEGAMENTO).clone().filter(|c| c.archivio == p) else {
        return Ok(fallito(ProblemaSincronia::VaultChiuso, "il vault è chiuso"));
    };
    let chiave = Chiave::da_codice(&c.codice).map_err(semplice)?;
    let scelte = scelte
        .into_iter()
        .map(|s| {
            let scelta = if s.qui {
                Scelta::Locale
            } else {
                Scelta::Remoto
            };
            Ok((serde_json::from_str(&s.id)?, scelta))
        })
        .collect::<Result<Vec<(Conflitto, Scelta)>>>()?;
    let giro = Giro {
        deposito: &c.github,
        chiave: &chiave,
        dispositivo: &file.dispositivo,
        confermato,
        scelte: &scelte,
        adesso: adesso(),
    };
    let mut disco = Disco {
        archivio: p.clone(),
        applica: &applica,
    };
    let esito = giro.esegui(&mut disco, &mut file.memoria);
    let r = match esito {
        Err(e) => return Ok(fallito(problema(&e), e)),
        Ok(Passaggio::DaConfermare(n)) => {
            return Ok(EsitoSincronia {
                da_confermare: Some(PrimaUnione {
                    uguali: n.uguali as u32,
                    in_arrivo: n.in_arrivo as u32,
                    in_partenza: n.in_partenza as u32,
                    diversi: n.diversi as u32,
                }),
                ..EsitoSincronia::default()
            })
        }
        Ok(Passaggio::Fatto(r)) => r,
    };
    file.ultimo = adesso();
    file.scadenza = c.github.scadenza();
    file.salva(&p)?;
    let nomi = Nomi {
        dati: leggi_dati(&p)?,
        remoto: &file.memoria.base.foto,
    };
    Ok(EsitoSincronia {
        conflitti: r
            .conflitti
            .iter()
            .map(|c| nomi.conflitto(c))
            .collect::<Result<_>>()?,
        avvisi: r.avvisi.iter().map(|a| nomi.avviso(a)).collect(),
        ricevuto: r.ricevuto,
        da: r.da,
        ..EsitoSincronia::default()
    })
}

/// Quante voci di questo PC non sono ancora nel repo, conflitti aperti esclusi.
pub fn da_inviare(archivio: Option<String>) -> Result<u32> {
    let p = percorso_archivio(archivio)?;
    let Some(f) = File::carica(&p)? else {
        return Ok(0);
    };
    let mut dati = leggi_dati(&p)?;
    dati.identifica_profili(None).map_err(semplice)?;
    let foto = Foto::scatta(&dati).map_err(semplice)?;
    let base = &f.memoria.base;
    let aperto = |k: &str| base.aperti.keys().any(|p| p.elemento == k);
    let cambiati = foto
        .elementi()
        .filter(|(k, c)| base.foto.elemento(k) != Some(*c) && !aperto(k));
    let tolti = base
        .foto
        .elementi()
        .filter(|(k, _)| foto.elemento(k).is_none() && !aperto(k));
    Ok((cambiati.count() + tolti.count()) as u32)
}

impl Archivio {
    /// Salva i dati pronti di [`sincronizza`] e li mette in questo archivio. Vero se l'albero e' cambiato.
    /// Va chiamata nel thread dell'interfaccia, come ogni altra modifica: cosi' nessuna si perde.
    #[frb(sync)]
    pub fn applica_sincronia(&mut self) -> bool {
        let mut g = prendi(&PRONTI);
        let Some(p) = g.as_mut().filter(|p| p.esito.is_none()) else {
            return false;
        };
        let esito = self.scrivi_pronti(p);
        let cambiato = matches!(esito, Ok(true)) && p.prima.albero != p.dopo.albero;
        p.esito = Some(esito.map_err(|e| e.to_string()));
        cambiato
    }

    fn scrivi_pronti(&mut self, p: &Pronti) -> Result<bool> {
        if leggi_dati(&p.archivio)? != p.prima {
            return Ok(false);
        }
        let nome = Some(p.archivio.to_string_lossy().into_owned());
        // La memoria per ultima: se ci si ferma a meta' il giro dopo trova gli stessi valori e va avanti.
        if !p.profili.is_empty() && file_vault(nome.clone())?.exists() {
            con_vault(nome.clone(), |v| v.rinomina_profili(&p.profili)).context("apri il vault")?;
        }
        if p.prima.profili != p.dopo.profili {
            p.dopo
                .profili
                .salva(&file_profili(nome.clone())?)
                .map_err(semplice)?;
        }
        if p.prima.insiemi != p.dopo.insiemi {
            let file = super::comandi::file(nome.clone())?;
            p.dopo.insiemi.salva(&file).map_err(semplice)?;
        }
        if p.prima.impronte != p.dopo.impronte {
            impronte::salva_tutte(&file_impronte(nome.clone())?, &p.dopo.impronte)?;
        }
        if p.prima.albero != p.dopo.albero {
            archivio::salva(&p.archivio, &p.dopo.albero, &self.sorgente()).map_err(semplice)?;
            self.albero = p.dopo.albero.clone();
            // Annullare riporterebbe valori di prima della sincronizzazione.
            self.annullabile = None;
        }
        ricorda(&p.archivio, &p.memoria)?;
        Ok(true)
    }
}

/// Racconta elementi e campi con i nomi che l'utente conosce.
struct Nomi<'a> {
    dati: Dati,
    remoto: &'a Foto,
}

fn quanti(v: &Value, uno: &str, molti: &str) -> String {
    match v.as_array().map_or(0, Vec::len) {
        1 => format!("1 {uno}"),
        n => format!("{n} {molti}"),
    }
}

fn testo_json(v: &Value) -> String {
    v.as_str().map_or_else(|| v.to_string(), str::to_owned)
}

impl Nomi<'_> {
    fn nodo(&self, id: &str) -> String {
        let albero = &self.dati.albero;
        let tolto = || albero.tolto(id).map(|t| t.percorso.clone());
        let remoto = || {
            let nome = self.remoto.elemento(&format!("nodo:{id}"))?.get("nome")?;
            nome.as_str().map(str::to_owned)
        };
        let noto = albero.percorso(id).ok().or_else(tolto).or_else(remoto);
        noto.unwrap_or_else(|| "voce non più presente".into())
    }

    fn profilo(&self, id: &str) -> String {
        let locale = self
            .dati
            .profili
            .voci
            .iter()
            .find(|(_, p)| p.id == id)
            .map(|(n, _)| n.clone());
        let remoto = || {
            Some(testo_json(
                self.remoto
                    .elemento(&format!("profilo:{id}"))?
                    .get("nome")?,
            ))
        };
        locale
            .or_else(remoto)
            .unwrap_or_else(|| "sconosciuto".into())
    }

    /// Titolo di un elemento e cos'e'.
    fn elemento(&self, k: &str) -> (String, &'static str) {
        let (tipo, id) = k.split_once(':').unwrap_or(("", k));
        match tipo {
            "nodo" => (self.nodo(id), ""),
            "profilo" => (self.profilo(id), "Profilo"),
            "insieme" => (id.to_owned(), "Quick Commands"),
            "gruppo" => (id.to_owned(), "Quick Commands del gruppo di schede"),
            "area" => (id.to_owned(), "Quick Commands dell'area"),
            _ => (id.to_owned(), "Impronta del server"),
        }
    }

    fn campo(campo: &str) -> String {
        match campo {
            "nome" => "Nome",
            "genitore" => "Cartella",
            "tipo" => "Protocollo",
            "passi" => "Passi dopo il login",
            "fuori" => "Dove si trova",
            "originale" => "Dati importati da Xshell",
            "host" => "Host",
            "utente" => "Utente",
            "descrizione" => "Descrizione",
            "accesso" => "Metodo di accesso",
            "comandi" => "Comandi",
            "insieme" => "Gruppo di comandi",
            "impronta" => "Impronta",
            p => {
                let nome = proprieta_del_campo(p).map_or(p, |x| nome_proprieta(x));
                let mut c = nome.chars();
                return c
                    .next()
                    .map(|i| i.to_uppercase().chain(c).collect())
                    .unwrap_or_default();
            }
        }
        .into()
    }

    fn valore(&self, campo: &str, v: Option<&Value>, con_lui: usize) -> String {
        let seguito = match con_lui {
            0 => String::new(),
            1 => ", con la voce che contiene".into(),
            n => format!(", con le {n} voci che contiene"),
        };
        let Some(v) = v else {
            return match campo {
                "fuori" => format!("Resta nell'elenco{seguito}"),
                "genitore" => "In cima all'elenco".into(),
                "host" | "utente" | "descrizione" => "Quello di Xshell o ereditato".into(),
                _ => "Ereditato".into(),
            };
        };
        match campo {
            "genitore" => self.nodo(v.as_str().unwrap_or_default()),
            "tipo" => match v.get("Sessione") {
                Some(p) => testo_json(p).to_uppercase(),
                None => "Cartella".into(),
            },
            "fuori" if v["luogo"] == "archiviati" => format!("In archivio{seguito}"),
            "fuori" => format!("Nel cestino{seguito}"),
            "accesso" => {
                let (metodo, chiave) = (testo_json(&v["metodo"]), testo_json(&v["chiave"]));
                if chiave.is_empty() {
                    metodo
                } else {
                    format!("{metodo}, {chiave}")
                }
            }
            "comandi" => quanti(v, "comando", "comandi"),
            "passi" => v.get("Fissa").map_or_else(
                || "Disattivati".into(),
                |p| quanti(&p["passi"], "passo", "passi"),
            ),
            "originale" => "Versione importata su questo lato".into(),
            _ if v == "Disattiva" => "Disattivato".into(),
            _ => match (v.get("id"), v.get("Fissa")) {
                (Some(id), _) => self.profilo(id.as_str().unwrap_or_default()),
                (_, Some(f)) => testo_json(f.get("Testo").or_else(|| f.get("Intero")).unwrap_or(f)),
                _ => testo_json(v),
            },
        }
    }

    fn conflitto(&self, c: &Conflitto) -> Result<ConflittoSincronia> {
        let (titolo, cosa) = self.elemento(&c.punto.elemento);
        let (dettaglio, qui, altrove) = match c.punto.campo.as_deref() {
            Some(campo) => (
                Self::campo(campo),
                self.valore(campo, c.locale.as_ref(), c.con_lui.len()),
                self.valore(campo, c.remoto.as_ref(), c.con_lui.len()),
            ),
            None => {
                let lato = |v: &Option<Value>| match v {
                    None => "Eliminata",
                    Some(v) if v.get("cancellato").is_some() => "Eliminata per sempre",
                    Some(_) => "Resta, con le ultime modifiche",
                };
                let (qui, altrove) = (lato(&c.locale).to_owned(), lato(&c.remoto).to_owned());
                (
                    "Eliminata da una parte e modificata dall'altra".into(),
                    qui,
                    altrove,
                )
            }
        };
        let impronta = c.punto.elemento.starts_with("impronta:");
        Ok(ConflittoSincronia {
            id: serde_json::to_string(c)?,
            titolo: if impronta {
                titolo
                    .split_once(':')
                    .map_or(titolo.clone(), |(_, host)| host.to_owned())
            } else {
                titolo
            },
            dettaglio: match cosa {
                "" => dettaglio,
                _ if impronta => cosa.into(),
                _ => format!("{cosa} · {dettaglio}"),
            },
            qui,
            altrove,
            impronta,
        })
    }

    fn avviso(&self, a: &Avviso) -> String {
        let nome = |k: &str| self.elemento(k).0;
        match a {
            Avviso::Riportato(k) => format!("«{}» è tornato: sull'altro PC serve ancora", nome(k)),
            Avviso::Rinominato { elemento, nome: n } => {
                format!(
                    "«{}» ora si chiama «{n}»: il nome era già usato",
                    nome(elemento)
                )
            }
            Avviso::SpostamentoAnnullato(k) => {
                format!("Lo spostamento di «{}» è stato annullato", nome(k))
            }
            Avviso::Spostato(k) => format!(
                "«{}» ha cambiato posto: la sua cartella non c'è più",
                nome(k)
            ),
        }
    }
}

#[cfg(test)]
mod prove {
    use super::*;
    use osf_core::Albero;
    use serde_json::json;

    /// `DartFnFuture` fatta in Rust.
    fn fatto() -> DartFnFuture<()> {
        Box::pin(async {})
    }

    struct Cartella(PathBuf);

    impl Cartella {
        fn nuova(nome: &str) -> Self {
            let c = std::env::temp_dir().join(format!("osf-sync-{nome}-{}", std::process::id()));
            let _ = std::fs::remove_dir_all(&c);
            std::fs::create_dir_all(&c).unwrap();
            Self(c)
        }

        fn archivio(&self) -> PathBuf {
            self.0.join("archivio.json")
        }
    }

    impl Drop for Cartella {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn dati_e_archivio(c: &Cartella) -> Archivio {
        let mut a = Archivio::vuoto();
        let radice = a.crea_cartella(None, "Azienda".into()).unwrap();
        a.crea_cartella(Some(radice), "Rete".into()).unwrap();
        a.salva_locale(Some(c.archivio().to_string_lossy().into_owned()))
            .unwrap();
        File {
            versione: VERSIONE,
            repo: "lab/dati".into(),
            dispositivo: "prova".into(),
            ultimo: 0,
            scadenza: None,
            memoria: Memoria::default(),
        }
        .salva(&c.archivio())
        .unwrap();
        a
    }

    fn pronti(c: &Cartella, prima: &Dati, dopo: &Dati) {
        *prendi(&PRONTI) = Some(Pronti {
            archivio: c.archivio(),
            prima: prima.clone(),
            dopo: dopo.clone(),
            profili: BTreeMap::new(),
            memoria: Memoria::default(),
            esito: None,
        });
    }

    /// Dati salvati, archivio in memoria allineato, e niente se intanto l'utente ha cambiato qualcosa.
    #[test]
    fn salva_solo_se_nulla_e_cambiato() {
        let c = Cartella::nuova("salva");
        let mut a = dati_e_archivio(&c);
        let prima = leggi_dati(&c.archivio()).unwrap();
        let mut dopo = prima.clone();
        dopo.albero = Albero::new();
        dopo.impronte
            .insert("ssh:h.example.invalid:22".into(), "SHA256:uno".into());

        pronti(&c, &prima, &dopo);
        a.crea_cartella(None, "Appena creata".into()).unwrap();
        a.salva_locale(Some(c.archivio().to_string_lossy().into_owned()))
            .unwrap();
        assert!(!a.applica_sincronia());
        assert!(matches!(
            prendi(&PRONTI).take().unwrap().esito,
            Some(Ok(false))
        ));
        assert_eq!(a.albero.nodi().count(), 3);

        let prima = leggi_dati(&c.archivio()).unwrap();
        pronti(&c, &prima, &dopo);
        assert!(a.applica_sincronia());
        assert!(matches!(
            prendi(&PRONTI).take().unwrap().esito,
            Some(Ok(true))
        ));
        assert_eq!(a.albero.nodi().count(), 0);
        assert_eq!(leggi_dati(&c.archivio()).unwrap(), dopo);

        // Interfaccia occupata: nessuno risponde, non si scrive e si riprova.
        let mut disco = Disco {
            archivio: c.archivio(),
            applica: &fatto,
        };
        let esito = disco.salva(&dopo, &prima, &BTreeMap::new(), &Memoria::default());
        assert_eq!(esito, Ok(false));
        assert_eq!(leggi_dati(&c.archivio()).unwrap(), dopo);
    }

    #[test]
    fn conflitti_a_parole() {
        let c = Cartella::nuova("parole");
        dati_e_archivio(&c);
        let dati = leggi_dati(&c.archivio()).unwrap();
        let rete = dati.albero.trova("Azienda/Rete").unwrap().id.clone();
        let vuota = Foto::default();
        let n = Nomi {
            dati,
            remoto: &vuota,
        };
        let conflitto = |elemento: String,
                         campo: Option<&str>,
                         l: Option<Value>,
                         r: Option<Value>,
                         con: usize| {
            let c = Conflitto {
                punto: osf_sincronia::unione::Punto {
                    elemento,
                    campo: campo.map(str::to_owned),
                },
                locale: l,
                remoto: r,
                con_lui: vec![String::new(); con],
            };
            let d = n.conflitto(&c).unwrap();
            assert_eq!(serde_json::from_str::<Conflitto>(&d.id).unwrap(), c);
            [d.titolo, d.dettaglio, d.qui, d.altrove]
        };
        let nodo = format!("nodo:{rete}");
        assert_eq!(
            conflitto(
                nodo.clone(),
                Some("p:Porta"),
                Some(json!({"Fissa": {"Intero": 2222}})),
                None,
                0
            ),
            ["Azienda/Rete", "Porta", "2222", "Ereditato"]
        );
        let cestino =
            json!({"luogo": "cestino", "con": rete, "percorso": "Azienda/Rete", "quando": 1});
        assert_eq!(
            conflitto(nodo.clone(), Some("fuori"), Some(cestino), None, 2),
            [
                "Azienda/Rete",
                "Dove si trova",
                "Nel cestino, con le 2 voci che contiene",
                "Resta nell'elenco, con le 2 voci che contiene"
            ]
        );
        assert_eq!(
            conflitto(
                "insieme:Rete".into(),
                Some("comandi"),
                Some(json!([1])),
                Some(json!([1, 2])),
                0
            ),
            ["Rete", "Quick Commands · Comandi", "1 comando", "2 comandi"]
        );
        assert_eq!(
            conflitto(
                "impronta:ssh:h.example.invalid:22".into(),
                Some("impronta"),
                Some(json!("SHA256:uno")),
                Some(json!("SHA256:due")),
                0
            ),
            [
                "h.example.invalid:22",
                "Impronta del server",
                "SHA256:uno",
                "SHA256:due"
            ]
        );
        assert_eq!(
            conflitto(nodo, None, None, Some(json!({"nome": "Rete"})), 0)[2],
            "Eliminata"
        );
    }

    #[test]
    fn pagine_di_github() {
        let p = pagina_nuovo_token("Il mio & PC".into());
        assert!(p.contains("name=osf-IlmioPC&") && p.contains("contents=write"));
        assert!(apri_pagina_github("https://example.invalid/".into()).is_err());
    }
}
