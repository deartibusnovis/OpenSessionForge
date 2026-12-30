//! Apertura del vault all'avvio senza password principale (R15) verso Dart. Di serie il vault parte
//! chiuso; chi lo sceglie, su questo PC, affida la chiave all'account del sistema operativo.

use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard};

use anyhow::{bail, Result};
use flutter_rust_bridge::frb;
use osf_vault::{Avvio, ErroreVault, Segreto, Vault};

use super::blocco::con_principale;
use super::vault::{apri_vault, file_vault, testo, vault_se_aperto};
use crate::custode;

/// Quante volte il vault e' stato chiuso, e il file dell'ultimo vault visto. Il blocco copre anche le
/// scritture di `vault-avvio.json`: chi chiude il vault mentre lo si prepara vince sempre.
static STATO: Mutex<Stato> = Mutex::new(Stato {
    chiusure: 0,
    file: None,
});

#[frb(ignore)]
struct Stato {
    chiusure: u32,
    file: Option<PathBuf>,
}

fn stato() -> MutexGuard<'static, Stato> {
    STATO.lock().unwrap_or_else(|e| e.into_inner())
}

pub enum EsitoAvvio {
    /// Il vault e' aperto.
    Aperto,
    /// Serve la password principale: e' la scelta dell'utente, o il vault era stato chiuso a mano.
    Chiuso,
    /// La scelta valeva su un altro PC o con un altro utente: ora e' spenta.
    NonQui,
}

/// Vero se l'utente ha scelto di aprire il vault da solo all'avvio.
#[frb(sync)]
pub fn vault_da_solo(archivio: Option<String>) -> Result<bool> {
    Ok(osf_vault::percorso_avvio(&file_vault(archivio)?).exists())
}

/// Da chiamare una volta all'avvio dell'app. Su Linux puo' comparire la richiesta del portachiavi.
pub fn apri_vault_da_solo(archivio: Option<String>) -> Result<EsitoAvvio> {
    let file = file_vault(archivio)?;
    let chiusure = {
        let mut s = stato();
        s.file = Some(file.clone());
        s.chiusure
    };
    let Some(a) = Avvio::leggi(&file).map_err(testo)? else {
        return Ok(EsitoAvvio::Chiuso);
    };
    if !a.pronto() || !file.exists() {
        return Ok(EsitoAvvio::Chiuso);
    }
    let Some(custodito) = custode::ritrova(&a.riferimento().map_err(testo)?)? else {
        Avvio::elimina(&file).map_err(testo)?;
        return Ok(EsitoAvvio::NonQui);
    };
    match a.apri(&file, &custodito) {
        Ok(v) => {
            let s = stato();
            // Chiuso o bloccato mentre si apriva: resta chiuso.
            if s.chiusure != chiusure {
                return Ok(EsitoAvvio::Chiuso);
            }
            apri_vault(v);
            Ok(EsitoAvvio::Aperto)
        }
        // La password principale e' cambiata altrove: dopo averla scritta si riparte.
        Err(ErroreVault::RapidoScaduto) => Ok(EsitoAvvio::Chiuso),
        Err(e) => Err(testo(e)),
    }
}

/// Con la password principale apre il vault e lo prepara per aprirsi da solo dal prossimo avvio.
pub fn attiva_vault_da_solo(archivio: Option<String>, principale: String) -> Result<()> {
    let file = file_vault(archivio)?;
    let principale = Segreto::new(principale);
    let v = con_principale(|| {
        let mut v = Vault::carica(&file)?;
        v.sblocca(&principale)?;
        Ok(v)
    })?;
    let custodito = Avvio::nuovo_custodito().map_err(testo)?;
    let riferimento = custode::affida(&custodito)?;
    // Un portachiavi che non restituisce cio' che riceve si scopre adesso, non al prossimo avvio.
    if custode::ritrova(&riferimento)?
        .as_deref()
        .map(Vec::as_slice)
        != Some(&custodito)
    {
        bail!("il sistema non ha conservato la chiave");
    }
    let a = v.avvio(&riferimento, &custodito).map_err(testo)?;
    let mut s = stato();
    a.scrivi(&file).map_err(testo)?;
    s.file = Some(file);
    apri_vault(v);
    Ok(())
}

