//! Il pacchetto di una versione: controllo dell'impronta ed estrazione dello zip.

use std::fs;
use std::io::{Cursor, Read};
use std::path::Path;

use sha2::{Digest, Sha256};

use crate::catalogo::Pacchetto;

/// Oltre questa dimensione, da estratto, lo zip e' sbagliato.
const ESTRATTO_MASSIMO: u64 = 1024 * 1024 * 1024;

pub fn verifica_pacchetto(byte: &[u8], atteso: &Pacchetto) -> Result<(), String> {
    let impronta: String = Sha256::digest(byte).iter().map(|b| format!("{b:02x}")).collect();
    if byte.len() as u64 != atteso.dimensione || impronta != atteso.sha256 {
        return Err("il file scaricato non corrisponde a quello firmato".into());
    }
    Ok(())
}

/// Estrae in `destinazione`, che non deve esistere, togliendo la cartella che racchiude tutto.
pub fn estrai(zip: &[u8], destinazione: &Path) -> Result<(), String> {
    let errore = |e: &dyn std::fmt::Display| format!("lo zip non si estrae: {e}");
    let mut archivio = zip::ZipArchive::new(Cursor::new(zip)).map_err(|e| errore(&e))?;
    fs::create_dir_all(destinazione).map_err(|e| errore(&e))?;
    let mut restano = ESTRATTO_MASSIMO;
    for i in 0..archivio.len() {
        let mut voce = archivio.by_index(i).map_err(|e| errore(&e))?;
        // Compress-Archive di Windows PowerShell scrive i percorsi con la barra rovesciata.
        let nome = voce.name().map_err(|e| errore(&e))?.replace('\\', "/");
        let cartella = nome.ends_with('/');
        let parti: Vec<&str> = nome.split('/').filter(|p| !p.is_empty()).skip(1).collect();
        if nome.starts_with('/') || nome.contains(':') || parti.iter().any(|p| matches!(*p, "." | "..")) {
            return Err(format!("lo zip contiene un percorso non valido: {nome}"));
        }
        if parti.is_empty() {
            if cartella {
                continue;
            }
            return Err(format!("lo zip contiene un file fuori dalla cartella dell'app: {nome}"));
        }
        let percorso = parti.iter().fold(destinazione.to_path_buf(), |p, parte| p.join(parte));
        if cartella {
            fs::create_dir_all(&percorso).map_err(|e| errore(&e))?;
            continue;
        }
        fs::create_dir_all(percorso.parent().unwrap_or(destinazione)).map_err(|e| errore(&e))?;
        let mut file = fs::File::create_new(&percorso).map_err(|e| errore(&e))?;
        let scritti = std::io::copy(&mut voce.by_ref().take(restano + 1), &mut file).map_err(|e| errore(&e))?;
        #[cfg(unix)]
        if voce.unix_mode().is_some_and(|m| m & 0o100 != 0) {
            let permessi = std::os::unix::fs::PermissionsExt::from_mode(0o755);
            fs::set_permissions(&percorso, permessi).map_err(|e| errore(&e))?;
        }
        restano = restano.checked_sub(scritti).ok_or("lo zip estratto è troppo grande")?;
    }
    Ok(())
}
