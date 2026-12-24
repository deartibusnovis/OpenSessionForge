//! Sessioni e cartelle disattivate: ereditarieta', eccezioni, annullamento, formato dell'archivio.

use std::fs;

use osf_core::archivio::{carica, salva};
use osf_core::{Albero, Nodo, Protocollo};

/// r > (p > (a, b), t > c)
fn albero() -> Albero {
    let mut a = Albero::new();
    a.aggiungi(Nodo::cartella("r", "Azienda", None)).unwrap();
    a.aggiungi(Nodo::cartella("p", "Produzione", Some("r".into()))).unwrap();
    a.aggiungi(Nodo::cartella("t", "Test", Some("r".into()))).unwrap();
    for (s, g) in [("a", "p"), ("b", "p"), ("c", "t")] {
        a.aggiungi(Nodo::sessione(s, s, Some(g.into()), Protocollo::Ssh))
            .unwrap();
    }
    a
}

fn cambia(a: &mut Albero, id: &str, attivo: bool) {
    let m = a.cambia_stato(id, attivo).unwrap();
    a.applica(&m).unwrap();
}

fn spente(a: &Albero) -> String {
    let ids = ["r", "p", "a", "b", "t", "c"];
    ids.into_iter().filter(|n| a.disattivato(n).unwrap()).collect()
}

#[test]
fn una_cartella_disattiva_il_contenuto_e_ammette_eccezioni() {
    let mut a = albero();
    assert_eq!(spente(&a), "");
    cambia(&mut a, "a", false);
    assert_eq!(spente(&a), "a");
    cambia(&mut a, "r", false);
    assert_eq!(spente(&a), "rpabtc");
    // Un'eccezione dentro la cartella spenta.
    cambia(&mut a, "b", true);
    assert_eq!(spente(&a), "rpatc");
    // Riattivando la cartella, chi era spento da se' resta spento.
    cambia(&mut a, "r", true);
    assert_eq!(spente(&a), "a");
    cambia(&mut a, "a", true);
    assert_eq!(spente(&a), "");
}

#[test]
fn disattivare_una_cartella_toglie_le_eccezioni_attive_e_si_annulla() {
    let mut a = albero();
    cambia(&mut a, "p", false);
    cambia(&mut a, "b", true);
    let prima = a.clone();
    let m = a.cambia_stato("r", false).unwrap();
    let inverse = a.inverse(&m).unwrap();
    a.applica(&m).unwrap();
    assert_eq!(spente(&a), "rpabtc");
    a.applica(&inverse).unwrap();
    assert_eq!(spente(&a), spente(&prima));
    assert_eq!(spente(&a), "pa");
}

#[test]
fn il_formato_sale_solo_se_serve() {
    let tmp = std::env::temp_dir().join(format!("osf-stato-{}", std::process::id()));
    fs::create_dir_all(&tmp).unwrap();
    let f = tmp.join("archivio.json");
    let versione = || {
        let j: serde_json::Value = serde_json::from_slice(&fs::read(&f).unwrap()).unwrap();
        j["versione"].as_u64().unwrap()
    };
    let mut a = albero();
    salva(&f, &a, "x").unwrap();
    assert_eq!(versione(), 1);
    cambia(&mut a, "p", false);
    salva(&f, &a, "x").unwrap();
    assert_eq!(versione(), 12);
    assert_eq!(spente(&carica(&f).unwrap().albero), "pab");
    // Anche se il nodo disattivato e' nel cestino.
    a.elimina("p", 1).unwrap();
    salva(&f, &a, "x").unwrap();
    assert_eq!(versione(), 12);
    fs::remove_dir_all(&tmp).unwrap();
}
