//! Passi dopo il login (R10): una sola lista ordinata per i comandi dopo la connessione e per i
//! Login Prompts di Xshell. Qui c'e' solo il modello; li esegue il modulo `accesso/`.
//!
//! Regola di sicurezza: un passo non contiene mai un segreto, solo da dove prenderlo. Il valore
//! sta nel vault (R04), legato all'identificatore del passo e agli host approvati.

use std::collections::BTreeSet;
use std::fmt;
use std::io;

use serde::{Deserialize, Serialize};

pub const PASSI_MASSIMI: usize = 100;
/// Lunghezza massima, in byte, del testo atteso e di quello inviato.
pub const TESTO_MASSIMO: usize = 4096;
pub const TIMEOUT_PREDEFINITO: u32 = 10;
pub const TIMEOUT_MASSIMO: u32 = 600;

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ListaPassi {
    pub passi: Vec<Passo>,
    /// Secondi di attesa per ciascun passo.
    pub timeout: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Passo {
    /// Identificatore stabile, unico in tutto l'albero: lega il passo al suo segreto nel vault.
    pub id: String,
    /// Testo letterale atteso sulla riga del cursore. Vuoto: basta che l'output sia fermo.
    pub attendi: String,
    pub invia: Invio,
    /// Preme Invio dopo il testo.
    pub a_capo: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase", deny_unknown_fields)]
pub enum Invio {
    Testo(String),
    Segreto {
        fonte: Fonte,
        /// Si ferma sul prompt e invia solo dopo la conferma dell'utente.
        conferma: bool,
    },
}

/// Da dove arriva un segreto.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Fonte {
    /// Password del profilo di autenticazione della sessione.
    Profilo,
    /// Risposta propria del passo.
    Passo,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErrorePassi {
    ListaVuota,
    TroppiPassi,
    TimeoutNonValido(u32),
    IdMancante {
        passo: usize,
    },
    IdRipetuto {
        passo: usize,
    },
    TestoTroppoLungo {
        passo: usize,
    },
    /// Il testo atteso sta su una riga sola, senza caratteri di controllo.
    AttesaNonValida {
        passo: usize,
    },
    /// Un segreto parte solo davanti a un prompt riconosciuto.
    SegretoSenzaAttesa {
        passo: usize,
    },
}

impl fmt::Display for ErrorePassi {
    /// I passi si contano da 1, come nell'interfaccia.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::ListaVuota => write!(f, "la lista non ha passi"),
            Self::TroppiPassi => write!(f, "la lista supera {PASSI_MASSIMI} passi"),
            Self::TimeoutNonValido(t) => write!(f, "timeout di {t} secondi fuori da 1-{TIMEOUT_MASSIMO}"),
            Self::IdMancante { passo } => write!(f, "passo {}: identificatore mancante", passo + 1),
            Self::IdRipetuto { passo } => write!(f, "passo {}: identificatore ripetuto", passo + 1),
            Self::TestoTroppoLungo { passo } => {
                write!(f, "passo {}: testo oltre {TESTO_MASSIMO} byte", passo + 1)
            }
            Self::AttesaNonValida { passo } => {
                write!(f, "passo {}: il testo atteso deve stare su una riga", passo + 1)
            }
            Self::SegretoSenzaAttesa { passo } => {
                write!(f, "passo {}: un segreto richiede il testo da attendere", passo + 1)
            }
        }
    }
}

impl std::error::Error for ErrorePassi {}

/// Identificatore per un passo nuovo.
pub fn id_casuale() -> io::Result<String> {
    let mut b = [0; 16];
    getrandom::fill(&mut b).map_err(|e| io::Error::other(e.to_string()))?;
    Ok(b.iter().map(|x| format!("{x:02x}")).collect())
}

impl Passo {
    /// Testo da cercare, senza gli spazi finali che un prompt puo' avere o no.
    pub fn atteso(&self) -> &str {
        self.attendi.trim_end()
    }

    pub fn segreto(&self) -> bool {
        matches!(self.invia, Invio::Segreto { .. })
    }

    /// Avviso sui salti: vero se il passo avvia un'altra connessione, quindi le risposte dei passi
    /// seguenti possono finire su un host diverso da quello approvato. Riconosce solo i comandi
    /// scritti nel passo, non gli alias o gli script del server.
    pub fn salta_altrove(&self) -> bool {
        let Invio::Testo(t) = &self.invia else { return false };
        t.split(|c: char| c.is_whitespace() || ";|&()".contains(c))
            .map(|p| p.rsplit('/').next().unwrap_or(p))
            .any(|p| ["ssh", "telnet", "slogin", "rlogin"].contains(&p))
    }
}

