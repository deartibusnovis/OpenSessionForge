//! Il registro di cio' che gli agenti hanno scritto o provato a scrivere: una riga JSON per evento.

use std::io::{self, Write};
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

/// Oltre si ricomincia, tenendo il file precedente.
const MASSIMO: u64 = 4 * 1024 * 1024;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Evento {
    /// Secondi dal 1970.
    pub quando: i64,
    pub client: String,
    pub finestra: String,
    pub sessione: String,
    pub azione: String,
    pub esito: String,
}

fn precedente(file: &Path) -> PathBuf {
    file.with_extension("1.jsonl")
}

pub fn aggiungi(file: &Path, e: &Evento) -> io::Result<()> {
    if std::fs::metadata(file).is_ok_and(|m| m.len() > MASSIMO) {
        std::fs::rename(file, precedente(file))?;
    }
    if let Some(c) = file.parent() {
        std::fs::create_dir_all(c)?;
    }
    let mut riga = serde_json::to_vec(e)?;
    riga.push(b'\n');
    let mut opzioni = std::fs::OpenOptions::new();
    opzioni.append(true).create(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut opzioni, 0o600);
    let mut f = opzioni.open(file)?;
    f.write_all(&riga)?;
    f.sync_data()
}

/// Gli ultimi eventi, dal piu' recente. Una riga rovinata si salta.
pub fn ultimi(file: &Path, massimo: usize) -> io::Result<Vec<Evento>> {
    let mut v = Vec::new();
    for f in [file.to_owned(), precedente(file)] {
        let testo = match std::fs::read(&f) {
            Ok(t) => t,
            Err(e) if e.kind() == io::ErrorKind::NotFound => continue,
            Err(e) => return Err(e),
        };
        let righe = testo
            .rsplit(|b| *b == b'\n')
            .filter_map(|r| serde_json::from_slice(r).ok());
        v.extend(righe.take(massimo - v.len()));
        if v.len() >= massimo {
            break;
        }
    }
    Ok(v)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ultimi_dal_piu_recente_e_rotazione() {
        let dir = std::env::temp_dir().join(format!("osf-registro-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let file = dir.join("registro.jsonl");
        assert!(ultimi(&file, 5).unwrap().is_empty());
        let e = |n: i64| Evento {
            quando: n,
            client: "prova".into(),
            finestra: "f".into(),
            sessione: "Lab/f".into(),
            azione: "ls".into(),
            esito: "inviato".into(),
        };
        aggiungi(&file, &e(1)).unwrap();
        std::fs::OpenOptions::new()
            .append(true)
            .open(&file)
            .unwrap()
            .write_all(b"rovinata\n")
            .unwrap();
        aggiungi(&file, &e(2)).unwrap();
        // Piena: la prossima riga apre un file nuovo.
        let pieno = std::fs::OpenOptions::new().write(true).open(&file).unwrap();
        pieno.set_len(MASSIMO + 1).unwrap();
        drop(pieno);
        aggiungi(&file, &e(3)).unwrap();
        let quando = |m| ultimi(&file, m).unwrap().iter().map(|e| e.quando).collect::<Vec<_>>();
        assert_eq!(quando(1), [3]);
        assert_eq!(quando(9), [3, 2, 1]);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
