//! Prove con chiavi e versioni finte.

use base64ct::{Base64, Encoding};
use ed25519_dalek::SigningKey;
use osf_aggiornamento::*;

fn chiave(n: u8) -> SigningKey {
    SigningKey::from_bytes(&[n; 32])
}

fn fidata(id: &str, n: u8) -> ChiaveFidata {
    ChiaveFidata::da_base64(id, &Base64::encode_string(chiave(n).verifying_key().as_bytes())).unwrap()
}

fn nota(v: &str) -> Nota {
    Nota {
        versione: v.parse().unwrap(),
        data: "2026-01-31".into(),
        voci: vec![format!("Novità della {v}")],
    }
}

fn catalogo() -> Catalogo {
    Catalogo {
        prodotto: "OpenSessionForge".into(),
        versione: Versione(0, 1, 10),
        data: "2026-01-31".into(),
        pacchetti: vec![Pacchetto {
            piattaforma: "windows-x64".into(),
            nome: "OpenSessionForge-0.1.10-windows-x64.zip".into(),
            dimensione: 1,
            sha256: "0".repeat(64),
        }],
        novita: vec![nota("0.1.10"), nota("0.1.9"), nota("0.1.8")],
    }
}

#[test]
fn andata_e_ritorno() {
    let file = firma(&catalogo(), "prova", &chiave(7)).unwrap();
    assert_eq!(verifica(file.as_bytes(), &[fidata("prova", 7)]).unwrap(), catalogo());
}

#[test]
fn avviso_solo_se_piu_recente() {
    let avviso = |v: &str| confronta(&catalogo(), v.parse().unwrap(), "windows-x64");
    let a = avviso("0.1.8").expect("0.1.10 viene dopo 0.1.8");
    assert_eq!(a.versione.to_string(), "0.1.10");
    let versioni: Vec<_> = a.novita.iter().map(|n| n.versione.to_string()).collect();
    assert_eq!(versioni, ["0.1.10", "0.1.9"]);
    assert!(avviso("0.1.9").is_some(), "confronto per numeri, non per testo");
    assert!(avviso("0.1.10").is_none());
    assert!(avviso("0.2.0").is_none(), "mai tornare indietro");
    assert!(
        confronta(&catalogo(), Versione(0, 1, 8), "altra").is_none(),
        "nessun pacchetto adatto"
    );
}

#[test]
fn manomissioni_rifiutate() {
    let file = firma(&catalogo(), "prova", &chiave(7)).unwrap();
    let chiavi = [fidata("prova", 7)];
    let alterato = file.replace("0.1.10", "0.1.11");
    assert_ne!(alterato, file);
    assert_eq!(verifica(alterato.as_bytes(), &chiavi), Err(ErroreCatalogo::Firma));
    // Firma di un'altra chiave, anche se usa lo stesso nome.
    let altra = firma(&catalogo(), "prova", &chiave(8)).unwrap();
    assert_eq!(verifica(altra.as_bytes(), &chiavi), Err(ErroreCatalogo::Firma));
    assert_eq!(verifica(file.as_bytes(), &[]), Err(ErroreCatalogo::Firma));
    let mut senza: serde_json::Value = serde_json::from_str(&file).unwrap();
    senza["firme"] = serde_json::json!([]);
    assert_eq!(
        verifica(senza.to_string().as_bytes(), &chiavi),
        Err(ErroreCatalogo::Firma)
    );
}

#[test]
fn cambio_di_chiave() {
    let file = firma(&catalogo(), "nuova", &chiave(8)).unwrap();
    assert!(verifica(file.as_bytes(), &[fidata("vecchia", 7), fidata("nuova", 8)]).is_ok());
}

#[test]
fn file_estranei() {
    let chiavi = [fidata("prova", 7)];
    assert_eq!(
        verifica(b"<html>accesso alla rete</html>", &chiavi),
        Err(ErroreCatalogo::Illeggibile)
    );
    assert_eq!(
        verifica(br#"{"formato":2,"altro":1}"#, &chiavi),
        Err(ErroreCatalogo::FormatoNuovo(2))
    );
    assert_eq!(
        verifica(&vec![b' '; 300 * 1024], &chiavi),
        Err(ErroreCatalogo::TroppoGrande)
    );
}

#[test]
fn contenuto_non_valido_non_si_firma() {
    let con = |f: fn(&mut Catalogo)| {
        let mut c = catalogo();
        f(&mut c);
        firma(&c, "prova", &chiave(7))
    };
    assert!(con(|c| c.prodotto = "Altro".into()).is_err());
    assert!(con(|c| c.pacchetti[0].nome = "../fuori.zip".into()).is_err());
    assert!(con(|c| c.pacchetti[0].nome = "a/b.zip".into()).is_err());
    assert!(con(|c| c.pacchetti[0].sha256 = "abc".into()).is_err());
    assert!(con(|c| c.data = "ieri".into()).is_err());
    assert!(con(|c| c.novita[0].voci = vec!["a\u{1b}[31m".into()]).is_err());
}

#[test]
fn versioni_scritte_male() {
    for v in ["", "0.1", "0.1.2.3", "0.1.x", "0.1.+2", "v0.1.2", "0.1.99999999999"] {
        assert!(v.parse::<Versione>().is_err(), "{v}");
    }
}

#[test]
fn dati_riservati_nelle_novita() {
    for testo in [
        "Provato su 192.0.2.10:22.",
        "Letto da C:\\Users\\lab-user",
        "Scrivere a lab-user@example.invalid",
        "Host srv-a.lab.local corretto",
        "Vedi /home/lab-user",
    ] {
        assert!(dato_riservato(testo).is_some(), "{testo}");
    }
    assert_eq!(
        dato_riservato("Doppio clic sulla scheda: duplica o chiudi. Dalla 0.1.10, anche con ~/.ssh."),
        None
    );
}

/// Le chiavi delle prove sono pubbliche nel repository: non devono mai valere nell'app.
#[test]
fn chiavi_di_produzione() {
    for (id, base64) in CHIAVI {
        assert!(ChiaveFidata::da_base64(id, base64).is_ok(), "{id}");
        for n in [7, 8] {
            assert_ne!(*base64, Base64::encode_string(chiave(n).verifying_key().as_bytes()));
        }
    }
}
