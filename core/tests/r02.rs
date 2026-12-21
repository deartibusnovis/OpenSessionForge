//! Caso R02 di REQUIREMENTS.md eseguito sul laboratorio sintetico,
//! confrontato con `tests/fixtures/r02-atteso.json`.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

use osf_core::import::{Esito, importa_cartella, importa_file_singolo};
use osf_core::{Albero, Impostazione, Modifica, Origine, Proprieta, Valore};
use serde_json::Value;

fn repo() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).parent().unwrap().to_path_buf()
}

fn lab() -> PathBuf {
    repo().join("lab/xshell8-sintetico")
}

fn atteso() -> Value {
    let testo = fs::read_to_string(repo().join("tests/fixtures/r02-atteso.json")).unwrap();
    serde_json::from_str(&testo).unwrap()
}

/// Il JSON chiama gli host di Produzione "A" e "B"; nel laboratorio sono host-a e host-b.
fn percorso_lab(chiave: &str) -> String {
    match chiave.rsplit_once('/') {
        Some((base, "A")) if base.ends_with("Produzione") => format!("{base}/host-a"),
        Some((base, "B")) if base.ends_with("Produzione") => format!("{base}/host-b"),
        _ => chiave.to_string(),
    }
}

fn id(a: &Albero, percorso: &str) -> String {
    a.trova(&percorso_lab(percorso))
        .unwrap_or_else(|| panic!("manca {percorso}"))
        .id
        .clone()
}

fn proprieta(nome: &str) -> Proprieta {
    match nome {
        "porta" => Proprieta::Porta,
        "profilo" => Proprieta::Profilo,
        "timeout" => Proprieta::Timeout,
        "gateway" => Proprieta::Gateway,
        altro => panic!("proprieta' sconosciuta {altro}"),
    }
}

/// Nel JSON "locale" indica un valore fissato sulla sessione stessa;
/// per le cartelle l'origine e' sempre il percorso.
fn origine_json(a: &Albero, nodo: &str, o: &Origine) -> String {
    let n = a.trova(&percorso_lab(nodo)).unwrap();
    let sessione = matches!(n.tipo, osf_core::Tipo::Sessione(_));
    match o {
        Origine::Nodo(id) if sessione && *id == n.id => "locale".into(),
        Origine::Nodo(id) => a.percorso(id).unwrap(),
        Origine::Predefinito => "predefinito".into(),
        Origine::NonApplicabile => "non applicabile (SSH)".into(),
    }
}

fn valore_json(v: &Option<Valore>) -> Value {
    match v {
        None => Value::Null,
        Some(Valore::Intero(n)) => Value::from(*n),
        Some(Valore::Testo(t)) => Value::from(t.as_str()),
    }
}

fn verifica(a: &Albero, passo: &str, atteso: &Value) {
    for (nodo, props) in atteso.as_object().unwrap() {
        for (p, exp) in props.as_object().unwrap() {
            let r = a.risolvi(&id(a, nodo), proprieta(p)).unwrap();
            let got_v = valore_json(&r.valore);
            let got_o = origine_json(a, nodo, &r.origine);
            assert_eq!(got_v, exp["valore"], "{passo}: valore di {p} su {nodo}");
            assert_eq!(
                got_o,
                exp["origine"].as_str().unwrap(),
                "{passo}: origine di {p} su {nodo}"
            );
        }
    }
}

fn imposta(a: &Albero, nodo: &str, p: Proprieta, imp: Impostazione) -> Modifica {
    Modifica::Imposta {
        nodo: id(a, nodo),
        proprieta: p,
        impostazione: imp,
    }
}

fn intero(n: i64) -> Impostazione {
    Impostazione::Fissa(Valore::Intero(n))
}

fn testo(t: &str) -> Impostazione {
    Impostazione::Fissa(Valore::Testo(t.into()))
}

