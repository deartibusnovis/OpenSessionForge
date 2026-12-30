//! Sostituzione dell'app con la versione scaricata, con ritorno automatico a quella di prima.
//!
//! Un programma aperto non puo' sostituire la propria cartella su Windows, quindi il lavoro e'
//! diviso: l'app prepara la versione nuova in una cartella accanto alla sua e avvia
//! `osf-aggiorna`; questo aspetta che l'app si chiuda, copia i dati dell'utente, scambia le
//! cartelle con due rinomine e avvia la versione nuova. Se quella non conferma di essere partita,
//! rimette app e dati com'erano e riavvia la versione di prima.
//!
//! Con l'app in `X`:
//! - `X-aggiornamento`: cartella di lavoro (versione nuova, copia di `osf-aggiorna`, esito);
//! - `X-precedente`: la versione di prima, tenuta fino all'aggiornamento successivo.

use std::collections::BTreeSet;
use std::ffi::OsString;
use std::fs;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::thread::sleep;
use std::time::{Duration, Instant};

/// Elenco di cio' che sta nella cartella dell'app, scritto da `rilascio.ps1`, una voce per riga.
pub const CONTENUTO: &str = "contenuto.txt";
/// File che l'app scrive quando e' partita davvero; il percorso arriva in questa variabile.
pub const VARIABILE_CONFERMA: &str = "OSF_CONFERMA";
/// Quante copie dei dati tenere.
const COPIE: usize = 3;
/// Quanto insistere se un file e' ancora occupato (antivirus, chiusura lenta).
const OCCUPATO: Duration = Duration::from_secs(30);

/// Dove si trova l'app e cosa serve per sostituirla.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Installazione {
    /// Cartella dell'app.
    pub app: PathBuf,
    /// Nome dell'eseguibile dell'app.
    pub eseguibile: String,
    /// Nome dell'eseguibile di `osf-aggiorna`.
    pub aggiornatore: String,
}

impl Installazione {
    /// L'app in esecuzione.
    pub fn corrente() -> io::Result<Self> {
        let exe = std::env::current_exe()?;
        let nome = |p: Option<&std::ffi::OsStr>| p.map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
        Ok(Self {
            app: exe.parent().map(Path::to_path_buf).unwrap_or_default(),
            eseguibile: nome(exe.file_name()),
            aggiornatore: format!("osf-aggiorna{}", std::env::consts::EXE_SUFFIX),
        })
    }

    fn accanto(&self, coda: &str) -> PathBuf {
        let mut nome = self.app.file_name().map(OsString::from).unwrap_or_default();
        nome.push(coda);
        self.app.with_file_name(nome)
    }

    pub fn lavoro(&self) -> PathBuf {
        self.accanto("-aggiornamento")
    }

    pub fn precedente(&self) -> PathBuf {
        self.accanto("-precedente")
    }

    fn nuova(&self) -> PathBuf {
        self.lavoro().join("nuova")
    }

    fn esito(&self) -> PathBuf {
        self.lavoro().join("esito.txt")
    }

    /// La cartella si puo' scambiare? Deve venire dallo zip e contenere solo l'app: i file
    /// dell'utente finiti li' dentro sparirebbero con la versione vecchia.
    pub fn controlla(&self) -> Result<(), String> {
        if self.app.parent().is_none() {
            return Err("l'app sta nella radice del disco: spostala in una cartella sua".into());
        }
        let previsto = contenuto(&self.app)
            .ok_or("questa copia dell'app non viene da uno zip di rilascio e non si aggiorna da sola")?;
        for voce in fs::read_dir(&self.app).map_err(|e| e.to_string())? {
            let nome = voce
                .map_err(|e| e.to_string())?
                .file_name()
                .to_string_lossy()
                .into_owned();
            let sistema = ["desktop.ini", "thumbs.db"].contains(&nome.to_lowercase().as_str());
            if !previsto.contains(&nome) && !sistema {
                return Err(format!(
                    "nella cartella dell'app c'è un file che non è suo, «{nome}»: spostalo e riprova"
                ));
            }
        }
        Ok(())
    }

