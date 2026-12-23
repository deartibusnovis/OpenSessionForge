//! Vault esterni (R04) verso Dart. Il primo e' Dashlane, tramite la sua CLI `dcli`.
//! Il collegamento sta nel vault locale: a vault chiuso o app bloccata non si chiede nulla a
//! Dashlane. Password e chiavi lette qui non passano mai da Dart.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, PoisonError};

use anyhow::{anyhow, bail, Context, Result};
use flutter_rust_bridge::frb;
use osf_esterni::dashlane::{self, Dashlane};
use osf_esterni::installa::{self, Fonte};
use osf_esterni::{ErroreEsterno, Stato, VaultEsterno, Voce};
use osf_vault::{Ambito, Destinazione, Esterno, Fornitore, Origine, Segreto};
use tokio::runtime::{Handle, RuntimeFlavor};

use super::albero::percorso_archivio;
use super::vault::{con_vault, destinazioni, HostVault, RiferimentoVault};
use crate::frb_generated::StreamSink;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StatoDashlane {
    Pronto,
    Bloccato,
    /// `dcli` c'e', ma va fatto il primo accesso.
    SenzaAccesso,
    /// `dcli` non si trova.
    Mancante,
}

/// Una voce di Dashlane, senza la password.
pub struct VoceDashlane {
    pub id: String,
    pub titolo: String,
    pub utente: String,
    pub url: String,
}

/// Il percorso di `dcli` scelto a mano, accanto all'archivio. Non e' un segreto.
fn file_programma(archivio: Option<String>) -> Result<PathBuf> {
    Ok(percorso_archivio(archivio)?.with_file_name("dashlane.txt"))
}

/// Nell'ordine: quello scelto a mano, quello installato dall'app, quello in `PATH`. Se il primo e'
/// stato spostato o tolto valgono gli altri.
fn apri(archivio: Option<String>) -> Result<Dashlane, ErroreEsterno> {
    let scelto = file_programma(archivio)
        .ok()
        .and_then(|f| std::fs::read_to_string(f).ok())
        .map(|p| PathBuf::from(p.trim()))
        .filter(|p| p.is_file());
    Dashlane::new(scelto.or_else(installato))
}

/// Solo per le prove automatiche: da dove scaricare e dove installare, senza controllo della firma.
struct Prova {
    server: String,
    cartella: String,
}

static PROVA: Mutex<Option<Prova>> = Mutex::new(None);
static ANNULLATO: AtomicBool = AtomicBool::new(false);
/// Una installazione alla volta.
static INSTALLA: Mutex<()> = Mutex::new(());

fn in_prova<T>(f: impl FnOnce(&Prova) -> T) -> Option<T> {
    if !cfg!(debug_assertions) {
        return None;
    }
    let p = PROVA.lock().unwrap_or_else(PoisonError::into_inner);
    p.as_ref().map(f)
}

/// Fuori dalla cartella dei dati, che `osf-aggiorna` copia per intero a ogni aggiornamento.
pub(super) fn strumenti() -> Option<PathBuf> {
    in_prova(|p| PathBuf::from(&p.cartella)).or_else(|| {
        let dati = std::env::var_os("LOCALAPPDATA").filter(|_| cfg!(windows))?;
        Some(Path::new(&dati).join("OpenSessionForge").join("strumenti"))
    })
}

fn installato() -> Option<PathBuf> {
    strumenti()
        .map(|c| installa::percorso(&c))
        .filter(|p| p.is_file())
}

fn fonte() -> Fonte {
    in_prova(|p| Fonte {
        ultima: format!("{}/ultima", p.server),
        scarico: format!("{}/scarico", p.server),
        solo_https: false,
    })
    .unwrap_or_else(Fonte::produzione)
}

fn firma(file: &Path) -> Result<(), String> {
    match in_prova(|_| ()) {
        Some(()) => Ok(()),
        None => osf_esterni::firma::controlla(file, osf_esterni::firma::FIRMATARIO),
    }
}

/// Errore se il vault e' chiuso. Conta come uso, per il timer che lo chiude.
fn vault_aperto(archivio: &Option<String>) -> Result<()> {
    con_vault(archivio.clone(), |_| Ok(()))
}

/// Password approvata per la destinazione, dal vault o da quello esterno a cui e' collegata.
pub(super) fn password(
    archivio: Option<String>,
    ambito: &Ambito,
    destinazione: &Destinazione,
) -> Result<Segreto> {
    // Il vault non resta occupato mentre Dashlane risponde.
    let origine = con_vault(archivio.clone(), |v| v.origine(ambito, destinazione))?;
    match origine {
        Origine::Vault(s) => Ok(s),
        Origine::Esterno(Esterno {
            fornitore: Fornitore::Dashlane,
            voce,
            ..
        }) => {
            let letta = apri(archivio.clone())?.password(&voce)?;
            // App bloccata o vault chiuso nel frattempo: la password non parte piu'.
            vault_aperto(&archivio)?;
            Ok(letta)
        }
    }
}

