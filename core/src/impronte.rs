//! Impronte note (host SSH e certificati RDP) confermate dall'utente al primo uso.
//! File JSON accanto all'archivio: `{"ssh:host:porta": "SHA256:...", "rdp:host:porta": "SHA256:..."}`.
//! Un'impronta diversa da quella registrata non viene mai sostituita in silenzio:
//! la sostituzione richiede una nuova conferma esplicita.

use std::collections::BTreeMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

/// Nome del file delle impronte, nella stessa cartella dell'archivio.
pub const NOME_FILE: &str = "known_hosts.json";

pub fn percorso_accanto(archivio: &Path) -> PathBuf {
    archivio.with_file_name(NOME_FILE)
}

fn chiave(tipo: &str, host: &str, porta: u16) -> String {
    format!("{tipo}:{}:{porta}", host.to_ascii_lowercase())
}

/// Tutte le impronte, per chiave.
pub fn leggi_tutte(file: &Path) -> io::Result<BTreeMap<String, String>> {
    match fs::read(file) {
        Ok(d) => serde_json::from_slice(&d).map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e)),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(BTreeMap::new()),
        Err(e) => Err(e),
    }
}

/// Impronta registrata per `tipo` (`ssh` o `rdp`), host e porta.
pub fn nota(file: &Path, tipo: &str, host: &str, porta: u16) -> io::Result<Option<String>> {
    Ok(leggi_tutte(file)?.remove(&chiave(tipo, host, porta)))
}

/// Registra (o sostituisce, dopo conferma dell'utente) un'impronta. Scrittura atomica.
pub fn registra(file: &Path, tipo: &str, host: &str, porta: u16, impronta: &str) -> io::Result<()> {
    let mut tutte = leggi_tutte(file)?;
    tutte.insert(chiave(tipo, host, porta), impronta.to_owned());
    salva_tutte(file, &tutte)
}

/// Sostituisce tutte le impronte. Scrittura atomica.
pub fn salva_tutte(file: &Path, tutte: &BTreeMap<String, String>) -> io::Result<()> {
    if let Some(c) = file.parent() {
        fs::create_dir_all(c)?;
    }
    let tmp = file.with_extension("json.tmp");
    fs::write(&tmp, serde_json::to_vec_pretty(tutte).map_err(io::Error::other)?)?;
    fs::rename(&tmp, file)
}

#[cfg(test)]
mod test {
    use super::*;

    #[test]
    fn registra_e_rilegge() {
        let dir = std::env::temp_dir().join(format!("osf-impronte-{}", std::process::id()));
        let f = dir.join(NOME_FILE);
        let _ = fs::remove_dir_all(&dir);
        assert_eq!(nota(&f, "ssh", "h.example.invalid", 22).unwrap(), None);
        registra(&f, "ssh", "H.example.invalid", 22, "SHA256:aa").unwrap();
        registra(&f, "rdp", "h.example.invalid", 3389, "SHA256:bb").unwrap();
        assert_eq!(
            nota(&f, "ssh", "h.example.invalid", 22).unwrap().as_deref(),
            Some("SHA256:aa")
        );
        assert_eq!(nota(&f, "ssh", "h.example.invalid", 2222).unwrap(), None);
        assert_eq!(
            nota(&f, "rdp", "h.example.invalid", 3389).unwrap().as_deref(),
            Some("SHA256:bb")
        );
        registra(&f, "ssh", "h.example.invalid", 22, "SHA256:cc").unwrap();
        assert_eq!(
            nota(&f, "ssh", "h.example.invalid", 22).unwrap().as_deref(),
            Some("SHA256:cc")
        );
        fs::remove_dir_all(&dir).unwrap();
    }
}
