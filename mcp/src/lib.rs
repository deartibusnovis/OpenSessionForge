//! Sessioni SSH per agenti AI (R17): lettura, e invio di comandi dove l'utente lo permette.
//!
//! Tre pezzi:
//! - il **ponte** (`osf-mcp`), che un client MCP avvia come server stdio e che parla con l'app;
//! - il **canale** locale: named pipe su Windows, socket Unix altrove, solo per lo stesso utente e
//!   senza porte di rete. Una richiesta e una risposta JSON per collegamento;
//! - nell'app, l'**ascolto** con gli abbinamenti ([`app`]), il filtro dei segreti ([`nascosti`]), i
//!   comandi da confermare sempre ([`rischio`]) e il registro degli invii ([`registro`]).
//!
//! Il ponte non decide nulla: consensi, blocchi e filtri stanno tutti nell'app.

#[cfg(feature = "app")]
pub mod app;
#[cfg(feature = "app")]
mod canale;
pub mod nascosti;
pub mod ponte;
#[cfg(feature = "app")]
pub mod registro;
#[cfg(feature = "app")]
pub mod rischio;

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

/// Secondi in cui una richiesta deve finire, conferma compresa: molti client MCP rinunciano dopo 60.
pub const TEMPO_TOTALE: u64 = 55;
/// Attesa massima e predefinita della fine di un comando.
pub const SECONDI_MASSIMI: u32 = 50;
pub const SECONDI_PREDEFINITI: u32 = 20;
/// Un comando piu' lungo non si legge nella finestra di conferma.
pub const COMANDO_MASSIMO: usize = 1000;
pub const TASTI_MASSIMI: usize = 20;
/// Quanto si aspetta che una sessione appena aperta si colleghi.
pub const SECONDI_APERTURA: u32 = 30;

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
    /// Le righe dopo `da`, o dopo adesso, quando compare `testo` o, senza, quando torna il prompt.
    Attendi {
        finestra: String,
        testo: Option<String>,
        da: Option<String>,
        secondi: u32,
    },
    /// Scrive nella finestra. `numero` serve ad annullare.
    Invia {
        finestra: String,
        azione: Azione,
        secondi: u32,
        numero: String,
    },
    /// Il client non aspetta piu' un invio: se non e' ancora partito non deve partire.
    Annulla { numero: String },
    /// Le sessioni che si possono aprire, se il nome contiene `cerca`.
    Sessioni { cerca: Option<String> },
    /// Apre una sessione, indicata come in [`Risposta::Sessioni`].
    Apri { sessione: String },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Azione {
    /// Una riga, seguita da Invio.
    Comando(String),
    Tasti(Vec<Tasto>),
}

macro_rules! tasti {
    ($($t:ident $nome:literal $byte:literal,)*) => {
        #[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
        pub enum Tasto { $(#[serde(rename = $nome)] $t,)* }

        impl Tasto {
            pub const TUTTI: &[Tasto] = &[$(Tasto::$t,)*];

            pub fn nome(self) -> &'static str {
                match self { $(Tasto::$t => $nome,)* }
            }

            /// Cio' che un terminale manda; le frecce sono quelle della modalita' normale.
            pub fn sequenza(self) -> &'static str {
                match self { $(Tasto::$t => $byte,)* }
            }
        }
    };
}

// Poche lettere: il testo passa da un comando, dove si vede e si giudica intero.
tasti! {
    Enter "enter" "\r",
    CtrlC "ctrl_c" "\x03",
    CtrlD "ctrl_d" "\x04",
    Escape "escape" "\x1b",
    Tab "tab" "\t",
    Space "space" " ",
    Up "up" "\x1b[A",
    Down "down" "\x1b[B",
    Right "right" "\x1b[C",
    Left "left" "\x1b[D",
    PageUp "page_up" "\x1b[5~",
    PageDown "page_down" "\x1b[6~",
    Home "home" "\x1b[H",
    End "end" "\x1b[F",
    Q "q" "q",
    Y "y" "y",
    N "n" "n",
}

impl Azione {
    /// Come si mostra all'utente e nel registro.
    pub fn descrizione(&self) -> String {
        match self {
            Self::Comando(c) => c.clone(),
            Self::Tasti(t) => {
                let nomi: Vec<_> = t.iter().map(|t| t.nome()).collect();
                format!("[{}]", nomi.join("] ["))
            }
        }
    }

    /// Cosa non va, se non si puo' mandare. Cio' che l'utente conferma deve essere cio' che parte:
    /// niente caratteri di controllo, invisibili o che cambiano il verso della scrittura.
    pub fn difetto(&self) -> Option<&'static str> {
        match self {
            Self::Comando(c) if c.trim().is_empty() => Some("il comando è vuoto: per il solo Invio usa send_keys"),
            Self::Comando(c) if c.chars().count() > COMANDO_MASSIMO => Some("il comando è troppo lungo"),
            Self::Comando(c) if c.chars().any(|c| c.is_control() || invisibile(c)) => {
                Some("il comando deve stare su una riga, senza caratteri di controllo o invisibili")
            }
            Self::Tasti(t) if t.is_empty() || t.len() > TASTI_MASSIMI => Some("i tasti vanno da 1 a 20"),
            _ => None,
        }
    }
}

fn invisibile(c: char) -> bool {
    matches!(c, '\u{ad}' | '\u{61c}' | '\u{115f}' | '\u{1160}' | '\u{180e}' | '\u{200b}'..='\u{200f}'
        | '\u{2028}'..='\u{202e}' | '\u{2060}'..='\u{206f}' | '\u{3164}' | '\u{feff}' | '\u{ffa0}'
        | '\u{fe00}'..='\u{fe0f}' | '\u{e0000}'..='\u{e0fff}')
        || c.is_whitespace() && c != ' '
}

/// Cosa puo' scrivere un agente in una finestra.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Invio {
    #[default]
    No,
    /// L'utente conferma ogni volta.
    Conferma,
    /// L'utente conferma solo cio' che sembra a rischio.
    Rischio,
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
    Sessioni {
        nomi: Vec<String>,
        /// Trovate ma non elencate.
        restano: u32,
    },
    Aperta(Finestra),
    Errore(String),
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Finestra {
    pub id: String,
    pub nome: String,
    /// Percorso della sessione nell'albero.
    pub sessione: String,
    pub stato: String,
    #[serde(default)]
    pub invio: Invio,
    /// Controllo completo. E' a parte, e non un altro `Invio`, perche' dopo un aggiornamento dell'app
    /// puo' esserci ancora in giro il ponte di prima: un campo in piu' lo ignora.
    #[serde(default)]
    pub completo: bool,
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
    /// Tempo scaduto prima che tornasse il prompt o comparisse il testo atteso.
    #[serde(default)]
    pub in_corso: bool,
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
