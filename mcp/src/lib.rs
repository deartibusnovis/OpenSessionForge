//! Sessioni in sola lettura per agenti AI (R17).
//!
//! Tre pezzi:
//! - il **ponte** (`osf-mcp`), che un client MCP avvia come server stdio e che parla con l'app;
//! - il **canale** locale: named pipe su Windows, socket Unix altrove, solo per lo stesso utente e
//!   senza porte di rete. Una richiesta e una risposta JSON per collegamento;
//! - nell'app, l'**ascolto** con gli abbinamenti ([`app`]) e il filtro dei segreti ([`nascosti`]).
//!
//! Il ponte non decide nulla: consensi, blocchi e filtri stanno tutti nell'app.

#[cfg(feature = "app")]
pub mod app;
#[cfg(feature = "app")]
mod canale;
pub mod nascosti;
pub mod ponte;

use std::io;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

/// Versione del colloquio tra ponte e app: se cambia, il client MCP va riavviato.
pub const VERSIONE: u32 = 1;

/// Una richiesta piu' lunga e' sbagliata.
pub const RICHIESTA_MASSIMA: u64 = 64 * 1024;

/// Secondi che l'app lascia per rispondere alla finestra di abbinamento. Meno dell'attesa massima dei
/// client MCP, cosi' chi chiede riceve una spiegazione e non un errore di tempo scaduto.
pub const ATTESA_ABBINAMENTO: u64 = 45;

/// Dal ponte all'app.
#[derive(Serialize, Deserialize)]
pub struct Richiesta {
    pub versione: u32,
    /// Nome che il client MCP da' di se': solo da mostrare, non prova nulla.
    pub nome: String,
    /// Scelto dal ponte la prima volta; vale solo se l'utente lo ha abbinato.
    pub token: String,
    pub chiedi: Domanda,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Domanda {
    /// Le finestre collegate.
    Elenco,
    /// Lo schermo di una finestra.
    Schermo { finestra: String },
    /// Le righe di una finestra, da un segno ricevuto prima o le ultime `massimo`.
    Righe {
        finestra: String,
        da: Option<String>,
        massimo: u32,
    },
}

/// Dall'app al ponte.
#[derive(Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Risposta {
    Elenco {
        finestre: Vec<Finestra>,
        /// Aperte ma non collegate: solo quante sono.
        altre: u32,
    },
    Testo(Testo),
    Errore(String),
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Finestra {
    pub id: String,
    pub nome: String,
    /// Percorso della sessione nell'albero.
    pub sessione: String,
    pub stato: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Testo {
    pub nome: String,
    pub stato: String,
    pub righe: Vec<String>,
    /// Da ripassare per leggere solo cio' che segue.
    pub segno: String,
    /// Righe dopo quelle restituite.
    pub restano: u32,
    /// Il segno ricevuto non vale piu': queste sono le ultime righe, non il seguito.
    pub ripartito: bool,
    pub colonne: u32,
    pub altezza: u32,
    /// Un programma a schermo intero, come vim o top.
    pub schermo_intero: bool,
}

/// Dove il ponte trova l'app. Il nome del canale e' casuale a ogni avvio: chi non puo' leggere questo
/// file, che sta tra i dati dell'utente, non lo indovina e non puo' prenderne il posto.
#[derive(Serialize, Deserialize)]
struct Recapito {
    canale: String,
}

/// Cartella di recapito e token. `OSF_MCP_CARTELLA` la sostituisce nelle prove.
pub fn cartella() -> Option<PathBuf> {
    let var = |k: &str| std::env::var_os(k).filter(|v| !v.is_empty()).map(PathBuf::from);
    if let Some(c) = var("OSF_MCP_CARTELLA") {
        return Some(c);
    }
    if cfg!(windows) {
        return var("LOCALAPPDATA").map(|d| d.join("OpenSessionForge").join("mcp"));
    }
    let base = var("XDG_STATE_HOME").or_else(|| var("HOME").map(|h| h.join(".local").join("state")))?;
    Some(base.join("opensessionforge").join("mcp"))
}

fn file_recapito(cartella: &Path) -> PathBuf {
    cartella.join("canale.json")
}

/// 32 byte casuali in esadecimale.
fn casuale() -> io::Result<String> {
    let mut byte = [0u8; 32];
    getrandom::fill(&mut byte).map_err(|e| io::Error::other(e.to_string()))?;
    Ok(esadecimale(&byte))
}

fn esadecimale(byte: &[u8]) -> String {
    byte.iter().map(|b| format!("{b:02x}")).collect()
}

/// Cio' che l'app conserva di un token.
pub fn impronta(token: &str) -> String {
    esadecimale(&Sha256::digest(token.as_bytes()))
}

/// Crea la cartella, leggibile solo dall'utente. Su Windows lo e' gia' `%LOCALAPPDATA%`.
fn crea_privata(cartella: &Path) -> io::Result<()> {
    std::fs::create_dir_all(cartella)?;
    #[cfg(unix)]
    std::fs::set_permissions(cartella, std::os::unix::fs::PermissionsExt::from_mode(0o700))?;
    Ok(())
}

/// Scrive un file intero o niente, leggibile solo dall'utente.
fn scrivi_privato(file: &Path, dati: &[u8]) -> io::Result<()> {
    use std::io::Write;
    let provvisorio = file.with_extension(format!("{}.tmp", std::process::id()));
    let mut opzioni = std::fs::OpenOptions::new();
    opzioni.write(true).create(true).truncate(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut opzioni, 0o600);
    let mut f = opzioni.open(&provvisorio)?;
    f.write_all(dati)?;
    drop(f);
    std::fs::rename(&provvisorio, file)
}
