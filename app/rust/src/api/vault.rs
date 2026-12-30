//! Vault delle credenziali (R04) verso Dart: stato, sblocco, salvataggio e host approvati.
//! I segreti entrano da Dart solo quando l'utente li digita e non ne escono mai: chi si connette
//! passa un [`RiferimentoVault`] e il valore si legge qui, al momento dell'uso.

use std::path::Path;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Mutex, MutexGuard};

use anyhow::{anyhow, bail, Result};
use flutter_rust_bridge::frb;
use osf_core::albero::{Albero, Nodo, Proprieta, Tipo, Valore};
use osf_core::archivio;
use osf_core::cestino::{Luogo, Tolto};
use osf_core::profili::Profili;
use osf_vault::{Ambito, Destinazione, ErroreVault, Protocollo, Segreto, Vault};

use super::albero::{carica_profili, destinazione, file_profili, percorso_archivio};
use super::avvio;
use super::blocco::con_principale;
use super::esterni;

/// Il vault aperto. Chiuderlo significa toglierlo da qui: la chiave si azzera.
static APERTO: Mutex<Option<Vault>> = Mutex::new(None);

/// Il vault aperto e' uno solo: le prove che lo usano vanno una alla volta.
#[cfg(test)]
pub(super) static PROVE: Mutex<()> = Mutex::new(());

/// Quante volte il vault aperto e' servito.
static USI: AtomicU32 = AtomicU32::new(0);

pub struct StatoVault {
    pub esiste: bool,
    pub aperto: bool,
}

/// Dove sta il segreto di una connessione: nel profilo se c'e', altrimenti nella sessione.
pub struct RiferimentoVault {
    pub archivio: Option<String>,
    /// Nome del profilo risolto (vuoto se nessuno).
    pub profilo: String,
    /// Identificativo della sessione.
    pub sessione: String,
}

/// Da dove arriva la password di una connessione.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StatoOrigine {
    NelVault,
    Dashlane,
    /// Non e' salvata.
    Chiesta,
    /// Il vault c'e' ma e' chiuso: non si puo' sapere.
    VaultChiuso,
}

pub struct OriginePassword {
    pub stato: StatoOrigine,
    /// Titolo della voce di Dashlane.
    pub voce: String,
}

pub enum EsitoVault {
    Pronto,
    /// La password c'e', ma non e' approvata per questo host.
    DaApprovare,
    Assente,
    Chiuso,
}

/// Un server a cui si puo' inviare una password.
#[derive(Clone)]
pub struct HostVault {
    /// "SSH" o "RDP". Una sessione SFTP vale come SSH: e' lo stesso server, con lo stesso accesso.
    pub protocollo: String,
    pub host: String,
    pub porta: u16,
}

/// Una voce del vault, senza segreto.
pub struct VoceVault {
    /// Nome del profilo o percorso della sessione; vuoto se non esistono piu'.
    pub nome: String,
    /// "profilo", "sessione" o "passo".
    pub ambito: String,
    /// Identificativo del proprietario, per eliminarla.
    pub id: String,
    pub passphrase: bool,
    /// Titolo della voce Dashlane da cui si legge la password; `None` se la password e' qui.
    pub esterno: Option<String>,
    pub approvati: Vec<HostVault>,
}

fn aperto() -> MutexGuard<'static, Option<Vault>> {
    APERTO.lock().unwrap_or_else(|e| e.into_inner())
}

pub(super) fn file_vault(archivio: Option<String>) -> Result<std::path::PathBuf> {
    Ok(osf_vault::percorso_accanto(&percorso_archivio(archivio)?))
}

/// Tiene aperto il vault appena sbloccato.
pub(super) fn apri_vault(v: Vault) {
    USI.fetch_add(1, Ordering::Relaxed);
    let file = v.percorso().to_owned();
    *aperto() = Some(v);
    avvio::prepara(&file);
}

/// Esegue `f` sul vault aperto di questo archivio.
pub(super) fn con_vault<T>(
    archivio: Option<String>,
    f: impl FnOnce(&mut Vault) -> Result<T, ErroreVault>,
) -> Result<T> {
    let file = file_vault(archivio)?;
    let mut g = aperto();
    let v = g
        .as_mut()
        .filter(|v| v.percorso() == file)
        .ok_or_else(|| testo(ErroreVault::Chiuso))?;
    USI.fetch_add(1, Ordering::Relaxed);
    f(v).map_err(testo)
}

/// Come [`con_vault`], ma non conta come uso: per cio' che l'app fa da sola, che non deve tenere aperto il vault.
/// `None` se e' chiuso.
pub(super) fn vault_se_aperto<T>(
    file: &Path,
    f: impl FnOnce(&mut Vault) -> Result<T, ErroreVault>,
) -> Result<Option<T>> {
    let mut g = aperto();
    let v = g.as_mut().filter(|v| v.percorso() == file);
    v.map(|v| f(v).map_err(testo)).transpose()
}

