//! «Installa dcli»: scarica la CLI di Dashlane dalle sue release su GitHub e la mette in una cartella
//! dell'app. Parte solo su richiesta dell'utente.
//!
//! Il file si esegue e si mette al suo posto solo se dimensione e impronta sono quelle pubblicate,
//! la firma e' di Dashlane ([`crate::firma`]) e la versione e' quella annunciata.

use std::fs::{self, File};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::{error, fmt};

use osf_aggiornamento::{ErroreRete, Versione, scarica};
use serde::Deserialize;
use sha2::{Digest, Sha256};

use crate::dashlane::{Dashlane, UNO};

const FILE: &str = "dcli-win-x64-signed.exe";
/// La 6.2652.0 e' di 97 MB.
const DIMENSIONE_MASSIMA: u64 = 300 * 1024 * 1024;
const RISPOSTA_MASSIMA: u64 = 2 * 1024 * 1024;

#[derive(Debug)]
pub enum ErroreInstalla {
    Rete(ErroreRete),
    /// L'elenco delle release non contiene cio' che serve.
    Elenco,
    /// Dimensione o SHA-256 diversi da quelli pubblicati.
    Impronta,
    Firma(String),
    /// Il programma non parte, o non e' la versione annunciata.
    NonParte(String),
    /// Il file e' sparito o non si puo' usare: di solito un antivirus.
    Trattenuto(io::Error),
    Io(io::Error),
}

impl fmt::Display for ErroreInstalla {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Rete(e) => write!(f, "{e}"),
            Self::Elenco => write!(f, "nell'ultima versione di Dashlane non trovo il programma per Windows"),
            Self::Impronta => write!(f, "il file ricevuto non è quello pubblicato da Dashlane: non lo uso"),
            Self::Firma(e) => write!(f, "il file ricevuto non ha la firma di Dashlane: non lo uso ({e})"),
            Self::NonParte(e) => write!(f, "il dcli scaricato non funziona: {e}"),
            Self::Trattenuto(e) => write!(
                f,
                "qualcosa trattiene il file, forse l'antivirus ({e}). Controlla i suoi avvisi, oppure scarica dcli a \
                 mano e indicalo con «Scegli dcli»"
            ),
            Self::Io(e) => write!(f, "dcli non si può salvare: {e}"),
        }
    }
}

impl error::Error for ErroreInstalla {}

/// L'ultima versione pubblicata da Dashlane.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Pubblicata {
    pub versione: Versione,
    pub dimensione: u64,
    impronta: String,
}

#[derive(Deserialize)]
struct Release {
    tag_name: String,
    assets: Vec<Allegato>,
}

#[derive(Deserialize)]
struct Allegato {
    name: String,
    size: u64,
    digest: Option<String>,
}

fn leggi(risposta: &[u8]) -> Option<Pubblicata> {
    let r: Release = serde_json::from_slice(risposta).ok()?;
    let versione = r.tag_name.strip_prefix('v')?.parse().ok()?;
    let a = r.assets.into_iter().find(|a| a.name == FILE)?;
    let impronta = a.digest?.strip_prefix("sha256:")?.to_ascii_lowercase();
    let valida = impronta.len() == 64 && impronta.bytes().all(|b| b.is_ascii_hexdigit());
    (valida && (1..=DIMENSIONE_MASSIMA).contains(&a.size)).then_some(Pubblicata {
        versione,
        dimensione: a.size,
        impronta,
    })
}

/// Da dove si scarica. L'indirizzo del file si costruisce qui: la risposta non puo' portare altrove.
pub struct Fonte {
    pub ultima: String,
    /// Indirizzo degli scaricamenti, senza barra finale.
    pub scarico: String,
    /// Falso solo nelle prove, contro un server su loopback.
    pub solo_https: bool,
}

impl Fonte {
    pub fn produzione() -> Self {
        Self {
            ultima: "https://api.github.com/repos/Dashlane/dashlane-cli/releases/latest".into(),
            scarico: "https://github.com/Dashlane/dashlane-cli/releases/download".into(),
            solo_https: true,
        }
    }

    /// La richiesta non porta la versione installata ne' identificativi.
    pub fn ultima(&self) -> Result<Pubblicata, ErroreInstalla> {
        let r =
            scarica(&self.ultima, RISPOSTA_MASSIMA, self.solo_https, &mut |_| true).map_err(ErroreInstalla::Rete)?;
        leggi(&r).ok_or(ErroreInstalla::Elenco)
    }

