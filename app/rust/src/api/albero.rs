//! API esposta a Flutter: import del laboratorio, albero risolto e modifiche con anteprima.
//! Sottile per scelta: tutta la logica sta in `osf-core`.

use super::struttura::Annullo;
use anyhow::{anyhow, bail, Context, Result};
use flutter_rust_bridge::frb;
use osf_core::albero::MINUTI_BLOCCO;
use osf_core::albero::{
    host_completo, Portata, Variazione, AI_APERTURA, AI_SOLA_LETTURA, APPUNTI_DUE_VERSI,
    APPUNTI_VERSO_SERVER, STATO_ATTIVO, STATO_DISATTIVATO,
};
use osf_core::cestino::Luogo;
use osf_core::dati::{self, Campo};
use osf_core::import::{importa_cartella, Esito};
use osf_core::profili::{self, Metodo, Profili, Profilo};
use osf_core::{archivio, chiavi, impronte, unione};
use osf_core::{
    Albero, Impostazione, Modifica, Nodo, Origine, Proprieta, Protocollo, Risolto, Tipo, Valore,
};

/// Una proprieta' risolta, pronta da mostrare.
pub struct ValoreRisolto {
    pub nome: String,
    /// `None` se disattivata o non applicabile.
    pub valore: Option<String>,
    /// Percorso del nodo da cui arriva, "predefinito" o "non applicabile".
    pub origine: String,
    /// Vero se fissata sul nodo stesso.
    pub locale: bool,
}

pub struct VoceAlbero {
    /// Identificativo stabile: resta lo stesso se la voce o una cartella sopra cambiano nome.
    pub id: String,
    pub percorso: String,
    pub nome: String,
    pub livello: u32,
    pub cartella: bool,
    pub protocollo: String,
    pub proprieta: Vec<ValoreRisolto>,
}

/// Sessioni nella cartella letta rispetto a quelle dell'archivio.
pub struct ConfrontoImport {
    pub nuove: Vec<String>,
    pub presenti: u32,
    pub assenti: Vec<String>,
    /// Ancora nella cartella letta, ma archiviate o eliminate nell'app.
    pub messe_via: Vec<SessioneMessaVia>,
    /// Nulla in comune: forse e' la cartella sbagliata.
    pub estranea: bool,
}

/// Una sessione archiviata o eliminata nell'app. Tornerebbe com'era nell'app se e' archiviata o nel
/// cestino, altrimenti come in Xshell.
pub struct SessioneMessaVia {
    pub id: String,
    pub percorso: String,
    pub archiviata: bool,
    pub nel_cestino: bool,
}

/// Conteggi del rapporto di importazione (R01).
pub struct ConteggiImport {
    pub importate: u32,
    pub parziali: u32,
    pub escluse: u32,
}

/// Albero importato, tenuto lato Rust e manipolato da Flutter tramite handle opaco.
#[frb(opaque)]
pub struct Archivio {
    pub(super) albero: Albero,
    rapporto: Vec<String>,
    conteggi: (u32, u32, u32),
    sorgente: String,
    /// Ultima modifica annullabile: descrizione e come tornare indietro. Solo in memoria.
    pub(super) annullabile: Option<(String, Annullo)>,
}

/// Elementi sotto una cartella con un valore proprio, per ogni portata della propagazione.
pub struct ConteggiPropagazione {
    pub sottocartelle: u32,
    pub sessioni: u32,
    pub ramo: u32,
}

pub(crate) fn percorso_archivio(percorso: Option<String>) -> Result<std::path::PathBuf> {
    match percorso.filter(|p| !p.is_empty()) {
        Some(p) => Ok(p.into()),
        None => {
            archivio::percorso_predefinito().context("cartella dei dati dell'utente non trovata")
        }
    }
}

/// Percorso dell'archivio locale che verra' usato (`None` = predefinito).
#[frb(sync)]
pub fn percorso_archivio_locale(percorso: Option<String>) -> Result<String> {
    Ok(percorso_archivio(percorso)?.to_string_lossy().into_owned())
}

/// Dati per aprire una sessione dall'albero (valori ereditati compresi).
pub struct DatiConnessione {
    pub nome: String,
    /// "SSH", "RDP", "SFTP" o altro.
    pub protocollo: String,
    pub host: String,
    pub porta: u16,
    /// Utente: dal profilo di autenticazione se definito, altrimenti dalla sessione Xshell.
    pub utente: String,
    /// Metodo suggerito: "password", "chiave", "interattiva", "agente" o "dashlane".
    pub metodo: String,
    /// File della chiave privata suggerito dal profilo, con "agente" la sua impronta, con "dashlane" la nota
    /// (vuoto se nessuno).
    pub chiave: String,
    /// Nome del profilo di autenticazione risolto (vuoto se nessuno).
    pub profilo: String,
    /// Cosa manca al profilo per questa sessione (vuoto se completo o assente).
    pub profilo_manca: String,
    /// Sessioni che usano il profilo.
    pub profilo_sessioni: u32,
    /// Identificativo stabile della sessione, per il vault.
    pub sessione: String,
    /// Vero se l'utente e' scritto nella sessione: vince su quello del profilo.
    pub utente_proprio: bool,
    /// Profilo a cui appartiene la password; vuoto se e' della sessione.
    pub profilo_password: String,
    /// Appunti condivisi con il desktop remoto, come per `ParametriRdp`. Vuoto = nessuno.
    pub appunti: String,
}

/// Un dato della sessione modificabile dal riepilogo.
pub struct DatoModificabile {
    /// "nome", "host", "utente", "protocollo", "porta" o "descrizione".
    pub campo: String,
    /// Il testo da modificare: per l'host quello scritto, senza il suffisso DNS.
    pub testo: String,
    /// Vero se il valore e' fissato sulla sessione e si puo' tornare a `sotto`.
    pub proprio: bool,
    /// Il valore che varrebbe senza quello proprio.
    pub sotto: String,
    /// Da dove arriva `sotto`: "Xshell", "profilo X", il percorso di una cartella o "predefinito".
    pub da: String,
}

