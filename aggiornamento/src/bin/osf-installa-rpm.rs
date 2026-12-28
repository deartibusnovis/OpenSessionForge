//! Installa l'.rpm scaricato dall'app. Lo avvia `pkexec`, da root: vedi `rpm`.
//! Argomenti: catalogo firmato, pacchetto. L'ultima riga di errore arriva all'utente.

use std::ffi::OsStr;
use std::path::Path;
use std::process::ExitCode;

use osf_aggiornamento::{Fonte, rpm};

fn main() -> ExitCode {
    match installa() {
        Ok(()) => ExitCode::SUCCESS,
        Err(motivo) => {
            eprintln!("{motivo}");
            ExitCode::FAILURE
        }
    }
}

fn installa() -> Result<(), String> {
    let argomenti: Vec<_> = std::env::args_os().skip(1).collect();
    let [catalogo, pacchetto] = &argomenti[..] else {
        return Err("uso: osf-installa-rpm versioni.json pacchetto.rpm".into());
    };
    let fonte = Fonte::produzione().ok_or("gli aggiornamenti non sono attivi")?;
    let richiesta = ["-q", "--qf", "%{VERSION}", "opensessionforge"].map(OsStr::new);
    let installata = rpm::comando("/usr/bin/rpm", &richiesta)?.parse()?;
    rpm::installa_da_root(
        Path::new(catalogo),
        Path::new(pacchetto),
        &fonte.chiavi,
        installata,
        Path::new("/run"),
        &|file| {
            let argomenti = ["-y".as_ref(), "install".as_ref(), file.as_os_str()];
            rpm::comando("/usr/bin/dnf", &argomenti).map(drop)
        },
    )
}
