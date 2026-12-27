//! Quick Commands: ereditarieta' dell'insieme, modifica, rinomina, formato dei file.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;

use osf_core::archivio::{carica, salva};
use osf_core::comandi::{Comando, InsiemeModificato, Insiemi, InviaA, assegna, percorso_accanto, sessioni, usati};
use osf_core::{Albero, Impostazione, Modifica, Nodo, Origine, Proprieta, Protocollo, Valore};

/// r > (a, b, d RDP)
fn albero() -> Albero {
    let mut a = Albero::new();
    a.aggiungi(Nodo::cartella("r", "Linux", None)).unwrap();
    for (s, p) in [("a", Protocollo::Ssh), ("b", Protocollo::Ssh), ("d", Protocollo::Rdp)] {
        a.aggiungi(Nodo::sessione(s, s, Some("r".into()), p)).unwrap();
    }
    a
}

fn imposta(a: &mut Albero, nodo: &str, insieme: &str) {
    a.applica(&[Modifica::Imposta {
        nodo: nodo.into(),
        proprieta: Proprieta::QuickCommands,
        impostazione: Impostazione::Fissa(Valore::Testo(insieme.into())),
    }])
    .unwrap();
}

fn comando(nome: &str, testo: &str) -> Comando {
    Comando {
        nome: nome.into(),
        testo: testo.into(),
        invia_a: InviaA::Attiva,
        invio: true,
        conferma: false,
    }
}

fn insieme(vecchio: Option<&str>, nome: &str, comandi: Vec<Comando>) -> InsiemeModificato {
    InsiemeModificato {
        vecchio: vecchio.map(Into::into),
        nome: nome.into(),
        comandi,
        gruppi: vec![],
        aree: vec![],
    }
}

#[test]
fn la_sessione_eredita_l_insieme_e_quello_proprio_lo_sostituisce() {
    let mut a = albero();
    imposta(&mut a, "r", "Linux");
    imposta(&mut a, "b", "Web");
    let r = |n: &str| a.risolvi(n, Proprieta::QuickCommands).unwrap();
    assert_eq!(r("a").valore, Some(Valore::Testo("Linux".into())));
    assert_eq!(r("a").origine, Origine::Nodo("r".into()));
    assert_eq!(r("b").valore, Some(Valore::Testo("Web".into())));
    assert_eq!(r("d").origine, Origine::NonApplicabile);
    assert_eq!(usati(&a)["Linux"], ["Linux"]);
    assert_eq!(sessioni(&a)["Linux"], 1);
}

#[test]
fn rinomina_scambio_ed_eliminazione() {
    let mut a = albero();
    imposta(&mut a, "r", "Linux");
    imposta(&mut a, "b", "Web");
    let (prima, _) = Insiemi::default()
        .modifica(
            vec![
                insieme(None, "Linux", vec![comando("Disco", "df -h")]),
                insieme(None, "Web", vec![]),
                insieme(None, "Libero", vec![]),
            ],
            &a,
        )
        .unwrap();
    // I due nomi si scambiano in un colpo solo; «Libero» non serve a nessuno e si toglie.
    let (dopo, nomi) = prima
        .modifica(
            vec![
                insieme(Some("Linux"), "Web", prima.voci["Linux"].clone()),
                insieme(Some("Web"), "Linux", vec![]),
            ],
            &a,
        )
        .unwrap();
    assert_eq!(dopo.voci["Web"][0].testo, "df -h");
    assert_eq!(dopo.voci.len(), 2);
    assert_eq!(a.sostituisci_testi(Proprieta::QuickCommands, &nomi), 2);
    assert_eq!(usati(&a)["Web"], ["Linux"]);
    assert_eq!(usati(&a)["Linux"], ["Linux/b"]);
    let e = dopo
        .modifica(vec![insieme(Some("Web"), "Web", vec![])], &a)
        .unwrap_err()
        .to_string();
    assert!(e.contains("Linux/b"), "{e}");
}