    /// `avanza` riceve i byte arrivati e risponde se continuare.
    pub fn scarica(&self, p: &Pubblicata, avanza: &mut dyn FnMut(u64) -> bool) -> Result<Vec<u8>, ErroreInstalla> {
        let indirizzo = format!("{}/v{}/{FILE}", self.scarico, p.versione);
        let file = scarica(&indirizzo, p.dimensione, self.solo_https, avanza).map_err(ErroreInstalla::Rete)?;
        let impronta: String = Sha256::digest(&file).iter().map(|b| format!("{b:02x}")).collect();
        if file.len() as u64 != p.dimensione || impronta != p.impronta {
            return Err(ErroreInstalla::Impronta);
        }
        Ok(file)
    }
}

/// Dove sta il `dcli` installato da qui dentro la cartella degli strumenti.
pub fn percorso(cartella: &Path) -> PathBuf {
    cartella.join("dcli.exe")
}

/// Mette al suo posto un file appena scaricato, sostituendo la versione di prima. Se un controllo
/// non riesce quella di prima resta. `firma` controlla la firma del file: [`crate::firma::controlla`].
pub fn metti(
    file: &[u8],
    versione: &Versione,
    cartella: &Path,
    firma: impl FnOnce(&Path) -> Result<(), String>,
) -> Result<PathBuf, ErroreInstalla> {
    fs::create_dir_all(cartella).map_err(ErroreInstalla::Io)?;
    let nuovo = cartella.join("dcli-nuovo.exe");
    let esito = prova(file, versione, &nuovo, firma).and_then(|()| {
        // Nessun comando in corso: Windows non sostituisce un programma aperto.
        let _uno = UNO.lock().unwrap_or_else(|e| e.into_inner());
        fs::rename(&nuovo, percorso(cartella)).map_err(ErroreInstalla::Trattenuto)
    });
    if esito.is_err() {
        let _ = fs::remove_file(&nuovo);
    }
    esito.map(|()| percorso(cartella))
}

fn prova(
    file: &[u8],
    versione: &Versione,
    nuovo: &Path,
    firma: impl FnOnce(&Path) -> Result<(), String>,
) -> Result<(), ErroreInstalla> {
    let mut f = File::create(nuovo).map_err(ErroreInstalla::Io)?;
    #[cfg(unix)]
    f.set_permissions(std::os::unix::fs::PermissionsExt::from_mode(0o700))
        .map_err(ErroreInstalla::Io)?;
    f.write_all(file)
        .and_then(|()| f.sync_all())
        .map_err(ErroreInstalla::Io)?;
    drop(f);
    fs::metadata(nuovo).map_err(ErroreInstalla::Trattenuto)?;
    // Prima la firma, poi si esegue.
    firma(nuovo).map_err(ErroreInstalla::Firma)?;
    let d = Dashlane::new(Some(nuovo.to_owned())).map_err(|e| ErroreInstalla::NonParte(e.to_string()))?;
    let trovata = d.versione().map_err(|e| ErroreInstalla::NonParte(e.to_string()))?;
    if trovata != *versione {
        return Err(ErroreInstalla::NonParte(format!("è la {trovata} e non la {versione}")));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn risposta(tag: &str, nome: &str, digest: &str, size: u64) -> Vec<u8> {
        serde_json::json!({
            "tag_name": tag,
            "assets": [{"name": "altro", "size": 1, "digest": null}, {"name": nome, "size": size, "digest": digest}],
            "body": "ignorato",
        })
        .to_string()
        .into_bytes()
    }

    #[test]
    fn elenco_delle_release() {
        let sha = format!("sha256:{}", "Ab".repeat(32));
        let p = leggi(&risposta("v6.2652.0", FILE, &sha, 10)).unwrap();
        assert_eq!(p.versione.to_string(), "6.2652.0");
        assert_eq!((p.dimensione, p.impronta), (10, "ab".repeat(32)));
        for r in [
            risposta("v6.2652.0/../../x", FILE, &sha, 10),
            risposta("6.2652.0", FILE, &sha, 10),
            // Quello non firmato non va bene.
            risposta("v6.2652.0", "dcli-win-x64.exe", &sha, 10),
            risposta("v6.2652.0", FILE, "sha256:abc", 10),
            risposta("v6.2652.0", FILE, &sha, DIMENSIONE_MASSIMA + 1),
            b"{}".to_vec(),
        ] {
            assert_eq!(leggi(&r), None, "{}", String::from_utf8_lossy(&r));
        }
    }
}
