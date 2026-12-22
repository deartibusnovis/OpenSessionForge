//! Prepara il catalogo firmato di una versione. Si usa solo per pubblicare.
//!
//!   osf-pubblica genera-chiave FILE
//!   osf-pubblica prepara VERSIONE ZIP NOVITA.md USCITA      (chiave in OSF_CHIAVE_FIRMA)
//!
//! La chiave privata non passa mai dalla riga di comando e non viene mai stampata.

use std::error::Error;
use std::fs;
use std::io::Write;
use std::path::Path;

use base64ct::{Base64, Encoding};
use ed25519_dalek::SigningKey;
use osf_aggiornamento::{CHIAVI, Catalogo, ChiaveFidata, Nota, Pacchetto, Versione, dato_riservato, firma, verifica};
use sha2::{Digest, Sha256};

type Esito<T> = Result<T, Box<dyn Error>>;

fn main() -> Esito<()> {
    let argomenti: Vec<String> = std::env::args().skip(1).collect();
    match argomenti.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["genera-chiave", file] => genera(Path::new(file)),
        ["prepara", versione, zip, novita, uscita] => {
            prepara(versione.parse()?, Path::new(zip), Path::new(novita), Path::new(uscita))
        }
        _ => Err("uso: osf-pubblica genera-chiave FILE | prepara VERSIONE ZIP NOVITA.md USCITA".into()),
    }
}

fn genera(file: &Path) -> Esito<()> {
    let mut seme = [0; 32];
    getrandom::fill(&mut seme)?;
    let mut opzioni = fs::OpenOptions::new();
    opzioni.write(true).create_new(true); // mai sovrascrivere una chiave esistente
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut opzioni, 0o600);
    opzioni.open(file)?.write_all(Base64::encode_string(&seme).as_bytes())?;
    let pubblica = SigningKey::from_bytes(&seme).verifying_key();
    println!("Chiave privata in {}", file.display());
    println!("Chiave pubblica: {}", Base64::encode_string(pubblica.as_bytes()));
    Ok(())
}

fn prepara(versione: Versione, zip: &Path, novita: &Path, uscita: &Path) -> Esito<()> {
    let segreto = std::env::var("OSF_CHIAVE_FIRMA").map_err(|_| "manca la variabile OSF_CHIAVE_FIRMA")?;
    let mut seme = [0; 32];
    if Base64::decode(segreto.trim(), &mut seme).map(<[u8]>::len) != Ok(32) {
        return Err("OSF_CHIAVE_FIRMA non è valida: servono 32 byte in base64".into());
    }
    let chiave = SigningKey::from_bytes(&seme);
    let pubblica = Base64::encode_string(chiave.verifying_key().as_bytes());
    // Una firma che le app installate non riconoscono bloccherebbe gli aggiornamenti.
    let (id, _) = CHIAVI
        .iter()
        .find(|(_, c)| *c == pubblica)
        .ok_or("la chiave non è tra quelle accettate dall'app")?;

    let novita = leggi_novita(&fs::read_to_string(novita)?)?;
    let ultima = novita.first().filter(|n| n.versione == versione);
    let data = ultima
        .ok_or(format!("la prima voce delle novità non è la {versione}"))?
        .data
        .clone();
    let nome = zip
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or("nome dello zip non valido")?
        .to_string();
    let piattaforma = nome
        .strip_prefix(&format!("OpenSessionForge-{versione}-"))
        .and_then(|n| n.strip_suffix(".zip"))
        .ok_or(format!("{nome} non è uno zip della {versione}"))?
        .to_string();
    let byte = fs::read(zip)?;
    let sha256 = Sha256::digest(&byte).iter().map(|b| format!("{b:02x}")).collect();
    let pacchetto = Pacchetto {
        piattaforma,
        nome,
        dimensione: byte.len() as u64,
        sha256,
    };
    let catalogo = Catalogo {
        prodotto: "OpenSessionForge".into(),
        versione,
        data,
        pacchetti: vec![pacchetto],
        novita,
    };

    let file = firma(&catalogo, id, &chiave)?;
    // Riletto come farebbe l'app, prima di scriverlo.
    let pubblica = ChiaveFidata::da_base64(id, &pubblica)?;
    assert_eq!(verifica(file.as_bytes(), &[pubblica])?, catalogo);
    fs::write(uscita, file)?;
    println!("Catalogo della {versione} in {}", uscita.display());
    Ok(())
}

/// Legge `## 0.1.10 · 2026-01-31` seguito da righe `- testo`. Altro testo sotto un titolo e' un errore.
fn leggi_novita(testo: &str) -> Esito<Vec<Nota>> {
    let mut note: Vec<Nota> = Vec::new();
    for riga in testo.lines().map(str::trim).filter(|r| !r.is_empty()) {
        if let Some(titolo) = riga.strip_prefix("## ") {
            let (versione, data) = titolo.split_once(" · ").ok_or(format!("titolo non valido: {riga}"))?;
            let versione = versione.parse()?;
            if note.last().is_some_and(|n| n.versione <= versione) {
                return Err(format!("la {versione} è fuori ordine: la più recente va per prima").into());
            }
            note.push(Nota {
                versione,
                data: data.into(),
                voci: Vec::new(),
            });
        } else if let Some(nota) = note.last_mut() {
            let voce = riga.strip_prefix("- ").ok_or(format!("riga non valida: {riga}"))?;
            if let Some(dato) = dato_riservato(voce) {
                return Err(format!("nelle novità c'è un dato da non pubblicare: {dato}").into());
            }
            nota.voci.push(voce.into());
        }
    }
    match note.iter().find(|n| n.voci.is_empty()) {
        Some(n) => Err(format!("la {} non ha novità", n.versione).into()),
        None => Ok(note),
    }
}

#[cfg(test)]
mod prove {
    use super::*;

    #[test]
    fn novita_del_repo_pubblicabili() {
        let note = leggi_novita(include_str!("../../../app/NOVITA.md")).unwrap();
        let pubspec = include_str!("../../../app/pubspec.yaml");
        assert!(
            pubspec.contains(&format!("\nversion: {}+", note[0].versione)),
            "mancano le novità di questa versione"
        );
    }

    #[test]
    fn novita_sbagliate() {
        for testo in [
            "## 0.1.2 · 2026-01-01\n",
            "## 0.1.2 · 2026-01-01\ntesto sciolto",
            "## 0.1.2 · 2026-01-01\n- a\n## 0.1.3 · 2026-01-02\n- b",
            "## 0.1.2 · 2026-01-01\n- provato su 192.0.2.1",
        ] {
            assert!(leggi_novita(testo).is_err(), "{testo}");
        }
    }
}
