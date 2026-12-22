//! Dati di una sessione scritti nell'app al posto di quelli del file Xshell: host, utente e
//! descrizione. Il file importato resta conservato com'era, quindi si puo' sempre tornare indietro.

use serde::{Deserialize, Serialize};

use crate::albero::{Nodo, Proprieta, Valore};
use crate::profili::{Profilo, utente_cifrato};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Campo {
    Host,
    Utente,
    Descrizione,
}

/// Solo i valori scritti nell'app: chi manca vale come nel file di origine.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DatiPropri {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub host: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub utente: Option<String>,
    /// Vuota = tolta di proposito.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub descrizione: Option<String>,
}

impl DatiPropri {
    pub fn vuoti(&self) -> bool {
        *self == Self::default()
    }

    pub fn valore(&self, c: Campo) -> Option<&str> {
        match c {
            Campo::Host => &self.host,
            Campo::Utente => &self.utente,
            Campo::Descrizione => &self.descrizione,
        }
        .as_deref()
    }

    pub(crate) fn imposta(&mut self, c: Campo, v: Option<String>) {
        *match c {
            Campo::Host => &mut self.host,
            Campo::Utente => &mut self.utente,
            Campo::Descrizione => &mut self.descrizione,
        } = v;
    }
}

/// Motivo per cui il valore non si puo' usare, da mostrare all'utente.
pub fn controlla(c: Campo, v: &str) -> Result<(), String> {
    let motivo = match c {
        _ if v.chars().any(char::is_control) => "Il testo contiene caratteri non ammessi.",
        Campo::Host if v.is_empty() => "L'host non può essere vuoto.",
        Campo::Host if v.contains(|x: char| x.is_whitespace() || "/\\@[]".contains(x)) => {
            "Scrivi solo il nome o l'indirizzo, senza spazi, utente, parentesi o barre."
        }
        Campo::Host if v.matches(':').count() == 1 => "La porta va nel campo Porta, non nell'host.",
        Campo::Utente if v.is_empty() => "L'utente non può essere vuoto.",
        _ => return Ok(()),
    };
    Err(motivo.to_owned())
}

/// Come [`controlla`], per il nome di una cartella o sessione. La barra separa i livelli del percorso.
pub fn controlla_nome(v: &str) -> Result<(), String> {
    let motivo = if v.is_empty() {
        "Il nome non può essere vuoto."
    } else if v.contains('/') || v.chars().any(char::is_control) {
        "Il nome non può contenere «/» o caratteri speciali."
    } else {
        return Ok(());
    };
    Err(motivo.to_owned())
}

/// Colori ammessi per le schede. Si salva il nome: le tinte le sceglie l'interfaccia, leggibili sul suo tema.
pub const COLORI: [&str; 8] = [
    "rosso", "arancio", "giallo", "verde", "turchese", "blu", "viola", "rosa",
];

/// Lunghezza massima del nome di un gruppo, in caratteri.
pub const GRUPPO_MAX: usize = 40;

/// Come [`controlla`], per il valore di una proprieta' ereditabile.
pub fn controlla_valore(p: Proprieta, v: &Valore) -> Result<(), String> {
    let motivo = match (p, v) {
        (Proprieta::Colore, Valore::Testo(t)) if COLORI.contains(&t.as_str()) => return Ok(()),
        (Proprieta::Colore, _) => format!("Colore sconosciuto. Scegli fra: {}.", COLORI.join(", ")),
        (Proprieta::Gruppo, Valore::Testo(t)) if t.trim().is_empty() => "Il nome del gruppo è vuoto.".to_owned(),
        (Proprieta::Gruppo, Valore::Testo(t))
            if t.trim() != t || t.chars().count() > GRUPPO_MAX || t.chars().any(char::is_control) =>
        {
            format!("Il nome del gruppo può avere al massimo {GRUPPO_MAX} caratteri, senza spazi ai lati.")
        }
        _ => return Ok(()),
    };
    Err(motivo)
}

impl Nodo {
    /// Valore di una chiave del file Xshell da cui arriva il nodo (vuoto se manca).
    pub fn di_xshell(&self, sezione: &str, chiave: &str) -> &str {
        self.originale
            .iter()
            .filter(|s| s.nome == sezione)
            .flat_map(|s| &s.chiavi)
            .find(|(k, _)| k == chiave)
            .map(|(_, v)| v.trim())
            .unwrap_or_default()
    }

    /// Il dato com'e' nel file importato. Un utente cifrato da Xshell vale come assente.
    pub fn dato_importato(&self, c: Campo) -> &str {
        match c {
            Campo::Host => self.di_xshell("CONNECTION", "Host"),
            Campo::Utente => {
                let u = self.di_xshell("CONNECTION:AUTHENTICATION", "UserName");
                if utente_cifrato(u) { "" } else { u }
            }
            Campo::Descrizione => ["SessionInfo", "CONNECTION"]
                .iter()
                .map(|s| self.di_xshell(s, "Description"))
                .find(|d| !d.is_empty())
                .unwrap_or_default(),
        }
    }

    /// Il dato scritto nell'app, altrimenti quello importato.
    pub fn dato(&self, c: Campo) -> &str {
        self.propri.valore(c).unwrap_or_else(|| self.dato_importato(c))
    }

    /// Vero se la sessione accede con un utente suo, diverso da quello del profilo: la password del
    /// profilo e' di un altro utente, quindi quella giusta appartiene alla sessione.
    pub fn password_propria(&self, profilo: &Profilo) -> bool {
        self.propri.utente.as_ref().is_some_and(|u| *u != profilo.utente)
    }
}