/// Protocollo, host e porta di una sessione, con le proprieta' ereditate.
pub(crate) fn destinazione(albero: &Albero, n: &Nodo) -> Result<(String, String, u16)> {
    let protocollo = match &n.tipo {
        Tipo::Cartella => bail!("{} e' una cartella", n.nome),
        Tipo::Sessione(p) => p.nome().to_owned(),
    };
    let porta = match albero.risolvi(&n.id, Proprieta::Porta)?.valore {
        Some(Valore::Intero(p)) => u16::try_from(p).context("porta fuori intervallo")?,
        _ if protocollo == "RDP" => 3389,
        _ => 22,
    };
    let suffisso = match albero.risolvi(&n.id, Proprieta::SuffissoDns)?.valore {
        Some(Valore::Testo(s)) => Some(s),
        _ => None,
    };
    let host = host_completo(n.dato(Campo::Host), suffisso.as_deref());
    Ok((protocollo, host, porta))
}

/// Da dove arriva un dato non modificato: una sessione creata nell'app non ha un file di Xshell.
fn sorgente_dati(n: &Nodo) -> String {
    if n.originale.is_empty() {
        "predefinito".into()
    } else {
        "Xshell".into()
    }
}

/// Utente della sessione senza quello scritto nell'app, e da dove arriva.
fn utente_sotto(n: &Nodo, nome: &str, profilo: &Profilo) -> (String, String) {
    if profilo.utente.is_empty() || profili::utente_cifrato(&profilo.utente) {
        return (n.dato_importato(Campo::Utente).to_owned(), sorgente_dati(n));
    }
    (profilo.utente.clone(), format!("profilo «{nome}»"))
}

/// Un profilo di autenticazione, senza segreti, con il numero di sessioni che lo usano.
pub struct ProfiloAuth {
    pub nome: String,
    pub utente: String,
    /// "password", "chiave", "interattiva", "agente" o "dashlane".
    pub metodo: String,
    pub chiave: String,
    pub sessioni: u32,
    /// Cosa resta da compilare (vuoto se completo).
    pub manca: String,
}

/// Una chiave privata da proporre: solo il percorso e da dove viene.
pub struct ChiaveNota {
    pub percorso: String,
    pub origine: String,
}

pub(crate) fn file_profili(archivio: Option<String>) -> Result<std::path::PathBuf> {
    Ok(profili::percorso_accanto(&percorso_archivio(archivio)?))
}

pub(super) fn carica_profili(archivio: Option<String>) -> Result<Profili> {
    Profili::carica(&file_profili(archivio)?).map_err(|e| anyhow!("{e}"))
}

pub(super) fn file_impronte(archivio: Option<String>) -> Result<std::path::PathBuf> {
    Ok(impronte::percorso_accanto(&percorso_archivio(archivio)?))
}

/// Avviso sul file della chiave privata; `None` se esiste ed e' in un formato leggibile.
#[frb(sync)]
pub fn avviso_chiave(percorso: String) -> Option<String> {
    chiavi::esamina(std::path::Path::new(percorso.trim()))
        .avviso()
        .map(str::to_owned)
}

/// Vero se la chiave privata e' protetta da passphrase.
#[frb(sync)]
pub fn chiave_cifrata(percorso: String) -> bool {
    chiavi::cifrata(std::path::Path::new(percorso.trim()))
}

/// Chiavi da proporre: quelle dei profili, le usate di recente e quelle nella cartella `.ssh`
/// dell'utente (o in `cartella`, per le prove). Quelle che non esistono piu' si saltano.
#[frb(sync)]
pub fn chiavi_note(archivio: Option<String>, cartella: Option<String>) -> Result<Vec<ChiaveNota>> {
    let mut note: Vec<ChiaveNota> = Vec::new();
    let mut aggiungi = |percorso: String, origine: String| {
        if !percorso.is_empty()
            && !note.iter().any(|n| n.percorso == percorso)
            && chiavi::esamina(std::path::Path::new(&percorso)) == chiavi::Stato::Privata
        {
            note.push(ChiaveNota { percorso, origine });
        }
    };
    let profili = carica_profili(archivio.clone())?.voci.into_iter();
    // Con gli altri metodi `chiave` non e' un percorso.
    let con_file = |p: &Profilo| !matches!(p.metodo, Metodo::Agente | Metodo::Dashlane);
    for (nome, p) in profili.filter(|(_, p)| con_file(p)) {
        aggiungi(p.chiave, format!("profilo {nome}"));
    }
    for c in chiavi::recenti(&chiavi::percorso_accanto(&percorso_archivio(archivio)?)) {
        aggiungi(c, "usata di recente".into());
    }
    let ssh = cartella.map(std::path::PathBuf::from).or_else(|| {
        let casa = std::env::var_os("USERPROFILE").or_else(|| std::env::var_os("HOME"))?;
        Some(std::path::PathBuf::from(casa).join(".ssh"))
    });
    for c in ssh.map(|c| chiavi::in_cartella(&c)).unwrap_or_default() {
        aggiungi(c.to_string_lossy().into_owned(), "cartella .ssh".into());
    }
    Ok(note)
}

/// Ricorda il percorso di una chiave con cui la connessione e' riuscita.
#[frb(sync)]
pub fn ricorda_chiave(archivio: Option<String>, percorso: String) -> Result<()> {
    Ok(chiavi::ricorda(
        &chiavi::percorso_accanto(&percorso_archivio(archivio)?),
        &percorso,
    )?)
}

/// Compila un profilo con i dati di una connessione riuscita: utente, metodo e percorso (o impronta)
/// della chiave. Non riceve segreti.
#[frb(sync)]
pub fn compila_profilo(
    archivio: Option<String>,
    nome: String,
    utente: String,
    metodo: String,
    chiave: String,
) -> Result<()> {
    let file = file_profili(archivio)?;
    let mut p = Profili::carica(&file).map_err(|e| anyhow!("{e}"))?;
    let metodo =
        Metodo::da_nome(&metodo).with_context(|| format!("metodo {metodo} sconosciuto"))?;
    let voce = p.voci.entry(nome).or_default();
    voce.utente = utente.trim().to_owned();
    voce.metodo = metodo;
    voce.chiave = chiave.trim().to_owned();
    p.salva(&file).map_err(|e| anyhow!("{e}"))
}

/// Impronta gia' confermata per `tipo` ("ssh" o "rdp"), host e porta.
#[frb(sync)]
pub fn impronta_nota(
    archivio: Option<String>,
    tipo: String,
    host: String,
    porta: u16,
) -> Result<Option<String>> {
    Ok(impronte::nota(
        &file_impronte(archivio)?,
        &tipo,
        &host,
        porta,
    )?)
}

