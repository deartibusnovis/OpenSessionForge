//! Quick Commands (R07): insiemi di comandi pronti, con un nome a cui rimanda la proprieta'
//! [`Proprieta::QuickCommands`] di cartelle e sessioni. Stanno in `quick_commands.json` accanto all'archivio.
//!
//! Il testo e' in chiaro: non e' un posto per password.

use std::collections::{BTreeMap, BTreeSet};
use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::albero::{Albero, Proprieta, Tipo, Valore};
use crate::dati::NOME_MAX;

pub const VERSIONE: u32 = 1;

/// Lunghezza massima del testo di un comando, in caratteri.
pub const TESTO_MAX: usize = 20_000;

/// A quali schede va un comando, a partire da quella attiva.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum InviaA {
    #[default]
    Attiva,
    Gruppo,
    Colore,
    Area,
}

impl InviaA {
    pub fn nome(self) -> &'static str {
        match self {
            Self::Attiva => "attiva",
            Self::Gruppo => "gruppo",
            Self::Colore => "colore",
            Self::Area => "area",
        }
    }

    pub fn da_nome(nome: &str) -> Option<Self> {
        [Self::Attiva, Self::Gruppo, Self::Colore, Self::Area]
            .into_iter()
            .find(|i| i.nome() == nome)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Comando {
    pub nome: String,
    /// Anche su piu' righe, separate da `\n`.
    pub testo: String,
    pub invia_a: InviaA,
    /// Preme Invio dopo l'ultima riga.
    pub invio: bool,
    /// Chiede conferma ogni volta.
    pub conferma: bool,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct FileInsiemi {
    versione: u32,
    insiemi: BTreeMap<String, Vec<Comando>>,
}

/// Insiemi per nome (ordinati); i comandi restano nell'ordine scelto dall'utente.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Insiemi {
    pub voci: BTreeMap<String, Vec<Comando>>,
}

/// Un insieme come lo lascia la finestra di modifica. `vecchio`: il nome che aveva, `None` se e' nuovo.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InsiemeModificato {
    pub vecchio: Option<String>,
    pub nome: String,
    pub comandi: Vec<Comando>,
}

#[derive(Debug)]
pub enum ErroreInsiemi {
    Io(io::Error),
    Formato(String),
    VersioneNonSupportata(u32),
    /// Con il motivo da mostrare all'utente.
    NonValido(String),
}

impl fmt::Display for ErroreInsiemi {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io(e) => write!(f, "quick commands: {e}"),
            Self::Formato(e) => write!(f, "quick commands non leggibili: {e}"),
            Self::VersioneNonSupportata(v) => write!(f, "quick commands in formato {v}, supportato fino a {VERSIONE}"),
            Self::NonValido(m) => write!(f, "{m}"),
        }
    }
}

impl std::error::Error for ErroreInsiemi {}

impl From<io::Error> for ErroreInsiemi {
    fn from(e: io::Error) -> Self {
        Self::Io(e)
    }
}

/// `quick_commands.json` nella stessa cartella dell'archivio.
pub fn percorso_accanto(archivio: &Path) -> PathBuf {
    archivio.with_file_name("quick_commands.json")
}

fn nome_valido(n: &str) -> bool {
    !n.is_empty() && n.trim() == n && n.chars().count() <= NOME_MAX && !n.chars().any(char::is_control)
}

pub(crate) fn controlla(insieme: &str, c: &Comando) -> Result<(), String> {
    if !nome_valido(&c.nome) {
        return Err(format!(
            "In «{insieme}» un comando ha un nome non valido: servono da 1 a {NOME_MAX} caratteri."
        ));
    }
    let dove = format!("Il comando «{}» di «{insieme}»", c.nome);
    if c.testo.trim().is_empty() {
        return Err(format!("{dove} non ha un testo da inviare."));
    }
    if c.testo.chars().count() > TESTO_MAX {
        return Err(format!("{dove} supera {TESTO_MAX} caratteri."));
    }
    // Un Esc nascosto nel testo potrebbe comandare il terminale o il programma aperto.
    if c.testo.chars().any(|x| x.is_control() && x != '\n' && x != '\t') {
        return Err(format!("{dove} contiene caratteri di controllo non ammessi."));
    }
    Ok(())
}

