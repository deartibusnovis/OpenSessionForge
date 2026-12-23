//! Dati di una sessione modificati nell'app: nome, host, utente, protocollo e descrizione.

use std::fs;
use std::path::Path;

use osf_core::albero::AI_SOLA_LETTURA;
use osf_core::archivio::{carica, percorso_copia, salva};
use osf_core::dati::Campo;
use osf_core::import::importa_cartella;
use osf_core::unione::unisci;
use osf_core::{Albero, Errore, Impostazione, Modifica, Proprieta, Protocollo, Valore};

const A: &str = "Azienda/Linux/Produzione/host-a";
const B: &str = "Azienda/Linux/Produzione/host-b";

fn lab() -> Albero {
    let radice = Path::new(env!("CARGO_MANIFEST_DIR")).parent().unwrap();
    importa_cartella(&radice.join("lab/xshell8-sintetico/Sessions"))
        .unwrap()
        .albero
}

fn id(a: &Albero, percorso: &str) -> String {
    a.trova(percorso).unwrap().id.clone()
}

fn dato(a: &Albero, percorso: &str, campo: Campo, valore: Option<&str>) -> Modifica {
    Modifica::ImpostaDato {
        nodo: id(a, percorso),
        campo,
        valore: valore.map(str::to_owned),
    }
}

fn rinomina(a: &Albero, percorso: &str, nome: &str) -> Modifica {
    Modifica::Rinomina {
        nodo: id(a, percorso),
        nome: nome.into(),
    }
}

fn porta(a: &Albero, percorso: &str) -> i64 {
    match a.risolvi(&id(a, percorso), Proprieta::Porta).unwrap().valore {
        Some(Valore::Intero(p)) => p,
        altro => panic!("{altro:?}"),
    }
}

#[test]
fn dati_propri_e_ritorno_a_quelli_importati() {
    let mut a = lab();
    let importato = a.trova(A).unwrap().dato(Campo::Host).to_owned();
    let m = [
        dato(&a, A, Campo::Host, Some("nuovo.example.invalid")),
        dato(&a, A, Campo::Utente, Some("altro-utente")),
        dato(&a, A, Campo::Descrizione, Some("")),
    ];
    let inverse = a.inverse(&m).unwrap();
    a.applica(&m).unwrap();
    let n = a.trova(A).unwrap();
    assert_eq!(n.dato(Campo::Host), "nuovo.example.invalid");
    assert_eq!(n.dato(Campo::Utente), "altro-utente");
    assert_eq!(n.dato(Campo::Descrizione), "", "vuota di proposito");
    assert_eq!(n.dato_importato(Campo::Host), importato);
    a.applica(&inverse).unwrap();
    assert!(a.trova(A).unwrap().propri.vuoti());
    assert_eq!(a.trova(A).unwrap().dato(Campo::Host), importato);
}

#[test]
fn valori_rifiutati_senza_effetti() {
    let mut a = lab();
    let prima = a.clone();
    let rifiutate = [
        dato(&a, A, Campo::Host, Some("")),
        dato(&a, A, Campo::Host, Some("host con spazi")),
        dato(&a, A, Campo::Host, Some("lab-user@host.example.invalid")),
        dato(&a, A, Campo::Host, Some("host.example.invalid:22")),
        dato(&a, A, Campo::Utente, Some("")),
        dato(&a, A, Campo::Descrizione, Some("due\nrighe")),
        dato(&a, "Azienda", Campo::Host, Some("host.example.invalid")),
        rinomina(&a, A, ""),
        rinomina(&a, A, "a/b"),
        rinomina(&a, A, "HOST-B"),
    ];
    for m in rifiutate {
        let e = a.applica(std::slice::from_ref(&m));
        assert!(matches!(e, Err(Errore::NonValido(_))), "{m:?}: {e:?}");
    }
    assert_eq!(a, prima);
    a.applica(&[dato(&a, A, Campo::Host, Some("2001:db8::1"))]).unwrap();
}

#[test]
fn rinomina_sessione_e_cartella() {
    let mut a = lab();
    let nodo = id(&a, A);
    // Cambiare solo le maiuscole del proprio nome e' ammesso.
    a.applica(&[rinomina(&a, A, "Host-A")]).unwrap();
    let m = [rinomina(&a, "Azienda/Linux", "Server")];
    let inverse = a.inverse(&m).unwrap();
    a.applica(&m).unwrap();
    assert_eq!(a.percorso(&nodo).unwrap(), "Azienda/Server/Produzione/Host-A");
    // Reimportando, la sessione rinominata si riconosce: niente doppioni.
    assert_eq!(unisci(&a, &lab(), &[]).unwrap(), a);
    a.applica(&inverse).unwrap();
    assert_eq!(a.percorso(&nodo).unwrap(), "Azienda/Linux/Produzione/Host-A");
}

