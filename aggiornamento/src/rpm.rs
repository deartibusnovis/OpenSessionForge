//! Aggiornamento dell'app installata da un pacchetto .rpm (Fedora).
//!
//! La cartella dell'app e' di root, quindi non si scambia come su Windows: l'app scarica il
//! pacchetto, poi chiede al sistema (pkexec, con la password) di avviare `osf-installa-rpm`. Quello
//! gira da root e non si fida dell'app: rilegge il catalogo firmato, ricontrolla l'impronta su una
//! copia che solo root puo' scrivere e la passa a `dnf`. Solo a installazione riuscita l'app si
//! chiude, e `osf-aggiorna riapri` avvia la versione nuova.
//!
//! Non c'e' il ritorno automatico di Windows: servirebbe un'altra password a sorpresa.

use std::fs;
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{ChildStdin, Command, Stdio};

use crate::installa::{copia_dati, sfoltisci};
use crate::{ChiaveFidata, PIATTAFORMA_RPM, Versione, catalogo, verifica, verifica_pacchetto};

/// Dove il pacchetto mette l'app.
pub const CARTELLA: &str = "/usr/lib/opensessionforge";
/// Nome del pacchetto, dell'eseguibile e della cartella in cache.
const NOME: &str = "opensessionforge";
/// Il programma che `pkexec` avvia da root.
pub const INSTALLATORE: &str = "osf-installa-rpm";
const PKEXEC: &str = "/usr/bin/pkexec";
/// Oltre questa dimensione il pacchetto e' sbagliato: root non legge file senza limite.
const PACCHETTO_MASSIMO: u64 = 512 * 1024 * 1024;

/// L'app installata dal pacchetto e cosa serve per aggiornarla.
pub struct Rpm {
    /// Cartella dell'app.
    pub app: PathBuf,
    pub pkexec: PathBuf,
    /// Cartella dell'utente per i file scaricati.
    pub lavoro: PathBuf,
}

impl Rpm {
    /// `None` se l'app in esecuzione non viene dal pacchetto o al sistema manca `pkexec`.
    pub fn corrente() -> Option<Self> {
        let app = PathBuf::from(CARTELLA);
        let pkexec = PathBuf::from(PKEXEC);
        if !cfg!(target_os = "linux")
            || std::env::current_exe().ok()?.parent() != Some(&app)
            || !app.join(INSTALLATORE).exists()
            || !pkexec.exists()
        {
            return None;
        }
        // Un percorso relativo in XDG_CACHE_HOME non vale, secondo la specifica.
        let cache = std::env::var_os("XDG_CACHE_HOME")
            .map(PathBuf::from)
            .filter(|p| p.is_absolute())
            .or_else(|| Some(PathBuf::from(std::env::var_os("HOME")?).join(".cache")))?;
        Some(Self {
            app,
            pkexec,
            lavoro: cache.join(NOME).join("aggiornamento"),
        })
    }

    fn catalogo(&self) -> PathBuf {
        self.lavoro.join("versioni.json")
    }

    fn pacchetto(&self) -> PathBuf {
        self.lavoro.join("pacchetto.rpm")
    }

    /// Mette da parte pacchetto e catalogo gia' verificati.
    pub fn prepara(&self, catalogo: &[u8], pacchetto: &[u8]) -> Result<(), String> {
        self.pulisci();
        fs::create_dir_all(&self.lavoro)
            .and_then(|()| fs::write(self.catalogo(), catalogo))
            .and_then(|()| fs::write(self.pacchetto(), pacchetto))
            .map_err(|e| format!("il pacchetto non si può salvare in {}: {e}", self.lavoro.display()))
    }

    /// Toglie i file scaricati.
    pub fn pulisci(&self) {
        let _ = fs::remove_dir_all(&self.lavoro);
    }

    /// Copia i dati dell'utente, poi installa: compare la richiesta di password del sistema.
    /// L'app resta aperta, cosi' chi annulla non perde niente.
    pub fn installa(&self, dati: &Path, versione: &str) -> Result<(), String> {
        let copie = dati.join("copie");
        copia_dati(dati, &copie.join(format!("prima-di-{versione}")))
            .map_err(|e| format!("la copia dei dati non è riuscita: {e}"))?;
        let uscita = Command::new(&self.pkexec)
            // Solo la finestra del desktop: senza, la domanda finirebbe nel terminale che ha avviato l'app.
            .arg("--disable-internal-agent")
            .arg(self.app.join(INSTALLATORE))
            .args([self.catalogo(), self.pacchetto()])
            .stdin(Stdio::null())
            .output()
            .map_err(|e| format!("la richiesta di password non parte: {e}"))?;
        match uscita.status.code() {
            Some(0) => {
                sfoltisci(&copie);
                self.pulisci();
                Ok(())
            }
            Some(126) => Err("password non data, non è cambiato niente".into()),
            // 127 e' di pkexec: nessuna autorizzazione, o nessuna finestra per chiederla.
            Some(127) => Err("il sistema non ha dato l'autorizzazione".into()),
            _ => Err(ultima_riga(&uscita.stderr).unwrap_or_else(|| "il pacchetto non si installa".into())),
        }
    }

