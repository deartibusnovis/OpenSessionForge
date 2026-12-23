//! Creazione, duplicazione, spostamento, eliminazione e ripristino; il reimport non riporta da solo
//! cio' che e' stato eliminato.

use osf_core::archivio::{carica, percorso_copia, salva};
use osf_core::cestino::{Luogo, NuovaSessione};
use osf_core::dati::Campo;
use osf_core::passi::{Fonte, Invio, ListaPassi, Passo};
use osf_core::unione::{confronta, sostituisci, unisci};
use osf_core::xsh::Sezione;
use osf_core::{Albero, Impostazione, Modifica, Nodo, Proprieta, Protocollo, Valore};

fn fissa(nodo: &str, proprieta: Proprieta, v: Valore) -> Modifica {
    Modifica::Imposta {
        nodo: nodo.into(),
        proprieta,
        impostazione: Impostazione::Fissa(v),
    }
}

fn testo(t: &str) -> Valore {
    Valore::Testo(t.into())
}

/// Lab (porta 22) > (a, Sotto (profilo P) > (b, c)).
fn lab() -> Albero {
    let mut a = Albero::new();
    a.aggiungi(Nodo::cartella("lab", "Lab", None)).unwrap();
    a.aggiungi(Nodo::cartella("sotto", "Sotto", Some("lab".into())))
        .unwrap();
    for (s, g) in [("a", "lab"), ("b", "sotto"), ("c", "sotto")] {
        a.aggiungi(Nodo::sessione(s, s, Some(g.into()), Protocollo::Ssh))
            .unwrap();
    }
    a.applica(&[
        fissa("lab", Proprieta::Porta, Valore::Intero(22)),
        fissa("sotto", Proprieta::Profilo, testo("P")),
    ])
    .unwrap();
    a
}

fn percorsi(a: &Albero) -> Vec<String> {
    let mut v: Vec<_> = a.nodi().map(|n| a.percorso(&n.id).unwrap()).collect();
    v.sort();
    v
}

const TUTTI: [&str; 5] = ["Lab", "Lab/Sotto", "Lab/Sotto/b", "Lab/Sotto/c", "Lab/a"];

#[test]
fn una_cartella_eliminata_torna_con_i_suoi_valori() {
    let mut a = lab();
    a.elimina("sotto", 1000).unwrap();
    assert_eq!(percorsi(&a), ["Lab", "Lab/a"]);
    assert_eq!(a.fuori().filter(|e| e.con == "sotto").count(), 3);
    // Un profilo rinominato intanto si aggiorna anche nel cestino.
    assert_eq!(a.sostituisci_testo(Proprieta::Profilo, "P", "Q"), 1);
    a.ripristina("sotto", Luogo::Cestino).unwrap();
    assert_eq!(percorsi(&a), TUTTI);
    assert_eq!(a.risolvi("b", Proprieta::Profilo).unwrap().valore, Some(testo("Q")));
    assert_eq!(a.fuori().count(), 0);
    assert!(a.ripristina("sotto", Luogo::Cestino).is_err());
    assert!(a.elimina("manca", 0).is_err());
}

#[test]
fn ripristino_con_la_cartella_eliminata_dopo_o_il_nome_ripreso() {
    let mut a = lab();
    a.elimina("b", 1).unwrap();
    a.elimina("lab", 2).unwrap();
    assert!(a.is_empty());
    // Torna la sessione con le cartelle che la contengono; il resto aspetta nel cestino.
    a.ripristina("b", Luogo::Cestino).unwrap();
    assert_eq!(percorsi(&a), ["Lab", "Lab/Sotto", "Lab/Sotto/b"]);
    a.ripristina("lab", Luogo::Cestino).unwrap();
    assert_eq!(percorsi(&a), TUTTI);

    a.elimina("sotto", 3).unwrap();
    a.crea_cartella(Some("lab"), "sotto").unwrap();
    a.ripristina("sotto", Luogo::Cestino).unwrap();
    assert!(percorsi(&a).contains(&"Lab/Sotto (2)/b".to_owned()));
}

