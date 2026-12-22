//! App finta per le prove dell'aggiornamento: si comporta come dice `data/comportamento.txt`.

use std::io::Write;
use std::time::Duration;

use osf_aggiornamento::installa::Installazione;

fn main() {
    let installazione = Installazione::corrente().unwrap();
    let comportamento = std::fs::read_to_string(installazione.app.join("data/comportamento.txt")).unwrap();
    let (versione, modo) = comportamento.trim().split_once(' ').unwrap();
    let dati = std::path::PathBuf::from(std::env::var_os("OSF_PROVA_DATI").unwrap());
    let diario = |testo: &str| {
        let mut f = std::fs::OpenOptions::new()
            .append(true)
            .create(true)
            .open(dati.with_extension("diario"))
            .unwrap();
        writeln!(f, "{testo}").unwrap();
    };
    match modo {
        "buona" => {
            let motivo = installazione.avviata().unwrap_or_default();
            diario(&format!("{versione} avviata {motivo}"));
        }
        // Rovina i dati e poi non conferma: devono tornare quelli di prima.
        "rotta" => {
            std::fs::write(dati.join("archivio.json"), "rovinato").unwrap();
            diario(&format!("{versione} rotta"));
            std::process::exit(3);
        }
        "muta" => std::thread::sleep(Duration::from_secs(600)),
        altro => panic!("{altro}"),
    }
}
