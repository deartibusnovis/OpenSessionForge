//! R10: ereditarieta' della lista dei passi, archivio versione 2 e lettura dei Login Prompts.

use std::fs;
use std::path::{Path, PathBuf};

use osf_core::archivio::{carica, percorso_copia_v1, salva};
use osf_core::import::importa_cartella;
use osf_core::import_passi::{PassiLetti, leggi_cartella, modifiche, proponi};
use osf_core::passi::{Fonte, Invio, ListaPassi, Passo};
use osf_core::{Albero, Errore, Impostazione, Modifica, Origine};

const MARCA: &str = "SEGRETO-SINTETICO";

fn lab(cartella: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .join("lab/xshell8-sintetico")
        .join(cartella)
}

fn lista(id: &str, testo: &str) -> ListaPassi {
    ListaPassi {
        passi: vec![Passo {
            id: id.into(),
            attendi: String::new(),
            invia: Invio::Testo(testo.into()),
            a_capo: true,
        }],
        timeout: 10,
    }
}

fn id(a: &Albero, percorso: &str) -> String {
    a.trova(percorso).unwrap_or_else(|| panic!("{percorso}")).id.clone()
}

fn imposta(a: &Albero, percorso: &str, impostazione: Impostazione<ListaPassi>) -> Modifica {
    Modifica::ImpostaPassi {
        nodo: id(a, percorso),
        impostazione,
    }
}

fn effettiva(a: &Albero, percorso: &str) -> Option<ListaPassi> {
    a.risolvi_passi(&id(a, percorso)).unwrap().valore
}

#[test]
fn la_lista_propria_sostituisce_quella_della_cartella() {
    let mut a = importa_cartella(&lab("Sessions")).unwrap().albero;
    let (host_a, host_b) = ("Azienda/Linux/Produzione/host-a", "Azienda/Linux/Produzione/host-b");
    let m = [
        imposta(&a, "Azienda", Impostazione::Fissa(lista("p1", "uptime"))),
        imposta(&a, host_b, Impostazione::Fissa(lista("p2", "hostname"))),
        imposta(&a, "Azienda/Rete", Impostazione::Disattiva),
    ];
    let inverse = a.inverse(&m).unwrap();
    let prima = a.clone();
    assert_eq!(
        a.anteprima_passi(&m).unwrap().len(),
        9,
        "tutti i nodi tranne la sessione RDP"
    );
    assert_eq!(a, prima, "l'anteprima non modifica l'albero");
    a.applica(&m).unwrap();

    assert_eq!(effettiva(&a, host_a), Some(lista("p1", "uptime")));
    assert_eq!(effettiva(&a, host_b), Some(lista("p2", "hostname")));
    assert_eq!(effettiva(&a, "Azienda/Rete/host-a"), None);
    let rdp = a.risolvi_passi(&id(&a, "Azienda/Windows/srv-rdp")).unwrap();
    assert_eq!(rdp.origine, Origine::NonApplicabile);

    // Uno spostamento cambia i passi effettivi: l'anteprima lo deve dire.
    let sposta = [Modifica::Sposta {
        nodo: id(&a, "Azienda/Rete/host-a"),
        destinazione: id(&a, "Azienda/Linux"),
    }];
    assert_eq!(a.anteprima_passi(&sposta).unwrap().len(), 1);

    let propaga = a.propaga_passi(&id(&a, "Azienda"), osf_core::albero::Portata::Ramo);
    assert_eq!(propaga.len(), 2);
    let mut b = a.clone();
    b.applica(&propaga).unwrap();
    assert_eq!(effettiva(&b, host_b), Some(lista("p1", "uptime")));

    a.applica(&inverse).unwrap();
    assert!(a.nodi().all(|n| n.passi.eredita()));
}

#[test]
fn modifiche_rifiutate_senza_effetti() {
    let mut a = importa_cartella(&lab("Sessions")).unwrap().albero;
    let prima = a.clone();
    let rdp = imposta(&a, "Azienda/Windows/srv-rdp", Impostazione::Fissa(lista("p", "x")));
    assert!(matches!(a.applica(&[rdp]), Err(Errore::PassiNonApplicabili(_))));
    let doppi = [
        imposta(&a, "Azienda/Linux", Impostazione::Fissa(lista("p", "x"))),
        imposta(&a, "Azienda/Rete", Impostazione::Fissa(lista("p", "y"))),
    ];
    assert!(matches!(a.applica(&doppi), Err(Errore::PassoDuplicato(_))));
    let mut vuota = lista("p", "x");
    vuota.passi.clear();
    let vuota = [imposta(&a, "Azienda", Impostazione::Fissa(vuota))];
    assert!(matches!(a.applica(&vuota), Err(Errore::PassiNonValidi { .. })));
    assert_eq!(a, prima);
}

