//! Avvio di un programma esterno senza finestra, senza input e con un limite di tempo.

use std::io::Read;
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::thread;
use std::time::{Duration, Instant};

use zeroize::Zeroizing;

use crate::ErroreEsterno;

/// Oltre questa dimensione l'output si scarta.
const USCITA_MASSIMA: usize = 32 * 1024 * 1024;

pub(crate) struct Esito {
    pub riuscito: bool,
    pub uscita: Zeroizing<Vec<u8>>,
}

/// Legge tutto in memoria azzerata alla fine. Un `Vec` che cresce da solo lascerebbe copie.
fn leggi(mut da: impl Read) -> Option<Zeroizing<Vec<u8>>> {
    let mut dati = Zeroizing::new(vec![0; 8 * 1024]);
    let mut pieni = 0;
    loop {
        if pieni == dati.len() {
            if pieni >= USCITA_MASSIMA {
                return None;
            }
            let mut grande = Zeroizing::new(vec![0; pieni * 2]);
            grande[..pieni].copy_from_slice(&dati);
            dati = grande;
        }
        match da.read(&mut dati[pieni..]) {
            Ok(0) => break,
            Ok(n) => pieni += n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
            Err(_) => return None,
        }
    }
    // Accorciare non rialloca: la capacita' resta, e si azzera tutta.
    dati.truncate(pieni);
    Some(dati)
}

/// Senza input ogni domanda del programma fallisce subito, invece di restare in attesa.
pub(crate) fn esegui(programma: &Path, argomenti: &[&str], limite: Duration) -> Result<Esito, ErroreEsterno> {
    let mut comando = Command::new(programma);
    comando
        .args(argomenti)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        std::os::windows::process::CommandExt::creation_flags(&mut comando, CREATE_NO_WINDOW);
    }
    let scadenza = Instant::now() + limite;
    let mut figlio = comando.spawn().map_err(|e| match e.kind() {
        std::io::ErrorKind::NotFound => ErroreEsterno::Mancante,
        _ => ErroreEsterno::Avvio(e.to_string()),
    })?;
    let stdout = figlio.stdout.take().ok_or(ErroreEsterno::RispostaNonValida)?;
    let (invia, ricevi) = mpsc::channel();
    thread::spawn(move || {
        let _ = invia.send(leggi(stdout));
    });
    let uscita = ricevi.recv_timeout(limite);
    // L'output finisce quando il programma esce; se ha chiuso solo l'output, si attende ancora.
    let stato = loop {
        match figlio.try_wait() {
            Ok(Some(s)) => break Some(s),
            Ok(None) if uscita.is_ok() && Instant::now() < scadenza => thread::sleep(Duration::from_millis(5)),
            _ => break None,
        }
    };
    let Some(stato) = stato else {
        let _ = figlio.kill();
        let _ = figlio.wait();
        return Err(ErroreEsterno::Lento);
    };
    match uscita {
        Ok(Some(uscita)) => Ok(Esito {
            riuscito: stato.success(),
            uscita,
        }),
        Ok(None) => Err(ErroreEsterno::RispostaNonValida),
        Err(_) => Err(ErroreEsterno::Lento),
    }
}
