//! Dove sta il file cifrato. Il deposito garantisce una cosa sola: non sostituisce una versione che chi scrive
//! non ha letto.

use std::fmt;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Letto {
    pub file: Vec<u8>,
    /// Da ripetere quando si scrive, per dire che cosa si sostituisce.
    pub versione: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErroreDeposito {
    /// Rete assente, proxy, DNS o certificato.
    Irraggiungibile(String),
    /// Un altro dispositivo ha scritto dopo l'ultima lettura: si rilegge e si unisce di nuovo.
    Cambiato,
    /// Token scaduto, revocato o copiato male.
    TokenRifiutato,
    /// Il token e' valido ma non puo' scrivere nel repo.
    SolaLettura,
    /// Il repo non esiste, oppure il token non lo comprende: GitHub non distingue i due casi.
    RepoAssente,
    /// I dati, anche cifrati, non vanno in un repo che tutti possono leggere.
    RepoPubblico,
    TroppeRichieste,
    TroppoGrande,
    Stato(u16),
    /// Risposta che non si riesce a leggere.
    Risposta(String),
}

impl fmt::Display for ErroreDeposito {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Irraggiungibile(causa) => write!(f, "GitHub non è raggiungibile: {causa}"),
            Self::Cambiato => f.write_str("un altro dispositivo ha appena scritto"),
            Self::TokenRifiutato => f.write_str("GitHub rifiuta il token: è scaduto, revocato o copiato male"),
            Self::SolaLettura => f.write_str("il token non può scrivere: serve «Contents» in lettura e scrittura"),
            Self::RepoAssente => f.write_str("il repo non esiste o il token non lo comprende"),
            Self::RepoPubblico => f.write_str("il repo è pubblico: per i dati ne serve uno privato"),
            Self::TroppeRichieste => f.write_str("troppe richieste a GitHub: riprova più tardi"),
            Self::TroppoGrande => f.write_str("il file nel repo è più grande del previsto"),
            Self::Stato(n) => write!(f, "GitHub ha risposto con l'errore {n}"),
            Self::Risposta(e) => write!(f, "risposta di GitHub non leggibile: {e}"),
        }
    }
}

impl std::error::Error for ErroreDeposito {}

pub trait Deposito {
    /// `None` se non c'e' ancora nulla.
    fn leggi(&self) -> Result<Option<Letto>, ErroreDeposito>;

    /// Sostituisce la versione `prima` (`None` = il file non c'e' ancora) e restituisce quella nuova.
    fn scrivi(&self, file: &[u8], prima: Option<&str>) -> Result<String, ErroreDeposito>;
}
