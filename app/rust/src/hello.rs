//! Windows Hello (R15): firma un valore casuale con una chiave legata all'utente di Windows, nel TPM se
//! c'e'. La firma e' sempre la stessa per lo stesso valore, quindi se ne ricava una chiave.
//!
//! Un altro programma dello stesso utente puo' chiedere firme con la stessa chiave, ma ogni volta
//! compare la richiesta di Hello. Su altri sistemi Hello non c'e'.

use anyhow::Result;
use zeroize::Zeroizing;

pub enum Esito {
    Firmato(Zeroizing<Vec<u8>>),
    /// L'utente ha annullato o preferisce la password.
    Annullato,
    /// La chiave non c'e' piu', per esempio dopo l'azzeramento del PIN.
    ChiavePersa,
}

/// Le prove automatiche non hanno Hello: nelle build di debug una firma finta ne prende il posto.
#[cfg(debug_assertions)]
pub mod finto {
    use std::sync::Mutex;

    use super::*;

    #[derive(Clone, Copy)]
    pub enum Risposta {
        Conferma,
        Annulla,
        ChiavePersa,
    }

    pub static RISPOSTA: Mutex<Option<Risposta>> = Mutex::new(None);

    pub fn risposta() -> Option<Risposta> {
        *RISPOSTA.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn firma(r: Risposta, sfida: &[u8]) -> Esito {
        match r {
            Risposta::Conferma => {
                Esito::Firmato(Zeroizing::new([sfida, b"firma-sintetica"].concat()))
            }
            Risposta::Annulla => Esito::Annullato,
            Risposta::ChiavePersa => Esito::ChiavePersa,
        }
    }
}

pub fn disponibile() -> bool {
    #[cfg(debug_assertions)]
    if finto::risposta().is_some() {
        return true;
    }
    sistema::disponibile()
}

/// Chiede la firma all'utente e aspetta la risposta. Con `crea` prepara la chiave se manca.
pub fn firma(sfida: &[u8], crea: bool) -> Result<Esito> {
    #[cfg(debug_assertions)]
    if let Some(r) = finto::risposta() {
        return Ok(finto::firma(r, sfida));
    }
    sistema::firma(sfida, crea)
}

#[cfg(not(windows))]
mod sistema {
    use super::*;

    pub fn disponibile() -> bool {
        false
    }

    pub fn firma(_: &[u8], _: bool) -> Result<Esito> {
        anyhow::bail!("Windows Hello non è disponibile su questo sistema")
    }
}

#[cfg(windows)]
mod sistema {
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;
    use std::time::Duration;

    use anyhow::bail;
    use windows::core::{h, w, Array, HSTRING};
    use windows::Security::Credentials::{
        KeyCredentialCreationOption, KeyCredentialManager, KeyCredentialRetrievalResult,
        KeyCredentialStatus,
    };
    use windows::Security::Cryptography::CryptographicBuffer;
    use windows::Win32::UI::WindowsAndMessaging::{FindWindowW, SetForegroundWindow};

    use super::*;

    /// Nome della chiave in Windows: una per utente, comune a tutti i vault. Ogni vault ha una sfida sua.
    const NOME: &HSTRING = h!("OpenSessionForge-vault");

    pub fn disponibile() -> bool {
        KeyCredentialManager::IsSupportedAsync()
            .and_then(|a| a.join())
            .unwrap_or(false)
    }

    pub fn firma(sfida: &[u8], crea: bool) -> Result<Esito> {
        let _davanti = Davanti::nuovo();
        let mut trovata = KeyCredentialManager::OpenAsync(NOME)?.join()?;
        if crea && trovata.Status()? == KeyCredentialStatus::NotFound {
            trovata = nuova_chiave()?;
        }
        if let Some(e) = non_riuscito(trovata.Status()?)? {
            return Ok(e);
        }
        let dati = CryptographicBuffer::CreateFromByteArray(sfida)?;
        let esito = trovata.Credential()?.RequestSignAsync(&dati)?.join()?;
        if let Some(e) = non_riuscito(esito.Status()?)? {
            return Ok(e);
        }
        let mut firma = Array::<u8>::new();
        CryptographicBuffer::CopyToByteArray(&esito.Result()?, &mut firma)?;
        let copia = Zeroizing::new(firma.to_vec());
        zeroize::Zeroize::zeroize(&mut firma[..]);
        if copia.is_empty() {
            bail!("Windows Hello ha restituito una firma vuota");
        }
        Ok(Esito::Firmato(copia))
    }

    fn nuova_chiave() -> windows::core::Result<KeyCredentialRetrievalResult> {
        KeyCredentialManager::RequestCreateAsync(NOME, KeyCredentialCreationOption::FailIfExists)?
            .join()
    }

    fn non_riuscito(stato: KeyCredentialStatus) -> Result<Option<Esito>> {
        Ok(match stato {
            KeyCredentialStatus::Success => None,
            KeyCredentialStatus::UserCanceled | KeyCredentialStatus::UserPrefersPassword => {
                Some(Esito::Annullato)
            }
            KeyCredentialStatus::NotFound => Some(Esito::ChiavePersa),
            KeyCredentialStatus::SecurityDeviceLocked => {
                bail!("Windows Hello è bloccato per troppi tentativi: usa la password principale")
            }
            altro => bail!("Windows Hello non ha risposto (stato {})", altro.0),
        })
    }

    /// La richiesta di Hello di un programma senza pacchetto puo' aprirsi dietro la finestra: finche'
    /// si aspetta la risposta la porta davanti, una volta sola per ogni finestra.
    struct Davanti(Arc<AtomicBool>);

    impl Davanti {
        fn nuovo() -> Self {
            let finito = Arc::new(AtomicBool::new(false));
            let fine = finito.clone();
            std::thread::spawn(move || {
                let mut ultima = None;
                while !fine.load(Ordering::Relaxed) {
                    std::thread::sleep(Duration::from_millis(150));
                    // SAFETY: funzioni senza vincoli sul thread; un handle non piu' valido fallisce.
                    unsafe {
                        if let Ok(f) = FindWindowW(w!("Credential Dialog Xaml Host"), None) {
                            if ultima != Some(f) {
                                let _ = SetForegroundWindow(f);
                                ultima = Some(f);
                            }
                        }
                    }
                }
            });
            Self(finito)
        }
    }

    impl Drop for Davanti {
        fn drop(&mut self) {
            self.0.store(true, Ordering::Relaxed);
        }
    }
}