pub(super) fn testo(e: ErroreVault) -> anyhow::Error {
    anyhow!("{e}")
}

impl HostVault {
    pub(super) fn destinazione(&self) -> Result<Destinazione> {
        let p = match self.protocollo.as_str() {
            "SSH" | "SFTP" => Protocollo::Ssh,
            "RDP" => Protocollo::Rdp,
            altro => bail!("protocollo {altro} non supportato dal vault"),
        };
        Ok(Destinazione::new(p, &self.host, self.porta))
    }

    pub(super) fn da(d: &Destinazione) -> Self {
        Self {
            protocollo: match d.protocollo() {
                Protocollo::Ssh => "SSH",
                Protocollo::Rdp => "RDP",
            }
            .to_owned(),
            host: d.host().to_owned(),
            porta: d.porta(),
        }
    }
}

impl RiferimentoVault {
    /// Proprietario del segreto; `None` se il profilo non e' mai stato legato al vault.
    pub(super) fn ambito(&self) -> Result<Option<Ambito>> {
        if self.profilo.is_empty() {
            return Ok(Some(Ambito::Sessione(self.sessione.clone())));
        }
        let p =
            Profili::carica(&file_profili(self.archivio.clone())?).map_err(|e| anyhow!("{e}"))?;
        Ok(p.voci
            .get(&self.profilo)
            .filter(|p| !p.id.is_empty())
            .map(|p| Ambito::Profilo(p.id.clone())))
    }

    /// Come `ambito`, ma assegna l'identificativo al profilo se manca.
    pub(super) fn ambito_da_creare(&self) -> Result<Ambito> {
        if self.profilo.is_empty() {
            return Ok(Ambito::Sessione(self.sessione.clone()));
        }
        let file = file_profili(self.archivio.clone())?;
        let mut p = Profili::carica(&file).map_err(|e| anyhow!("{e}"))?;
        p.voci.entry(self.profilo.clone()).or_default();
        let (id, nuovo) = p.identifica(&self.profilo).map_err(|e| anyhow!("{e}"))?;
        if nuovo {
            p.salva(&file).map_err(|e| anyhow!("{e}"))?;
        }
        Ok(Ambito::Profilo(id))
    }

    fn ambito_esistente(&self) -> Result<Ambito> {
        self.ambito()?.ok_or_else(|| testo(ErroreVault::Assente))
    }

    /// Con un collegamento esterno puo' impiegare secondi: da non chiamare su un thread asincrono.
    pub(crate) fn password(self, protocollo: &str, host: &str, porta: u16) -> Result<Segreto> {
        let d = HostVault {
            protocollo: protocollo.to_owned(),
            host: host.to_owned(),
            porta,
        }
        .destinazione()?;
        esterni::password(self.archivio.clone(), &self.ambito_esistente()?, &d)
    }

    pub(crate) fn passphrase(self) -> Result<Segreto> {
        let ambito = self.ambito_esistente()?;
        con_vault(self.archivio, |v| v.passphrase(&ambito))
    }
}

#[frb(sync)]
pub fn stato_vault(archivio: Option<String>) -> Result<StatoVault> {
    let file = file_vault(archivio)?;
    Ok(StatoVault {
        esiste: file.exists(),
        aperto: aperto().as_ref().is_some_and(|v| v.percorso() == file),
    })
}

/// Caratteri minimi della password principale.
#[frb(sync)]
pub fn minimo_principale() -> u32 {
    osf_vault::PRINCIPALE_MINIMA as u32
}

/// Crea il vault e lo lascia aperto.
pub fn crea_vault(archivio: Option<String>, principale: String) -> Result<()> {
    let v = Vault::crea(&file_vault(archivio)?, &Segreto::new(principale)).map_err(testo)?;
    apri_vault(v);
    Ok(())
}

/// Apre il vault. La derivazione della chiave avviene prima di prendere il blocco, cosi'
/// l'interfaccia non si ferma.
pub fn sblocca_vault(archivio: Option<String>, principale: String) -> Result<()> {
    let file = file_vault(archivio)?;
    let principale = Segreto::new(principale);
    let v = con_principale(|| {
        let mut v = Vault::carica(&file)?;
        v.sblocca(&principale)?;
        Ok(v)
    })?;
    apri_vault(v);
    Ok(())
}

/// Cambia ogni volta che il vault si apre o serve: chi lo chiude dopo un tempo conta da li'.
#[frb(sync)]
pub fn usi_vault() -> u32 {
    USI.load(Ordering::Relaxed)
}

/// Chiude il vault: anche al prossimo avvio serve la password principale.
#[frb(sync)]
pub fn blocca_vault() {
    *aperto() = None;
    avvio::chiuso(true);
}

