//! Profili di autenticazione riusabili (come gli AuthProfile di Xshell).
//!
//! Un profilo ha nome, utente, metodo e percorso della chiave privata. Si sceglie per cartella o
//! sessione con la proprieta' ereditabile `Profilo` (R02), che ne contiene il nome.
//! Regola di sicurezza: un profilo non contiene segreti. Password e passphrase si chiedono alla
//! connessione o stanno nel vault (R04), legate all'identificativo del profilo; il formato rifiuta campi sconosciuti, cosi' un
//! file modificato a mano non puo' far passare una password.
//! I profili si salvano in `profili.json` accanto all'archivio, con scrittura atomica.

use std::collections::BTreeMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::albero::{Albero, Proprieta, Tipo, Valore};
use crate::xsh;

/// Versione del formato del file: la 2 aggiunge gli identificativi, la 3 il metodo «agente», la 4
/// «dashlane». Si scrive la piu' bassa che basta, cosi' chi non usa quelle funzioni puo' tornare a una versione precedente.
pub const VERSIONE: u32 = 4;

/// Metodo di autenticazione proposto alla connessione.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Metodo {
    #[default]
    Password,
    Chiave,
    Interattiva,
    /// Chiave custodita da un agente SSH.
    Agente,
    /// Chiave in una nota sicura di Dashlane, letta a ogni connessione.
    Dashlane,
}