/// Una nota di Dashlane con la chiave SSH, come la ricorda il profilo: identificativo, spazio, titolo.
pub struct NotaDashlane {
    pub archivio: Option<String>,
    pub nota: String,
}

impl NotaDashlane {
    /// La chiave, letta adesso. Solo con il vault aperto.
    pub(super) fn chiave(self) -> Result<Segreto> {
        vault_aperto(&self.archivio)?;
        let id = self.nota.split(' ').next().unwrap_or_default();
        let letta = apri(self.archivio.clone())?.chiave(id)?;
        // App bloccata o vault chiuso nel frattempo: la chiave non si usa piu'.
        vault_aperto(&self.archivio)?;
        Ok(letta)
    }
}

/// Esegue una lettura che puo' durare secondi senza fermare le altre schede.
pub(super) fn attendi<T>(f: impl FnOnce() -> T) -> T {
    match Handle::try_current().map(|h| h.runtime_flavor()) {
        Ok(RuntimeFlavor::MultiThread) => tokio::task::block_in_place(f),
        _ => f(),
    }
}

pub fn stato_dashlane(archivio: Option<String>) -> Result<StatoDashlane> {
    let d = match apri(archivio) {
        Err(ErroreEsterno::Mancante) => return Ok(StatoDashlane::Mancante),
        d => d?,
    };
    Ok(match d.stato()? {
        Stato::Pronto => StatoDashlane::Pronto,
        Stato::Bloccato => StatoDashlane::Bloccato,
        Stato::SenzaAccesso => StatoDashlane::SenzaAccesso,
    })
}

/// Usa il `dcli` indicato, dopo aver controllato che risponda.
pub fn scegli_dcli(archivio: Option<String>, percorso: String) -> Result<()> {
    let percorso = percorso.trim();
    Dashlane::new(Some(percorso.into()))?.stato()?;
    let file = file_programma(archivio)?;
    if let Some(cartella) = file.parent() {
        std::fs::create_dir_all(cartella)?;
    }
    std::fs::write(file, percorso).context("scelta di dcli non salvata")
}

/// Il `dcli` in uso.
pub struct ProgrammaDashlane {
    pub percorso: String,
    /// Vuota se non la dice.
    pub versione: String,
    /// Installato da «Installa dcli», non scelto a mano o trovato in `PATH`.
    pub di_osf: bool,
}

/// `None` se `dcli` non c'e'.
pub fn programma_dashlane(archivio: Option<String>) -> Result<Option<ProgrammaDashlane>> {
    let d = match apri(archivio) {
        Err(ErroreEsterno::Mancante) => return Ok(None),
        d => d?,
    };
    Ok(Some(ProgrammaDashlane {
        percorso: d.programma().to_string_lossy().into_owned(),
        versione: d.versione().map(|v| v.to_string()).unwrap_or_default(),
        di_osf: installato().is_some_and(|p| p == d.programma()),
    }))
}

/// Dashlane pubblica `dcli` firmato solo per Windows a 64 bit.
#[frb(sync)]
pub fn dcli_installabile() -> bool {
    cfg!(all(windows, target_arch = "x86_64")) || in_prova(|_| ()).is_some()
}

/// L'ultima versione pubblicata, se e' piu' recente di quella in uso o se `dcli` non c'e'. Chiede
/// solo l'elenco a GitHub, senza scaricare il programma.
pub fn dcli_da_aggiornare(archivio: Option<String>) -> Result<Option<String>> {
    let ultima = fonte().ultima().map_err(|e| anyhow!("{e}"))?.versione;
    let in_uso = apri(archivio).ok().and_then(|d| d.versione().ok());
    Ok((in_uso < Some(ultima)).then(|| ultima.to_string()))
}

/// Vero se il `dcli` in uso e' quello installato dall'app: solo di questo si cercano da soli gli
/// aggiornamenti.
#[frb(sync)]
pub fn dcli_di_osf(archivio: Option<String>) -> bool {
    apri(archivio).is_ok_and(|d| installato().is_some_and(|p| p == d.programma()))
}

/// Scarica l'ultimo `dcli`, lo controlla e lo mette al posto di quello in uso. L'accesso e i
/// collegamenti restano: non dipendono da dove sta il programma. Manda la frazione scaricata.
pub fn installa_dcli(archivio: Option<String>, avanzamento: StreamSink<f64>) {
    if let Err(e) = installa(archivio, &avanzamento) {
        let _ = avanzamento.add_error(e);
    }
}

