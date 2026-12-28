//! Sostituisce l'app con la versione preparata, mentre l'app e' chiusa. Lo avvia solo l'app:
//! vedi `installa`. Argomenti: cartella dell'app, eseguibile, cartella dei dati, versione nuova.
//! Con `riapri` e un eseguibile aspetta soltanto la chiusura dell'app e lo avvia (vedi `rpm`).
#![windows_subsystem = "windows"]

use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode, Stdio};
use std::time::Duration;

use osf_aggiornamento::installa::{Installazione, aspetta_chiusura};

/// Quanto aspettare che la versione nuova mostri la finestra: il primo avvio passa dall'antivirus.
const ATTESA: Duration = Duration::from_secs(90);

fn main() -> ExitCode {
    let argomenti: Vec<_> = std::env::args_os().skip(1).collect();
    if let [modo, eseguibile] = &argomenti[..]
        && modo == "riapri"
    {
        aspetta_chiusura();
        let avvio = Command::new(eseguibile)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn();
        return if avvio.is_ok() {
            ExitCode::SUCCESS
        } else {
            ExitCode::FAILURE
        };
    }
    let [app, eseguibile, dati, versione] = &argomenti[..] else {
        return ExitCode::from(2);
    };
    let Ok(io) = std::env::current_exe() else {
        return ExitCode::from(2);
    };
    let installazione = Installazione {
        app: PathBuf::from(app),
        eseguibile: eseguibile.to_string_lossy().into_owned(),
        aggiornatore: io.file_name().unwrap_or_default().to_string_lossy().into_owned(),
    };
    // Solo nelle prove, per non aspettare un minuto e mezzo una versione che non risponde.
    let attesa = std::env::var("OSF_PROVA_ATTESA")
        .ok()
        .and_then(|s| s.parse().ok())
        .map(Duration::from_secs);
    aspetta_chiusura();
    match installazione.sostituisci(Path::new(dati), &versione.to_string_lossy(), attesa.unwrap_or(ATTESA)) {
        Ok(()) => ExitCode::SUCCESS,
        Err(_) => ExitCode::FAILURE,
    }
}