/// Dal prossimo avvio serve di nuovo la password principale. Il vault aperto resta aperto.
pub fn disattiva_vault_da_solo(archivio: Option<String>) -> Result<()> {
    let file = file_vault(archivio)?;
    let a = Avvio::leggi(&file);
    {
        let _s = stato();
        Avvio::elimina(&file).map_err(testo)?;
    }
    // Senza il file la voce nel portachiavi non apre nulla: se non si toglie non e' un errore.
    if let Ok(Some(r)) = a.map(|a| a.and_then(|a| a.riferimento().ok())) {
        let _ = custode::elimina(&r);
    }
    Ok(())
}

/// Dopo ogni apertura con la password o con Hello rinnova la copia, se l'utente ha scelto l'apertura da solo.
/// Lavora a parte: il portachiavi puo' far aspettare. Se non riesce, il prossimo avvio chiede la password.
pub(super) fn prepara(file: &Path) {
    if !osf_vault::percorso_avvio(file).exists() {
        return;
    }
    let file = file.to_owned();
    std::thread::spawn(move || {
        let _ = rinnova(&file);
    });
}

fn rinnova(file: &Path) -> Result<()> {
    let Some(a) = Avvio::leggi(file).map_err(testo)? else {
        return Ok(());
    };
    let riferimento = a.riferimento().map_err(testo)?;
    let custodito = custode::ritrova(&riferimento)?;
    let mut s = stato();
    // Nel frattempo l'utente puo' averla spenta o attivata da capo.
    let Some(ora) = Avvio::leggi(file).map_err(testo)? else {
        return Ok(());
    };
    if ora.riferimento().map_err(testo)? != riferimento {
        return Ok(());
    }
    s.file = Some(file.to_owned());
    let nuova = vault_se_aperto(file, |v| match &custodito {
        Some(c) if v.e_di(&a) => v.avvio(&riferimento, c).map(Some),
        _ => Ok(None),
    })?;
    match nuova {
        Some(Some(n)) => n.scrivi(file).map_err(testo),
        // Scelta di un altro PC, o di un vault che non c'e' piu'.
        Some(None) => Avvio::elimina(file).map_err(testo),
        // Richiuso nel frattempo.
        None => Ok(()),
    }
}

/// Il vault si chiude: l'apertura ancora in corso non vale. Con `sospendi` il prossimo avvio chiede la
/// password principale, altrimenti riavviare l'app aggirerebbe il blocco.
pub(super) fn chiuso(sospendi: bool) {
    let mut s = stato();
    s.chiusure = s.chiusure.wrapping_add(1);
    let Some(file) = s.file.as_deref().filter(|_| sospendi) else {
        return;
    };
    let sospesa = match Avvio::leggi(file) {
        Ok(None) => return,
        Ok(Some(mut a)) => {
            if !a.pronto() {
                return;
            }
            a.sospendi();
            a.scrivi(file).is_ok()
        }
        Err(_) => false,
    };
    // Meglio perdere la scelta che lasciare la chiave.
    if !sospesa {
        let _ = Avvio::elimina(file);
    }
}

/// Solo per le prove automatiche, nelle build di debug: «funziona», «perso» o «spento» al posto del
/// portachiavi del sistema, `None` per tornare a quello vero.
#[frb(sync)]
pub fn custode_di_prova(risposta: Option<String>) -> Result<()> {
    #[cfg(debug_assertions)]
    {
        use custode::finto::{Risposta, RISPOSTA};
        *RISPOSTA.lock().unwrap_or_else(|e| e.into_inner()) = match risposta.as_deref() {
            None => None,
            Some("funziona") => Some(Risposta::Funziona),
            Some("perso") => Some(Risposta::Perso),
            Some("spento") => Some(Risposta::NonRisponde),
            Some(altro) => bail!("risposta {altro} sconosciuta"),
        };
        Ok(())
    }
    #[cfg(not(debug_assertions))]
    {
        let _ = risposta;
        bail!("solo nelle build di prova")
    }
}