/// Registra un'impronta confermata dall'utente.
#[frb(sync)]
pub fn ricorda_impronta(
    archivio: Option<String>,
    tipo: String,
    host: String,
    porta: u16,
    impronta: String,
) -> Result<()> {
    Ok(impronte::registra(
        &file_impronte(archivio)?,
        &tipo,
        &host,
        porta,
        &impronta,
    )?)
}

/// Cartella Sessions di Xshell 8 nei Documenti dell'utente, se esiste.
#[frb(sync)]
pub fn cartella_xshell_predefinita() -> Option<String> {
    documenti()
        .into_iter()
        .map(|d| sessioni_xshell(&d))
        .find(|c| c.is_dir())
        .map(|c| c.to_string_lossy().into_owned())
}

/// Dove possono stare i Documenti: prima la cartella che indica Windows, che OneDrive o i criteri
/// aziendali possono aver spostato, poi quella sotto la home.
fn documenti() -> Vec<std::path::PathBuf> {
    let mut trovate = Vec::new();
    #[cfg(windows)]
    trovate.extend(known_folders::get_known_folder_path(
        known_folders::KnownFolder::Documents,
    ));
    let casa = std::env::var_os("USERPROFILE").or_else(|| std::env::var_os("HOME"));
    trovate.extend(casa.map(|c| std::path::PathBuf::from(c).join("Documents")));
    trovate
}

fn sessioni_xshell(documenti: &std::path::Path) -> std::path::PathBuf {
    ["NetSarang Computer", "8", "Xshell", "Sessions"]
        .iter()
        .fold(documenti.to_path_buf(), |p, parte| p.join(parte))
}

impl Archivio {
    /// Importa in sola lettura una cartella `Sessions` di Xshell 8.
    #[frb(sync)]
    pub fn importa(percorso: String) -> Result<Archivio> {
        let imp = importa_cartella(std::path::Path::new(&percorso))
            .map_err(|e| anyhow!("{e:?}"))
            .with_context(|| format!("import di {percorso}"))?;
        let mut conteggi = (0, 0, 0);
        for r in &imp.rapporto {
            match r.esito {
                Esito::Importata => conteggi.0 += 1,
                Esito::Parziale(_) => conteggi.1 += 1,
                Esito::Esclusa(_) => conteggi.2 += 1,
            }
        }
        let rapporto = imp
            .rapporto
            .iter()
            .map(|r| match &r.esito {
                Esito::Importata => format!("importata: {}", r.file),
                Esito::Parziale(note) => format!("parziale: {} ({})", r.file, note.join("; ")),
                Esito::Esclusa(m) => format!("esclusa: {} ({m})", r.file),
            })
            .collect();
        Ok(Archivio {
            albero: imp.albero,
            rapporto,
            conteggi,
            sorgente: percorso,
            annullabile: None,
        })
    }

    /// Carica l'archivio locale; `None` se non esiste ancora.
    #[frb(sync)]
    pub fn carica_locale(percorso: Option<String>) -> Result<Option<Archivio>> {
        let p = percorso_archivio(percorso)?;
        if !p.exists() {
            return Ok(None);
        }
        let a = archivio::carica(&p).map_err(|e| anyhow!("{e}"))?;
        Ok(Some(Archivio::da_albero(a.albero, a.sorgente)))
    }

    /// Salva l'albero nell'archivio locale, senza segreti; restituisce il percorso.
    #[frb(sync)]
    pub fn salva_locale(&self, percorso: Option<String>) -> Result<String> {
        let p = percorso_archivio(percorso)?;
        archivio::salva(&p, &self.albero, &self.sorgente).map_err(|e| anyhow!("{e}"))?;
        Ok(p.to_string_lossy().into_owned())
    }

    #[frb(sync)]
    pub fn sorgente(&self) -> String {
        self.sorgente.clone()
    }

    /// Descrizione della sessione: quella scritta nell'app, altrimenti quella di Xshell.
    #[frb(sync)]
    pub fn descrizione(&self, percorso: String) -> String {
        self.albero
            .trova(&percorso)
            .map(|n| n.dato(Campo::Descrizione).to_owned())
            .unwrap_or_default()
    }

    /// Cosa cambierebbe nell'archivio importando `letto`.
    #[frb(sync)]
    pub fn confronta(&self, letto: &Archivio) -> Result<ConfrontoImport> {
        let c = unione::confronta(&self.albero, &letto.albero)?;
        Ok(ConfrontoImport {
            nuove: c.nuove,
            presenti: c.presenti as u32,
            assenti: c.assenti,
            estranea: c.estranea,
            messe_via: c
                .messe_via
                .into_iter()
                .map(|e| SessioneMessaVia {
                    id: e.id,
                    percorso: e.percorso,
                    archiviata: e.luogo == Some(Luogo::Archiviati),
                    nel_cestino: e.luogo == Some(Luogo::Cestino),
                })
                .collect(),
        })
    }

    /// Archivio nuovo con cio' che c'e' in questo piu' quello che gli manca di `letto`, di cui
    /// prende rapporto e cartella. Delle sessioni archiviate o eliminate tornano quelle in `riprendi`. Non salva.
    #[frb(sync)]
    pub fn unisci(&self, letto: &Archivio, riprendi: Vec<String>) -> Result<Archivio> {
        let albero = unione::unisci(&self.albero, &letto.albero, &riprendi)?;
        Ok(letto.con_albero(albero))
    }

    /// `letto` al posto di questo archivio, di cui restano archiviati e cestino solo per cio' che `letto` non ha.
    /// Non salva.
    #[frb(sync)]
    pub fn sostituisci(&self, letto: &Archivio) -> Archivio {
        letto.con_albero(unione::sostituisci(&self.albero, &letto.albero))
    }

    fn con_albero(&self, albero: Albero) -> Archivio {
        Archivio {
            rapporto: self.rapporto.clone(),
            conteggi: self.conteggi,
            ..Archivio::da_albero(albero, self.sorgente.clone())
        }
    }

    pub(super) fn da_albero(albero: Albero, sorgente: String) -> Archivio {
        Archivio {
            albero,
            rapporto: Vec::new(),
            conteggi: (0, 0, 0),
            sorgente,
            annullabile: None,
        }
    }

    #[frb(sync)]
    pub fn conteggi(&self) -> ConteggiImport {
        ConteggiImport {
            importate: self.conteggi.0,
            parziali: self.conteggi.1,
            escluse: self.conteggi.2,
        }
    }

