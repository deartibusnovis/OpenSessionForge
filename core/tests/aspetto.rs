//! Colore e gruppo delle schede (R13): ereditarieta', valori ammessi, formato dell'archivio.

use std::fs;

use osf_core::archivio::{carica, salva};
use osf_core::dati::{COLORI, GRUPPO_MAX};
use osf_core::{Albero, Errore, Impostazione, Modifica, Nodo, Origine, Proprieta, Protocollo, Valore};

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

fn imposta(nodo: &str, p: Proprieta, v: &str) -> Modifica {
    Modifica::Imposta {
        nodo: nodo.into(),
        proprieta: p,
        impostazione: Impostazione::Fissa(Valore::Testo(v.into())),
    }
}

fn valore(a: &Albero, nodo: &str, p: Proprieta) -> Option<String> {
    match a.risolvi(nodo, p).unwrap().valore {
        Some(Valore::Testo(t)) => Some(t),
        None => None,
        altro => panic!("{altro:?}"),
    }
}

#[test]
fn le_sessioni_ereditano_e_possono_avere_un_valore_loro() {
    let mut a = albero();
    a.applica(&[
        imposta("p", Proprieta::Colore, "rosso"),
        imposta("t", Proprieta::Colore, "verde"),
        imposta("r", Proprieta::Gruppo, "Azienda"),
        imposta("b", Proprieta::Colore, "viola"),
        Modifica::Imposta {
            nodo: "c".into(),
            proprieta: Proprieta::Gruppo,
            impostazione: Impostazione::Disattiva,
        },
    ])
    .unwrap();
    let colori: Vec<_> = ["r", "a", "b", "c"].map(|n| valore(&a, n, Proprieta::Colore)).into();
    assert_eq!(
        colori,
        [None, Some("rosso".into()), Some("viola".into()), Some("verde".into())]
    );
    let gruppi: Vec<_> = ["a", "b", "c"].map(|n| valore(&a, n, Proprieta::Gruppo)).into();
    assert_eq!(gruppi, [Some("Azienda".into()), Some("Azienda".into()), None]);
    assert_eq!(
        a.risolvi("a", Proprieta::Colore).unwrap().origine,
        Origine::Nodo("p".into())
    );
}

#[test]
fn valori_ammessi() {
    let mut a = albero();
    for c in COLORI {
        a.applica(&[imposta("a", Proprieta::Colore, c)]).unwrap();
    }
    a.applica(&[imposta("a", Proprieta::Gruppo, &"è".repeat(GRUPPO_MAX))])
        .unwrap();
    let prima = a.clone();
    for (p, v) in [
        (Proprieta::Colore, "#ff0000"),
        (Proprieta::Colore, "Rosso"),
        (Proprieta::Gruppo, "  "),
        (Proprieta::Gruppo, " Produzione"),
        (Proprieta::Gruppo, "a\nb"),
        (Proprieta::Gruppo, &"x".repeat(GRUPPO_MAX + 1)),
    ] {
        let r = a.applica(&[imposta("b", Proprieta::Porta, "0"), imposta("a", p, v)]);
        assert!(matches!(r, Err(Errore::NonValido(_))), "{p:?} {v:?}: {r:?}");
        assert_eq!(a, prima, "una modifica rifiutata non deve lasciare tracce");
    }
}

#[test]
fn formato_5_solo_quando_serve() {
    let tmp = std::env::temp_dir().join(format!("osf-aspetto-{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp);
    let file = tmp.join("archivio.json");
    let versione = || {
        let j: serde_json::Value = serde_json::from_slice(&fs::read(&file).unwrap()).unwrap();
        j["versione"].as_u64().unwrap()
    };
    let mut a = albero();
    salva(&file, &a, "x").unwrap();
    assert_eq!(versione(), 1);

    let m = [
        imposta("p", Proprieta::Colore, "rosso"),
        imposta("p", Proprieta::Gruppo, "Produzione"),
    ];
    let indietro = a.inverse(&m).unwrap();
    a.applica(&m).unwrap();
    salva(&file, &a, "x").unwrap();
    assert_eq!(versione(), 5);
    assert!(
        tmp.join("archivio.v1.json").exists(),
        "copia leggibile dall'app precedente"
    );
    assert_eq!(carica(&file).unwrap().albero, a);

    // Tolti colore e gruppo, l'archivio torna leggibile anche dalle app precedenti.
    a.applica(&indietro).unwrap();
    salva(&file, &a, "x").unwrap();
    assert_eq!(versione(), 1);
    fs::remove_dir_all(&tmp).unwrap();
}