/// Chiude il vault con lo schermo del PC. Se l'utente ha scelto di aprirlo da solo all'avvio la scelta vale
/// ancora: per arrivarci serve comunque il suo accesso al sistema.
#[frb(sync)]
pub fn blocca_vault_con_lo_schermo() {
    *aperto() = None;
    avvio::chiuso(false);
}

pub fn cambia_principale_vault(
    archivio: Option<String>,
    vecchia: String,
    nuova: String,
) -> Result<()> {
    let (vecchia, nuova) = (Segreto::new(vecchia), Segreto::new(nuova));
    let file = file_vault(archivio)?;
    con_principale(|| {
        let mut g = aperto();
        let v = g
            .as_mut()
            .filter(|v| v.percorso() == file)
            .ok_or(ErroreVault::Chiuso)?;
        USI.fetch_add(1, Ordering::Relaxed);
        v.cambia_principale(&vecchia, &nuova)
    })?;
    // La chiave del vault e' nuova: quella protetta da Hello non serve piu'.
    super::hello::dimentica_hello();
    avvio::prepara(&file);
    Ok(())
}

/// Dice se il segreto si puo' usare, senza decifrarlo. Con `passphrase` cerca quella della chiave
/// privata, che non lascia il dispositivo e quindi non ha host da approvare.
#[frb(sync)]
pub fn cerca_nel_vault(
    rif: RiferimentoVault,
    passphrase: bool,
    destinazione: HostVault,
) -> Result<EsitoVault> {
    if !stato_vault(rif.archivio.clone())?.aperto {
        return Ok(EsitoVault::Chiuso);
    }
    let Some(ambito) = rif.ambito()? else {
        return Ok(EsitoVault::Assente);
    };
    let d = destinazione.destinazione()?;
    con_vault(rif.archivio, |v| {
        let scheda = v
            .schede()?
            .find(|s| s.ambito == ambito && (s.tipo == osf_vault::Tipo::Passphrase) == passphrase);
        Ok(match scheda {
            None => EsitoVault::Assente,
            Some(s) if passphrase || s.approvati.contains(&d) => EsitoVault::Pronto,
            Some(_) => EsitoVault::DaApprovare,
        })
    })
}

/// Da dove arriva la password, solo da mostrare. Non conta come uso: altrimenti basterebbe
/// scorrere l'albero per tenere aperto il vault.
#[frb(sync)]
pub fn origine_password(rif: RiferimentoVault) -> Result<OriginePassword> {
    let di = |stato| OriginePassword {
        stato,
        voce: String::new(),
    };
    let file = file_vault(rif.archivio.clone())?;
    if !file.exists() {
        return Ok(di(StatoOrigine::Chiesta));
    }
    let ambito = rif.ambito()?;
    let g = aperto();
    let Some(v) = g.as_ref().filter(|v| v.percorso() == file) else {
        return Ok(di(StatoOrigine::VaultChiuso));
    };
    let scheda = v
        .schede()
        .map_err(testo)?
        .find(|s| Some(&s.ambito) == ambito.as_ref() && s.tipo == osf_vault::Tipo::Password);
    Ok(match scheda {
        None => di(StatoOrigine::Chiesta),
        Some(s) => match &s.esterno {
            None => di(StatoOrigine::NelVault),
            Some(e) => OriginePassword {
                stato: StatoOrigine::Dashlane,
                voce: e.nome().to_owned(),
            },
        },
    })
}

/// Salva un segreto appena usato con successo e approva gli host indicati (oltre a quelli gia' approvati).
pub fn salva_nel_vault(
    rif: RiferimentoVault,
    passphrase: bool,
    segreto: String,
    approvati: Vec<HostVault>,
) -> Result<()> {
    let segreto = Segreto::new(segreto);
    if !stato_vault(rif.archivio.clone())?.aperto {
        return Err(testo(ErroreVault::Chiuso));
    }
    let ambito = rif.ambito_da_creare()?;
    let host = destinazioni(&approvati)?;
    con_vault(rif.archivio, |v| {
        if passphrase {
            v.salva_passphrase(ambito, &segreto)
        } else {
            v.salva_password(ambito, &segreto, host)
        }
    })
}

#[frb(sync)]
pub fn approva_nel_vault(rif: RiferimentoVault, host: Vec<HostVault>) -> Result<()> {
    let ambito = rif.ambito()?.ok_or_else(|| testo(ErroreVault::Assente))?;
    let host = destinazioni(&host)?;
    con_vault(rif.archivio, |v| v.approva(&ambito, host))
}

pub(super) fn destinazioni(host: &[HostVault]) -> Result<Vec<Destinazione>> {
    host.iter().map(HostVault::destinazione).collect()
}