#[test]
fn il_protocollo_porta_con_se_la_porta_standard() {
    let mut a = lab();
    let prima = a.clone();
    assert_eq!((porta(&a, A), porta(&a, B)), (22, 2222));
    let mut inverse = Vec::new();
    for s in [A, B] {
        let m = a.cambio_protocollo(&id(&a, s), Protocollo::Rdp).unwrap();
        inverse.push(a.inverse(&m).unwrap());
        a.applica(&m).unwrap();
    }
    assert_eq!((porta(&a, A), porta(&a, B)), (3389, 2222), "una porta scelta resta");
    // Tornando a SSH la porta e' di nuovo quella che arriva dalla cartella.
    let m = a.cambio_protocollo(&id(&a, A), Protocollo::Ssh).unwrap();
    a.applica(&m).unwrap();
    assert_eq!(porta(&a, A), 22);
    assert!(a.trova(A).unwrap().impostazione(Proprieta::Porta).eredita());
    a.applica(&a.inverse(&m).unwrap()).unwrap();
    for i in inverse.iter().rev() {
        a.applica(i).unwrap();
    }
    for s in [A, B] {
        let (x, y) = (a.trova(s).unwrap(), prima.trova(s).unwrap());
        assert_eq!((&x.tipo, &x.proprieta), (&y.tipo, &y.proprieta));
    }
}

#[test]
fn il_protocollo_non_butta_via_un_gateway_proprio() {
    let mut a = lab();
    let rdp = id(&a, "Azienda/Windows/srv-rdp");
    a.applica(&[Modifica::Imposta {
        nodo: rdp.clone(),
        proprieta: Proprieta::Gateway,
        impostazione: Impostazione::Fissa(Valore::Testo("gw.example.invalid".into())),
    }])
    .unwrap();
    let m = Modifica::CambiaProtocollo {
        nodo: rdp,
        protocollo: Protocollo::Ssh,
    };
    assert!(matches!(a.applica(&[m]), Err(Errore::NonValido(_))));
}

