//! Formato del file e scrittura atomica.

use std::collections::BTreeMap;
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::path::Path;

use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

use crate::cifra::{Chiave, Kdf, Sigillato};
use crate::{Ambito, ErroreVault, Indice, Segreto, VERSIONE};

/// Oltre questa dimensione il file non viene letto.
const FILE_MASSIMO: u64 = 64 * 1024 * 1024;

/// Entra nei dati autenticati e non segue [`VERSIONE`]: passare alla 2 non deve richiedere la
/// password principale. Un numero di versione alterato non cambia cio' che si legge dall'indice.
const CONTESTO: u32 = 1;

/// La versione minima che sa leggere questo indice.
fn versione(indice: &Indice) -> u32 {
    if indice.values().any(|s| matches!(s.ambito, Ambito::Sincronia(_))) {
        VERSIONE
    } else if indice.values().any(|s| s.esterno.is_some()) {
        2
    } else {
        1
    }
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct FileVault {
    versione: u32,
    /// Identificativo casuale del vault, autenticato insieme a ogni dato cifrato.
    pub id: String,
    kdf: Kdf,
    /// Chiave del vault, cifrata con quella derivata dalla password principale.
    chiave: Sigillato,
    indice: Sigillato,
    pub voci: BTreeMap<String, Sigillato>,
}

/// Solo la versione, per dare un errore chiaro anche se il resto del formato e' cambiato.
#[derive(Deserialize)]
struct Intestazione {
    versione: u32,
}

impl FileVault {
    pub fn nuovo(
        id: String,
        principale: &Segreto,
        chiave: &Chiave,
        indice: &Indice,
        voci: BTreeMap<String, Sigillato>,
    ) -> Result<Self, ErroreVault> {
        let kdf = Kdf::nuovo()?;
        let protetta = kdf
            .deriva(principale)?
            .sigilla(chiave.byte(), &contesto_chiave(&id, &kdf))?;
        Ok(Self {
            versione: versione(indice),
            indice: sigilla_indice(&id, chiave, indice)?,
            id,
            kdf,
            chiave: protetta,
            voci,
        })
    }

    pub fn leggi(percorso: &Path) -> Result<Self, ErroreVault> {
        let mut dati = Vec::new();
        fs::File::open(percorso)?
            .take(FILE_MASSIMO + 1)
            .read_to_end(&mut dati)?;
        if dati.len() as u64 > FILE_MASSIMO {
            return Err(ErroreVault::Formato("file troppo grande".into()));
        }
        let formato = |e: serde_json::Error| ErroreVault::Formato(e.to_string());
        let testa: Intestazione = serde_json::from_slice(&dati).map_err(formato)?;
        if !(1..=VERSIONE).contains(&testa.versione) {
            return Err(ErroreVault::VersioneNonSupportata(testa.versione));
        }
        let file: Self = serde_json::from_slice(&dati).map_err(formato)?;
        file.kdf.controlla()?;
        Ok(file)
    }

    pub fn apri_chiave(&self, principale: &Segreto) -> Result<Chiave, ErroreVault> {
        let chiaro = self
            .kdf
            .deriva(principale)?
            .apri(&self.chiave, &contesto_chiave(&self.id, &self.kdf))
            .map_err(|_| ErroreVault::NonSbloccato)?;
        Chiave::da_byte(&chiaro)
    }

    /// Apre l'indice e controlla che le voci nel file siano esattamente quelle elencate.
    pub fn apri_indice(&self, chiave: &Chiave) -> Result<Indice, ErroreVault> {
        let chiaro = chiave.apri(&self.indice, &contesto(&self.id, "indice", ""))?;
        let indice: Indice = serde_json::from_slice(&chiaro).map_err(|_| ErroreVault::Alterato)?;
        let coerente = indice.len() == self.voci.len()
            && indice
                .iter()
                .all(|(id, s)| self.voci.get(id).is_some_and(|v| v.nonce == s.nonce));
        if coerente {
            Ok(indice)
        } else {
            Err(ErroreVault::Alterato)
        }
    }

    pub fn sigilla_indice(&mut self, chiave: &Chiave, indice: &Indice) -> Result<(), ErroreVault> {
        self.indice = sigilla_indice(&self.id, chiave, indice)?;
        self.versione = versione(indice);
        Ok(())
    }

    pub fn chiave(&self) -> &Sigillato {
        &self.chiave
    }

    pub fn contesto_voce(&self, id: &str) -> Vec<u8> {
        contesto(&self.id, "voce", id)
    }

    /// Errore se il file su disco non e' piu' quello letto o scritto per ultimo da qui.
    pub fn verifica_su_disco(&self, percorso: &Path) -> Result<(), ErroreVault> {
        // Ogni scrittura rinnova il nonce dell'indice.
        let attuale = Self::leggi(percorso)?;
        if attuale.indice == self.indice && attuale.chiave == self.chiave {
            Ok(())
        } else {
            Err(ErroreVault::ModificatoAltrove)
        }
    }

    pub fn scrivi(&self, percorso: &Path) -> Result<(), ErroreVault> {
        let json = serde_json::to_vec_pretty(self).map_err(|e| ErroreVault::Formato(e.to_string()))?;
        scrivi_privato(percorso, &json)
    }
}

/// Scrittura atomica di un file leggibile solo dall'utente.
pub(crate) fn scrivi_privato(percorso: &Path, dati: &[u8]) -> Result<(), ErroreVault> {
    if let Some(cartella) = percorso.parent() {
        fs::create_dir_all(cartella)?;
    }
    let mut temporaneo = percorso.as_os_str().to_owned();
    temporaneo.push(".tmp");
    let mut opzioni = OpenOptions::new();
    opzioni.write(true).create(true).truncate(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut opzioni, 0o600);
    let mut f = opzioni.open(&temporaneo)?;
    f.write_all(dati)?;
    f.sync_all()?;
    drop(f);
    fs::rename(&temporaneo, percorso)?;
    Ok(())
}

fn sigilla_indice(id: &str, chiave: &Chiave, indice: &Indice) -> Result<Sigillato, ErroreVault> {
    let json = Zeroizing::new(serde_json::to_vec(indice).map_err(|e| ErroreVault::Formato(e.to_string()))?);
    chiave.sigilla(&json, &contesto(id, "indice", ""))
}

pub(crate) fn contesto(vault: &str, ruolo: &str, voce: &str) -> Vec<u8> {
    format!("osf-vault/{CONTESTO}/{vault}/{ruolo}/{voce}").into_bytes()
}

fn contesto_chiave(vault: &str, kdf: &Kdf) -> Vec<u8> {
    let parametri = format!("{},{},{}", kdf.memoria_kib, kdf.passaggi, kdf.corsie);
    contesto(vault, "chiave", &parametri)
}