#[test]
fn valori_rifiutati() {
    let a = albero();
    let prova = |n: Vec<InsiemeModificato>| Insiemi::default().modifica(n, &a);
    assert!(prova(vec![insieme(None, " ", vec![])]).is_err());
    assert!(prova(vec![insieme(None, "A", vec![]), insieme(None, "A ", vec![])]).is_err());
    for (nome, testo) in [("", "x"), ("n", " \n"), ("n", "a\u{1b}[2J"), ("n", "a\rb")] {
        assert!(
            prova(vec![insieme(None, "A", vec![comando(nome, testo)])]).is_err(),
            "{nome:?} {testo:?}"
        );
    }
    assert!(prova(vec![insieme(None, "A", vec![comando("n", "a\n\tb")])]).is_ok());
}

#[test]
fn file_e_formato_dell_archivio() {
    let tmp = std::env::temp_dir().join(format!("osf-comandi-{}", std::process::id()));
    fs::create_dir_all(&tmp).unwrap();
    let f = tmp.join("archivio.json");
    let versione = || {
        let j: serde_json::Value = serde_json::from_slice(&fs::read(&f).unwrap()).unwrap();
        j["versione"].as_u64().unwrap()
    };
    let mut a = albero();
    salva(&f, &a, "x").unwrap();
    assert_eq!(versione(), 1);
    imposta(&mut a, "r", "Linux");
    salva(&f, &a, "x").unwrap();
    assert_eq!(versione(), 13);
    assert_eq!(usati(&carica(&f).unwrap().albero)["Linux"], ["Linux"]);
    // Anche se chi lo usa e' nel cestino.
    a.elimina("r", 1).unwrap();
    salva(&f, &a, "x").unwrap();
    assert_eq!(versione(), 13);

    let q = percorso_accanto(&f);
    assert_eq!(Insiemi::carica(&q).unwrap(), Insiemi::default());
    let mut c = comando("Tutti", "uptime\ndate");
    c.invia_a = InviaA::Gruppo;
    let (i, _) = Insiemi::default()
        .modifica(vec![insieme(None, "Linux", vec![c])], &a)
        .unwrap();
    i.salva(&q).unwrap();
    assert_eq!(Insiemi::carica(&q).unwrap(), i);
    fs::write(&q, r#"{"versione":3,"insiemi":{}}"#).unwrap();
    assert!(Insiemi::carica(&q).is_err());
    fs::remove_dir_all(&tmp).unwrap();
}

#[test]
fn assegnato_a_cartelle_gruppi_e_aree() {
    let mut a = albero();
    imposta(&mut a, "r", "Linux");
    imposta(&mut a, "b", "Sparito");
    let voluti = |v: &[(&str, &str)]| -> BTreeMap<String, String> {
        v.iter().map(|(p, i)| (p.to_string(), i.to_string())).collect()
    };
    let noti = BTreeSet::from(["Linux".to_owned(), "Web".to_owned()]);
    // La cartella torna a ereditare; chi rimanda a un insieme sconosciuto non si tocca.
    let m = assegna(&a, &voluti(&[("Linux/a", "Web")]), &noti).unwrap();
    a.applica(&m).unwrap();
    assert_eq!(
        usati(&a),
        BTreeMap::from([
            ("Sparito".into(), vec!["Linux/b".into()]),
            ("Web".into(), vec!["Linux/a".into()])
        ])
    );
    assert!(assegna(&a, &voluti(&[("Linux/a", "Web")]), &noti).unwrap().is_empty());
    assert!(assegna(&a, &voluti(&[("Altrove", "Web")]), &noti).is_err());

    let mut web = insieme(None, "Web", vec![]);
    (web.gruppi, web.aree) = (vec!["nodi".into()], vec!["Casa".into()]);
    let (mut i, _) = Insiemi::default().modifica(vec![web], &a).unwrap();
    assert!(i.rinomina_area("Casa", "Lab"));
    assert!(!i.rinomina_area("Casa", "Altra"));
    let f = std::env::temp_dir().join(format!("osf-comandi-uso-{}.json", std::process::id()));
    i.salva(&f).unwrap();
    assert!(fs::read_to_string(&f).unwrap().contains("\"versione\": 2"));
    assert_eq!(Insiemi::carica(&f).unwrap(), i);
    assert_eq!((i.gruppi["nodi"].as_str(), i.aree["Lab"].as_str()), ("Web", "Web"));
    // Senza gruppi e aree il formato resta quello che leggono le versioni di prima.
    Insiemi::default().salva(&f).unwrap();
    assert!(fs::read_to_string(&f).unwrap().contains("\"versione\": 1"));
    fs::remove_file(&f).unwrap();
}
