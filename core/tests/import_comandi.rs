//! Import dei Quick Commands di Xshell sul laboratorio sintetico.

use std::path::{Path, PathBuf};

use osf_core::comandi::Insiemi;
use osf_core::import::importa_cartella;
use osf_core::import_comandi::{assegna, cartella_insiemi, leggi_cartella, proponi};
use osf_core::{Albero, Impostazione, Modifica, Proprieta, Valore};

fn sessioni() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../lab/xshell8-sintetico/QuickCommands/Sessions")
}

fn assegnate(a: &Albero, m: &[Modifica]) -> Vec<(String, String)> {
    let mut v: Vec<_> = m
        .iter()
        .map(|m| match m {
            Modifica::Imposta {
                nodo,
                proprieta: Proprieta::QuickCommands,
                impostazione: Impostazione::Fissa(Valore::Testo(t)),
            } => (a.percorso(nodo).unwrap(), t.clone()),
            _ => panic!("modifica inattesa"),
        })
        .collect();
    v.sort();
    v
}

#[test]
fn insiemi_nomi_e_note() {
    let letti = leggi_cartella(&cartella_insiemi(&sessioni()).unwrap()).unwrap();
    let nomi: Vec<_> = letti
        .insiemi
        .iter()
        .map(|i| (i.nome.as_str(), i.comandi.len()))
        .collect();
    assert_eq!(
        nomi,
        [("Base", 3), ("Lab", 2)],
        "i file di una sottocartella formano un insieme solo"
    );
    let righe = &letti.insiemi[0].comandi[1];
    assert_eq!((righe.testo.as_str(), righe.invio), ("cd /var/log\nls -l", true));
    assert!(
        !letti.insiemi[0].comandi[2].invio,
        "senza a capo il testo resta sulla riga"
    );
    let prompt = &letti.insiemi[1].comandi[1];
    assert_eq!(prompt.testo, "PS1='\\[\\033[1m\\]\\u@\\h:\\w'\nclear");
    // Lo script, la destinazione sconosciuta e l'insieme vuoto si dicono; i testi no.
    assert_eq!(letti.note.len(), 3, "{:?}", letti.note);
    assert!(
        letti
            .note
            .iter()
            .all(|n| !n.contains("prova.js") && !n.contains("ss -tlnp"))
    );

    // Ripetuto non duplica; con lo stesso nome ma altri comandi ne nasce un altro.
    let mut presenti = Insiemi::default();
    for p in proponi(&presenti, &letti.insiemi) {
        assert!(!p.presente);
        presenti.voci.insert(p.nome, p.comandi);
    }
    assert!(proponi(&presenti, &letti.insiemi).iter().all(|p| p.presente));
    presenti.voci.get_mut("Base").unwrap().pop();
    let nomi: Vec<_> = proponi(&presenti, &letti.insiemi).into_iter().map(|p| p.nome).collect();
    assert_eq!(nomi, ["Base (2)", "Lab"]);
}

#[test]
fn assegnati_dove_li_usa_xshell() {
    let mut a = importa_cartella(&sessioni()).unwrap().albero;
    let letti = leggi_cartella(&cartella_insiemi(&sessioni()).unwrap()).unwrap();
    let proposte = proponi(&Insiemi::default(), &letti.insiemi);
    let coppia = |p: &str, i: &str| (p.to_owned(), i.to_owned());
    // Tutta la cartella Linux usa «Base»; in Rete una sessione non ha insieme, quindi va solo sull'altra.
    let (m, mancanti) = assegna(&a, &proposte);
    assert_eq!(
        assegnate(&a, &m),
        [coppia("Azienda/Linux", "Base"), coppia("Azienda/Rete/sw-a", "Lab")]
    );
    assert_eq!(mancanti, 1);

    // Cio' che e' gia' impostato non cambia.
    let id = a.trova("Azienda/Linux/lin-a").unwrap().id.clone();
    a.applica(&[Modifica::Imposta {
        nodo: id,
        proprieta: Proprieta::QuickCommands,
        impostazione: Impostazione::Disattiva,
    }])
    .unwrap();
    let (m, _) = assegna(&a, &proposte);
    assert_eq!(
        assegnate(&a, &m),
        [
            coppia("Azienda/Linux/lin-b", "Base"),
            coppia("Azienda/Rete/sw-a", "Lab")
        ]
    );
    a.applica(&m).unwrap();
    assert!(assegna(&a, &proposte).0.is_empty());
}
