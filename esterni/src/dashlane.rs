//! Dashlane tramite la sua CLI, `dcli` (<https://cli.dashlane.com>), provata con la 6.2652.
//!
//! - Mai gli appunti, che per `dcli password` sono l'uscita predefinita.
//! - La password si legge con `dcli read`, che stampa solo quel campo. La ricerca passa dal JSON,
//!   che contiene anche password, note e codici OTP: si tengono solo i campi di [`Voce`].
//! - Le chiavi SSH stanno in note sicure. L'elenco si filtra sul contenuto dentro `dcli`: escono solo le note
//!   con una chiave, e di quelle si tengono identificativo e titolo.
//! - `dcli` senza input non chiede nulla ed esce con errore: il motivo lo dice poi `dcli status`.

use std::env;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::Duration;

use osf_aggiornamento::Versione;
use osf_vault::Segreto;
use serde::Deserialize;
use serde::de::IgnoredAny;

use crate::chiave;
use crate::processo::{Esito, esegui};
use crate::{ErroreEsterno, Stato, VaultEsterno, Voce};

/// Caratteri minimi di una ricerca: con meno, `dcli` restituirebbe quasi tutto il vault.
pub const RICERCA_MINIMA: usize = 2;

/// Una volta l'ora `dcli` si sincronizza da solo, durante un comando qualsiasi.
const LIMITE: Duration = Duration::from_secs(30);
const LIMITE_SINCRONIZZA: Duration = Duration::from_secs(60);

#[cfg(windows)]
const NOMI: &[&str] = &["dcli.exe", "dcli-win-x64-signed.exe"];
#[cfg(not(windows))]
const NOMI: &[&str] = &["dcli"];

/// Un comando alla volta: `dcli` tiene i dati in un file solo.
pub(crate) static UNO: Mutex<()> = Mutex::new(());

pub struct Dashlane {
    programma: PathBuf,
    limite: Duration,
}

/// `dcli` nelle cartelle di `PATH`. Le voci relative si saltano: dipendono dalla cartella corrente.
pub fn trova() -> Option<PathBuf> {
    env::split_paths(&env::var_os("PATH")?)
        .filter(|c| c.is_absolute())
        .flat_map(|c| NOMI.iter().map(move |n| c.join(n)))
        .find(|f| f.is_file())
}

impl Dashlane {
    /// Usa il programma indicato, oppure quello trovato in `PATH`.
    pub fn new(programma: Option<PathBuf>) -> Result<Self, ErroreEsterno> {
        let programma = programma
            .or_else(trova)
            .filter(|p| p.is_absolute() && p.is_file())
            .ok_or(ErroreEsterno::Mancante)?;
        Ok(Self {
            programma,
            limite: LIMITE,
        })
    }

    pub fn con_limite(self, limite: Duration) -> Self {
        Self { limite, ..self }
    }

    pub fn programma(&self) -> &Path {
        &self.programma
    }

    /// La versione, per esempio `6.2652.0`. Non serve l'accesso.
    pub fn versione(&self) -> Result<Versione, ErroreEsterno> {
        let esito = self.dcli(&["--version"], self.limite)?;
        let testo = std::str::from_utf8(&esito.uscita).unwrap_or_default();
        testo.trim().parse().map_err(|_| ErroreEsterno::RispostaNonValida)
    }

    fn dcli(&self, argomenti: &[&str], limite: Duration) -> Result<Esito, ErroreEsterno> {
        let _uno = UNO.lock().unwrap_or_else(|e| e.into_inner());
        esegui(&self.programma, argomenti, limite)
    }

    /// Perche' un comando e' fallito; `altrimenti` se Dashlane e' aperto.
    fn motivo(&self, altrimenti: ErroreEsterno) -> ErroreEsterno {
        match self.stato() {
            Ok(Stato::Bloccato) => ErroreEsterno::Bloccato,
            Ok(Stato::SenzaAccesso) => ErroreEsterno::SenzaAccesso,
            Ok(Stato::Pronto) => altrimenti,
            Err(e) => e,
        }
    }
}

/// Un campo di testo; `dcli` puo' ometterlo o dargli un'altra forma.
#[derive(Deserialize)]
#[serde(untagged)]
enum Testo {
    Si(String),
    Altro(IgnoredAny),
}

/// I soli campi che servono: password, note e codici OTP si saltano senza copiarli.
#[derive(Deserialize)]
struct Credenziale {
    id: String,
    title: Option<Testo>,
    login: Option<Testo>,
    email: Option<Testo>,
    url: Option<Testo>,
}

/// Di una nota il contenuto si salta senza copiarlo.
#[derive(Deserialize)]
struct Nota {
    id: String,
    title: Option<Testo>,
}

fn testo(t: Option<Testo>) -> String {
    match t {
        Some(Testo::Si(s)) => s,
        _ => String::new(),
    }
}

/// In Dashlane il titolo e' facoltativo: al suo posto il sito, o l'utente. Del sito solo l'host,
/// perche' il titolo resta nel collegamento e un URL puo' contenere altro.
fn titolo(titolo: &str, url: &str, utente: &str) -> String {
    let sito = url.split_once("://").map_or(url, |(_, resto)| resto);
    let sito = sito.split(['/', '?', '#']).next().unwrap_or_default();
    let sito = sito.rsplit('@').next().unwrap_or_default();
    [titolo, sito, utente]
        .into_iter()
        .map(str::trim)
        .find(|t| !t.is_empty())
        .unwrap_or_default()
        .to_owned()
}

