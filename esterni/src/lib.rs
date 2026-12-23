//! OpenSessionForge: password e chiavi SSH lette da un vault esterno (R04), in sola lettura.
//!
//! Ogni vault esterno implementa [`VaultEsterno`]. Il primo e' Dashlane, tramite la sua CLI
//! ([`dashlane::Dashlane`]). Il collegamento tra un profilo e una voce sta nel vault locale: qui
//! non si salva nulla, e chi chiama controlla prima che il vault sia aperto e l'host approvato.

mod chiave;
pub mod csv;
pub mod dashlane;
pub mod firma;
pub mod installa;
mod processo;

use std::fmt;

use osf_vault::Segreto;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stato {
    Pronto,
    Bloccato,
    /// Il programma c'e', ma nessun account ha fatto l'accesso.
    SenzaAccesso,
}

/// Una voce trovata, senza la password.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Voce {
    pub id: String,
    /// Quello della voce, altrimenti il sito o l'utente. Vuoto se mancano tutti.
    pub titolo: String,
    pub utente: String,
    pub url: String,
}

/// I messaggi non riportano mai l'output del programma esterno, che potrebbe contenere segreti.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErroreEsterno {
    /// Programma non trovato.
    Mancante,
    Avvio(String),
    Bloccato,
    SenzaAccesso,
    /// Nessuna risposta entro il limite.
    Lento,
    /// Voce tolta dal vault esterno, o senza password.
    VoceAssente,
    /// Nota tolta dal vault esterno.
    NotaAssente,
    /// La nota c'e', ma senza una chiave privata intera.
    SenzaChiave,
    RicercaNonValida,
    RispostaNonValida,
    /// Il programma e' uscito con un errore, a vault aperto.
    Fallito,
}

impl fmt::Display for ErroreEsterno {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Mancante => write!(f, "Dashlane: non trovo dcli, il programma da riga di comando"),
            Self::Avvio(e) => write!(f, "Dashlane: dcli non si avvia ({e})"),
            Self::Bloccato => write!(f, "Dashlane: è bloccato, va sbloccato da dcli"),
            Self::SenzaAccesso => write!(f, "Dashlane: dcli non ha ancora fatto l'accesso"),
            Self::Lento => write!(f, "Dashlane: dcli non ha risposto in tempo"),
            Self::VoceAssente => write!(f, "Dashlane: la voce collegata non c'è più o non ha una password"),
            Self::RicercaNonValida => write!(f, "Dashlane: scrivi almeno {} caratteri", dashlane::RICERCA_MINIMA),
            Self::NotaAssente => write!(f, "Dashlane: la nota con la chiave non c'è più, scegline un'altra"),
            Self::SenzaChiave => write!(
                f,
                "Dashlane: nella nota non c'è una chiave privata intera, dalla riga BEGIN alla riga END"
            ),
            Self::RispostaNonValida => write!(f, "Dashlane: risposta di dcli non riconosciuta"),
            Self::Fallito => write!(f, "Dashlane: dcli ha dato errore, prova «dcli sync» in un terminale"),
        }
    }
}

impl std::error::Error for ErroreEsterno {}

pub trait VaultEsterno {
    fn stato(&self) -> Result<Stato, ErroreEsterno>;

    /// Voci il cui titolo, URL o utente contiene il testo.
    fn cerca(&self, testo: &str) -> Result<Vec<Voce>, ErroreEsterno>;

    /// Password di una voce, letta adesso.
    fn password(&self, voce: &str) -> Result<Segreto, ErroreEsterno>;

    /// Note che contengono una chiave privata: solo identificativo e titolo.
    fn note_con_chiave(&self) -> Result<Vec<Voce>, ErroreEsterno>;

    /// Chiave privata contenuta in una nota, letta adesso.
    fn chiave(&self, nota: &str) -> Result<Segreto, ErroreEsterno>;

    /// Scarica le modifiche fatte altrove.
    fn sincronizza(&self) -> Result<(), ErroreEsterno>;
}
