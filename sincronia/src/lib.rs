//! OpenSessionForge: motore della sincronizzazione (R09). Non tocca i file dell'app: li legge e li scrive chi lo usa.
//!
//! - [`foto`]: i dati di un dispositivo come campi confrontabili, senza segreti ne' valori locali;
//! - [`unione`]: confronto fra ultima versione comune, locale e remota, con i conflitti messi da parte;
//! - [`cassa`]: il file unico, cifrato e autenticato, che va sul deposito;
//! - [`chiave`]: la chiave del file e il codice di recupero;
//! - [`deposito`] e [`github`]: dove sta il file, e il repo privato che lo contiene;
//! - [`giro`]: una sincronizzazione completa, il cambio della chiave e la ripartenza;
//! - [`ripristino`]: il ritorno ai dati di una versione precedente.
//!
//! Regole e limiti sono nel README.

pub mod cassa;
pub mod chiave;
pub mod deposito;
pub mod foto;
pub mod giro;
pub mod github;
pub mod ripristino;
pub mod unione;

use std::fmt;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErroreSincronia {
    /// Il codice di recupero ha una lunghezza o un carattere sbagliato, o non supera il controllo.
    CodiceNonValido,
    /// File alterato, troncato, o cifrato con un'altra chiave: dall'esterno non si distinguono.
    NonApribile,
    /// Autentico, ma precedente all'ultimo visto da questo dispositivo.
    Superato {
        visto: u64,
        ricevuto: u64,
    },
    /// Serve un'app piu' recente. Il testo dice quale formato manca.
    AppVecchia(String),
    /// I dati decifrati non formano un archivio valido.
    Incoerente(String),
    TroppoGrande,
    Crittografia,
}

impl fmt::Display for ErroreSincronia {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::CodiceNonValido => f.write_str("il codice di recupero non è corretto"),
            Self::NonApribile => f.write_str("il file è alterato o usa un'altra chiave"),
            Self::Superato { visto, ricevuto } => {
                write!(
                    f,
                    "il file ricevuto ({ricevuto}) è più vecchio dell'ultimo visto ({visto})"
                )
            }
            Self::AppVecchia(cosa) => write!(f, "serve una versione più recente dell'app: {cosa}"),
            Self::Incoerente(cosa) => write!(f, "dati sincronizzati non validi: {cosa}"),
            Self::TroppoGrande => f.write_str("il file supera la dimensione ammessa"),
            Self::Crittografia => f.write_str("errore nella cifratura"),
        }
    }
}

impl std::error::Error for ErroreSincronia {}