    /// Host, porta risolta, utente e metodo di una sessione.
    #[frb(sync)]
    /// `archivio`: file dell'archivio (`None` = predefinito), accanto al quale stanno i profili.
    pub fn connessione(
        &self,
        percorso: String,
        archivio: Option<String>,
    ) -> Result<DatiConnessione> {
        let n = self
            .albero
            .trova(&percorso)
            .with_context(|| format!("sessione {percorso} inesistente"))?;
        let (protocollo, host, porta) = destinazione(&self.albero, n)?;
        let metodo = match n.di_xshell("CONNECTION:AUTHENTICATION", "Method") {
            "1" => "chiave",
            "2" => "interattiva",
            _ => "password",
        };
        let (nome_profilo, mut p) = self.profilo_di(n, archivio)?;
        let mut dati = DatiConnessione {
            nome: n.nome.clone(),
            host,
            porta,
            utente: utente_sotto(n, &nome_profilo, &p).0,
            metodo: metodo.to_owned(),
            chiave: String::new(),
            profilo: String::new(),
            profilo_manca: String::new(),
            profilo_sessioni: 0,
            sessione: n.id.clone(),
            utente_proprio: n.propri.utente.is_some(),
            profilo_password: String::new(),
            appunti: match self.albero.risolvi(&n.id, Proprieta::Appunti)?.valore {
                Some(Valore::Testo(t)) => t,
                _ => String::new(),
            },
            protocollo,
        };
        if !nome_profilo.is_empty() {
            // Metodo e chiave del profilo arrivano sempre precompilati, anche se manca l'utente
            // (che allora resta quello della sessione). Un profilo di cui si conosce solo il nome
            // non dice nulla: vale tutto cio' che dice la sessione.
            if !p.vuoto() {
                dati.metodo = p.metodo.nome().to_owned();
                dati.chiave = p.chiave.clone();
            }
            if !n.password_propria(&p) {
                dati.profilo_password = nome_profilo.clone();
            }
            // Un utente scritto nella sessione completa il profilo che non ce l'ha.
            if let Some(u) = &n.propri.utente {
                p.utente = u.clone();
            }
            dati.profilo_manca = p.manca(dati.protocollo != "RDP").to_owned();
            dati.profilo_sessioni = profili::nomi_usati(&self.albero)
                .get(&nome_profilo)
                .copied()
                .unwrap_or(0);
            dati.profilo = nome_profilo;
        }
        if let Some(u) = &n.propri.utente {
            dati.utente = u.clone();
        }
        Ok(dati)
    }

    /// Nome e contenuto del profilo risolto; vuoti se la sessione non ne ha uno.
    fn profilo_di(&self, n: &Nodo, archivio: Option<String>) -> Result<(String, Profilo)> {
        match self.albero.risolvi(&n.id, Proprieta::Profilo)?.valore {
            Some(Valore::Testo(nome)) => {
                let p = carica_profili(archivio)?
                    .voci
                    .remove(&nome)
                    .unwrap_or_default();
                Ok((nome, p))
            }
            _ => Ok(Default::default()),
        }
    }

    /// I dati che si possono modificare dal riepilogo: per una cartella solo il nome.
    #[frb(sync)]
    pub fn modificabili(
        &self,
        percorso: String,
        archivio: Option<String>,
    ) -> Result<Vec<DatoModificabile>> {
        let n = self.nodo_di(&percorso)?;
        let dato = |campo: &str, testo: &str| DatoModificabile {
            campo: campo.to_owned(),
            testo: testo.to_owned(),
            proprio: false,
            sotto: String::new(),
            da: String::new(),
        };
        let mut dati = vec![dato("nome", &n.nome)];
        if n.tipo == Tipo::Cartella {
            return Ok(dati);
        }
        dati.push(dato("protocollo", &destinazione(&self.albero, n)?.0));
        for (nome, campo) in [
            ("host", Campo::Host),
            ("utente", Campo::Utente),
            ("descrizione", Campo::Descrizione),
        ] {
            let (sotto, da) = match campo {
                Campo::Utente => {
                    let (nome, p) = self.profilo_di(n, archivio.clone())?;
                    utente_sotto(n, &nome, &p)
                }
                _ => (n.dato_importato(campo).to_owned(), sorgente_dati(n)),
            };
            let proprio = n.propri.valore(campo);
            // Host e descrizione di una sessione creata nell'app non hanno un valore a cui tornare.
            let senza_originale = n.originale.is_empty() && campo != Campo::Utente;
            dati.push(DatoModificabile {
                proprio: proprio.is_some() && !senza_originale,
                sotto: sotto.clone(),
                da,
                ..dato(nome, proprio.unwrap_or(&sotto))
            });
        }
        let porta = |a: &Albero| -> Result<(String, String)> {
            let r = a.risolvi(&n.id, Proprieta::Porta)?;
            Ok((
                r.valore.as_ref().map(testo).unwrap_or_default(),
                self.origine(&r)?,
            ))
        };
        let mut senza = self.albero.clone();
        senza.applica(&[Modifica::Imposta {
            nodo: n.id.clone(),
            proprieta: Proprieta::Porta,
            impostazione: Impostazione::Eredita,
        }])?;
        let (sotto, da) = porta(&senza)?;
        dati.push(DatoModificabile {
            proprio: !n.impostazione(Proprieta::Porta).eredita(),
            sotto,
            da,
            ..dato("porta", &porta(&self.albero)?.0)
        });
        Ok(dati)
    }