fn installa(archivio: Option<String>, avanzamento: &StreamSink<f64>) -> Result<()> {
    let Ok(_una) = INSTALLA.try_lock() else {
        bail!("dcli si sta gia' installando");
    };
    ANNULLATO.store(false, Ordering::Relaxed);
    let cartella = strumenti()
        .filter(|_| dcli_installabile())
        .context("qui dcli si installa a mano")?;
    let fonte = fonte();
    let ultima = fonte.ultima().map_err(|e| anyhow!("{e}"))?;
    let mut ultimo = 0;
    let file = fonte
        .scarica(&ultima, &mut |byte| {
            let percento = byte * 100 / ultima.dimensione;
            if percento != ultimo {
                ultimo = percento;
                let _ = avanzamento.add(percento as f64 / 100.0);
            }
            !ANNULLATO.load(Ordering::Relaxed)
        })
        .map_err(|e| anyhow!("{e}"))?;
    installa::metti(&file, &ultima.versione, &cartella, firma).map_err(|e| anyhow!("{e}"))?;
    // La scelta a mano vincerebbe su quello appena installato.
    let scelta = file_programma(archivio)?;
    if scelta.exists() {
        std::fs::remove_file(scelta).context("la scelta di prima non si toglie")?;
    }
    Ok(())
}

#[frb(sync)]
pub fn annulla_dcli() {
    ANNULLATO.store(true, Ordering::Relaxed);
}

/// Solo per le prove automatiche, nelle build di debug: scarica da `server` e installa in
/// `cartella`, senza controllo della firma.
#[frb(sync)]
pub fn dcli_di_prova(server: String, cartella: String) -> Result<()> {
    if !cfg!(debug_assertions) {
        bail!("solo nelle build di prova");
    }
    *PROVA.lock().unwrap_or_else(PoisonError::into_inner) = Some(Prova { server, cartella });
    Ok(())
}

/// Caratteri minimi di una ricerca.
#[frb(sync)]
pub fn minimo_ricerca_dashlane() -> u32 {
    dashlane::RICERCA_MINIMA as u32
}

/// Voci il cui titolo, URL o utente contiene il testo. Richiede il vault aperto.
pub fn cerca_in_dashlane(archivio: Option<String>, cercato: String) -> Result<Vec<VoceDashlane>> {
    vault_aperto(&archivio)?;
    Ok(voci(apri(archivio)?.cerca(&cercato)?))
}

fn voci(trovate: Vec<Voce>) -> Vec<VoceDashlane> {
    trovate
        .into_iter()
        .map(|v| VoceDashlane {
            id: v.id,
            titolo: v.titolo,
            utente: v.utente,
            url: v.url,
        })
        .collect()
}

/// Note di Dashlane che contengono una chiave privata, senza il contenuto. Richiede il vault aperto.
pub fn note_con_chiave(archivio: Option<String>) -> Result<Vec<VoceDashlane>> {
    vault_aperto(&archivio)?;
    Ok(voci(apri(archivio)?.note_con_chiave()?))
}

/// Scarica le modifiche fatte in Dashlane altrove.
pub fn sincronizza_dashlane(archivio: Option<String>) -> Result<()> {
    Ok(apri(archivio)?.sincronizza()?)
}

/// Da ora la password si legge dalla voce di Dashlane. Sostituisce quella salvata nel vault.
#[frb(sync)]
pub fn collega_dashlane(
    rif: RiferimentoVault,
    voce: String,
    titolo: String,
    approvati: Vec<HostVault>,
) -> Result<()> {
    vault_aperto(&rif.archivio)?;
    let ambito = rif.ambito_da_creare()?;
    let host = destinazioni(&approvati)?;
    let esterno = Esterno {
        fornitore: Fornitore::Dashlane,
        voce,
        titolo,
    };
    con_vault(rif.archivio, |v| v.collega(ambito, esterno, host))
}

/// Apre `dcli` in una finestra sua, per l'accesso o lo sblocco: la password principale di Dashlane
/// si scrive solo li'.
pub fn apri_dcli(archivio: Option<String>) -> Result<()> {
    let d = apri(archivio)?;
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NEW_CONSOLE: u32 = 0x0000_0010;
        // Con /k la finestra resta aperta: si legge l'esito.
        std::process::Command::new("cmd.exe")
            .raw_arg(format!("/k \"\"{}\" sync\"", d.programma().display()))
            .creation_flags(CREATE_NEW_CONSOLE)
            .spawn()
            .context("la finestra di dcli non si apre")?;
        Ok(())
    }
    #[cfg(not(windows))]
    bail!(
        "apri un terminale ed esegui: {} sync",
        d.programma().display()
    )
}
