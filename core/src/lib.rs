//! OpenSessionForge core: logica condivisa da tutte le piattaforme.
//!
//! Spike della fase 1: lettura in sola lettura dei file Xshell 8 (`xsh`),
//! albero di cartelle e sessioni con ereditarieta' delle proprieta' (`albero`)
//! e importazione con promozione dei valori comuni (`import`), creazione ed eliminazione (`cestino`).
//! Archivio locale in JSON senza segreti (`archivio`), profili di autenticazione (`profili`) e
//! passi dopo il login (`passi`, importati da Xshell con `import_passi`), Quick Commands (`comandi`, da Xshell con `import_comandi`). Dipendenze: serde e getrandom.

pub mod albero;
pub mod archivio;
pub mod cestino;
pub mod chiavi;
pub mod comandi;
pub mod dati;
pub mod import;
pub mod import_comandi;
pub mod import_passi;
pub mod impronte;
pub mod passi;
pub mod profili;
pub mod unione;
pub mod xsh;

pub use albero::{
    Albero, Errore, Id, Impostazione, Modifica, Nodo, Origine, Proprieta, Protocollo, Risolto, Tipo, Valore,
};