    /// Cambia un dato di una sessione (o il nome di una cartella). `valore`: `None` = torna a quello
    /// ereditato o importato, e cosi' vale anche scrivere quello stesso valore. Falso se non cambia
    /// nulla. Non salva.
    #[frb(sync)]
    pub fn modifica_dato(
        &mut self,
        percorso: String,
        campo: String,
        valore: Option<String>,
        archivio: Option<String>,
    ) -> Result<bool> {
        let attuale = self
            .modificabili(percorso.clone(), archivio)?
            .into_iter()
            .find(|d| d.campo == campo)
            .with_context(|| format!("{campo} non si puo' modificare"))?;
        // Per porta e utente il campo vuoto vuol dire «quello di prima»; gli altri lo rifiutano o,
        // per la descrizione, lo tengono vuoto.
        let valore = valore
            .map(|v| v.trim().to_owned())
            .filter(|v| !v.is_empty() || !matches!(campo.as_str(), "porta" | "utente"));
        if valore.as_ref() == Some(&attuale.testo) || (valore.is_none() && !attuale.proprio) {
            return Ok(false);
        }
        let valore = valore.filter(|v| !attuale.proprio || *v != attuale.sotto);
        let nodo = self.nodo_di(&percorso)?.id.clone();
        let dato = |campo| Modifica::ImpostaDato {
            nodo: nodo.clone(),
            campo,
            valore: valore.clone(),
        };
        let m = match campo.as_str() {
            "nome" => vec![Modifica::Rinomina {
                nodo: nodo.clone(),
                nome: valore.clone().unwrap_or_default(),
            }],
            "protocollo" => {
                let nuovo = match valore.as_deref() {
                    Some(nome @ ("SSH" | "RDP" | "SFTP")) => Protocollo::da_nome(nome),
                    _ => bail!("protocollo non supportato"),
                };
                self.albero.cambio_protocollo(&nodo, nuovo)?
            }
            "porta" => vec![self.modifica(&percorso, "porta", valore.clone())?],
            "host" => vec![dato(Campo::Host)],
            "utente" => vec![dato(Campo::Utente)],
            _ => vec![dato(Campo::Descrizione)],
        };
        self.applica_modifiche(format!("{campo} su {percorso}"), &m)?;
        Ok(true)
    }

    /// Profili definiti piu' quelli usati nell'albero e non ancora definiti (aggiunti vuoti e
    /// salvati), ordinati per nome, con il numero di sessioni che li usano.
    #[frb(sync)]
    pub fn profili(&self, archivio: Option<String>) -> Result<Vec<ProfiloAuth>> {
        let file = file_profili(archivio)?;
        let mut p = Profili::carica(&file).map_err(|e| anyhow!("{e}"))?;
        if !p.completa_da_albero(&self.albero).is_empty() {
            p.salva(&file).map_err(|e| anyhow!("{e}"))?;
        }
        let uso = profili::nomi_usati(&self.albero);
        Ok(p.voci
            .into_iter()
            .map(|(nome, v)| ProfiloAuth {
                sessioni: uso.get(&nome).copied().unwrap_or(0),
                nome,
                manca: v.manca(true).to_owned(),
                utente: v.utente,
                metodo: v.metodo.nome().to_owned(),
                chiave: v.chiave,
            })
            .collect())
    }

    /// Crea o aggiorna un profilo; con `vecchio` diverso da `nome` lo rinomina anche
    /// nell'albero e salva l'archivio.
    #[frb(sync)]
    pub fn salva_profilo(
        &mut self,
        archivio: Option<String>,
        vecchio: Option<String>,
        nome: String,
        utente: String,
        metodo: String,
        chiave: String,
    ) -> Result<()> {
        let file = file_profili(archivio.clone())?;
        let mut p = Profili::carica(&file).map_err(|e| anyhow!("{e}"))?;
        let metodo =
            Metodo::da_nome(&metodo).with_context(|| format!("metodo {metodo} sconosciuto"))?;
        let nome = nome.trim().to_owned();
        let profilo = Profilo {
            utente: utente.trim().to_owned(),
            metodo,
            chiave: chiave.trim().to_owned(),
            ..Profilo::default()
        };
        p.imposta(vecchio.as_deref(), &nome, profilo)
            .map_err(|e| anyhow!("{e}"))?;
        if let Some(v) = vecchio.filter(|v| *v != nome) {
            if profili::rinomina_nell_albero(&mut self.albero, &v, &nome) > 0 {
                // Annullare riporterebbe nell'albero il nome vecchio del profilo.
                self.annullabile = None;
                self.salva_locale(archivio)?;
            }
        }
        p.salva(&file).map_err(|e| anyhow!("{e}"))
    }

    /// Rinomina un'area di lavoro nelle cartelle e sessioni che vi si aprono. Non salva.
    /// Restituisce quante ne ha cambiate.
    #[frb(sync)]
    pub fn rinomina_area(&mut self, vecchio: String, nuovo: String) -> Result<u32> {
        dati::controlla_valore(Proprieta::Area, &Valore::Testo(nuovo.clone()))
            .map_err(|e| anyhow!(e))?;
        let n = self
            .albero
            .sostituisci_testo(Proprieta::Area, &vecchio, &nuovo);
        if n > 0 {
            // Annullare riporterebbe nell'albero il nome vecchio dell'area.
            self.annullabile = None;
        }
        Ok(n as u32)
    }

    /// Toglie il collegamento a un'area da cartelle e sessioni, che tornano a ereditare. Si annulla in
    /// un colpo solo. Non salva. Restituisce quante ne ha cambiate.
    #[frb(sync)]
    pub fn scollega_area(&mut self, nome: String) -> Result<u32> {
        let fissa = Impostazione::Fissa(Valore::Testo(nome.clone()));
        let m: Vec<Modifica> = self
            .albero
            .nodi()
            .filter(|n| *n.impostazione(Proprieta::Area) == fissa)
            .map(|n| Modifica::Imposta {
                nodo: n.id.clone(),
                proprieta: Proprieta::Area,
                impostazione: Impostazione::Eredita,
            })
            .collect();
        if m.is_empty() {
            return Ok(0);
        }
        let inverse = self.albero.inverse(&m)?;
        self.albero.applica(&m)?;
        self.annullabile = Some((
            format!("eliminazione dell'area {nome}"),
            Annullo::Modifiche(inverse),
        ));
        Ok(m.len() as u32)
    }

    /// Importa i profili di autenticazione di Xshell (`Common/Credential`, cercata risalendo da
    /// `cartella` o dalla cartella importata) senza segreti. Non tocca i profili gia' compilati
    /// nell'app. Restituisce le righe di rapporto; con `anteprima` non scrive nulla.
    #[frb(sync)]
    pub fn importa_profili_xshell(
        &mut self,
        archivio: Option<String>,
        cartella: Option<String>,
        anteprima: bool,
    ) -> Result<Vec<String>> {
        let da = cartella.unwrap_or_else(|| self.sorgente.clone());
        let cartella = profili::cartella_credenziali(std::path::Path::new(&da))
            .with_context(|| format!("nessun profilo di Xshell trovato a partire da {da}"))?;
        let imp = profili::importa_xshell(&cartella)
            .with_context(|| format!("lettura di {}", cartella.display()))?;
        let file = file_profili(archivio)?;
        let mut p = Profili::carica(&file).map_err(|e| anyhow!("{e}"))?;
        let puliti = p.pulisci_utenti_cifrati();
        let cambiati = p.unisci(&imp.profili);
        if !anteprima {
            p.completa_da_albero(&self.albero);
            p.salva(&file).map_err(|e| anyhow!("{e}"))?;
        }
        let mut righe = vec![format!(
            "profili Xshell: {} letti, {} aggiunti o completati",
            imp.profili.len(),
            cambiati.len()
        )];
        if !puliti.is_empty() {
            righe.push(format!(
                "nome utente cifrato rimosso da {} profili importati prima della correzione: {}",
                puliti.len(),
                puliti.join(", ")
            ));
        }
        let mancanti: Vec<String> = profili::nomi_usati(&self.albero)
            .into_iter()
            .filter(|(n, _)| !imp.profili.contains_key(n))
            .map(|(n, uso)| {
                format!("profilo {n}: usato da {uso} sessioni ma assente in Xshell, da compilare")
            })
            .collect();
        righe.extend(imp.note);
        righe.extend(mancanti);
        if !anteprima {
            self.rapporto.extend(righe.iter().cloned());
        }
        Ok(righe)
    }