impl Metodo {
    pub fn nome(self) -> &'static str {
        match self {
            Self::Password => "password",
            Self::Chiave => "chiave",
            Self::Interattiva => "interattiva",
            Self::Agente => "agente",
            Self::Dashlane => "dashlane",
        }
    }

    pub fn da_nome(nome: &str) -> Option<Self> {
        match nome {
            "password" => Some(Self::Password),
            "chiave" => Some(Self::Chiave),
            "interattiva" => Some(Self::Interattiva),
            "agente" => Some(Self::Agente),
            "dashlane" => Some(Self::Dashlane),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Profilo {
    /// Identificativo casuale che lega il profilo ai suoi segreti nel vault: resta lo stesso se il
    /// profilo cambia nome. Vuoto finche' non serve, vedi [`Profili::identifica`].
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub id: String,
    /// Utente; per RDP anche `DOMINIO\utente`. Vuoto = chiesto alla connessione.
    #[serde(default)]
    pub utente: String,
    #[serde(default)]
    pub metodo: Metodo,
    /// Percorso del file della chiave privata (solo il percorso, mai il contenuto). Con il metodo
    /// `Agente`, l'impronta `SHA256:...` della chiave da usare. Con `Dashlane`, l'identificativo della
    /// nota, uno spazio e il suo titolo.
    #[serde(default)]
    pub chiave: String,
}

impl Profilo {
    /// Profilo di cui si conosce solo il nome: non dice nulla nemmeno sul metodo.
    pub fn vuoto(&self) -> bool {
        self.uguale(&Self::default())
    }

    /// Stesso contenuto, senza guardare l'identificativo.
    fn uguale(&self, altro: &Self) -> bool {
        (&self.utente, self.metodo, &self.chiave) == (&altro.utente, altro.metodo, &altro.chiave)
    }

    /// Cosa resta da compilare (vuoto se completo). Per RDP conta solo l'utente.
    pub fn manca(&self, ssh: bool) -> &'static str {
        let senza_chiave = ssh && self.chiave.is_empty();
        match (self.utente.is_empty(), self.metodo) {
            (true, Metodo::Chiave) if senza_chiave => "l'utente e il file della chiave",
            (true, Metodo::Agente) if senza_chiave => "l'utente e la chiave dell'agente",
            (true, Metodo::Dashlane) if senza_chiave => "l'utente e la nota di Dashlane",
            (true, _) => "l'utente",
            (false, Metodo::Chiave) if senza_chiave => "il file della chiave",
            (false, Metodo::Agente) if senza_chiave => "la chiave dell'agente",
            (false, Metodo::Dashlane) if senza_chiave => "la nota di Dashlane",
            (false, _) => "",
        }
    }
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

    /// La versione piu' bassa del formato che contiene questi profili.
    pub fn versione_minima(&self) -> u32 {
        if self.voci.values().any(|p| p.metodo == Metodo::Dashlane) {
            4
        } else if self.voci.values().any(|p| p.metodo == Metodo::Agente) {
            3
        } else if self.voci.values().any(|p| !p.id.is_empty()) {
            2
        } else {
            1
        }
    }

    pub fn salva(&self, file: &Path) -> Result<(), ErroreProfili> {
        let f = FileProfili {
            versione: self.versione_minima(),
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
    /// L'identificativo resta quello che il profilo aveva gia'.
    pub fn imposta(&mut self, vecchio: Option<&str>, nome: &str, mut p: Profilo) -> Result<(), ErroreProfili> {
        let nome = nome.trim();
        if nome.is_empty() {
            return Err(ErroreProfili::NomeNonValido);
        }
        if vecchio != Some(nome) && self.voci.contains_key(nome) {
            return Err(ErroreProfili::Esiste(nome.to_owned()));
        }
        if let Some(v) = vecchio {
            let prima = self
                .voci
                .remove(v)
                .ok_or_else(|| ErroreProfili::Inesistente(v.to_owned()))?;
            p.id = prima.id;
        }
        self.voci.insert(nome.to_owned(), p);
        Ok(())
    }

    /// Identificativo del profilo, creato se manca. Con `true` il file va salvato.
    pub fn identifica(&mut self, nome: &str) -> Result<(String, bool), ErroreProfili> {
        let p = self
            .voci
            .get_mut(nome)
            .ok_or_else(|| ErroreProfili::Inesistente(nome.to_owned()))?;
        let nuovo = p.id.is_empty();
        if nuovo {
            p.id = crate::passi::id_casuale().map_err(ErroreProfili::Io)?;
        }
        Ok((p.id.clone(), nuovo))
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

/// Vero se il valore di USERNAME non e' testo in chiaro ma un blob cifrato di Xshell (base64 di
/// una lunghezza da testo cifrato). Riconosciuto solo per struttura: non viene mai decifrato, e
/// non deve mai finire nel campo utente. Un nome utente in chiaro e' corto o contiene caratteri
/// fuori dall'alfabeto base64, quindi non corrisponde.
pub fn utente_cifrato(v: &str) -> bool {
    let v = v.trim();
    if v.len() < 24 || !v.len().is_multiple_of(4) {
        return false;
    }
    let corpo = v.trim_end_matches('=');
    let pad = v.len() - corpo.len();
    if pad > 2
        || !corpo
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'+' || b == b'/')
    {
        return false;
    }
    // Lunghezza decodificata: oltre i 24 byte non e' un nome utente ma dati cifrati.
    v.len() / 4 * 3 - pad >= 24
}

/// Profili letti dai file `.xcrf` di Xshell 8 (`Common\Credential`), senza segreti.
#[derive(Debug, Default)]
pub struct ImportXshell {
    pub profili: BTreeMap<String, Profilo>,
    /// Una riga per profilo con dati da completare o non leggibile.
    pub note: Vec<String>,
}

/// Cartella `Common/Credential` di Xshell 8, cercata risalendo dalla cartella delle sessioni
/// importate (`8/Xshell/Sessions` -> `8/Common/Credential`).
pub fn cartella_credenziali(sorgente: &Path) -> Option<PathBuf> {
    sorgente
        .ancestors()
        .take(6)
        .map(|c| c.join("Common").join("Credential"))
        .find(|c| c.is_dir())
        .or_else(|| contiene_profili(sorgente).then(|| sorgente.to_owned()))
}

fn contiene_profili(cartella: &Path) -> bool {
    fs::read_dir(cartella).is_ok_and(|mut voci| {
        voci.any(|e| e.is_ok_and(|e| e.path().extension().is_some_and(|x| x.eq_ignore_ascii_case("xcrf"))))
    })
}

/// Legge i profili di autenticazione di Xshell. Della sezione `SECTION` usa solo USERNAME,
/// METHOD e USERKEY: PASSWORD e gli altri valori non escono da questa funzione.
pub fn importa_xshell(cartella: &Path) -> io::Result<ImportXshell> {
    let mut out = ImportXshell::default();
    let mut file: Vec<PathBuf> = fs::read_dir(cartella)?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| p.extension().is_some_and(|e| e.eq_ignore_ascii_case("xcrf")))
        .collect();
    file.sort();
    for f in file {
        let Some(nome) = f.file_stem().map(|n| n.to_string_lossy().into_owned()) else {
            continue;
        };
        let doc = match fs::read(&f)
            .map_err(|e| e.to_string())
            .and_then(|b| xsh::leggi(&b).map_err(|e| format!("{e:?}")))
        {
            Ok(d) => d,
            Err(e) => {
                out.note.push(format!("profilo {nome}: non leggibile ({e})"));
                continue;
            }
        };
        let valore = |k: &str| doc.valore("SECTION", k).unwrap_or("").trim().to_owned();
        let metodo = match valore("METHOD").as_str() {
            "Password" => Metodo::Password,
            "Public Key" => Metodo::Chiave,
            "Keyboard Interactive" => Metodo::Interattiva,
            altro => {
                out.note
                    .push(format!("profilo {nome}: metodo {altro} non supportato, uso password"));
                Metodo::Password
            }
        };
        let chiave_xshell = valore("USERKEY");
        if metodo == Metodo::Chiave && !chiave_xshell.is_empty() {
            out.note.push(format!(
                "profilo {nome}: la chiave {chiave_xshell} e' nel gestore chiavi di Xshell, esportala in formato OpenSSH e indica il file"
            ));
        }
        let grezzo = valore("USERNAME");
        let utente = if utente_cifrato(&grezzo) {
            out.note.push(format!(
                "profilo {nome}: nome utente cifrato da Xshell, lascialo da compilare a mano"
            ));
            String::new()
        } else {
            grezzo
        };
        out.profili.insert(
            nome,
            Profilo {
                utente,
                metodo,
                ..Profilo::default()
            },
        );
    }
    Ok(out)
}

impl Profili {
    /// Svuota l'utente dei profili il cui valore importato era un blob cifrato (bug di un import
    /// precedente). Un utente scritto a mano e' in chiaro, quindi non viene toccato. Restituisce
    /// i nomi ripuliti.
    pub fn pulisci_utenti_cifrati(&mut self) -> Vec<String> {
        let mut puliti = Vec::new();
        for (nome, p) in &mut self.voci {
            if utente_cifrato(&p.utente) {
                p.utente.clear();
                puliti.push(nome.clone());
            }
        }
        puliti
    }

    /// Aggiunge i profili importati. Un profilo gia' compilato nell'app (utente non vuoto)
    /// non viene toccato. Restituisce i nomi aggiunti o completati.
    pub fn unisci(&mut self, importati: &BTreeMap<String, Profilo>) -> Vec<String> {
        let mut cambiati = Vec::new();
        for (nome, p) in importati {
            let compilato = self.voci.get(nome).is_some_and(|v| !v.utente.is_empty());
            if !compilato && !self.voci.get(nome).is_some_and(|v| v.uguale(p)) {
                let id = self.voci.get(nome).map(|v| v.id.clone()).unwrap_or_default();
                self.voci.insert(nome.clone(), Profilo { id, ..p.clone() });
                cambiati.push(nome.clone());
            }
        }
        cambiati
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
    fn identificativo_stabile() {
        let mut p = Profili::default();
        p.imposta(None, "P", Profilo::default()).unwrap();
        let (id, nuovo) = p.identifica("P").unwrap();
        assert!(nuovo && id.len() == 32);
        assert!(p.voci["P"].vuoto(), "l'identificativo non compila il profilo");
        // Modifica, rinomina e import non lo cambiano.
        p.imposta(Some("P"), "R", Profilo::default()).unwrap();
        let importati = BTreeMap::from([(
            "R".to_owned(),
            Profilo {
                utente: "lab-user".into(),
                ..Profilo::default()
            },
        )]);
        assert_eq!(p.unisci(&importati), vec!["R"]);
        assert_eq!(p.identifica("R").unwrap(), (id.clone(), false));
        // Un profilo nuovo con il nome di prima e' un altro profilo.
        p.imposta(None, "P", Profilo::default()).unwrap();
        assert_ne!(p.identifica("P").unwrap().0, id);
        assert!(p.identifica("assente").is_err());
    }

    #[test]
    fn import_xshell_laboratorio() {
        let sessioni = Path::new(env!("CARGO_MANIFEST_DIR")).join("../lab/xshell8-sintetico/Sessions");
        let cartella = cartella_credenziali(&sessioni).expect("Common/Credential del laboratorio");
        let imp = importa_xshell(&cartella).unwrap();
        let p = &imp.profili["P"];
        assert_eq!(p.utente, "lab-user");
        assert_eq!(p.metodo, Metodo::Password);
        assert_eq!(imp.profili["Q"].metodo, Metodo::Chiave);
        assert!(imp.note.iter().any(|n| n.contains("lab-chiave")), "{:?}", imp.note);
        // Un USERNAME cifrato non entra nel campo utente e il profilo resta da compilare.
        assert_eq!(imp.profili["Cifrato"].utente, "");
        assert_eq!(imp.profili["Cifrato"].manca(true), "l'utente");
        assert!(imp.profili["Cifrato"].vuoto());
        let chiave = Profilo {
            metodo: Metodo::Chiave,
            ..Profilo::default()
        };
        assert!(!chiave.vuoto());
        assert_eq!(
            (chiave.manca(true), chiave.manca(false)),
            ("l'utente e il file della chiave", "l'utente")
        );
        assert!(
            imp.note.iter().any(|n| n.contains("Cifrato") && n.contains("cifrato")),
            "{:?}",
            imp.note
        );
        // La password sintetica marcata non compare da nessuna parte.
        assert!(!format!("{imp:?}").contains("SEGRETO-SINTETICO"));

        let mut profili = Profili::default();
        profili
            .imposta(
                None,
                "Q",
                Profilo {
                    utente: "scelto-a-mano".into(),
                    ..Profilo::default()
                },
            )
            .unwrap();
        assert_eq!(profili.unisci(&imp.profili), vec!["Cifrato", "P"]);
        assert_eq!(profili.voci["Q"].utente, "scelto-a-mano");
        assert!(profili.unisci(&imp.profili).is_empty());
    }

    #[test]
    fn riconosce_e_pulisce_utente_cifrato() {
        assert!(!utente_cifrato(""));
        assert!(!utente_cifrato("root"));
        assert!(!utente_cifrato("ansible-user"));
        assert!(!utente_cifrato("DOMINIO\\amministratore"));
        // base64 lungo (36 byte) = blob cifrato.
        let blob = "QUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUE=";
        assert!(utente_cifrato(blob));
        let mut p = Profili::default();
        p.voci.insert(
            "a".into(),
            Profilo {
                utente: blob.into(),
                ..Profilo::default()
            },
        );
        p.voci.insert(
            "b".into(),
            Profilo {
                utente: "root".into(),
                ..Profilo::default()
            },
        );
        assert_eq!(p.pulisci_utenti_cifrati(), vec!["a"]);
        assert_eq!(p.voci["a"].utente, "");
        assert_eq!(p.voci["b"].utente, "root");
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
                ..Profilo::default()
            },
        )
        .unwrap();
        p.salva(&file).unwrap();
        assert_eq!(Profili::carica(&file).unwrap(), p);
        // Senza identificativi il file resta leggibile dalle versioni precedenti.
        assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 1"));
        p.identifica("lab").unwrap();
        p.salva(&file).unwrap();
        assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 2"));
        assert_eq!(Profili::carica(&file).unwrap(), p);
        // Con l'agente si ricorda solo l'impronta della chiave, in un formato suo.
        let mut agente = Profilo {
            utente: "lab-user".into(),
            metodo: Metodo::Agente,
            ..Profilo::default()
        };
        assert_eq!((agente.manca(true), agente.manca(false)), ("la chiave dell'agente", ""));
        agente.chiave = "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA".into();
        assert_eq!(agente.manca(true), "");
        p.imposta(None, "agente", agente).unwrap();
        p.salva(&file).unwrap();
        assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 3"));
        assert_eq!(Profili::carica(&file).unwrap(), p);
        // Con Dashlane si ricorda solo quale nota leggere.
        let mut nota = Profilo {
            metodo: Metodo::Dashlane,
            ..Profilo::default()
        };
        assert_eq!(
            (nota.manca(true), nota.manca(false)),
            ("l'utente e la nota di Dashlane", "l'utente")
        );
        nota.utente = "lab-user".into();
        assert_eq!((nota.manca(true), nota.manca(false)), ("la nota di Dashlane", ""));
        nota.chiave = "11111111-1111-1111-1111-11111111111a chiave di laboratorio".into();
        assert_eq!(nota.manca(true), "");
        p.imposta(None, "nota", nota).unwrap();
        p.salva(&file).unwrap();
        assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 4"));
        assert_eq!(Profili::carica(&file).unwrap(), p);
        p.voci.remove("nota");
        p.salva(&file).unwrap();
        assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 3"));
        p.voci.remove("agente");
        p.salva(&file).unwrap();
        assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 2"));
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
