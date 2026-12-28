//! Il ritorno a una versione precedente, visto anche dall'altro dispositivo.

mod comune;

use comune::{A, B, PRODUZIONE, coppia, testo};
use osf_core::Proprieta;
use osf_sincronia::foto::{Collegamenti, Collegamento};
use osf_sincronia::ripristino::prepara;

#[test]
fn torna_e_arriva_all_altro() {
    let (mut w, mut f, mut d) = coppia();
    let vecchia = d.foto();
    let (a, b) = (format!("nodo:{}", w.id(A)), format!("nodo:{}", w.id(B)));
    let dentro_prima = w.dati.albero.nodi().count();

    // Tolta per sempre, modificata, aggiunta, e un'impronta cambiata.
    let id = w.id(A);
    w.dati.albero.elimina(&id, 100).unwrap();
    w.dati.albero.svuota_cestino();
    w.imposta(B, Proprieta::Colore, testo("rosso"));
    let radice = Some(w.id(PRODUZIONE));
    w.dati
        .albero
        .aggiungi(osf_core::Nodo::cartella("nuova", "Nuova", radice))
        .unwrap();
    let host = "ssh:host-a.example.invalid:22";
    // Accettata su entrambi: un'impronta cambiata altrove sarebbe una domanda.
    for p in [&mut w, &mut f] {
        p.dati.impronte.insert(host.into(), "SHA256:due".into());
    }
    w.sincronizza(&mut d);
    f.sincronizza(&mut d);
    assert!(f.dati.albero.trova(A).is_none());

    let (dopo, cosa) = prepara(&vecchia, &w.dati).unwrap();
    assert_eq!(cosa.tornano, [a]);
    assert_eq!(cosa.spariscono, ["nodo:nuova"]);
    assert_eq!(cosa.cambiano, [b]);
    assert!(cosa.uguali > 5);
    w.dati = dopo;
    let e = w.sincronizza(&mut d).unwrap();
    assert!(e.conflitti.is_empty() && e.avvisi.is_empty(), "{e:?}");
    let e = f.sincronizza(&mut d).unwrap();
    assert!(e.conflitti.is_empty() && e.avvisi.is_empty(), "{e:?}");
    for p in [&w, &f] {
        assert_eq!(p.dati.albero.nodi().count(), dentro_prima);
        assert!(p.dati.albero.trova(A).is_some());
        assert_eq!(p.dati.impronte[host], "SHA256:due", "l'impronta resta quella di adesso");
    }
    assert!(prepara(&vecchia, &w.dati).unwrap().1.is_empty());
}

#[test]
fn collegamenti_di_allora() {
    let (mut w, _, mut d) = coppia();
    let senza = d.foto();
    let voce = |v: &str| Collegamento {
        fornitore: "dashlane".into(),
        voce: v.into(),
        titolo: "Lab".into(),
    };
    let con = |di: &[(&str, &str)]| {
        Some(Collegamenti {
            voci: di.iter().map(|(k, v)| ((*k).into(), voce(v))).collect(),
            ..Collegamenti::default()
        })
    };
    w.dati.collegamenti = con(&[("sessione:a", "v1"), ("sessione:b", "v2")]);
    w.sincronizza(&mut d);
    let vecchia = d.foto();
    let adesso = con(&[("sessione:a", "v9"), ("sessione:c", "v3")]);
    w.dati.collegamenti = adesso.clone();

    // Una versione che non li conosceva non li toglie.
    assert_eq!(prepara(&senza, &w.dati).unwrap().0.collegamenti, adesso);

    // Una password salvata qui resta.
    w.dati
        .collegamenti
        .as_mut()
        .unwrap()
        .occupati
        .insert("sessione:b".into());
    let (dopo, cosa) = prepara(&vecchia, &w.dati).unwrap();
    let c = dopo.collegamenti.unwrap();
    assert_eq!(c.voci.len(), 1);
    assert_eq!(c.voci["sessione:a"].voce, "v1");
    assert_eq!(cosa.cambiano, ["collegamento:sessione:a"]);
    assert_eq!(cosa.spariscono, ["collegamento:sessione:c"]);

    // Vault chiuso: non si toccano.
    w.dati.collegamenti = None;
    let (dopo, cosa) = prepara(&vecchia, &w.dati).unwrap();
    assert!(dopo.collegamenti.is_none() && cosa.is_empty());
}