/// `11111111-1111-1111-1111-111111111111`, senza graffe.
fn uuid(s: &str) -> bool {
    s.len() == 36
        && s.bytes().enumerate().all(|(i, b)| match i {
            8 | 13 | 18 | 23 => b == b'-',
            _ => b.is_ascii_hexdigit(),
        })
}

impl VaultEsterno for Dashlane {
    fn stato(&self) -> Result<Stato, ErroreEsterno> {
        let esito = self.dcli(&["status"], self.limite)?;
        let testo = String::from_utf8_lossy(&esito.uscita);
        let dice = |riga: &str| testo.lines().any(|r| r.trim() == riga);
        match (dice("Logged in: Yes"), dice("Locked: No")) {
            (true, true) => Ok(Stato::Pronto),
            (true, false) if dice("Locked: Yes") => Ok(Stato::Bloccato),
            (false, _) if dice("Logged in: No") => Ok(Stato::SenzaAccesso),
            _ => Err(ErroreEsterno::RispostaNonValida),
        }
    }

    fn cerca(&self, cercato: &str) -> Result<Vec<Voce>, ErroreEsterno> {
        let cercato = cercato.trim();
        if cercato.chars().count() < RICERCA_MINIMA || cercato.contains(char::is_control) {
            return Err(ErroreEsterno::RicercaNonValida);
        }
        // Dopo `--` un testo che inizia con un trattino non e' un'opzione.
        let filtro = format!("url,title,login={cercato}");
        let esito = self.dcli(&["password", "--output", "json", "--", &filtro], self.limite)?;
        if !esito.riuscito {
            return Err(self.motivo(ErroreEsterno::Fallito));
        }
        let trovate: Vec<Credenziale> =
            serde_json::from_slice(&esito.uscita).map_err(|_| ErroreEsterno::RispostaNonValida)?;
        let mut voci: Vec<Voce> = trovate
            .into_iter()
            .map(|c| {
                let (login, email) = (testo(c.login), testo(c.email));
                let utente = if login.is_empty() { email } else { login };
                let url = testo(c.url);
                Voce {
                    id: c.id.trim_matches(['{', '}']).to_owned(),
                    titolo: titolo(&testo(c.title), &url, &utente),
                    utente,
                    url,
                }
            })
            .filter(|v| uuid(&v.id))
            .collect();
        voci.sort_by_cached_key(|v| (v.titolo.to_lowercase(), v.utente.to_lowercase()));
        Ok(voci)
    }

    fn password(&self, voce: &str) -> Result<Segreto, ErroreEsterno> {
        if !uuid(voce) {
            return Err(ErroreEsterno::VoceAssente);
        }
        let esito = self.dcli(&["read", &format!("dl://{voce}/password")], self.limite)?;
        if !esito.riuscito {
            return Err(self.motivo(ErroreEsterno::VoceAssente));
        }
        // `dcli` aggiunge un solo fine riga. Altri caratteri di controllo sono un avviso, non una
        // password: meglio non inviarli a un server.
        let riga = esito.uscita.strip_suffix(b"\n").unwrap_or(&esito.uscita);
        let riga = riga.strip_suffix(b"\r").unwrap_or(riga);
        match std::str::from_utf8(riga) {
            Ok(p) if !p.is_empty() && !p.contains(char::is_control) => Ok(Segreto::new(p)),
            _ => Err(ErroreEsterno::RispostaNonValida),
        }
    }

    fn note_con_chiave(&self) -> Result<Vec<Voce>, ErroreEsterno> {
        let filtri = chiave::SEGNI.map(|s| format!("content={s}"));
        let mut argomenti = vec!["note", "--output", "json", "--"];
        argomenti.extend(filtri.iter().map(String::as_str));
        let esito = self.dcli(&argomenti, self.limite)?;
        if !esito.riuscito {
            return Err(self.motivo(ErroreEsterno::Fallito));
        }
        let trovate: Vec<Nota> = serde_json::from_slice(&esito.uscita).map_err(|_| ErroreEsterno::RispostaNonValida)?;
        let mut note: Vec<Voce> = trovate
            .into_iter()
            .map(|n| Voce {
                id: n.id.trim_matches(['{', '}']).to_owned(),
                titolo: testo(n.title).trim().to_owned(),
                utente: String::new(),
                url: String::new(),
            })
            .filter(|v| uuid(&v.id))
            .collect();
        note.sort_by_cached_key(|v| v.titolo.to_lowercase());
        Ok(note)
    }

    fn chiave(&self, nota: &str) -> Result<Segreto, ErroreEsterno> {
        if !uuid(nota) {
            return Err(ErroreEsterno::NotaAssente);
        }
        let esito = self.dcli(&["read", &format!("dl://{nota}/content")], self.limite)?;
        if !esito.riuscito {
            return Err(self.motivo(ErroreEsterno::NotaAssente));
        }
        std::str::from_utf8(&esito.uscita)
            .ok()
            .and_then(chiave::estrai)
            .ok_or(ErroreEsterno::SenzaChiave)
    }

    fn sincronizza(&self) -> Result<(), ErroreEsterno> {
        let esito = self.dcli(&["sync"], self.limite.max(LIMITE_SINCRONIZZA))?;
        if esito.riuscito {
            Ok(())
        } else {
            Err(self.motivo(ErroreEsterno::Fallito))
        }
    }
}
