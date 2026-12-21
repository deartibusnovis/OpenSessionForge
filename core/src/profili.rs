//! Profili di autenticazione riusabili (come gli AuthProfile di Xshell).
//!
//! Un profilo ha nome, utente, metodo e percorso della chiave privata. Si sceglie per cartella o
//! sessione con la proprieta' ereditabile `Profilo` (R02), che ne contiene il nome.
//! Regola di sicurezza: un profilo non contiene segreti. Password e passphrase si chiedono alla
//! connessione finche' non c'e' il vault (R04); il formato rifiuta campi sconosciuti, cosi' un
//! file modificato a mano non puo' far passare una password.
//! I profili si salvano in `profili.json` accanto all'archivio, con scrittura atomica.

use std::collections::BTreeMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::albero::{Albero, Proprieta, Tipo, Valore};

/// Versione del formato del file.
pub const VERSIONE: u32 = 1;

/// Metodo di autenticazione proposto alla connessione.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Metodo {
    #[default]
    Password,
    Chiave,
    Interattiva,
}

impl Metodo {
    pub fn nome(self) -> &'static str {
        match self {
            Self::Password => "password",
            Self::Chiave => "chiave",
            Self::Interattiva => "interattiva",
        }
    }

    pub fn da_nome(nome: &str) -> Option<Self> {
        match nome {
            "password" => Some(Self::Password),
            "chiave" => Some(Self::Chiave),
            "interattiva" => Some(Self::Interattiva),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Profilo {
    /// Utente; per RDP anche `DOMINIO\utente`. Vuoto = chiesto alla connessione.
    #[serde(default)]
    pub utente: String,
    #[serde(default)]
    pub metodo: Metodo,
    /// Percorso del file della chiave privata (solo il percorso, mai il contenuto).
    #[serde(default)]
    pub chiave: String,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct FileProfili {
    versione: u32,
    profili: BTreeMap<String, Profilo>,
}

/// Profili per nome (ordinati).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Profili {
    pub voci: BTreeMap<String, Profilo>,
}

#[derive(Debug)]
pub enum ErroreProfili {
    Io(io::Error),
    Formato(String),
    VersioneNonSupportata(u32),
    NomeNonValido,
    Esiste(String),
    Inesistente(String),
}

impl std::fmt::Display for ErroreProfili {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Io(e) => write!(f, "profili: {e}"),
            Self::Formato(e) => write!(f, "profili non leggibili: {e}"),
            Self::VersioneNonSupportata(v) => write!(f, "profili in formato {v}, supportato fino a {VERSIONE}"),
            Self::NomeNonValido => write!(f, "il nome del profilo non puo' essere vuoto"),
            Self::Esiste(n) => write!(f, "esiste gia' un profilo {n}"),
            Self::Inesistente(n) => write!(f, "profilo {n} inesistente"),
        }
    }
}

impl std::error::Error for ErroreProfili {}

impl From<io::Error> for ErroreProfili {
    fn from(e: io::Error) -> Self {
        Self::Io(e)
    }
}

/// `profili.json` nella stessa cartella dell'archivio.
pub fn percorso_accanto(archivio: &Path) -> PathBuf {
    archivio.with_file_name("profili.json")
}

impl Profili {
    /// Carica i profili; un file assente vale come elenco vuoto.
    pub fn carica(file: &Path) -> Result<Self, ErroreProfili> {
        let dati = match fs::read(file) {
            Ok(d) => d,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Self::default()),
            Err(e) => return Err(e.into()),
        };
        let f: FileProfili = serde_json::from_slice(&dati).map_err(|e| ErroreProfili::Formato(e.to_string()))?;
        if f.versione > VERSIONE {
            return Err(ErroreProfili::VersioneNonSupportata(f.versione));
        }
        Ok(Self { voci: f.profili })
    }

    pub fn salva(&self, file: &Path) -> Result<(), ErroreProfili> {
        let f = FileProfili {
            versione: VERSIONE,
            profili: self.voci.clone(),
        };
        let json = serde_json::to_vec_pretty(&f).map_err(|e| ErroreProfili::Formato(e.to_string()))?;
        if let Some(cartella) = file.parent() {
            fs::create_dir_all(cartella)?;
        }
        let temporaneo = file.with_extension("json.tmp");
        fs::write(&temporaneo, json)?;
        fs::rename(&temporaneo, file)?;
        Ok(())
    }

    /// Crea o aggiorna un profilo. Con `vecchio` diverso da `nome` e' una rinomina.
    pub fn imposta(&mut self, vecchio: Option<&str>, nome: &str, p: Profilo) -> Result<(), ErroreProfili> {
        let nome = nome.trim();
        if nome.is_empty() {
            return Err(ErroreProfili::NomeNonValido);
        }
        if vecchio != Some(nome) && self.voci.contains_key(nome) {
            return Err(ErroreProfili::Esiste(nome.to_owned()));
        }
        if let Some(v) = vecchio
            && self.voci.remove(v).is_none()
        {
            return Err(ErroreProfili::Inesistente(v.to_owned()));
        }
        self.voci.insert(nome.to_owned(), p);
        Ok(())
    }

    /// Aggiunge un profilo vuoto per ogni nome usato nell'albero e non ancora definito
    /// (dopo l'import da Xshell, che conosce solo i nomi). Restituisce i nomi aggiunti.
    pub fn completa_da_albero(&mut self, albero: &Albero) -> Vec<String> {
        let mut aggiunti = Vec::new();
        for nome in nomi_usati(albero).into_keys() {
            if !self.voci.contains_key(&nome) {
                self.voci.insert(nome.clone(), Profilo::default());
                aggiunti.push(nome);
            }
        }
        aggiunti
    }
}