#[test]
fn archivio_versione_3_solo_con_dati_propri() {
    let tmp = std::env::temp_dir().join(format!("osf-dati-{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp);
    let file = tmp.join("archivio.json");
    let mut a = lab();
    // Nome e protocollo c'erano gia' nel formato 1.
    a.applica(&[rinomina(&a, A, "rinominata")]).unwrap();
    salva(&file, &a, "x").unwrap();
    let v1 = fs::read_to_string(&file).unwrap();
    assert!(v1.contains("\"versione\": 1") && !v1.contains("\"propri\""));
    a.applica(&[dato(&a, B, Campo::Host, Some("nuovo.example.invalid"))])
        .unwrap();
    salva(&file, &a, "x").unwrap();
    assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 3"));
    assert_eq!(fs::read_to_string(percorso_copia(&file, 1)).unwrap(), v1);
    let letto = carica(&file).unwrap().albero;
    assert_eq!(letto.trova(B).unwrap().dato(Campo::Host), "nuovo.example.invalid");
    fs::remove_dir_all(&tmp).unwrap();
}

#[test]
fn archivio_versione_7_solo_con_il_blocco_per_inattivita() {
    let tmp = std::env::temp_dir().join(format!("osf-inattivita-{}", std::process::id()));
    let file = tmp.join("archivio.json");
    let mut a = lab();
    salva(&file, &a, "x").unwrap();
    assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 1"));
    let blocco = |a: &Albero, dove: &str, i| Modifica::Imposta {
        nodo: id(a, dove),
        proprieta: Proprieta::BloccoInattivita,
        impostazione: i,
    };
    // 5 minuti dalla cartella, mai sull'host b.
    let m = [
        blocco(&a, "Azienda/Linux", Impostazione::Fissa(Valore::Intero(5))),
        blocco(&a, B, Impostazione::Disattiva),
    ];
    a.applica(&m).unwrap();
    salva(&file, &a, "x").unwrap();
    assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 7"));
    assert!(percorso_copia(&file, 1).exists());
    let letto = carica(&file).unwrap().albero;
    let minuti = |dove: &str| {
        letto
            .risolvi(&id(&letto, dove), Proprieta::BloccoInattivita)
            .unwrap()
            .valore
    };
    assert_eq!(minuti(A), Some(Valore::Intero(5)));
    assert_eq!(minuti(B), None);
    assert_eq!(minuti("Azienda/Windows/srv-rdp"), None);
    fs::remove_dir_all(&tmp).unwrap();
}

/// «Mai» e' una scelta: un'app che non la conosce non deve poterla perdere, nemmeno dal cestino.
#[test]
fn archivio_versione_10_solo_con_l_accesso_degli_agenti() {
    let tmp = std::env::temp_dir().join(format!("osf-agenti-{}", std::process::id()));
    let file = tmp.join("archivio.json");
    let mut a = lab();
    let accesso = |a: &Albero, dove: &str, i| Modifica::Imposta {
        nodo: id(a, dove),
        proprieta: Proprieta::AccessoAi,
        impostazione: i,
    };
    let letture = Valore::Testo(AI_SOLA_LETTURA.into());
    let m = [
        accesso(&a, "Azienda", Impostazione::Fissa(letture.clone())),
        accesso(&a, B, Impostazione::Disattiva),
    ];
    a.applica(&m).unwrap();
    salva(&file, &a, "x").unwrap();
    assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 10"));
    let letto = carica(&file).unwrap().albero;
    let valore = |dove: &str| {
        letto
            .risolvi(&id(&letto, dove), Proprieta::AccessoAi)
            .ok()
            .and_then(|r| r.valore)
    };
    assert_eq!(valore(A), Some(letture));
    assert_eq!(valore(B), None);
    assert_eq!(valore("Azienda/Windows/srv-rdp"), None, "solo SSH");
    fs::remove_dir_all(&tmp).unwrap();
}

#[test]
fn archivio_versione_4_solo_con_gli_appunti_impostati() {
    let tmp = std::env::temp_dir().join(format!("osf-appunti-{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp);
    let file = tmp.join("archivio.json");
    let mut a = lab();
    let w = id(&a, "Azienda/Windows");
    a.applica(&[Modifica::Imposta {
        nodo: w.clone(),
        proprieta: Proprieta::Appunti,
        impostazione: Impostazione::Disattiva,
    }])
    .unwrap();
    salva(&file, &a, "x").unwrap();
    assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 4"));
    let mut letto = carica(&file).unwrap().albero;
    let rdp = id(&letto, "Azienda/Windows/srv-rdp");
    assert_eq!(letto.risolvi(&rdp, Proprieta::Appunti).unwrap().valore, None);
    // Tornando a ereditare il file torna leggibile dalle app precedenti.
    letto
        .applica(&[Modifica::Imposta {
            nodo: w,
            proprieta: Proprieta::Appunti,
            impostazione: Impostazione::Eredita,
        }])
        .unwrap();
    salva(&file, &letto, "x").unwrap();
    assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 1"));
    fs::remove_dir_all(&tmp).unwrap();
}

#[test]
fn archivio_versione_8_solo_con_una_sessione_sftp() {
    let tmp = std::env::temp_dir().join(format!("osf-sftp-{}", std::process::id()));
    let file = tmp.join("archivio.json");
    let mut a = lab();
    salva(&file, &a, "x").unwrap();
    let v1 = fs::read_to_string(&file).unwrap();
    // SSH e SFTP hanno la stessa porta: quella propria di B resta, quella ereditata di A anche.
    for s in [A, B] {
        let m = a.cambio_protocollo(&id(&a, s), Protocollo::Sftp).unwrap();
        a.applica(&m).unwrap();
    }
    assert_eq!((porta(&a, A), porta(&a, B)), (22, 2222));
    // Il gateway vale solo per RDP, i passi dopo il login solo per SSH.
    let gateway = Modifica::Imposta {
        nodo: id(&a, A),
        proprieta: Proprieta::Gateway,
        impostazione: Impostazione::Fissa(Valore::Testo("gw.example.invalid".into())),
    };
    assert!(a.applica(&[gateway]).is_err());
    salva(&file, &a, "x").unwrap();
    let v8 = fs::read_to_string(&file).unwrap();
    assert!(v8.contains("\"versione\": 8"));
    assert_eq!(fs::read_to_string(percorso_copia(&file, 1)).unwrap(), v1);
    assert_eq!(carica(&file).unwrap().albero, a);

    // Una sessione importata quando l'app non conosceva SFTP ora si apre.
    let prima = v8
        .replace("\"versione\": 8", "\"versione\": 1")
        .replace("\"Sessione\": \"Sftp\"", "\"Sessione\": {\"Altro\": \"SFTP\"}");
    assert!(prima.contains("Altro"));
    fs::write(&file, prima).unwrap();
    assert_eq!(carica(&file).unwrap().albero, a);
    fs::remove_dir_all(&tmp).unwrap();
}
