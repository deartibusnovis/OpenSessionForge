//! Riapertura del vault con Windows Hello (R15) verso Dart. La password principale serve almeno una
//! volta a ogni avvio: la chiave del vault protetta da Hello resta solo in memoria.

use std::sync::{Arc, Mutex, MutexGuard};

use anyhow::{bail, Result};
use flutter_rust_bridge::frb;
use osf_vault::{ErroreVault, Rapido, Vault};

use super::blocco::{apri_tutte, EsitoSblocco};
use super::vault::{apri_vault, con_vault, file_vault, testo};
use crate::hello::{self, Esito};

static RAPIDO: Mutex<Option<Arc<Rapido>>> = Mutex::new(None);

/// Una richiesta di Hello alla volta.
static RICHIESTA: Mutex<()> = Mutex::new(());

fn prendi<T>(m: &'static Mutex<T>) -> MutexGuard<'static, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

/// Vero se Hello e' configurato su questo PC. Puo' impiegare qualche decimo di secondo.
pub fn hello_disponibile() -> bool {
    hello::disponibile()
}

/// Vero se Hello puo' riaprire il vault di questo archivio, cioe' dopo [`prepara_hello`].
#[frb(sync)]
pub fn hello_pronto(archivio: Option<String>) -> Result<bool> {
    Ok(rapido(archivio)?.is_some())
}

fn rapido(archivio: Option<String>) -> Result<Option<Arc<Rapido>>> {
    let file = file_vault(archivio)?;
    Ok(prendi(&RAPIDO)
        .as_ref()
        .filter(|r| r.percorso() == file)
        .cloned())
}

/// D'ora in poi, fino alla chiusura dell'app, serve di nuovo la password principale.
#[frb(sync)]
pub fn dimentica_hello() {
    *prendi(&RAPIDO) = None;
}

/// Con il vault aperto chiede una firma a Hello e prepara la riapertura. Falso se l'utente annulla.
pub fn prepara_hello(archivio: Option<String>) -> Result<bool> {
    let _una = prendi(&RICHIESTA);
    let sfida = Rapido::nuova_sfida().map_err(testo)?;
    match hello::firma(&sfida, true)? {
        Esito::Firmato(firma) => {
            let r = con_vault(archivio, |v| v.rapido(sfida, &firma))?;
            *prendi(&RAPIDO) = Some(Arc::new(r));
            Ok(true)
        }
        Esito::Annullato => Ok(false),
        Esito::ChiavePersa => bail!("Windows Hello non ha creato la chiave"),
    }
}

/// Apre il vault con Hello senza metterlo a disposizione dell'app. `None` se l'utente annulla.
fn con_hello(archivio: Option<String>) -> Result<Option<Vault>> {
    let _una = prendi(&RICHIESTA);
    let Some(r) = rapido(archivio)? else {
        return Err(testo(ErroreVault::RapidoScaduto));
    };
    let esito = match hello::firma(r.sfida(), false)? {
        Esito::Firmato(firma) => r.apri(&firma),
        Esito::Annullato => return Ok(None),
        Esito::ChiavePersa => Err(ErroreVault::RapidoScaduto),
    };
    if matches!(esito, Err(ErroreVault::RapidoScaduto)) {
        dimentica_hello();
    }
    esito.map(Some).map_err(testo)
}

/// Riapre il vault. Falso se l'utente annulla.
pub fn apri_con_hello(archivio: Option<String>) -> Result<bool> {
    let v = con_hello(archivio)?;
    Ok(v.map(apri_vault).is_some())
}

/// Toglie i blocchi indicati: Hello vale come la password principale, che apre sempre tutto.
/// Se l'utente annulla non se ne apre nessuno.
pub fn sblocca_con_hello(
    archivio: Option<String>,
    chiavi: Vec<String>,
    riapri_vault: bool,
) -> Result<EsitoSblocco> {
    let Some(v) = con_hello(archivio)? else {
        return Ok(EsitoSblocco {
            aperte: Vec::new(),
            attesa: 0,
        });
    };
    if riapri_vault {
        apri_vault(v);
    }
    Ok(apri_tutte(chiavi))
}

/// Solo per le prove automatiche, nelle build di debug: «conferma», «annulla» o «persa» al posto di
/// Hello, `None` per tornare a quello vero.
#[frb(sync)]
pub fn hello_di_prova(risposta: Option<String>) -> Result<()> {
    #[cfg(debug_assertions)]
    {
        use hello::finto::{Risposta, RISPOSTA};
        *prendi(&RISPOSTA) = match risposta.as_deref() {
            None => None,
            Some("conferma") => Some(Risposta::Conferma),
            Some("annulla") => Some(Risposta::Annulla),
            Some("persa") => Some(Risposta::ChiavePersa),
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
