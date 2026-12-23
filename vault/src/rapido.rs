//! Riapertura rapida (R15): la chiave del vault cifrata con quella ricavata da una firma, per esempio
//! di Windows Hello.
//!
//! Vive solo in memoria: chiudendo l'app sparisce e al prossimo avvio serve la password principale.
//! Qui niente si puo' serializzare. Chi firma deve dare sempre la stessa firma per la stessa sfida.

use std::fmt;
use std::path::{Path, PathBuf};

use blake2::{Blake2s256, Digest};
use zeroize::Zeroizing;

use crate::cifra::{self, Chiave, Sigillato};
use crate::disco::{self, FileVault};
use crate::{Aperto, ErroreVault, Vault};

/// Valore casuale da far firmare.
pub type Sfida = [u8; 32];

pub struct Rapido {
    percorso: PathBuf,
    /// Identificativo del vault e sua chiave come sta nel file: se cambia la password principale non
    /// corrispondono piu'.
    vault: String,
    nel_file: Sigillato,
    sfida: Sfida,
    chiave: Sigillato,
}

impl fmt::Debug for Rapido {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Rapido(***)")
    }
}

/// La firma ha 256 bit di entropia o piu', quindi basta un'impronta: Argon2id non serve.
fn deriva(vault: &str, sfida: &Sfida, firma: &[u8]) -> Result<Chiave, ErroreVault> {
    let impronta = Blake2s256::new()
        .chain_update(disco::contesto(vault, "firma", ""))
        .chain_update(sfida)
        .chain_update(firma)
        .finalize();
    let impronta = Zeroizing::new(<[u8; 32]>::from(impronta));
    Chiave::da_byte(&*impronta)
}

impl Rapido {
    pub fn nuova_sfida() -> Result<Sfida, ErroreVault> {
        cifra::casuali()
    }

    pub fn sfida(&self) -> &Sfida {
        &self.sfida
    }

    pub fn percorso(&self) -> &Path {
        &self.percorso
    }

    /// Rilegge il file e lo apre con la firma della stessa sfida.
    pub fn apri(&self, firma: &[u8]) -> Result<Vault, ErroreVault> {
        let file = FileVault::leggi(&self.percorso)?;
        if file.id != self.vault || *file.chiave() != self.nel_file {
            return Err(ErroreVault::RapidoScaduto);
        }
        let chiaro = deriva(&self.vault, &self.sfida, firma)?
            .apri(&self.chiave, &disco::contesto(&self.vault, "rapido", ""))
            .map_err(|_| ErroreVault::RapidoScaduto)?;
        let chiave = Chiave::da_byte(&chiaro)?;
        let indice = file.apri_indice(&chiave)?;
        Ok(Vault {
            percorso: self.percorso.clone(),
            file,
            aperto: Some(Aperto { chiave, indice }),
        })
    }
}

impl Vault {
    /// Prepara la riapertura rapida di questo vault, che deve essere aperto.
    pub fn rapido(&self, sfida: Sfida, firma: &[u8]) -> Result<Rapido, ErroreVault> {
        let vault = self.file.id.clone();
        let chiave = deriva(&vault, &sfida, firma)?
            .sigilla(self.stato()?.chiave.byte(), &disco::contesto(&vault, "rapido", ""))?;
        Ok(Rapido {
            percorso: self.percorso.clone(),
            nel_file: self.file.chiave().clone(),
            vault,
            sfida,
            chiave,
        })
    }
}