    /// Estrae la versione nuova nella cartella di lavoro. L'app in uso non viene toccata.
    pub fn prepara(&self, zip: &[u8]) -> Result<(), String> {
        self.controlla()?;
        let lavoro = self.lavoro();
        elimina(&lavoro).map_err(|e| format!("un aggiornamento precedente è ancora in corso ({e})"))?;
        let esito = fs::create_dir(&lavoro)
            .map_err(|e| format!("non si può scrivere accanto alla cartella dell'app: {e}"))
            .and_then(|()| crate::estrai(zip, &self.nuova()))
            .and_then(|()| {
                let nuova = self.nuova();
                let elenco = contenuto(&nuova).unwrap_or_default();
                let completa = elenco.iter().all(|n| nuova.join(n).exists())
                    && [&self.eseguibile, &self.aggiornatore]
                        .iter()
                        .all(|n| elenco.contains(*n));
                if !completa {
                    return Err("nello zip mancano dei file".into());
                }
                // La copia che lavora sta fuori dalle cartelle da rinominare.
                fs::copy(nuova.join(&self.aggiornatore), lavoro.join(&self.aggiornatore))
                    .map(drop)
                    .map_err(|e| e.to_string())
            });
        if esito.is_err() {
            let _ = elimina(&lavoro);
        }
        esito
    }

    /// Avvia `osf-aggiorna`, che resta in attesa. L'app tiene il valore restituito e si chiude: la
    /// fine del processo chiude il canale, ed e' il segnale per procedere.
    pub fn avvia(&self, dati: &Path, versione: &str) -> Result<ChildStdin, String> {
        let lavoro = self.lavoro();
        let mut figlio = Command::new(lavoro.join(&self.aggiornatore))
            .args([
                self.app.as_os_str(),
                self.eseguibile.as_ref(),
                dati.as_os_str(),
                versione.as_ref(),
            ])
            .current_dir(&lavoro) // non quella dell'app: una cartella in uso non si rinomina
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("l'aggiornamento non parte: {e}"))?;
        figlio.stdin.take().ok_or_else(|| "l'aggiornamento non parte".into())
    }

    /// All'avvio dell'app: conferma di essere partita, oppure ripulisce dopo un aggiornamento gia'
    /// concluso. Restituisce il motivo se l'ultimo aggiornamento e' stato annullato.
    pub fn avviata(&self) -> Option<String> {
        if let Some(file) = std::env::var_os(VARIABILE_CONFERMA) {
            let _ = fs::write(file, "ok");
            return None;
        }
        let motivo = fs::read_to_string(self.esito()).ok();
        // Solo dopo un esito: senza, `osf-aggiorna` potrebbe essere ancora al lavoro.
        if motivo.is_some() || !self.lavoro().join(&self.aggiornatore).exists() {
            let _ = elimina(&self.lavoro());
        }
        motivo.filter(|m| !m.is_empty())
    }

    /// Il lavoro di `osf-aggiorna`, dopo che l'app si e' chiusa. In ogni caso alla fine c'e' una
    /// versione avviata.
    pub fn sostituisci(&self, dati: &Path, versione: &str, attesa: Duration) -> Result<(), String> {
        let esito = self.prova_a_sostituire(dati, versione, attesa);
        let testo = esito.as_ref().err().cloned().unwrap_or_default();
        let _ = fs::write(self.esito(), testo);
        if esito.is_err() {
            // Se le rinomine sono fallite a meta', la versione di prima parte da dove si trova.
            let cartella = if self.app.join(&self.eseguibile).exists() {
                self.app.clone()
            } else {
                self.precedente()
            };
            let _ = self.lancia(&cartella, None);
        }
        esito
    }

    fn prova_a_sostituire(&self, dati: &Path, versione: &str, attesa: Duration) -> Result<(), String> {
        let precedente = self.precedente();
        // Si elimina solo una cartella che e' davvero una vecchia versione dell'app.
        if precedente.exists() && contenuto(&precedente).is_none() {
            return Err(format!(
                "la cartella {} non è dell'app: spostala e riprova",
                precedente.display()
            ));
        }
        let copia = dati.join("copie").join(format!("prima-di-{versione}"));
        copia_dati(dati, &copia).map_err(|e| format!("la copia dei dati non è riuscita: {e}"))?;

        insisti(|| elimina(&precedente))
            .map_err(|e| format!("la versione precedente è ancora aperta, chiudila e riprova: {e}"))?;
        insisti(|| fs::rename(&self.app, &precedente))
            .map_err(|e| format!("la cartella dell'app è in uso, chiudi le altre finestre e riprova: {e}"))?;
        if let Err(e) = insisti(|| fs::rename(self.nuova(), &self.app)) {
            let _ = insisti(|| fs::rename(&precedente, &self.app));
            return Err(format!("la versione nuova non si può mettere al suo posto: {e}"));
        }

        let conferma = self.lavoro().join("conferma");
        let motivo = match self.lancia(&self.app, Some(&conferma)) {
            Ok(figlio) => match aspetta_conferma(figlio, &conferma, attesa) {
                None => {
                    sfoltisci(&dati.join("copie"));
                    return Ok(());
                }
                Some(motivo) => motivo,
            },
            Err(e) => format!("non parte: {e}"),
        };
        insisti(|| fs::rename(&self.app, self.lavoro().join("scartata")))
            .and_then(|()| insisti(|| fs::rename(&precedente, &self.app)))
            .and_then(|()| copia_cartella(&copia, dati))
            .map_err(|e| format!("la {versione} {motivo}, e il ripristino non è completo: {e}"))?;
        Err(format!("la {versione} {motivo}. È tornata la versione di prima"))
    }

    fn lancia(&self, cartella: &Path, conferma: Option<&Path>) -> io::Result<Child> {
        let mut comando = Command::new(cartella.join(&self.eseguibile));
        comando
            .current_dir(cartella)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        match conferma {
            Some(file) => comando.env(VARIABILE_CONFERMA, file),
            None => comando.env_remove(VARIABILE_CONFERMA),
        };
        comando.spawn()
    }
}

