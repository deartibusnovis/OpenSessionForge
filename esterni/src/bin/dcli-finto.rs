//! Finge `dcli` nelle prove, con la stessa uscita della 6.2652. Legge `finto.json` accanto a se':
//! `accesso`, `bloccato`, `ritardo_ms`, `voci`, `note` e, a scelta, `dopo_sync` (le voci dopo `sync`) e
//! `note_dopo_sync`.
//! Senza `finto.json` risponde solo a `--version`, che prende da `versione`.
//! Annota gli argomenti in `chiamate.txt`. Solo dati sintetici.

use std::io::Write;
use std::{env, fs, process, thread, time::Duration};

use serde_json::{Value, json};

fn fallisci(motivo: &str) -> ! {
    eprintln!("\x1b[31merror: {motivo}\x1b[0m");
    process::exit(1)
}

fn si(v: bool) -> &'static str {
    if v { "Yes" } else { "No" }
}

fn main() {
    let cartella = env::current_exe().unwrap().parent().unwrap().to_owned();
    let argomenti: Vec<String> = env::args().skip(1).collect();
    let mut chiamate = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(cartella.join("chiamate.txt"))
        .unwrap();
    writeln!(chiamate, "{}", argomenti.join(" ")).unwrap();

    let file = cartella.join("finto.json");
    if argomenti == ["--version"] {
        let stato: Value = serde_json::from_slice(&fs::read(&file).unwrap_or_default()).unwrap_or_default();
        println!("{}", stato["versione"].as_str().unwrap_or("6.2652.0"));
        return;
    }
    let mut stato: Value = serde_json::from_slice(&fs::read(&file).unwrap()).unwrap();
    thread::sleep(Duration::from_millis(stato["ritardo_ms"].as_u64().unwrap_or(0)));
    let accesso = stato["accesso"].as_bool().unwrap_or(true);
    let bloccato = stato["bloccato"].as_bool().unwrap_or(false);

    let comando: Vec<&str> = argomenti.iter().map(String::as_str).collect();
    if comando == ["status"] {
        println!("Logged in: {}", si(accesso));
        if accesso {
            println!("Login: lab-user@example.invalid\nLocked: {}", si(bloccato));
        }
        return;
    }
    if !accesso || bloccato {
        fallisci("User force closed the prompt with 0 null");
    }
    let elenco = |nome: &str| stato[nome].as_array().cloned().unwrap_or_default();
    let (voci, note) = (elenco("voci"), elenco("note"));
    match comando[..] {
        ["sync"] => {
            if !stato["dopo_sync"].is_null() {
                stato["voci"] = stato["dopo_sync"].take();
            }
            if !stato["note_dopo_sync"].is_null() {
                stato["note"] = stato["note_dopo_sync"].take();
            }
            fs::write(&file, stato.to_string()).unwrap();
            println!("\x1b[32m✔ \x1b[0mSuccessfully synced");
        }
        ["password", "--output", "json", "--", filtro] => {
            let (chiavi, testo) = filtro.split_once('=').unwrap();
            let testo = testo.to_lowercase();
            let trovate: Vec<_> = voci
                .iter()
                .filter(|v| {
                    chiavi
                        .split(',')
                        .any(|c| v[c].as_str().is_some_and(|t| t.to_lowercase().contains(&testo)))
                })
                .collect();
            println!("{}", json!(trovate));
        }
        // Una nota basta che risponda a un filtro.
        ["note", "--output", "json", "--", ref filtri @ ..] => {
            let risponde = |n: &Value| {
                filtri.iter().any(|f| {
                    let (campo, testo) = f.split_once('=').unwrap();
                    n[campo]
                        .as_str()
                        .is_some_and(|t| t.to_lowercase().contains(&testo.to_lowercase()))
                })
            };
            println!("{}", json!(note.iter().filter(|n| risponde(n)).collect::<Vec<_>>()));
        }
        ["read", percorso] => {
            let (id, campo) = percorso.strip_prefix("dl://").unwrap().split_once('/').unwrap();
            match voci.iter().chain(&note).find(|v| v["id"] == format!("{{{id}}}")) {
                Some(v) if v[campo].is_string() => println!("{}", v[campo].as_str().unwrap()),
                Some(_) => fallisci("No matching field found"),
                None => fallisci("No matching item found"),
            }
        }
        _ => fallisci("unknown command"),
    }
}
