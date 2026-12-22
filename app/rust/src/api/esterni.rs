//! Vault esterni (R04) verso Dart. Il primo e' Dashlane, tramite la sua CLI `dcli`.
//! Il collegamento sta nel vault locale: a vault chiuso o app bloccata non si chiede nulla a
//! Dashlane. Le password lette qui non passano mai da Dart.

use std::path::PathBuf;

use anyhow::{Context, Result};
use flutter_rust_bridge::frb;
use osf_esterni::dashlane::{self, Dashlane};
use osf_esterni::{ErroreEsterno, Stato, VaultEsterno};
use osf_vault::{Ambito, Destinazione, ErroreVault, Esterno, Fornitore, Origine, Segreto};
use tokio::runtime::{Handle, RuntimeFlavor};

use super::albero::percorso_archivio;
use super::vault::{con_vault, destinazioni, stato_vault, testo, HostVault, RiferimentoVault};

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

fn apri(archivio: Option<String>) -> Result<Dashlane, ErroreEsterno> {
    let scelto = file_programma(archivio)
        .ok()
        .and_then(|f| std::fs::read_to_string(f).ok())
        .map(|p| PathBuf::from(p.trim()))
        // Spostato o tolto: vale di nuovo quello in PATH.
        .filter(|p| p.is_file());
    Dashlane::new(scelto)
}

fn vault_aperto(archivio: &Option<String>) -> Result<()> {
    if stato_vault(archivio.clone())?.aperto {
        Ok(())
    } else {
        Err(testo(ErroreVault::Chiuso))
    }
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

/// Caratteri minimi di una ricerca.
#[frb(sync)]
pub fn minimo_ricerca_dashlane() -> u32 {
    dashlane::RICERCA_MINIMA as u32
}

/// Voci il cui titolo, URL o utente contiene il testo. Richiede il vault aperto.
pub fn cerca_in_dashlane(archivio: Option<String>, cercato: String) -> Result<Vec<VoceDashlane>> {
    vault_aperto(&archivio)?;
    let voci = apri(archivio)?.cerca(&cercato)?;
    Ok(voci
        .into_iter()
        .map(|v| VoceDashlane {
            id: v.id,
            titolo: v.titolo,
            utente: v.utente,
            url: v.url,
        })
        .collect())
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
    anyhow::bail!(
        "apri un terminale ed esegui: {} sync",
        d.programma().display()
    )
}
