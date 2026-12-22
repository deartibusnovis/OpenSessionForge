//! Reimport su un archivio gia' in uso: le modifiche fatte nell'app restano.

use osf_core::unione::{confronta, unisci};
use osf_core::{Albero, Impostazione, Modifica, Nodo, Proprieta, Protocollo, Valore};

fn imposta(a: &mut Albero, nodo: &str, proprieta: Proprieta, v: Valore) {
    a.applica(&[Modifica::Imposta {
        nodo: nodo.into(),
        proprieta,
        impostazione: Impostazione::Fissa(v),
    }])
    .unwrap();
}

/// Cartella "Lab" con le sessioni indicate, come le leggerebbe l'import.
fn letto(sessioni: &[&str]) -> Albero {
    let mut a = Albero::new();
    a.aggiungi(Nodo::cartella("lab", "Lab", None)).unwrap();
    for s in sessioni {
        a.aggiungi(Nodo::sessione(*s, *s, Some("lab".into()), Protocollo::Ssh))
            .unwrap();
    }
    a
}

#[test]
fn aggiunge_solo_cio_che_manca_e_tiene_le_modifiche() {
    let testo = |t: &str| Valore::Testo(t.into());
    let mut attuale = letto(&["a", "vecchia"]);
    imposta(&mut attuale, "a", Proprieta::Porta, Valore::Intero(2201));
    imposta(&mut attuale, "lab", Proprieta::Porta, Valore::Intero(2200));
    imposta(&mut attuale, "lab", Proprieta::Profilo, testo("Mio"));
    imposta(
        &mut attuale,
        "lab",
        Proprieta::SuffissoDns,
        testo("lab.example.invalid"),
    );

    let mut nuovo = letto(&["a", "b", "c"]);
    imposta(&mut nuovo, "a", Proprieta::Porta, Valore::Intero(9999));
    imposta(&mut nuovo, "c", Proprieta::Profilo, testo("Xshell"));
    nuovo
        .aggiungi(Nodo::cartella("sotto", "Sotto", Some("lab".into())))
        .unwrap();
    imposta(&mut nuovo, "sotto", Proprieta::Porta, Valore::Intero(2222));
    nuovo
        .aggiungi(Nodo::sessione("d", "d", Some("sotto".into()), Protocollo::Ssh))
        .unwrap();

    let c = confronta(&attuale, &nuovo).unwrap();
    assert_eq!(
        (c.nuove, c.presenti, c.assenti),
        (
            vec!["Lab/Sotto/d".to_owned(), "Lab/b".into(), "Lab/c".into()],
            1,
            vec!["Lab/vecchia".to_owned()],
        )
    );

    let u = unisci(&attuale, &nuovo, &[]).unwrap();
    let v = |id: &str, p| u.risolvi(id, p).unwrap().valore;
    // Cio' che c'era resta identico, anche se in Xshell e' cambiato o sparito.
    for id in ["lab", "a", "vecchia"] {
        assert_eq!(u.nodo(id).unwrap(), attuale.nodo(id).unwrap());
    }
    // La sessione nuova tiene la porta di Xshell, non quella che la cartella ha ora nell'app.
    assert_eq!(v("b", Proprieta::Porta), Some(Valore::Intero(22)));
    assert_eq!(v("d", Proprieta::Porta), Some(Valore::Intero(2222)));
    assert!(
        u.nodo("d").unwrap().proprieta.is_empty(),
        "eredita dalla cartella nuova"
    );
    // Un profilo di Xshell vince; dove manca si eredita quello scelto nell'app, come il suffisso DNS.
    assert_eq!(v("b", Proprieta::Profilo), Some(testo("Mio")));
    assert_eq!(v("c", Proprieta::Profilo), Some(testo("Xshell")));
    assert_eq!(v("b", Proprieta::SuffissoDns), Some(testo("lab.example.invalid")));
    // Ripetere non cambia nulla.
    let ancora = unisci(&u, &nuovo, &[]).unwrap();
    assert!(ancora.nodi().eq(u.nodi()));
}

#[test]
fn cartella_sbagliata_non_toglie_nulla() {
    let attuale = letto(&["a", "b"]);
    let mut altro = Albero::new();
    altro.aggiungi(Nodo::cartella("x", "Altro", None)).unwrap();
    altro
        .aggiungi(Nodo::sessione("y", "y", Some("x".into()), Protocollo::Rdp))
        .unwrap();
    let c = confronta(&attuale, &altro).unwrap();
    assert_eq!((c.assenti.len(), c.estranea), (2, true));
    let u = unisci(&attuale, &altro, &[]).unwrap();
    assert_eq!(u.len(), attuale.len() + 2);
    assert!(attuale.nodi().all(|n| u.nodo(&n.id).unwrap() == n));
}

#[test]
fn un_reimport_non_riaccende_gli_appunti_spenti_sulla_cartella() {
    let nuovo = |sessioni: &[&str]| {
        let mut a = Albero::new();
        a.aggiungi(Nodo::cartella("lab", "Lab", None)).unwrap();
        for s in sessioni {
            a.aggiungi(Nodo::sessione(*s, *s, Some("lab".into()), Protocollo::Rdp))
                .unwrap();
        }
        a
    };
    let mut attuale = nuovo(&["a"]);
    assert_eq!(
        attuale.risolvi("a", Proprieta::Appunti).unwrap().valore,
        Some(Valore::Testo("due versi".into()))
    );
    attuale
        .applica(&[Modifica::Imposta {
            nodo: "lab".into(),
            proprieta: Proprieta::Appunti,
            impostazione: Impostazione::Disattiva,
        }])
        .unwrap();
    let u = unisci(&attuale, &nuovo(&["a", "b"]), &[]).unwrap();
    assert_eq!(u.risolvi("b", Proprieta::Appunti).unwrap().valore, None);
}
