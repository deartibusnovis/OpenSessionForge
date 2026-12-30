//! Valore casuale affidato al sistema operativo per l'account dell'utente (R15): DPAPI su Windows, il
//! portachiavi del desktop (Secret Service) su Linux. Ne resta fuori un riferimento da salvare su file,
//! che su un altro PC o con un altro utente non serve a niente.
//!
//! Non ferma un altro programma dello stesso utente, che puo' chiedere lo stesso valore.

use anyhow::Result;
use zeroize::Zeroizing;

/// Le prove automatiche non toccano il portachiavi vero: nelle build di debug uno finto ne prende il posto.
#[cfg(debug_assertions)]
pub mod finto {
    use std::sync::Mutex;

    #[derive(Clone, Copy, PartialEq)]
    pub enum Risposta {
        /// Il riferimento e' il valore stesso.
        Funziona,
        /// Come su un altro PC.
        Perso,
        NonRisponde,
    }

    pub static RISPOSTA: Mutex<Option<Risposta>> = Mutex::new(None);

    pub fn risposta() -> Option<Risposta> {
        *RISPOSTA.lock().unwrap_or_else(|e| e.into_inner())
    }
}

/// Affida il valore al sistema e restituisce il riferimento per ritrovarlo.
pub fn affida(valore: &[u8]) -> Result<Vec<u8>> {
    #[cfg(debug_assertions)]
    match finto::risposta() {
        None => {}
        Some(finto::Risposta::NonRisponde) => anyhow::bail!("portachiavi di prova spento"),
        Some(_) => return Ok(valore.to_vec()),
    }
    sistema::affida(valore)
}

/// `None` se qui il valore non c'e': altro PC, altro utente o voce eliminata.
pub fn ritrova(riferimento: &[u8]) -> Result<Option<Zeroizing<Vec<u8>>>> {
    #[cfg(debug_assertions)]
    match finto::risposta() {
        None => {}
        Some(finto::Risposta::Funziona) => return Ok(Some(Zeroizing::new(riferimento.to_vec()))),
        Some(finto::Risposta::Perso) => return Ok(None),
        Some(finto::Risposta::NonRisponde) => anyhow::bail!("portachiavi di prova spento"),
    }
    sistema::ritrova(riferimento)
}

/// Toglie il valore dal sistema, dove il sistema ne tiene uno.
pub fn elimina(riferimento: &[u8]) -> Result<()> {
    #[cfg(debug_assertions)]
    if finto::risposta().is_some() {
        return Ok(());
    }
    sistema::elimina(riferimento)
}

#[cfg(windows)]
mod sistema {
    use windows::core::w;
    use windows::Win32::Foundation::{LocalFree, HLOCAL};
    use windows::Win32::Security::Cryptography::{
        CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };
    use zeroize::Zeroize;

    use super::*;

    /// Lega il dato a questo uso: un altro programma deve almeno conoscerlo.
    const USO: &[u8] = b"OpenSessionForge/vault-avvio";

    fn ingresso(dati: &[u8]) -> CRYPT_INTEGER_BLOB {
        CRYPT_INTEGER_BLOB {
            cbData: dati.len() as u32,
            pbData: dati.as_ptr().cast_mut(),
        }
    }

    /// Copia cio' che Windows ha allocato, poi lo azzera e lo libera.
    fn prendi(uscita: CRYPT_INTEGER_BLOB) -> Zeroizing<Vec<u8>> {
        // SAFETY: dopo una chiamata riuscita il blocco e' valido, nostro e lungo `cbData`.
        unsafe {
            let dati = std::slice::from_raw_parts_mut(uscita.pbData, uscita.cbData as usize);
            let copia = Zeroizing::new(dati.to_vec());
            dati.zeroize();
            LocalFree(Some(HLOCAL(uscita.pbData.cast())));
            copia
        }
    }

    pub fn affida(valore: &[u8]) -> Result<Vec<u8>> {
        let mut uscita = CRYPT_INTEGER_BLOB::default();
        // SAFETY: gli ingressi restano validi per tutta la chiamata, che non li modifica.
        unsafe {
            CryptProtectData(
                &ingresso(valore),
                w!("OpenSessionForge"),
                Some(&ingresso(USO)),
                None,
                None,
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut uscita,
            )?;
        }
        Ok(prendi(uscita).to_vec())
    }

    pub fn ritrova(riferimento: &[u8]) -> Result<Option<Zeroizing<Vec<u8>>>> {
        let mut uscita = CRYPT_INTEGER_BLOB::default();
        // SAFETY: come sopra.
        let esito = unsafe {
            CryptUnprotectData(
                &ingresso(riferimento),
                None,
                Some(&ingresso(USO)),
                None,
                None,
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut uscita,
            )
        };
        // Il codice d'errore non distingue in modo affidabile un altro PC da un dato rovinato.
        Ok(esito.is_ok().then(|| prendi(uscita)))
    }

