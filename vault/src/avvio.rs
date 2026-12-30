//! Apertura all'avvio senza password principale (R15), se l'utente la sceglie su questo PC.
//!
//! Il file accanto al vault tiene la chiave del vault cifrata con una ricavata da un valore casuale, il
//! custodito, che protegge il sistema operativo: qui se ne salva solo il riferimento. Senza la parte
//! `aperto` la scelta resta, ma il prossimo avvio chiede la password principale.

use std::fmt;
use std::fs;
use std::path::{Path, PathBuf};

use base64ct::{Base64, Encoding};
use serde::{Deserialize, Serialize};

use crate::cifra::{self, Sigillato};
use crate::{ErroreVault, Vault, disco, rapido};

const RUOLO: &str = "avvio";
const VERSIONE: u32 = 1;

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Avvio {
    versione: u32,
    /// Identificativo del vault a cui si riferisce la scelta.
    vault: String,
    /// Come il sistema ritrova il custodito, in base64.
    riferimento: String,
    aperto: Option<Copia>,
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Copia {
    /// La chiave come sta nel vault: se cambia la password principale non corrispondono piu'.
    nel_file: Sigillato,
    chiave: Sigillato,
}

impl fmt::Debug for Avvio {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Avvio(***)")
    }
}

/// `vault-avvio.json` accanto al vault. Non va copiato insieme agli altri dati.
pub fn percorso_avvio(vault: &Path) -> PathBuf {
    vault.with_file_name("vault-avvio.json")
}

impl Avvio {
    /// Il valore casuale da affidare al sistema operativo.
    pub fn nuovo_custodito() -> Result<[u8; 32], ErroreVault> {
        cifra::casuali()
    }

    /// `None` se il vault si apre solo con la password principale.
    pub fn leggi(vault: &Path) -> Result<Option<Self>, ErroreVault> {
        let dati = match fs::read(percorso_avvio(vault)) {
            Ok(d) => d,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
            Err(e) => return Err(e.into()),
        };
        let a: Self = serde_json::from_slice(&dati).map_err(|e| ErroreVault::Formato(e.to_string()))?;
        if a.versione != VERSIONE {
            return Err(ErroreVault::VersioneNonSupportata(a.versione));
        }
        Ok(Some(a))
    }

    pub fn scrivi(&self, vault: &Path) -> Result<(), ErroreVault> {
        let json = serde_json::to_vec_pretty(self).map_err(|e| ErroreVault::Formato(e.to_string()))?;
        disco::scrivi_privato(&percorso_avvio(vault), &json)
    }

    /// Da qui in poi serve la password principale a ogni avvio.
    pub fn elimina(vault: &Path) -> Result<(), ErroreVault> {
        match fs::remove_file(percorso_avvio(vault)) {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.into()),
            _ => Ok(()),
        }
    }

    pub fn riferimento(&self) -> Result<Vec<u8>, ErroreVault> {
        Base64::decode_vec(&self.riferimento).map_err(|_| ErroreVault::Alterato)
    }

    /// Vero se al prossimo avvio il vault si puo' aprire da solo.
    pub fn pronto(&self) -> bool {
        self.aperto.is_some()
    }

    /// Butta la copia della chiave: il prossimo avvio chiede la password principale.
    pub fn sospendi(&mut self) {
        self.aperto = None;
    }

    /// Apre il vault con il custodito. [`ErroreVault::RapidoScaduto`] se la copia non vale piu'.
    pub fn apri(&self, vault: &Path, custodito: &[u8]) -> Result<Vault, ErroreVault> {
        let copia = self.aperto.as_ref().ok_or(ErroreVault::RapidoScaduto)?;
        rapido::riapri(vault, &self.vault, &copia.nel_file, &copia.chiave, |id| {
            rapido::deriva(id, RUOLO, &[], custodito)
        })
    }
}

impl Vault {
    /// Prepara l'apertura all'avvio di questo vault, che deve essere aperto.
    pub fn avvio(&self, riferimento: &[u8], custodito: &[u8]) -> Result<Avvio, ErroreVault> {
        let id = &self.file.id;
        let chiave = rapido::deriva(id, RUOLO, &[], custodito)?
            .sigilla(self.stato()?.chiave.byte(), &disco::contesto(id, "rapido", ""))?;
        Ok(Avvio {
            versione: VERSIONE,
            vault: id.clone(),
            riferimento: Base64::encode_string(riferimento),
            aperto: Some(Copia {
                nel_file: self.file.chiave().clone(),
                chiave,
            }),
        })
    }

    /// Vero se la scelta riguarda questo vault e non uno eliminato o sostituito.
    pub fn e_di(&self, avvio: &Avvio) -> bool {
        self.file.id == avvio.vault
    }
}