#[test]
fn r02_tutti_i_passi() {
    let j = atteso();
    let passi: BTreeMap<String, &Value> = j["passi"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| (p["id"].as_str().unwrap().to_string(), &p["atteso"]))
        .collect();

    let mut a = importa_cartella(&lab().join("Sessions")).unwrap().albero;
    verifica(&a, "0", passi["0-dopo-import"]);

    let m = [
        imposta(&a, "Azienda", Proprieta::Porta, intero(2200)),
        imposta(&a, "Azienda", Proprieta::Profilo, testo("Q")),
        imposta(&a, "Azienda", Proprieta::Timeout, intero(120)),
    ];
    a.applica(&m).unwrap();
    verifica(&a, "1", passi["1-modifica-azienda"]);

    let m = [imposta(
        &a,
        "Azienda/Linux/Produzione/B",
        Proprieta::Porta,
        Impostazione::Eredita,
    )];
    a.applica(&m).unwrap();
    verifica(&a, "2", passi["2-ripristina-porta-b"]);

    let m = [imposta(&a, "Azienda/Linux/Produzione", Proprieta::Profilo, testo("R"))];
    a.applica(&m).unwrap();
    verifica(&a, "3", passi["3-profilo-locale-produzione"]);

    let m = [imposta(
        &a,
        "Azienda/Windows",
        Proprieta::Gateway,
        testo("gw-rdp.example.invalid"),
    )];
    a.applica(&m).unwrap();
    verifica(&a, "4", passi["4-rd-gateway-cartella-windows"]);

    // Passo 5: anteprima dello spostamento, poi annullamento.
    let prima = a.clone();
    let sposta = [Modifica::Sposta {
        nodo: id(&a, "Azienda/Linux/Produzione"),
        destinazione: id(&a, "Azienda/Rete"),
    }];
    let anteprima = a.anteprima(&sposta).unwrap();
    let tipi: Vec<&str> = anteprima
        .iter()
        .map(|v| match v {
            osf_core::albero::Variazione::Identita { .. } => "identita",
            osf_core::albero::Variazione::Destinazione { .. } => "destinazione",
            osf_core::albero::Variazione::Valore { .. } => "valore",
        })
        .collect();
    for t in j["passi"][5]["atteso"]["anteprima_mostra"].as_array().unwrap() {
        assert!(tipi.contains(&t.as_str().unwrap()), "l'anteprima deve mostrare {t}");
    }
    // Produzione, host-a e host-b cambiano percorso.
    assert_eq!(tipi.iter().filter(|t| **t == "identita").count(), 3);
    // Annullare = non chiamare applica: nessuna variazione applicata.
    assert_eq!(a, prima, "variazioni_applicate deve essere 0");
}

#[test]
fn import_ripetibile_senza_duplicati_e_originali_invariati() {
    let sessioni = lab().join("Sessions");
    let impronta = |dir: &Path| -> Vec<(PathBuf, Vec<u8>)> {
        let mut out = Vec::new();
        let mut coda = vec![dir.to_path_buf()];
        while let Some(d) = coda.pop() {
            for e in fs::read_dir(d).unwrap() {
                let p = e.unwrap().path();
                if p.is_dir() {
                    coda.push(p)
                } else {
                    out.push((p.clone(), fs::read(&p).unwrap()))
                }
            }
        }
        out.sort();
        out
    };
    let prima = impronta(&sessioni);
    let uno = importa_cartella(&sessioni).unwrap();
    let due = importa_cartella(&sessioni).unwrap();
    assert_eq!(uno.albero, due.albero, "stessi id e stessi valori a ogni import");
    assert_eq!(impronta(&sessioni), prima, "gli originali non cambiano");

    // 5 cartelle (Azienda, Linux, Produzione, Rete, Windows) e 5 sessioni.
    assert_eq!(uno.albero.len(), 10);
    // I due host-a omonimi restano distinti.
    let a1 = uno.albero.trova("Azienda/Linux/Produzione/host-a").unwrap();
    let a2 = uno.albero.trova("Azienda/Rete/host-a").unwrap();
    assert_ne!(a1.id, a2.id);
    assert!(
        uno.rapporto.iter().all(|r| r.esito == Esito::Importata),
        "{:?}",
        uno.rapporto
    );
}

#[test]
fn casi_limite_conservati_e_segnalati() {
    let mut a = Albero::new();
    a.aggiungi(osf_core::Nodo::cartella("casi", "casi-limite", None))
        .unwrap();
    let cartella = "casi".to_string();

    let esito = importa_file_singolo(&mut a, &lab().join("casi-limite/campi-sconosciuti.xsh"), &cartella).unwrap();
    let Esito::Parziale(note) = esito else {
        panic!("atteso parziale, ottenuto {esito:?}")
    };
    assert!(note.iter().any(|n| n.contains("[SEZIONE:FUTURA]")), "{note:?}");
    assert!(note.iter().any(|n| n.contains("CONNECTION/ChiaveFutura")), "{note:?}");
    let nodo = a.trova("casi-limite/campi-sconosciuti").unwrap();
    assert!(
        nodo.originale.iter().any(|s| s.nome == "SEZIONE:FUTURA"),
        "la sezione ignota resta nel nodo"
    );

    // Malformato: manca CONNECTION/Protocol (la sezione e' rotta), quindi escluso con motivo.
    let esito = importa_file_singolo(&mut a, &lab().join("casi-limite/malformato.xsh"), &cartella).unwrap();
    assert!(
        matches!(esito, Esito::Esclusa(ref m) if m.contains("Protocol")),
        "{esito:?}"
    );
}

#[test]
fn nessun_segreto_nei_valori_importati() {
    let imp = importa_cartella(&lab().join("Sessions")).unwrap();
    for n in imp.albero.nodi() {
        for s in &n.originale {
            for (k, v) in &s.chiavi {
                if ["Password", "Passphrase", "Pkcs11Pin"].contains(&k.as_str()) || k.starts_with("ExpectSend_Send_") {
                    assert!(v.is_empty(), "il laboratorio deve avere {k} vuoto");
                }
            }
        }
    }
}