/// Gli host delle sessioni che usano la password del profilo (valore ereditato compreso), senza
/// ripetizioni. Chi accede con un utente suo ha una password sua e resta fuori.
/// Legge l'archivio salvato.
#[frb(sync)]
pub fn host_del_profilo(archivio: Option<String>, profilo: String) -> Result<Vec<HostVault>> {
    let albero = carica_albero(&percorso_archivio(archivio.clone())?)?;
    let del_profilo = carica_profili(archivio)?
        .voci
        .remove(&profilo)
        .unwrap_or_default();
    let mut host = std::collections::BTreeSet::new();
    for n in albero
        .nodi()
        .filter(|n| matches!(n.tipo, Tipo::Sessione(_)))
    {
        let usa = matches!(
            albero.risolvi(&n.id, Proprieta::Profilo)?.valore,
            Some(Valore::Testo(t)) if t == profilo
        );
        if !usa || n.password_propria(&del_profilo) {
            continue;
        }
        host.extend(host_da_approvare(&albero, n));
    }
    Ok(host.iter().map(HostVault::da).collect())
}

/// Host di una sessione. Se e' incompleta o di un protocollo non supportato non ce n'e' uno.
pub(super) fn host_da_approvare(albero: &Albero, n: &Nodo) -> Option<Destinazione> {
    let (protocollo, host, porta) = destinazione(albero, n).ok()?;
    if host.is_empty() {
        return None;
    }
    HostVault {
        protocollo,
        host,
        porta,
    }
    .destinazione()
    .ok()
}

pub(super) fn carica_albero(archivio: &Path) -> Result<Albero> {
    if !archivio.exists() {
        return Ok(Albero::new());
    }
    Ok(archivio::carica(archivio)
        .map_err(|e| anyhow!("{e}"))?
        .albero)
}

/// Nome di cio' che e' stato archiviato o eliminato ma si puo' ripristinare.
pub(super) fn nome_tolto(t: &Tolto) -> String {
    let dove = match t.luogo {
        Luogo::Cestino => "nel cestino",
        Luogo::Archiviati => "archiviata",
    };
    format!("{} ({dove})", t.percorso)
}

/// Voci salvate, con il nome di chi le possiede. Richiede il vault aperto.
#[frb(sync)]
pub fn voci_vault(archivio: Option<String>) -> Result<Vec<VoceVault>> {
    let profili = Profili::carica(&file_profili(archivio.clone())?).map_err(|e| anyhow!("{e}"))?;
    let albero = carica_albero(&percorso_archivio(archivio.clone())?)?;
    let mut voci: Vec<VoceVault> = con_vault(archivio, |v| {
        Ok(v.schede()?
            .filter_map(|s| {
                let (ambito, id, nome) = match &s.ambito {
                    Ambito::Profilo(id) => {
                        let trovato = profili.voci.iter().find(|(_, p)| p.id == *id);
                        ("profilo", id, trovato.map(|(n, _)| n.clone()))
                    }
                    Ambito::Sessione(id) => {
                        let tolta = || albero.tolto(id).map(nome_tolto);
                        ("sessione", id, albero.percorso(id).ok().or_else(tolta))
                    }
                    Ambito::Passo(id) => ("passo", id, super::passi::nome_passo(&albero, id)),
                    // Si gestiscono dalla finestra della sincronizzazione.
                    Ambito::Sincronia(_) => return None,
                };
                Some(VoceVault {
                    nome: nome.unwrap_or_default(),
                    ambito: ambito.to_owned(),
                    id: id.clone(),
                    passphrase: s.tipo == osf_vault::Tipo::Passphrase,
                    esterno: s.esterno.as_ref().map(|e| e.nome().to_owned()),
                    approvati: s.approvati.iter().map(HostVault::da).collect(),
                })
            })
            .collect())
    })?;
    voci.sort_by(|a, b| (&a.nome, a.passphrase).cmp(&(&b.nome, b.passphrase)));
    Ok(voci)
}

/// Elimina i segreti di un proprietario (password e passphrase). `ambito` come in [`VoceVault`].
#[frb(sync)]
pub fn elimina_dal_vault(archivio: Option<String>, ambito: String, id: String) -> Result<()> {
    let ambito = match ambito.as_str() {
        "profilo" => Ambito::Profilo(id),
        "sessione" => Ambito::Sessione(id),
        "passo" => Ambito::Passo(id),
        altro => bail!("ambito {altro} sconosciuto"),
    };
    con_vault(archivio, |v| v.elimina(&ambito).map(|_| ()))
}

/// Dopo l'eliminazione di un profilo ne toglie i segreti, se il vault e' aperto.
pub(crate) fn dimentica_profilo(id: &str) {
    if let Some(v) = aperto().as_mut().filter(|_| !id.is_empty()) {
        let _ = v.elimina(&Ambito::Profilo(id.to_owned()));
    }
}