impl ListaPassi {
    pub fn controlla(&self) -> Result<(), ErrorePassi> {
        if self.passi.is_empty() {
            return Err(ErrorePassi::ListaVuota);
        }
        if self.passi.len() > PASSI_MASSIMI {
            return Err(ErrorePassi::TroppiPassi);
        }
        if !(1..=TIMEOUT_MASSIMO).contains(&self.timeout) {
            return Err(ErrorePassi::TimeoutNonValido(self.timeout));
        }
        let mut visti = BTreeSet::new();
        for (passo, p) in self.passi.iter().enumerate() {
            if p.id.trim().is_empty() {
                return Err(ErrorePassi::IdMancante { passo });
            }
            if !visti.insert(&p.id) {
                return Err(ErrorePassi::IdRipetuto { passo });
            }
            let inviato = match &p.invia {
                Invio::Testo(t) => t.len(),
                Invio::Segreto { .. } => 0,
            };
            if p.attendi.len().max(inviato) > TESTO_MASSIMO {
                return Err(ErrorePassi::TestoTroppoLungo { passo });
            }
            if p.attendi.chars().any(char::is_control) {
                return Err(ErrorePassi::AttesaNonValida { passo });
            }
            if p.segreto() && p.atteso().is_empty() {
                return Err(ErrorePassi::SegretoSenzaAttesa { passo });
            }
        }
        Ok(())
    }

    /// Passi segreti che seguono un salto su un altro host: l'editor avvisa e accende la conferma.
    pub fn segreti_dopo_un_salto(&self) -> Vec<usize> {
        let salto = self
            .passi
            .iter()
            .position(Passo::salta_altrove)
            .unwrap_or(self.passi.len());
        (salto..self.passi.len()).filter(|&i| self.passi[i].segreto()).collect()
    }
}

#[cfg(test)]
mod test {
    use super::*;

    fn passo(id: &str, attendi: &str, invia: Invio) -> Passo {
        Passo {
            id: id.into(),
            attendi: attendi.into(),
            invia,
            a_capo: true,
        }
    }

    fn testo(t: &str) -> Invio {
        Invio::Testo(t.into())
    }

    const SEGRETO: Invio = Invio::Segreto {
        fonte: Fonte::Passo,
        conferma: false,
    };

    fn lista(passi: Vec<Passo>) -> ListaPassi {
        ListaPassi { passi, timeout: 10 }
    }

    #[test]
    fn controlli() {
        let ok = lista(vec![
            passo("a", "", testo("sudo -i")),
            passo("b", "Password: ", SEGRETO),
        ]);
        assert_eq!(ok.controlla(), Ok(()));
        assert_eq!(lista(vec![]).controlla(), Err(ErrorePassi::ListaVuota));
        assert_eq!(
            lista(vec![passo("a", "  ", SEGRETO)]).controlla(),
            Err(ErrorePassi::SegretoSenzaAttesa { passo: 0 })
        );
        assert_eq!(
            lista(vec![passo("a", "", testo("x")), passo("a", "", testo("y"))]).controlla(),
            Err(ErrorePassi::IdRipetuto { passo: 1 })
        );
        assert_eq!(
            lista(vec![passo("a", "due\nrighe", testo("x"))]).controlla(),
            Err(ErrorePassi::AttesaNonValida { passo: 0 })
        );
        for timeout in [0, 601] {
            let l = ListaPassi { timeout, ..ok.clone() };
            assert_eq!(l.controlla(), Err(ErrorePassi::TimeoutNonValido(timeout)));
        }
    }

    #[test]
    fn salti() {
        for t in [
            "ssh host-b",
            "/usr/bin/ssh -p 22 host-b",
            "cd /tmp && telnet host-b",
            "sudo ssh host-b",
        ] {
            assert!(passo("a", "", testo(t)).salta_altrove(), "{t}");
        }
        for t in ["sudo -i", "cat ~/.ssh/config", "systemctl status sshd", "ssh-add -l"] {
            assert!(!passo("a", "", testo(t)).salta_altrove(), "{t}");
        }
        let l = lista(vec![
            passo("a", "password", SEGRETO),
            passo("b", "$", testo("ssh host-b")),
            passo("c", "password", SEGRETO),
        ]);
        assert_eq!(l.segreti_dopo_un_salto(), vec![2]);
    }

    #[test]
    fn un_segreto_scritto_nel_file_viene_rifiutato() {
        let json = r#"{"passi":[{"id":"a","attendi":"x","invia":{"segreto":{"fonte":"passo","conferma":false,"valore":"MARCATO"}},"a_capo":true}],"timeout":10}"#;
        assert!(serde_json::from_str::<ListaPassi>(json).is_err());
    }
}