/// Numero di sessioni che usano ciascun profilo (valore risolto, ereditato compreso).
pub fn nomi_usati(albero: &Albero) -> BTreeMap<String, u32> {
    let mut uso = BTreeMap::new();
    for n in albero.nodi().filter(|n| matches!(n.tipo, Tipo::Sessione(_))) {
        if let Ok(r) = albero.risolvi(&n.id, Proprieta::Profilo)
            && let Some(Valore::Testo(nome)) = r.valore
            && !nome.is_empty()
        {
            *uso.entry(nome).or_insert(0) += 1;
        }
    }
    uso
}

/// Sostituisce `vecchio` con `nuovo` in tutte le impostazioni locali del profilo.
/// Restituisce il numero di nodi modificati.
pub fn rinomina_nell_albero(albero: &mut Albero, vecchio: &str, nuovo: &str) -> usize {
    albero.sostituisci_testo(Proprieta::Profilo, vecchio, nuovo)
}

#[cfg(test)]
mod test {
    use super::*;
    use crate::albero::{Impostazione, Nodo, Protocollo};

    fn albero() -> Albero {
        let mut a = Albero::new();
        let mut c = Nodo::cartella("c", "Linux", None);
        c.proprieta
            .insert(Proprieta::Profilo, Impostazione::Fissa(Valore::Testo("P".into())));
        a.aggiungi(c).unwrap();
        a.aggiungi(Nodo::sessione("a", "host-a", Some("c".into()), Protocollo::Ssh))
            .unwrap();
        let mut b = Nodo::sessione("b", "host-b", Some("c".into()), Protocollo::Ssh);
        b.proprieta
            .insert(Proprieta::Profilo, Impostazione::Fissa(Valore::Testo("Q".into())));
        a.aggiungi(b).unwrap();
        a
    }

    #[test]
    fn uso_e_completamento() {
        let a = albero();
        let uso = nomi_usati(&a);
        assert_eq!(uso.get("P"), Some(&1));
        assert_eq!(uso.get("Q"), Some(&1));
        let mut p = Profili::default();
        assert_eq!(p.completa_da_albero(&a), vec!["P", "Q"]);
        assert!(p.completa_da_albero(&a).is_empty());
    }

    #[test]
    fn rinomina() {
        let mut a = albero();
        let mut p = Profili::default();
        p.completa_da_albero(&a);
        assert!(matches!(
            p.imposta(Some("P"), "Q", Profilo::default()),
            Err(ErroreProfili::Esiste(_))
        ));
        p.imposta(Some("P"), "R", Profilo::default()).unwrap();
        assert_eq!(rinomina_nell_albero(&mut a, "P", "R"), 1);
        assert_eq!(nomi_usati(&a).get("R"), Some(&1));
        assert!(!p.voci.contains_key("P"));
    }

    #[test]
    fn file_senza_segreti() {
        let dir = std::env::temp_dir().join(format!("osf-profili-{}", std::process::id()));
        let file = dir.join("profili.json");
        let mut p = Profili::default();
        p.imposta(
            None,
            "lab",
            Profilo {
                utente: "lab-user".into(),
                metodo: Metodo::Chiave,
                chiave: "C:\\chiavi\\lab.example.invalid".into(),
            },
        )
        .unwrap();
        p.salva(&file).unwrap();
        assert_eq!(Profili::carica(&file).unwrap(), p);
        // Un campo in piu' (ad esempio una password scritta a mano) rende il file non valido.
        fs::write(
            &file,
            r#"{"versione":1,"profili":{"x":{"utente":"lab-user","password":"segreto"}}}"#,
        )
        .unwrap();
        assert!(matches!(Profili::carica(&file), Err(ErroreProfili::Formato(_))));
        assert_eq!(Profili::carica(&dir.join("assente.json")).unwrap(), Profili::default());
        fs::remove_dir_all(&dir).unwrap();
    }
}
