//! Primitive: Argon2id per la password principale, XChaCha20-Poly1305 per i dati.

use argon2::{Algorithm, Argon2, Params, Version};
use base64ct::{Base64, Encoding};
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{XChaCha20Poly1305, XNonce};
use serde::{Deserialize, Serialize};
use unicode_normalization::UnicodeNormalization;
use zeroize::Zeroizing;

use crate::{ErroreVault, Segreto};

const CHIAVE: usize = 32;
const NONCE: usize = 24;
const SALE: usize = 16;
const BLOCCO: usize = 64;

/// Parametri Argon2id, salvati in chiaro nel file cosi' si possono alzare in futuro.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Kdf {
    pub memoria_kib: u32,
    pub passaggi: u32,
    pub corsie: u32,
    sale: String,
}

impl Kdf {
    /// Seconda opzione raccomandata da RFC 9106 (64 MiB, 3 passaggi, 4 corsie). E' anche il minimo accettato.
    pub(crate) fn nuovo() -> Result<Self, ErroreVault> {
        Ok(Self {
            memoria_kib: 64 * 1024,
            passaggi: 3,
            corsie: 4,
            sale: Base64::encode_string(&casuali::<SALE>()?),
        })
    }

    /// I limiti superiori evitano che un file ostile esaurisca memoria o tempo.
    pub(crate) fn controlla(&self) -> Result<(), ErroreVault> {
        let validi = (64 * 1024..=1024 * 1024).contains(&self.memoria_kib)
            && (3..=20).contains(&self.passaggi)
            && (1..=16).contains(&self.corsie);
        if validi {
            Ok(())
        } else {
            Err(ErroreVault::ParametriNonValidi)
        }
    }

    pub(crate) fn deriva(&self, principale: &Segreto) -> Result<Chiave, ErroreVault> {
        self.controlla()?;
        let sale = decodifica::<SALE>(&self.sale)?;
        let parametri = Params::new(self.memoria_kib, self.passaggi, self.corsie, Some(CHIAVE))
            .map_err(|_| ErroreVault::ParametriNonValidi)?;
        // NFC: la stessa lettera accentata puo' arrivare in forme diverse da tastiere diverse.
        // Capacita' sufficiente in partenza, cosi' non restano copie riallocate non azzerate.
        let mut normale = Zeroizing::new(String::with_capacity(principale.esponi().len() * 4));
        normale.extend(principale.esponi().nfc());
        let mut chiave = Chiave(Box::new(Zeroizing::new([0; CHIAVE])));
        Argon2::new(Algorithm::Argon2id, Version::V0x13, parametri)
            .hash_password_into(normale.as_bytes(), &sale, &mut **chiave.0)
            .map_err(|_| ErroreVault::Crittografia)?;
        Ok(chiave)
    }
}

/// Dati cifrati e autenticati, in base64.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Sigillato {
    pub nonce: String,
    dati: String,
}

/// Sullo heap: spostando il vault non restano copie della chiave da azzerare.
pub(crate) struct Chiave(Box<Zeroizing<[u8; CHIAVE]>>);

impl Chiave {
    pub fn casuale() -> Result<Self, ErroreVault> {
        let mut c = Box::new(Zeroizing::new([0; CHIAVE]));
        getrandom::fill(&mut **c).map_err(|_| ErroreVault::Crittografia)?;
        Ok(Self(c))
    }

    pub fn da_byte(b: &[u8]) -> Result<Self, ErroreVault> {
        let mut c = Box::new(Zeroizing::new([0; CHIAVE]));
        if b.len() != CHIAVE {
            return Err(ErroreVault::Alterato);
        }
        c.copy_from_slice(b);
        Ok(Self(c))
    }

    pub fn byte(&self) -> &[u8] {
        &**self.0
    }

    /// Il `contesto` e' autenticato ma non cifrato: impedisce di riusare i dati in un altro punto.
    pub fn sigilla(&self, chiaro: &[u8], contesto: &[u8]) -> Result<Sigillato, ErroreVault> {
        let nonce = casuali::<NONCE>()?;
        let dati = self
            .cifrario()
            .encrypt(
                &XNonce::from(nonce),
                Payload {
                    msg: chiaro,
                    aad: contesto,
                },
            )
            .map_err(|_| ErroreVault::Crittografia)?;
        Ok(Sigillato {
            nonce: Base64::encode_string(&nonce),
            dati: Base64::encode_string(&dati),
        })
    }

    pub fn apri(&self, s: &Sigillato, contesto: &[u8]) -> Result<Zeroizing<Vec<u8>>, ErroreVault> {
        let nonce = decodifica::<NONCE>(&s.nonce)?;
        let dati = Base64::decode_vec(&s.dati).map_err(|_| ErroreVault::Alterato)?;
        self.cifrario()
            .decrypt(
                &XNonce::from(nonce),
                Payload {
                    msg: &dati,
                    aad: contesto,
                },
            )
            .map(Zeroizing::new)
            .map_err(|_| ErroreVault::Alterato)
    }

    fn cifrario(&self) -> XChaCha20Poly1305 {
        XChaCha20Poly1305::new((&**self.0).into())
    }
}

/// Segreto con la lunghezza davanti e zeri fino a un multiplo di [`BLOCCO`]: la dimensione della
/// voce cifrata non rivela quanto e' lunga una password.
pub(crate) fn riempi(segreto: &Segreto) -> Zeroizing<Vec<u8>> {
    let byte = segreto.esponi().as_bytes();
    // Capacita' esatta: nessuna riallocazione che lasci copie non azzerate.
    let mut v = Zeroizing::new(vec![0; (4 + byte.len()).next_multiple_of(BLOCCO)]);
    v[..4].copy_from_slice(&(byte.len() as u32).to_le_bytes());
    v[4..4 + byte.len()].copy_from_slice(byte);
    v
}

pub(crate) fn svuota(v: &[u8]) -> Option<Segreto> {
    let (testa, corpo) = v.split_first_chunk::<4>()?;
    let testo = corpo.get(..u32::from_le_bytes(*testa) as usize)?;
    Some(Segreto::new(std::str::from_utf8(testo).ok()?))
}

pub(crate) fn id_casuale() -> Result<String, ErroreVault> {
    Ok(casuali::<16>()?.iter().map(|b| format!("{b:02x}")).collect())
}

pub(crate) fn casuali<const N: usize>() -> Result<[u8; N], ErroreVault> {
    let mut b = [0; N];
    getrandom::fill(&mut b).map_err(|_| ErroreVault::Crittografia)?;
    Ok(b)
}

fn decodifica<const N: usize>(s: &str) -> Result<[u8; N], ErroreVault> {
    Base64::decode_vec(s)
        .ok()
        .and_then(|v| v.try_into().ok())
        .ok_or(ErroreVault::Alterato)
}