#[test]
fn archivio_versione_2_solo_con_i_passi() {
    let tmp = std::env::temp_dir().join(format!("osf-passi-{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp);
    let file = tmp.join("archivio.json");
    let mut a = importa_cartella(&lab("Sessions")).unwrap().albero;
    salva(&file, &a, "x").unwrap();
    let v1 = fs::read_to_string(&file).unwrap();
    assert!(v1.contains("\"versione\": 1") && !v1.contains("\"passi\""));

    a.applica(&[imposta(&a, "Azienda", Impostazione::Fissa(lista("p1", "uptime")))])
        .unwrap();
    salva(&file, &a, "x").unwrap();
    assert!(fs::read_to_string(&file).unwrap().contains("\"versione\": 2"));
    assert_eq!(fs::read_to_string(percorso_copia_v1(&file)).unwrap(), v1);
    assert_eq!(
        effettiva(&carica(&file).unwrap().albero, "Azienda/Rete/host-a"),
        Some(lista("p1", "uptime"))
    );

    // Il secondo salvataggio non tocca la copia della versione 1.
    salva(&file, &a, "y").unwrap();
    assert_eq!(fs::read_to_string(percorso_copia_v1(&file)).unwrap(), v1);
    fs::remove_dir_all(&tmp).unwrap();
}

fn letta<'a>(letti: &'a [PassiLetti], nome: &str) -> &'a PassiLetti {
    letti
        .iter()
        .find(|l| l.file.ends_with(&format!("/{nome}.xsh")))
        .unwrap()
}

#[test]
fn login_prompts_senza_segreti() {
    let letti = leggi_cartella(&lab("LoginPrompts")).unwrap();
    assert_eq!(letti.len(), 11);
    assert!(
        !format!("{letti:?}").contains(MARCA),
        "risposta marcata uscita dall'import"
    );

    let a = letta(&letti, "lin-a").lista.as_ref().unwrap();
    assert_eq!(a.passi[0].invia, Invio::Testo("sudo -i".into()));
    let segreto = |conferma| Invio::Segreto {
        fonte: Fonte::Passo,
        conferma,
    };
    assert_eq!(a.passi[1].invia, segreto(false));
    let visibile = letta(&letti, "lin-visibile");
    assert_eq!(visibile.lista.as_ref().unwrap().passi[0].invia, segreto(false));
    assert!(visibile.note[0].contains("trattata come segreto"));
    assert_eq!(
        letta(&letti, "lin-salto").lista.as_ref().unwrap().passi[1].invia,
        segreto(true)
    );
    let cieca = letta(&letti, "lin-cieca");
    assert!(cieca.lista.is_none() && cieca.note[0].contains("non importati"));
    let vuota = letta(&letti, "lin-vuota");
    assert!(vuota.lista.is_none() && vuota.note[0].contains("riga 2: risposta segreta vuota"));
    for nome in ["lin-senza", "srv-rdp"] {
        let l = letta(&letti, nome);
        assert!(l.lista.is_none() && l.note.is_empty(), "{nome}");
    }
}

/// Qualunque gruppo si scelga, ogni sessione esegue gli stessi passi che aveva in Xshell.
#[test]
fn i_gruppi_non_cambiano_i_passi_delle_sessioni() {
    let albero = importa_cartella(&lab("LoginPrompts")).unwrap().albero;
    let letti = leggi_cartella(&lab("LoginPrompts")).unwrap();
    let gruppi = proponi(&albero, &letti);
    let nomi: Vec<_> = gruppi
        .iter()
        .map(|g| (albero.percorso(&g.cartella).unwrap(), g.sessioni.len()))
        .collect();
    assert_eq!(gruppi.len(), 2, "{nomi:?}");
    assert!(nomi.contains(&("Azienda/Linux".into(), 3)) && nomi.contains(&("Azienda/Rete".into(), 2)));

    for scelta in 0..4 {
        let scelti: Vec<_> = gruppi
            .iter()
            .enumerate()
            .filter(|(i, _)| scelta & (1 << i) != 0)
            .map(|(_, g)| g.clone())
            .collect();
        let mut a = albero.clone();
        a.applica(&modifiche(&a, &letti, &scelti).unwrap()).unwrap();
        for l in &letti {
            let avuta = a.risolvi_passi(&l.sessione).unwrap().valore;
            let senza_id =
                |l: &ListaPassi| -> Vec<_> { l.passi.iter().map(|p| (p.attendi.clone(), p.invia.clone())).collect() };
            assert_eq!(
                avuta.as_ref().map(senza_id),
                l.lista.as_ref().map(senza_id),
                "{} con {scelta}",
                l.file
            );
        }
        // Ripetere l'import non cambia nulla.
        assert_eq!(modifiche(&a, &letti, &scelti).unwrap(), vec![]);
    }
}
