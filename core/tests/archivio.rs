//! Archivio locale: salvataggio e ricarica dell'albero importato, senza segreti.
//! I segreti sono valori sintetici marcati inseriti in una copia temporanea del laboratorio.

use std::fs;
use std::path::{Path, PathBuf};

use osf_core::Proprieta;
use osf_core::archivio::{carica, salva};
use osf_core::import::importa_cartella;

const MARCA: &str = "OSF-SEGRETO-MARCATO";

fn lab() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .join("lab/xshell8-sintetico/Sessions")
}

fn copia(da: &Path, a: &Path) {
    fs::create_dir_all(a).unwrap();
    for e in fs::read_dir(da).unwrap() {
        let e = e.unwrap();
        let dest = a.join(e.file_name());
        if e.file_type().unwrap().is_dir() {
            copia(&e.path(), &dest);
        } else {
            fs::copy(e.path(), dest).unwrap();
        }
    }
}

/// Riscrive un .xsh (UTF-16 LE con BOM) riempiendo le chiavi segrete con valori marcati.
fn marca_segreti(file: &Path) {
    let byte = fs::read(file).unwrap();
    let unita: Vec<u16> = byte[2..]
        .as_chunks::<2>()
        .0
        .iter()
        .map(|c| u16::from_le_bytes(*c))
        .collect();
    let testo = String::from_utf16(&unita).unwrap();
    let mut n = 0;
    let marcato: Vec<String> = testo
        .split('\n')
        .map(|riga| {
            let chiave = riga.split('=').next().unwrap_or("");
            let vuota = riga.ends_with('=') || riga.ends_with("=\r");
            if vuota && ["Password", "Passphrase", "Pkcs11Pin", "ExpectSend_Send_0"].contains(&chiave) {
                n += 1;
                return riga.replacen('=', &format!("={MARCA}-{n}"), 1);
            }
            riga.to_string()
        })
        .collect();
    assert!(n >= 4, "il file di prova deve avere le quattro chiavi segrete");
    let mut out = vec![0xff, 0xfe];
    for u in marcato.join("\n").encode_utf16() {
        out.extend_from_slice(&u.to_le_bytes());
    }
    fs::write(file, out).unwrap();
}

#[test]
fn salva_e_ricarica_senza_segreti() {
    let tmp = std::env::temp_dir().join(format!("osf-archivio-{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp);
    let sessioni = tmp.join("Sessions");
    copia(&lab(), &sessioni);
    marca_segreti(&sessioni.join("Azienda/Windows/srv-ssh.xsh"));

    let imp = importa_cartella(&sessioni).unwrap();
    let originale = &imp.albero;
    let n = originale.trova("Azienda/Windows/srv-ssh").unwrap();
    assert!(
        n.originale
            .iter()
            .flat_map(|s| &s.chiavi)
            .any(|(_, v)| v.contains(MARCA)),
        "l'import in memoria conserva i valori (andranno al vault)"
    );

    let percorso = tmp.join("dati/archivio.json");
    salva(&percorso, originale, &sessioni.to_string_lossy()).unwrap();
    let json = fs::read_to_string(&percorso).unwrap();
    assert!(!json.contains(MARCA), "segreto marcato trovato nell'archivio");
    assert!(
        json.contains("\"Password\""),
        "le chiavi restano, solo i valori sono svuotati"
    );
    assert!(!tmp.join("dati/archivio.json.tmp").exists());

    let a = carica(&percorso).unwrap();
    assert_eq!(a.sorgente, sessioni.to_string_lossy());
    assert_eq!(a.albero.len(), originale.len());
    for nodo in originale.nodi() {
        assert_eq!(
            a.albero.percorso(&nodo.id).unwrap(),
            originale.percorso(&nodo.id).unwrap()
        );
        for p in Proprieta::TUTTE {
            assert_eq!(
                a.albero.risolvi(&nodo.id, p).ok(),
                originale.risolvi(&nodo.id, p).ok(),
                "{p:?}"
            );
        }
    }
    let ricaricato = a.albero.trova("Azienda/Windows/srv-ssh").unwrap();
    let host = ricaricato
        .originale
        .iter()
        .flat_map(|s| &s.chiavi)
        .find(|(k, _)| k == "Host")
        .unwrap();
    assert_eq!(host.1, "srv-ssh.example.invalid");

    // Riscrivere lo stesso albero produce lo stesso file (id stabili, ordine deterministico).
    salva(&percorso, &a.albero, &a.sorgente).unwrap();
    assert_eq!(fs::read_to_string(&percorso).unwrap(), json);
    fs::remove_dir_all(&tmp).unwrap();
}

#[test]
fn archivio_assente_o_corrotto() {
    let tmp = std::env::temp_dir().join(format!("osf-archivio-err-{}", std::process::id()));
    fs::create_dir_all(&tmp).unwrap();
    assert!(carica(&tmp.join("manca.json")).is_err());
    fs::write(tmp.join("rotto.json"), "{ non json").unwrap();
    assert!(carica(&tmp.join("rotto.json")).is_err());
    fs::write(tmp.join("futuro.json"), r#"{"versione":99,"sorgente":"x","nodi":[]}"#).unwrap();
    assert!(carica(&tmp.join("futuro.json")).is_err());
    fs::remove_dir_all(&tmp).unwrap();
}