#[cfg(test)]
mod prove {
    use super::super::vault::{
        blocca_vault, blocca_vault_con_lo_schermo, sblocca_vault, stato_vault, PROVE,
    };
    use super::*;

    const PRINCIPALE: &str = "principale di prova";

    fn aspetta(cosa: &str, f: impl Fn() -> bool) {
        for _ in 0..200 {
            if f() {
                return;
            }
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        panic!("{cosa}");
    }

    #[test]
    fn si_apre_da_solo_finche_non_lo_si_chiude() {
        let _una = PROVE.lock().unwrap_or_else(|e| e.into_inner());
        let cartella = std::env::temp_dir().join(format!("osf-avvio-{}", std::process::id()));
        std::fs::create_dir_all(&cartella).unwrap();
        let archivio = Some(
            cartella
                .join("archivio.json")
                .to_string_lossy()
                .into_owned(),
        );
        let file = file_vault(archivio.clone()).unwrap();
        custode_di_prova(Some("funziona".into())).unwrap();
        Vault::crea(&file, &Segreto::new(PRINCIPALE)).unwrap();
        let apri = || apri_vault_da_solo(archivio.clone()).unwrap();
        let aperto = || stato_vault(archivio.clone()).unwrap().aperto;
        let pronto = || Avvio::leggi(&file).unwrap().is_some_and(|a| a.pronto());

        // Di serie resta chiuso; con la password sbagliata la scelta non passa.
        assert!(matches!(apri(), EsitoAvvio::Chiuso) && !aperto());
        assert!(attiva_vault_da_solo(archivio.clone(), "un'altra principale".into()).is_err());
        assert!(!vault_da_solo(archivio.clone()).unwrap());

        attiva_vault_da_solo(archivio.clone(), PRINCIPALE.into()).unwrap();
        assert!(vault_da_solo(archivio.clone()).unwrap());
        // Lo schermo bloccato chiude il vault ma non cambia il prossimo avvio.
        blocca_vault_con_lo_schermo();
        assert!(!aperto() && pronto());
        assert!(matches!(apri(), EsitoAvvio::Aperto) && aperto());

        // Chiuso a mano: il prossimo avvio chiede la password, poi si riparte.
        blocca_vault();
        assert!(!pronto() && vault_da_solo(archivio.clone()).unwrap());
        assert!(matches!(apri(), EsitoAvvio::Chiuso) && !aperto());
        sblocca_vault(archivio.clone(), PRINCIPALE.into()).unwrap();
        aspetta("di nuovo pronto", pronto);

        // Richiuso prima che la copia sia rinnovata: vince chi chiude.
        blocca_vault();
        rinnova(&file).unwrap();
        assert!(!pronto());

        // Portachiavi che non risponde: errore, ma la scelta resta.
        sblocca_vault(archivio.clone(), PRINCIPALE.into()).unwrap();
        aspetta("pronto dopo lo sblocco", pronto);
        blocca_vault_con_lo_schermo();
        custode_di_prova(Some("spento".into())).unwrap();
        assert!(apri_vault_da_solo(archivio.clone()).is_err());
        assert!(pronto() && !aperto());

        // Dati copiati su un altro PC: si spegne.
        custode_di_prova(Some("perso".into())).unwrap();
        assert!(matches!(apri(), EsitoAvvio::NonQui) && !aperto());
        assert!(!vault_da_solo(archivio.clone()).unwrap());

        custode_di_prova(Some("funziona".into())).unwrap();
        attiva_vault_da_solo(archivio.clone(), PRINCIPALE.into()).unwrap();
        disattiva_vault_da_solo(archivio.clone()).unwrap();
        assert!(aperto() && !vault_da_solo(archivio.clone()).unwrap());

        blocca_vault();
        custode_di_prova(None).unwrap();
        std::fs::remove_dir_all(cartella).unwrap();
    }
}