    /// Windows non tiene nulla: il valore protetto e' il riferimento.
    pub fn elimina(_: &[u8]) -> Result<()> {
        Ok(())
    }
}

#[cfg(target_os = "linux")]
mod sistema {
    use std::collections::HashMap;

    use anyhow::anyhow;
    use osf_vault::Avvio;
    use secret_service::blocking::SecretService;
    use secret_service::{EncryptionType, Error};

    use super::*;

    fn apri() -> Result<SecretService<'static>> {
        SecretService::connect(EncryptionType::Dh).map_err(errore)
    }

    fn errore(e: Error) -> anyhow::Error {
        match e {
            Error::Prompt => anyhow!("il portachiavi del sistema è rimasto bloccato"),
            Error::Unavailable => anyhow!("il portachiavi del sistema non è disponibile"),
            e => anyhow!("il portachiavi del sistema non ha risposto: {e}"),
        }
    }

    fn attributi(id: &str) -> HashMap<&str, &str> {
        HashMap::from([("application", "OpenSessionForge"), ("vault-avvio", id)])
    }

    /// Il riferimento e' un numero casuale: la cartella dei dati copiata altrove non trova niente.
    pub fn affida(valore: &[u8]) -> Result<Vec<u8>> {
        let casuale = Avvio::nuovo_custodito().map_err(|e| anyhow!("{e}"))?;
        let id: String = casuale[..16].iter().map(|b| format!("{b:02x}")).collect();
        let s = apri()?;
        let raccolta = s.get_default_collection().map_err(errore)?;
        if raccolta.is_locked().map_err(errore)? {
            raccolta.unlock().map_err(errore)?;
        }
        raccolta
            .create_item(
                "OpenSessionForge: apertura del vault all'avvio",
                attributi(&id),
                valore,
                true,
                "application/octet-stream",
            )
            .map_err(errore)?;
        Ok(id.into_bytes())
    }

    pub fn ritrova(riferimento: &[u8]) -> Result<Option<Zeroizing<Vec<u8>>>> {
        let id = std::str::from_utf8(riferimento)?;
        let s = apri()?;
        let trovati = s.search_items(attributi(id)).map_err(errore)?;
        if let Some(v) = trovati.unlocked.first() {
            return Ok(Some(Zeroizing::new(v.get_secret().map_err(errore)?)));
        }
        // Con l'accesso automatico il portachiavi parte bloccato: la domanda la fa il desktop.
        let Some(v) = trovati.locked.first() else {
            return Ok(None);
        };
        v.unlock().map_err(errore)?;
        Ok(Some(Zeroizing::new(v.get_secret().map_err(errore)?)))
    }

    pub fn elimina(riferimento: &[u8]) -> Result<()> {
        let id = std::str::from_utf8(riferimento)?;
        let s = apri()?;
        let trovati = s.search_items(attributi(id)).map_err(errore)?;
        for v in trovati.unlocked.iter().chain(&trovati.locked) {
            v.delete().map_err(errore)?;
        }
        Ok(())
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
mod sistema {
    use super::*;

    pub fn affida(_: &[u8]) -> Result<Vec<u8>> {
        anyhow::bail!("su questo sistema il vault non può aprirsi da solo")
    }

    pub fn ritrova(_: &[u8]) -> Result<Option<Zeroizing<Vec<u8>>>> {
        Ok(None)
    }

    pub fn elimina(_: &[u8]) -> Result<()> {
        Ok(())
    }
}

#[cfg(test)]
mod prove {
    use super::*;

    /// Il sistema vero: DPAPI su Windows. Su Linux serve un portachiavi sbloccato, vedi
    /// `app/tool/prova_portachiavi.sh`.
    #[test]
    #[cfg_attr(not(windows), ignore = "serve un portachiavi")]
    fn affida_ritrova_elimina() {
        let valore = [7u8; 32];
        let r = sistema::affida(&valore).unwrap();
        assert!(!r.windows(8).any(|w| w == &valore[..8]));
        assert_eq!(*sistema::ritrova(&r).unwrap().unwrap(), valore);
        let mut altro = r.clone();
        let ultimo = altro.last_mut().unwrap();
        *ultimo = if *ultimo == b'0' { b'1' } else { b'0' };
        assert!(sistema::ritrova(&altro).unwrap().is_none());
        sistema::elimina(&r).unwrap();
        #[cfg(target_os = "linux")]
        assert!(sistema::ritrova(&r).unwrap().is_none());
    }
}