/// `None` se la versione nuova e' partita, altrimenti cosa non ha funzionato.
fn aspetta_conferma(mut figlio: Child, conferma: &Path, attesa: Duration) -> Option<String> {
    let inizio = Instant::now();
    while inizio.elapsed() < attesa {
        let uscita = figlio.try_wait();
        // La conferma si guarda per ultima: puo' arrivare un istante prima della chiusura.
        if conferma.exists() {
            return None;
        }
        if let Ok(Some(stato)) = uscita {
            return Some(format!("si è chiusa all'avvio ({stato})"));
        }
        sleep(Duration::from_millis(100));
    }
    let _ = figlio.kill();
    let _ = figlio.wait();
    Some("non ha risposto all'avvio".into())
}

/// Aspetta che l'app si chiuda: finisce il canale che `avvia` ha lasciato aperto.
pub fn aspetta_chiusura() {
    let _ = io::stdin().read_to_end(&mut Vec::new());
}

fn contenuto(cartella: &Path) -> Option<BTreeSet<String>> {
    let testo = fs::read_to_string(cartella.join(CONTENUTO)).ok()?;
    let nomi: BTreeSet<String> = testo
        .trim_start_matches('\u{feff}')
        .lines()
        .map(|r| r.trim().to_string())
        .filter(|r| !r.is_empty())
        .collect();
    nomi.contains(CONTENUTO).then_some(nomi)
}

fn elimina(cartella: &Path) -> io::Result<()> {
    match fs::remove_dir_all(cartella) {
        Err(e) if e.kind() != io::ErrorKind::NotFound => Err(e),
        _ => Ok(()),
    }
}

fn insisti(mut azione: impl FnMut() -> io::Result<()>) -> io::Result<()> {
    let inizio = Instant::now();
    loop {
        match azione() {
            Err(e) if e.kind() != io::ErrorKind::NotFound && inizio.elapsed() < OCCUPATO => {
                sleep(Duration::from_millis(250));
            }
            esito => return esito,
        }
    }
}

/// Copia i dati dell'utente in una cartella che compare solo quando e' completa.
pub(crate) fn copia_dati(dati: &Path, copia: &Path) -> io::Result<()> {
    let parziale = copia.with_extension("parziale");
    elimina(&parziale)?;
    elimina(copia)?;
    fs::create_dir_all(&parziale)?;
    if dati.exists() {
        for voce in fs::read_dir(dati)? {
            let voce = voce?;
            // Una copia della chiave per l'apertura all'avvio resterebbe valida dopo averla spenta.
            if voce.file_name() == "copie" || voce.file_name() == "vault-avvio.json" {
                continue;
            }
            let destinazione = parziale.join(voce.file_name());
            if voce.file_type()?.is_dir() {
                copia_cartella(&voce.path(), &destinazione)?;
            } else {
                fs::copy(voce.path(), destinazione)?;
            }
        }
    }
    fs::rename(parziale, copia)
}

fn copia_cartella(da: &Path, a: &Path) -> io::Result<()> {
    fs::create_dir_all(a)?;
    for voce in fs::read_dir(da)? {
        let voce = voce?;
        let destinazione = a.join(voce.file_name());
        if voce.file_type()?.is_dir() {
            copia_cartella(&voce.path(), &destinazione)?;
        } else {
            fs::copy(voce.path(), destinazione)?;
        }
    }
    Ok(())
}

/// Tiene solo le copie piu' recenti.
pub(crate) fn sfoltisci(copie: &Path) {
    let Ok(voci) = fs::read_dir(copie) else { return };
    let mut nostre: Vec<_> = voci
        .flatten()
        .filter(|v| v.file_name().to_string_lossy().starts_with("prima-di-"))
        .filter_map(|v| Some((v.metadata().ok()?.modified().ok()?, v.path())))
        .collect();
    nostre.sort();
    for (_, vecchia) in nostre.iter().rev().skip(COPIE) {
        let _ = elimina(vecchia);
    }
}