    /// Prepara la riapertura. Come per [`crate::installa::Installazione::avvia`], il segnale e' la
    /// chiusura del canale restituito, cioe' la fine dell'app.
    pub fn riapri(&self) -> Result<ChildStdin, String> {
        let errore = "la versione nuova è installata: chiudi e riapri l'app";
        let mut figlio = Command::new(self.app.join("osf-aggiorna"))
            .arg("riapri")
            .arg(self.app.join(NOME))
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|_| errore)?;
        figlio.stdin.take().ok_or_else(|| errore.into())
    }
}

fn ultima_riga(uscita: &[u8]) -> Option<String> {
    let testo = String::from_utf8_lossy(uscita);
    let riga = testo.lines().map(str::trim).rfind(|r| !r.is_empty())?;
    Some(riga.trim_end_matches('.').chars().take(300).collect())
}

fn leggi(file: &Path, massimo: u64) -> Result<Vec<u8>, String> {
    let mut byte = Vec::new();
    fs::File::open(file)
        .and_then(|f| f.take(massimo + 1).read_to_end(&mut byte))
        .map_err(|e| format!("un file scaricato non si legge: {e}"))?;
    if byte.len() as u64 > massimo {
        return Err("un file scaricato è troppo grande".into());
    }
    Ok(byte)
}

/// Il lavoro di `osf-installa-rpm`, da root. Accetta solo un pacchetto del catalogo firmato, piu'
/// recente di `installata`: chi ottiene la password con l'inganno non puo' far installare altro ne'
/// tornare a una versione vecchia. `sicura` e' una cartella in cui solo root scrive; `dnf` riceve il
/// percorso del pacchetto.
pub fn installa_da_root(
    file_catalogo: &Path,
    pacchetto: &Path,
    chiavi: &[ChiaveFidata],
    installata: Versione,
    sicura: &Path,
    dnf: &dyn Fn(&Path) -> Result<(), String>,
) -> Result<(), String> {
    let elenco = leggi(file_catalogo, catalogo::DIMENSIONE_MASSIMA as u64)?;
    let elenco = verifica(&elenco, chiavi).map_err(|e| e.to_string())?;
    if elenco.versione <= installata {
        return Err(format!("la {} non è più recente della {installata}", elenco.versione));
    }
    let atteso = elenco
        .pacchetti
        .iter()
        .find(|p| p.piattaforma == PIATTAFORMA_RPM)
        .ok_or("nell'elenco delle versioni non c'è il pacchetto per Fedora")?;
    // Dopo la lettura conta solo la copia in memoria: il file dell'utente puo' ancora cambiare.
    let byte = leggi(pacchetto, PACCHETTO_MASSIMO)?;
    verifica_pacchetto(&byte, atteso)?;

    let cartella = sicura.join(format!("{NOME}-{}", std::process::id()));
    crea_riservata(&cartella).map_err(|e| format!("il pacchetto non si può preparare: {e}"))?;
    let copia = cartella.join(&atteso.nome);
    let esito = fs::File::create_new(&copia)
        .and_then(|mut f| f.write_all(&byte))
        .map_err(|e| format!("il pacchetto non si può preparare: {e}"))
        .and_then(|()| dnf(&copia));
    let _ = fs::remove_dir_all(&cartella);
    esito
}

/// Fallisce se esiste gia', anche come collegamento.
fn crea_riservata(cartella: &Path) -> io::Result<()> {
    #[cfg_attr(not(unix), allow(unused_mut))]
    let mut crea = fs::DirBuilder::new();
    #[cfg(unix)]
    std::os::unix::fs::DirBuilderExt::mode(&mut crea, 0o700);
    crea.create(cartella)
}

/// Esegue un comando di sistema; se fallisce restituisce la sua ultima riga di errore.
pub fn comando(programma: &str, argomenti: &[&std::ffi::OsStr]) -> Result<String, String> {
    let uscita = Command::new(programma)
        .args(argomenti)
        .stdin(Stdio::null())
        .output()
        .map_err(|e| format!("{programma} non parte: {e}"))?;
    if uscita.status.success() {
        return Ok(String::from_utf8_lossy(&uscita.stdout).trim().to_string());
    }
    let motivo = ultima_riga(&uscita.stderr).or_else(|| ultima_riga(&uscita.stdout));
    Err(format!(
        "{programma}: {}",
        motivo.unwrap_or_else(|| uscita.status.to_string())
    ))
}