    /// Elimina un profilo non usato da nessuna sessione, nemmeno archiviata.
    #[frb(sync)]
    pub fn elimina_profilo(&self, archivio: Option<String>, nome: String) -> Result<()> {
        if let Some(n) = profili::nomi_usati(&self.albero).get(&nome) {
            bail!("il profilo {nome} e' usato da {n} sessioni: assegnane un altro prima di eliminarlo");
        }
        let suo = Impostazione::Fissa(Valore::Testo(nome.clone()));
        let mut archiviati = self.albero.fuori_in(Luogo::Archiviati);
        if let Some(t) = archiviati.find(|t| *t.nodo.impostazione(Proprieta::Profilo) == suo) {
            bail!(
                "il profilo {nome} serve a {}, che è in archivio: ripristinala o eliminala prima",
                t.percorso
            );
        }
        let file = file_profili(archivio)?;
        let mut p = Profili::carica(&file).map_err(|e| anyhow!("{e}"))?;
        let Some(tolto) = p.voci.remove(&nome) else {
            bail!("profilo {nome} inesistente");
        };
        p.salva(&file).map_err(|e| anyhow!("{e}"))?;
        // A vault chiuso i segreti restano, irraggiungibili: l'identificativo non si riusa.
        super::vault::dimentica_profilo(&tolto.id);
        Ok(())
    }

    /// Numero di sessioni (non cartelle) nell'albero.
    #[frb(sync)]
    pub fn sessioni(&self) -> u32 {
        self.albero
            .nodi()
            .filter(|n| n.tipo != Tipo::Cartella)
            .count() as u32
    }

    #[frb(sync)]
    pub fn rapporto(&self) -> Vec<String> {
        self.rapporto.clone()
    }

    /// Nodi in ordine di percorso, con le proprieta' risolte.
    #[frb(sync)]
    pub fn voci(&self) -> Result<Vec<VoceAlbero>> {
        let mut out = Vec::new();
        for n in self.albero.nodi() {
            let percorso = self.albero.percorso(&n.id)?;
            let mut proprieta = Vec::new();
            for p in Proprieta::TUTTE {
                let r = self.albero.risolvi(&n.id, p)?;
                proprieta.push(ValoreRisolto {
                    nome: nome_proprieta(p).into(),
                    valore: r.valore.as_ref().map(testo),
                    origine: self.origine(&r)?,
                    locale: r.origine == Origine::Nodo(n.id.clone()),
                });
            }
            out.push(VoceAlbero {
                id: n.id.clone(),
                livello: percorso.matches('/').count() as u32,
                percorso,
                nome: n.nome.clone(),
                cartella: n.tipo == Tipo::Cartella,
                protocollo: match &n.tipo {
                    Tipo::Cartella => String::new(),
                    Tipo::Sessione(p) => p.nome().to_owned(),
                },
                proprieta,
            });
        }
        out.sort_by(|a, b| a.percorso.cmp(&b.percorso));
        Ok(out)
    }

    /// Variazioni che produrrebbe l'impostazione, senza applicarla.
    /// `portata`: "cartella", "sottocartelle", "sessioni" o "ramo" (vedi `Portata`).
    /// `valore`: `None` = eredita, `Some("")` = disattiva, altrimenti il valore.
    #[frb(sync)]
    pub fn anteprima(
        &self,
        percorso: String,
        proprieta: String,
        valore: Option<String>,
        portata: String,
    ) -> Result<Vec<String>> {
        let m = self.modifiche(&percorso, &proprieta, valore, &portata)?;
        self.descrivi(&self.albero.anteprima(&m)?)
    }

    /// Applica l'impostazione in un'unica transazione.
    #[frb(sync)]
    pub fn applica(
        &mut self,
        percorso: String,
        proprieta: String,
        valore: Option<String>,
        portata: String,
    ) -> Result<Vec<String>> {
        let m = self.modifiche(&percorso, &proprieta, valore, &portata)?;
        let inverse = self.albero.inverse(&m)?;
        let prima = self.albero.clone();
        let v = self.albero.applica(&m)?;
        self.annullabile = Some((
            format!("{proprieta} su {percorso}"),
            Annullo::Modifiche(inverse),
        ));
        // Le descrizioni usano i percorsi di prima, come l'anteprima.
        let corrente = std::mem::replace(&mut self.albero, prima);
        let testo = self.descrivi(&v);
        self.albero = corrente;
        testo
    }

    /// Quanti elementi sotto la cartella tornerebbero a ereditare, per ogni portata.
    #[frb(sync)]
    pub fn conteggi_propagazione(
        &self,
        percorso: String,
        proprieta: String,
    ) -> Result<ConteggiPropagazione> {
        let conta = |portata: &str| -> Result<u32> {
            Ok(self.modifiche(&percorso, &proprieta, None, portata)?.len() as u32 - 1)
        };
        Ok(ConteggiPropagazione {
            sottocartelle: conta("sottocartelle")?,
            sessioni: conta("sessioni")?,
            ramo: conta("ramo")?,
        })
    }

    /// Descrizione dell'ultima modifica annullabile.
    #[frb(sync)]
    pub fn annullabile(&self) -> Option<String> {
        self.annullabile.as_ref().map(|(d, _)| d.clone())
    }

    /// Annulla l'ultima modifica, propagazione compresa.
    #[frb(sync)]
    pub fn annulla(&mut self) -> Result<()> {
        let (descrizione, a) = self.annullabile.take().context("niente da annullare")?;
        let esito = self.torna_indietro(&a);
        if esito.is_err() {
            self.annullabile = Some((descrizione, a));
        }
        esito
    }

