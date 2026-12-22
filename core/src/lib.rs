//! OpenSessionForge core: logica condivisa da tutte le piattaforme.
//!
//! Spike della fase 1: lettura in sola lettura dei file Xshell 8 (`xsh`),
//! albero di cartelle e sessioni con ereditarieta' delle proprieta' (`albero`)
//! e importazione con promozione dei valori comuni (`import`).
//! Archivio locale in JSON senza segreti (`archivio`) e profili di autenticazione (`profili`). Dipendenze: serde e getrandom.

pub mod albero;
pub mod archivio;
pub mod chiavi;
pub mod import;
pub mod impronte;
pub mod profili;
pub mod xsh;

pub use albero::{
    Albero, Errore, Id, Impostazione, Modifica, Nodo, Origine, Proprieta, Protocollo, Risolto, Tipo, Valore,
};