impl Insiemi {
    /// Carica gli insiemi; un file assente vale come nessun insieme.
    pub fn carica(file: &Path) -> Result<Self, ErroreInsiemi> {
        let dati = match fs::read(file) {
            Ok(d) => d,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Self::default()),
            Err(e) => return Err(e.into()),
        };
        let f: FileInsiemi = serde_json::from_slice(&dati).map_err(|e| ErroreInsiemi::Formato(e.to_string()))?;
        if f.versione > VERSIONE {
            return Err(ErroreInsiemi::VersioneNonSupportata(f.versione));
        }
        Ok(Self { voci: f.insiemi })
    }

    pub fn salva(&self, file: &Path) -> Result<(), ErroreInsiemi> {
        let f = FileInsiemi {
            versione: VERSIONE,
            insiemi: self.voci.clone(),
        };
        let json = serde_json::to_vec_pretty(&f).map_err(|e| ErroreInsiemi::Formato(e.to_string()))?;
        if let Some(cartella) = file.parent() {
            fs::create_dir_all(cartella)?;
        }
        let temporaneo = file.with_extension("json.tmp");
        fs::write(&temporaneo, json)?;
        fs::rename(&temporaneo, file)?;
        Ok(())
    }

    /// Gli insiemi dopo le modifiche, e i nomi cambiati (dal vecchio al nuovo) da riportare nell'albero.
    /// Un insieme che non compare in `nuovi` si elimina, ma non se l'albero lo usa.
    pub fn modifica(
        &self,
        nuovi: Vec<InsiemeModificato>,
        albero: &Albero,
    ) -> Result<(Self, BTreeMap<String, String>), ErroreInsiemi> {
        let non_valido = |m: String| Err(ErroreInsiemi::NonValido(m));
        let mut dopo = Self::default();
        let mut rinominati = BTreeMap::new();
        let mut rimasti = BTreeSet::new();
        for n in nuovi {
            let nome = n.nome.trim().to_owned();
            if !nome_valido(&nome) {
                return non_valido(format!("Il nome di un insieme può avere da 1 a {NOME_MAX} caratteri."));
            }
            for c in &n.comandi {
                if let Err(m) = controlla(&nome, c) {
                    return non_valido(m);
                }
            }
            if let Some(v) = n.vecchio {
                if v != nome {
                    rinominati.insert(v.clone(), nome.clone());
                }
                rimasti.insert(v);
            }
            if dopo.voci.insert(nome.clone(), n.comandi).is_some() {
                return non_valido(format!("Ci sono due insiemi con il nome «{nome}»."));
            }
        }
        let uso = usati(albero);
        for tolto in self.voci.keys().filter(|v| !rimasti.contains(*v)) {
            if let Some(dove) = uso.get(tolto).and_then(|d| d.first()) {
                return non_valido(format!(
                    "L'insieme «{tolto}» è impostato su {dove}: scegline un altro lì prima di eliminarlo."
                ));
            }
        }
        Ok((dopo, rinominati))
    }
}

/// Percorsi delle cartelle e sessioni su cui ogni insieme e' impostato (non ereditato).
pub fn usati(albero: &Albero) -> BTreeMap<String, Vec<String>> {
    let mut uso: BTreeMap<String, Vec<String>> = BTreeMap::new();
    for n in albero.nodi() {
        if let crate::Impostazione::Fissa(Valore::Testo(t)) = n.impostazione(Proprieta::QuickCommands)
            && let Ok(p) = albero.percorso(&n.id)
        {
            uso.entry(t.clone()).or_default().push(p);
        }
    }
    uso.values_mut().for_each(|p| p.sort());
    uso
}

/// Quante sessioni usano ogni insieme, ereditato o proprio.
pub fn sessioni(albero: &Albero) -> BTreeMap<String, u32> {
    let mut conta = BTreeMap::new();
    for n in albero.nodi().filter(|n| n.tipo != Tipo::Cartella) {
        if let Ok(r) = albero.risolvi(&n.id, Proprieta::QuickCommands)
            && let Some(Valore::Testo(t)) = r.valore
        {
            *conta.entry(t).or_default() += 1;
        }
    }
    conta
}