    /// La modifica richiesta seguita dai valori propri da togliere sotto, secondo la portata.
    fn modifiche(
        &self,
        percorso: &str,
        proprieta: &str,
        valore: Option<String>,
        portata: &str,
    ) -> Result<Vec<Modifica>> {
        let portata = leggi_portata(portata)?;
        let m = self.modifica(percorso, proprieta, valore)?;
        let mut tutte = Vec::new();
        if let Modifica::Imposta {
            nodo, proprieta, ..
        } = &m
        {
            tutte = self.albero.propaga(nodo, *proprieta, portata);
        }
        tutte.insert(0, m);
        Ok(tutte)
    }

    fn modifica(
        &self,
        percorso: &str,
        proprieta: &str,
        valore: Option<String>,
    ) -> Result<Modifica> {
        let nodo = self
            .albero
            .trova(percorso)
            .with_context(|| format!("nodo {percorso} inesistente"))?;
        let p = match proprieta {
            "porta" => Proprieta::Porta,
            "profilo" => Proprieta::Profilo,
            "timeout" => Proprieta::Timeout,
            "gateway" => Proprieta::Gateway,
            "suffisso DNS" => Proprieta::SuffissoDns,
            "appunti" => Proprieta::Appunti,
            "colore" => Proprieta::Colore,
            "gruppo" => Proprieta::Gruppo,
            "area" => Proprieta::Area,
            "blocco per inattività" => Proprieta::BloccoInattivita,
            "accesso AI" => Proprieta::AccessoAi,
            "stato" => Proprieta::Stato,
            "quick commands" => Proprieta::QuickCommands,
            altro => bail!("proprieta' sconosciuta: {altro}"),
        };
        let numero = |v: &str| -> Result<Valore> {
            let n: i64 = v
                .trim()
                .parse()
                .with_context(|| format!("«{v}» non è un numero."))?;
            if p == Proprieta::Porta && !(1..=65535).contains(&n) {
                bail!("La porta va da 1 a 65535.");
            }
            if p == Proprieta::BloccoInattivita && !MINUTI_BLOCCO.contains(&n) {
                bail!("Il blocco per inattività è dopo 1, 5 o 15 minuti.");
            }
            Ok(Valore::Intero(n))
        };
        let impostazione = match valore {
            None => Impostazione::Eredita,
            Some(v) if v.is_empty() => Impostazione::Disattiva,
            Some(v) => match p {
                Proprieta::Porta | Proprieta::Timeout | Proprieta::BloccoInattivita => {
                    Impostazione::Fissa(numero(&v)?)
                }
                Proprieta::Appunti if v != APPUNTI_DUE_VERSI && v != APPUNTI_VERSO_SERVER => {
                    bail!("appunti: {v} non e' tra le scelte")
                }
                Proprieta::AccessoAi if v != AI_SOLA_LETTURA && v != AI_APERTURA => {
                    bail!("accesso AI: {v} non e' tra le scelte")
                }
                Proprieta::Stato if v != STATO_ATTIVO && v != STATO_DISATTIVATO => {
                    bail!("stato: {v} non e' tra le scelte")
                }
                _ => Impostazione::Fissa(Valore::Testo(v)),
            },
        };
        Ok(Modifica::Imposta {
            nodo: nodo.id.clone(),
            proprieta: p,
            impostazione,
        })
    }

    pub(super) fn origine<T>(&self, r: &Risolto<T>) -> Result<String> {
        Ok(match &r.origine {
            Origine::Nodo(id) => self.albero.percorso(id)?,
            Origine::Predefinito => "predefinito".into(),
            Origine::NonApplicabile => "non applicabile".into(),
        })
    }

    /// Come `descrivi`, solo per i valori: senza i percorsi che cambiano.
    pub(super) fn descrivi_valori(&self, variazioni: &[Variazione]) -> Result<Vec<String>> {
        // Un valore uguale che arriva da un'altra cartella non e' un cambiamento da valutare.
        let cambia = |v: &&Variazione| matches!(v, Variazione::Valore { prima, dopo, .. } if prima.valore != dopo.valore);
        let valori: Vec<_> = variazioni.iter().filter(cambia).cloned().collect();
        self.descrivi(&valori)
    }

    fn descrivi(&self, variazioni: &[Variazione]) -> Result<Vec<String>> {
        let mostra = |v: &Option<Valore>| v.as_ref().map_or("—".to_string(), testo);
        variazioni
            .iter()
            .map(|v| {
                Ok(match v {
                    Variazione::Identita { prima, dopo, .. } => format!("{prima} → {dopo}"),
                    Variazione::Destinazione { nodo, dopo, .. } => {
                        format!(
                            "{} spostato in {}",
                            self.albero.percorso(nodo)?,
                            self.albero.percorso(dopo)?
                        )
                    }
                    Variazione::Valore {
                        nodo,
                        proprieta,
                        prima,
                        dopo,
                    } => format!(
                        "{}: {} {} → {} (da {})",
                        self.albero.percorso(nodo)?,
                        nome_proprieta(*proprieta),
                        mostra(&prima.valore),
                        mostra(&dopo.valore),
                        self.origine(dopo)?,
                    ),
                })
            })
            .collect()
    }
}

pub(super) fn leggi_portata(portata: &str) -> Result<Portata> {
    Ok(match portata {
        "cartella" => Portata::Cartella,
        "sottocartelle" => Portata::Sottocartelle,
        "sessioni" => Portata::Sessioni,
        "ramo" => Portata::Ramo,
        altro => bail!("portata sconosciuta: {altro}"),
    })
}

pub(super) fn nome_proprieta(p: Proprieta) -> &'static str {
    match p {
        Proprieta::Porta => "porta",
        Proprieta::Profilo => "profilo",
        Proprieta::Timeout => "timeout",
        Proprieta::Gateway => "gateway",
        Proprieta::SuffissoDns => "suffisso DNS",
        Proprieta::Appunti => "appunti",
        Proprieta::Colore => "colore",
        Proprieta::Gruppo => "gruppo",
        Proprieta::Area => "area",
        Proprieta::BloccoInattivita => "blocco per inattività",
        Proprieta::AccessoAi => "accesso AI",
        Proprieta::Stato => "stato",
        Proprieta::QuickCommands => "quick commands",
    }
}