#[test]
fn un_cestino_alterato_con_un_ciclo_non_blocca() {
    let mut a = Albero::new();
    a.aggiungi(Nodo::cartella("x", "X", None)).unwrap();
    a.aggiungi(Nodo::cartella("y", "Y", Some("x".into()))).unwrap();
    a.elimina("x", 1).unwrap();
    let dir = std::env::temp_dir().join(format!("osf-ciclo-{}", std::process::id()));
    let file = dir.join("archivio.json");
    salva(&file, &a, "").unwrap();
    let json = std::fs::read_to_string(&file).unwrap();
    std::fs::write(&file, json.replacen("\"genitore\": null", "\"genitore\": \"y\"", 1)).unwrap();
    let mut letto = carica(&file).unwrap().albero;
    letto.ripristina("x", Luogo::Cestino).unwrap();
    assert!(letto.nodo("x").is_ok() && letto.percorso("y").is_ok());
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn il_cestino_si_salva_senza_segreti_e_cambia_versione() {
    let dir = std::env::temp_dir().join(format!("osf-cestino-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let file = dir.join("archivio.json");
    let versione = || {
        let json: serde_json::Value = serde_json::from_slice(&std::fs::read(&file).unwrap()).unwrap();
        json["versione"].as_u64().unwrap()
    };
    let mut a = Albero::new();
    a.aggiungi(Nodo::cartella("lab", "Lab", None)).unwrap();
    let mut s = Nodo::sessione("s", "s", Some("lab".into()), Protocollo::Ssh);
    s.originale = vec![Sezione {
        nome: "CONNECTION:AUTHENTICATION".into(),
        chiavi: vec![("Password".into(), "OSF-SEGRETO-MARCATO".into())],
    }];
    a.aggiungi(s).unwrap();
    salva(&file, &a, "").unwrap();
    assert_eq!(versione(), 1);

    a.elimina("s", 1234).unwrap();
    salva(&file, &a, "").unwrap();
    assert_eq!(versione(), 9);
    assert!(percorso_copia(&file, 1).exists());
    assert!(!std::fs::read_to_string(&file).unwrap().contains("OSF-SEGRETO-MARCATO"));
    let mut letto = carica(&file).unwrap().albero;
    let e = letto.tolto("s").unwrap();
    assert_eq!((&*e.percorso, e.quando), ("Lab/s", 1234));

    // Svuotato, resta il ricordo delle sole voci importate.
    let nata = letto.duplica("s");
    assert!(nata.is_err(), "nel cestino non si duplica");
    let cartella = letto.crea_cartella(None, "Nuova").unwrap();
    letto.elimina(&cartella, 1).unwrap();
    letto.svuota_cestino();
    salva(&file, &letto, "").unwrap();
    let letto = carica(&file).unwrap().albero;
    assert_eq!(letto.fuori().count(), 0);
    assert!(letto.assente_per_scelta("s") && !letto.assente_per_scelta(&cartella));
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn gli_archiviati_restano_fuori_dal_cestino() {
    let dir = std::env::temp_dir().join(format!("osf-archiviati-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let file = dir.join("archivio.json");
    let mut a = lab();
    a.elimina("a", 1).unwrap();
    a.archivia("c", 2).unwrap();
    a.archivia("sotto", 3).unwrap();
    assert_eq!(percorsi(&a), ["Lab"]);
    assert!(a.ripristina("sotto", Luogo::Cestino).is_err());

    // Svuotare il cestino non li tocca, e il file li riconosce.
    a.svuota_cestino();
    salva(&file, &a, "").unwrap();
    let json: serde_json::Value = serde_json::from_slice(&std::fs::read(&file).unwrap()).unwrap();
    assert_eq!(json["versione"], 11);
    let mut a = carica(&file).unwrap().albero;
    assert_eq!(a.fuori_in(Luogo::Archiviati).count(), 3);
    assert_eq!(a.fuori_in(Luogo::Cestino).count(), 0);

    // La cartella d'origine si ritrova anche rinominata; `c` riporta anche quella che la conteneva.
    a.applica(&[Modifica::Rinomina {
        nodo: "lab".into(),
        nome: "Nuovo".into(),
    }])
    .unwrap();
    let mut b = a.clone();
    b.ripristina("sotto", Luogo::Archiviati).unwrap();
    assert_eq!(percorsi(&b), ["Nuovo", "Nuovo/Sotto", "Nuovo/Sotto/b"]);
    b.ripristina("c", Luogo::Archiviati).unwrap();
    assert!(percorsi(&b).contains(&"Nuovo/Sotto/c".to_owned()));
    a.ripristina("c", Luogo::Archiviati).unwrap();
    assert_eq!(percorsi(&a), ["Nuovo", "Nuovo/Sotto", "Nuovo/Sotto/c"]);

    // Un'archiviata eliminata passa nel cestino, e da li' torna o sparisce.
    a.cambia_luogo("sotto", Luogo::Archiviati, Luogo::Cestino, 9).unwrap();
    assert!(a.cambia_luogo("sotto", Luogo::Archiviati, Luogo::Cestino, 9).is_err());
    assert_eq!(a.tolto("b").unwrap().quando, 9);
    a.ripristina("sotto", Luogo::Cestino).unwrap();
    assert!(percorsi(&a).contains(&"Nuovo/Sotto/b".to_owned()));
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn una_cartella_sparita_si_ricrea_per_un_archiviata() {
    let mut a = lab();
    a.archivia("b", 1).unwrap();
    a.elimina("lab", 2).unwrap();
    a.svuota_cestino();
    a.ripristina("b", Luogo::Archiviati).unwrap();
    assert_eq!(percorsi(&a), ["Lab", "Lab/Sotto", "Lab/Sotto/b"]);
}

#[test]
fn un_reimport_elenca_le_archiviate() {
    let mut a = lab();
    a.archivia("b", 1).unwrap();
    let c = confronta(&a, &lab()).unwrap();
    assert_eq!(c.messe_via[0].luogo, Some(Luogo::Archiviati));
    assert_eq!(unisci(&a, &lab(), &[]).unwrap(), a);
    let u = unisci(&a, &lab(), &["b".into()]).unwrap();
    assert_eq!(percorsi(&u), TUTTI);
}

#[test]
fn un_reimport_non_riporta_da_solo_le_eliminate() {
    let xshell = lab();
    let mut a = lab();
    a.applica(&[fissa("b", Proprieta::Porta, Valore::Intero(2201))])
        .unwrap();
    a.elimina("sotto", 1).unwrap();

    let c = confronta(&a, &xshell).unwrap();
    assert_eq!((c.nuove.len(), c.presenti, c.estranea), (0, 1, false));
    let eliminate: Vec<_> = c.messe_via.iter().map(|e| (&*e.percorso, e.luogo)).collect();
    assert_eq!(
        eliminate,
        [
            ("Lab/Sotto/b", Some(Luogo::Cestino)),
            ("Lab/Sotto/c", Some(Luogo::Cestino))
        ]
    );
    assert_eq!(unisci(&a, &xshell, &[]).unwrap(), a, "nemmeno la cartella vuota");

    // Dal cestino torna com'era nell'app, con la sua cartella; l'altra resta eliminata.
    let u = unisci(&a, &xshell, &["b".into()]).unwrap();
    assert_eq!(percorsi(&u), ["Lab", "Lab/Sotto", "Lab/Sotto/b", "Lab/a"]);
    assert_eq!(
        u.risolvi("b", Proprieta::Porta).unwrap().valore,
        Some(Valore::Intero(2201))
    );
    assert!(u.tolto("c").is_some());

    // A cestino svuotato si elencano ancora, e tornano come in Xshell.
    a.svuota_cestino();
    assert!(
        confronta(&a, &xshell)
            .unwrap()
            .messe_via
            .iter()
            .all(|e| e.luogo.is_none())
    );
    assert_eq!(unisci(&a, &xshell, &[]).unwrap(), a);
    let u = unisci(&a, &xshell, &["b".into()]).unwrap();
    assert_eq!(
        u.risolvi("b", Proprieta::Porta).unwrap().valore,
        Some(Valore::Intero(22))
    );
    assert!(!u.assente_per_scelta("b") && u.assente_per_scelta("c"));

    // Una sessione nuova di Xshell in una cartella eliminata la riporta, senza le altre.
    let mut con_nuova = lab();
    con_nuova
        .aggiungi(Nodo::sessione("d", "d", Some("sotto".into()), Protocollo::Ssh))
        .unwrap();
    let u = unisci(&a, &con_nuova, &[]).unwrap();
    assert_eq!(percorsi(&u), ["Lab", "Lab/Sotto", "Lab/Sotto/d", "Lab/a"]);

    let tutto = sostituisci(&a, &xshell);
    assert_eq!(percorsi(&tutto), TUTTI);
    assert!(!tutto.assente_per_scelta("b"));
}

#[test]
fn un_nome_gia_usato_nell_app_non_crea_due_percorsi_uguali() {
    let mut a = Albero::new();
    a.aggiungi(Nodo::cartella("lab", "Lab", None)).unwrap();
    a.crea_cartella(Some("lab"), "Sotto").unwrap();
    let u = unisci(&a, &lab(), &[]).unwrap();
    assert!(percorsi(&u).contains(&"Lab/Sotto (2)/b".to_owned()));
}

#[test]
fn sessione_nuova_con_la_porta_giusta() {
    let mut a = lab();
    let nuova = |nome: &'static str, protocollo, porta| NuovaSessione {
        cartella: "lab",
        nome,
        protocollo,
        host: "srv.example.invalid",
        utente: "",
        porta,
    };
    // La 22 della cartella non vale per RDP.
    assert_eq!(a.porta_proposta("lab", &Protocollo::Rdp).unwrap(), Some(3389));
    assert_eq!(a.porta_proposta("lab", &Protocollo::Sftp).unwrap(), Some(22));
    let r = a.crea_sessione(&nuova("r", Protocollo::Rdp, 3389)).unwrap();
    assert_eq!(
        a.risolvi(&r, Proprieta::Porta).unwrap().valore,
        Some(Valore::Intero(3389))
    );
    let s = a.crea_sessione(&nuova("s", Protocollo::Ssh, 22)).unwrap();
    assert!(a.nodo(&s).unwrap().proprieta.is_empty(), "la porta uguale si eredita");
    assert_eq!(a.nodo(&s).unwrap().dato(Campo::Host), "srv.example.invalid");

    let prima = a.clone();
    assert!(
        a.crea_sessione(&nuova("S", Protocollo::Ssh, 22)).is_err(),
        "nome occupato"
    );
    assert!(a.crea_sessione(&nuova("x/y", Protocollo::Ssh, 22)).is_err());
    let senza_host = NuovaSessione {
        host: "",
        ..nuova("z", Protocollo::Ssh, 22)
    };
    assert!(a.crea_sessione(&senza_host).is_err());
    assert!(a.crea_cartella(Some(&s), "dentro una sessione").is_err());
    assert_eq!(a, prima);
}

#[test]
fn la_copia_non_condivide_i_segreti() {
    let mut a = lab();
    let passo = Passo {
        id: "passo-1".into(),
        attendi: "Password:".into(),
        invia: Invio::Segreto {
            fonte: Fonte::Passo,
            conferma: false,
        },
        a_capo: true,
    };
    a.applica(&[Modifica::ImpostaPassi {
        nodo: "b".into(),
        impostazione: Impostazione::Fissa(ListaPassi {
            passi: vec![passo],
            timeout: 10,
        }),
    }])
    .unwrap();
    let id = a.duplica("b").unwrap();
    assert_eq!(a.percorso(&id).unwrap(), "Lab/Sotto/b (2)");
    a.verifica_passi().unwrap();
    assert!(a.duplica("lab").is_err());
}

#[test]
fn spostamento_con_porta_e_nome() {
    let mut a = lab();
    a.aggiungi(Nodo::cartella("altra", "Altra", None)).unwrap();
    a.aggiungi(Nodo::sessione("r", "r", Some("altra".into()), Protocollo::Rdp))
        .unwrap();
    let m = a.spostamento("r", "lab").unwrap();
    let indietro = a.inverse(&m).unwrap();
    a.applica(&m).unwrap();
    assert_eq!(a.percorso("r").unwrap(), "Lab/r");
    assert_eq!(
        a.risolvi("r", Proprieta::Porta).unwrap().valore,
        Some(Valore::Intero(3389))
    );
    a.applica(&indietro).unwrap();
    assert!(a.nodo("r").unwrap().proprieta.is_empty());

    // Il profilo invece e' quello della cartella nuova.
    a.applica(&a.spostamento("a", "sotto").unwrap()).unwrap();
    assert_eq!(a.risolvi("a", Proprieta::Profilo).unwrap().valore, Some(testo("P")));
    assert!(a.spostamento("sotto", "altra").is_err());
    a.crea_cartella(Some("altra"), "A").unwrap();
    assert!(a.spostamento("a", "altra").is_err(), "nome occupato");
}
