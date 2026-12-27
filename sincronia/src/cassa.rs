//! Il file sul deposito: intestazione fissa, nonce e un solo blocco cifrato e autenticato.
//!
//! Dentro: formati richiesti, numero di generazione, nome del dispositivo e dati compressi. Fuori si vede
//! solo la dimensione, arrotondata a [`BLOCCO`].

use blake2::{Blake2s256, Digest};
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{XChaCha20Poly1305, XNonce};
use miniz_oxide::deflate::compress_to_vec;
use miniz_oxide::inflate::decompress_to_vec_with_limit;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::ErroreSincronia;
use crate::chiave::Chiave;
use crate::foto::{Formati, Foto, incoerente};

/// Anche contesto autenticato: un file di un altro tipo o versione non si apre.
const TESTA: &[u8; 8] = b"OSFSYNC1";
const NONCE: usize = 24;
pub const BLOCCO: usize = 4096;
/// Limiti larghi rispetto a qualche migliaio di sessioni: fermano un file preparato per esaurire la memoria.
pub const FILE_MAX: usize = 32 * 1024 * 1024;
const DATI_MAX: usize = 128 * 1024 * 1024;

#[derive(Serialize, Deserialize)]
struct Contenuto<F> {
    formati: Formati,
    generazione: u64,
    dispositivo: String,
    foto: F,
}

/// Cosa ricordare dell'ultimo file letto o pubblicato, per riconoscere un ritorno al passato.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Visto {
    pub generazione: u64,
    pub impronta: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Aperta {
    pub foto: Foto,
    pub dispositivo: String,
    pub visto: Visto,
}

fn impronta(file: &[u8]) -> String {
    Blake2s256::digest(file).iter().map(|b| format!("{b:02x}")).collect()
}

/// Il file da pubblicare dopo `prima` (`None` = il primo in assoluto), con cio' che va ricordato se la
/// pubblicazione riesce.
pub fn sigilla(
    chiave: &Chiave,
    foto: &Foto,
    formati: Formati,
    dispositivo: &str,
    prima: Option<&Visto>,
) -> Result<(Vec<u8>, Visto), ErroreSincronia> {
    let generazione = prima.map_or(1, |v| v.generazione.saturating_add(1));
    let json = serde_json::to_vec(&Contenuto {
        formati,
        generazione,
        dispositivo: dispositivo.to_owned(),
        foto,
    })
    .map_err(incoerente)?;
    if json.len() > DATI_MAX {
        return Err(ErroreSincronia::TroppoGrande);
    }
    let compresso = compress_to_vec(&json, 6);
    let mut chiaro = (compresso.len() as u64).to_le_bytes().to_vec();
    chiaro.extend(compresso);
    chiaro.resize(chiaro.len().next_multiple_of(BLOCCO), 0);

    let mut nonce = [0; NONCE];
    getrandom::fill(&mut nonce).map_err(|_| ErroreSincronia::Crittografia)?;
    let cifrato = XChaCha20Poly1305::new(chiave.byte().into())
        .encrypt(
            &XNonce::from(nonce),
            Payload {
                msg: &chiaro,
                aad: TESTA,
            },
        )
        .map_err(|_| ErroreSincronia::Crittografia)?;
    let file = [TESTA.as_slice(), &nonce, &cifrato].concat();
    if file.len() > FILE_MAX {
        return Err(ErroreSincronia::TroppoGrande);
    }
    let visto = Visto {
        generazione,
        impronta: impronta(&file),
    };
    Ok((file, visto))
}

/// Apre un file scaricato. `ultimo` e' cio' che questo dispositivo ha visto per ultimo.
pub fn apri(chiave: &Chiave, file: &[u8], ultimo: Option<&Visto>) -> Result<Aperta, ErroreSincronia> {
    if file.len() > FILE_MAX {
        return Err(ErroreSincronia::TroppoGrande);
    }
    let corpo = file.strip_prefix(TESTA).ok_or(ErroreSincronia::NonApribile)?;
    let (nonce, cifrato) = corpo.split_first_chunk::<NONCE>().ok_or(ErroreSincronia::NonApribile)?;
    let chiaro = XChaCha20Poly1305::new(chiave.byte().into())
        .decrypt(
            &XNonce::from(*nonce),
            Payload {
                msg: cifrato,
                aad: TESTA,
            },
        )
        .map_err(|_| ErroreSincronia::NonApribile)?;
    let (lunghezza, resto) = chiaro.split_first_chunk::<8>().ok_or_else(|| incoerente("vuoto"))?;
    let compresso = usize::try_from(u64::from_le_bytes(*lunghezza))
        .ok()
        .and_then(|n| resto.get(..n))
        .ok_or_else(|| incoerente("lunghezza"))?;
    let json = decompress_to_vec_with_limit(compresso, DATI_MAX).map_err(|_| incoerente("compressione"))?;
    // Prima i formati: un'app vecchia deve dire che e' vecchia, non che i dati sono rotti.
    let c: Contenuto<Value> = serde_json::from_slice(&json).map_err(incoerente)?;
    let visto = Visto {
        generazione: c.generazione,
        impronta: impronta(file),
    };
    if let Some(u) = ultimo
        && (visto.generazione < u.generazione || visto.generazione == u.generazione && visto != *u)
    {
        return Err(ErroreSincronia::Superato {
            visto: u.generazione,
            ricevuto: visto.generazione,
        });
    }
    c.formati.controlla()?;
    Ok(Aperta {
        foto: serde_json::from_value(c.foto).map_err(incoerente)?,
        dispositivo: c.dispositivo,
        visto,
    })
}