fn testo(v: &Valore) -> String {
    match v {
        Valore::Intero(n) => n.to_string(),
        Valore::Testo(t) => t.clone(),
    }
}

/// Inizializzazione chiamata da `RustLib.init()`: log e gestione dei panic.
#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

#[cfg(test)]
mod prove {
    use super::*;
    use osf_core::xsh::Sezione;

    /// Cartella «C» con il profilo P (utente del-profilo) e una sessione SSH «s» che lo eredita.
    fn archivio(nome: &str) -> (Archivio, Option<String>, std::path::PathBuf) {
        let dir = std::env::temp_dir().join(format!("osf-{nome}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let file = Some(dir.join("archivio.json").to_string_lossy().into_owned());
        let mut albero = Albero::new();
        let mut c = Nodo::cartella("c", "C", None);
        c.proprieta.insert(
            Proprieta::Profilo,
            Impostazione::Fissa(Valore::Testo("P".into())),
        );
        albero.aggiungi(c).unwrap();
        let mut s = Nodo::sessione("s", "s", Some("c".into()), Protocollo::Ssh);
        let sezione = |nome: &str, k: &str, v: &str| Sezione {
            nome: nome.into(),
            chiavi: vec![(k.into(), v.into())],
        };
        s.originale = vec![
            sezione("CONNECTION", "Host", "corto"),
            sezione("CONNECTION:AUTHENTICATION", "UserName", "di-xshell"),
        ];
        albero.aggiungi(s).unwrap();
        compila_profilo(
            file.clone(),
            "P".into(),
            "del-profilo".into(),
            "password".into(),
            String::new(),
        )
        .unwrap();
        let a = Archivio::da_albero(albero, String::new());
        (a, file, dir)
    }

    #[test]
    fn un_utente_proprio_ha_la_sua_password() {
        let (mut a, file, dir) = archivio("utente");
        let leggi = |a: &Archivio| a.connessione("C/s".into(), file.clone()).unwrap();
        let host = |a: &Archivio| {
            a.salva_locale(file.clone()).unwrap();
            super::super::vault::host_del_profilo(file.clone(), "P".into())
                .unwrap()
                .len()
        };
        let cambia = |a: &mut Archivio, v: Option<&str>| {
            a.modifica_dato(
                "C/s".into(),
                "utente".into(),
                v.map(str::to_owned),
                file.clone(),
            )
            .unwrap()
        };
        let d = leggi(&a);
        assert_eq!((&*d.utente, &*d.profilo_password), ("del-profilo", "P"));
        assert_eq!(host(&a), 1);

        assert!(cambia(&mut a, Some(" altro ")));
        let d = leggi(&a);
        assert_eq!((&*d.utente, &*d.profilo), ("altro", "P"));
        assert_eq!(d.profilo_password, "", "la password e' della sessione");
        assert_eq!(
            host(&a),
            0,
            "la password del profilo non si propone per questo host"
        );

        // Scrivere l'utente del profilo equivale a tornare a ereditarlo.
        assert!(cambia(&mut a, Some("del-profilo")));
        assert!(!leggi(&a).utente_proprio);
        assert!(!cambia(&mut a, None), "niente da cambiare");
        a.annulla().unwrap();
        assert_eq!(leggi(&a).utente, "altro");
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn modifiche_dal_riepilogo() {
        let (mut a, file, dir) = archivio("riepilogo");
        let cambia = |a: &mut Archivio, p: &str, campo: &str, v: &str| {
            a.modifica_dato(p.into(), campo.into(), Some(v.into()), file.clone())
        };
        for (campo, v) in [("porta", "0"), ("porta", "x"), ("host", ""), ("nome", " ")] {
            assert!(cambia(&mut a, "C/s", campo, v).is_err(), "{campo} «{v}»");
        }
        assert!(cambia(&mut a, "C", "host", "x").is_err());
        assert!(!cambia(&mut a, "C/s", "porta", "").unwrap());
        assert!(a.annullabile().is_none());

        // Il suffisso DNS non finisce nel testo da modificare.
        a.applica(
            "C".into(),
            "suffisso DNS".into(),
            Some("example.invalid".into()),
            "cartella".into(),
        )
        .unwrap();
        cambia(&mut a, "C/s", "porta", "2200").unwrap();
        cambia(&mut a, "C/s", "protocollo", "RDP").unwrap();
        cambia(&mut a, "C", "nome", "D").unwrap();
        let campi = a.modificabili("D/s".into(), file.clone()).unwrap();
        let campo = |c: &str| campi.iter().find(|d| d.campo == c).unwrap();
        assert_eq!(campo("host").testo, "corto");
        let porta = campo("porta");
        assert_eq!((&*porta.testo, &*porta.sotto), ("2200", "3389"));
        let d = a.connessione("D/s".into(), file.clone()).unwrap();
        assert_eq!(
            (&*d.host, &*d.protocollo, d.porta),
            ("corto.example.invalid", "RDP", 2200)
        );
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn scollegare_un_area_si_annulla_in_un_colpo() {
        let (mut a, _, dir) = archivio("scollega-area");
        let area = |a: &Archivio, p: &str| {
            let v = a.voci().unwrap().into_iter().find(|v| v.percorso == p);
            let r = v.unwrap().proprieta.into_iter().find(|r| r.nome == "area");
            r.unwrap().valore
        };
        for (p, v) in [("C", "Casa"), ("C/s", "Casa")] {
            a.applica(p.into(), "area".into(), Some(v.into()), "cartella".into())
                .unwrap();
        }
        assert_eq!(a.scollega_area("Altra".into()).unwrap(), 0);
        assert_eq!(a.annullabile().unwrap(), "area su C/s");
        assert_eq!(a.scollega_area("Casa".into()).unwrap(), 2);
        assert_eq!((area(&a, "C"), area(&a, "C/s")), (None, None));
        a.annulla().unwrap();
        assert_eq!(area(&a, "C").as_deref(), Some("Casa"));
        assert_eq!(area(&a, "C/s").as_deref(), Some("Casa"));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// Con i Documenti spostati (OneDrive) il percorso giusto lo sa solo Windows: deve venire per primo.
    #[cfg(windows)]
    #[test]
    fn i_documenti_li_indica_windows() {
        let attesa = known_folders::get_known_folder_path(known_folders::KnownFolder::Documents);
        assert!(attesa.is_some());
        assert_eq!(super::documenti().into_iter().next(), attesa);
    }
}
