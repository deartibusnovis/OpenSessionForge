//! Regole dei conflitti (R09) fra due dispositivi, con il laboratorio sintetico.

mod comune;

use comune::*;
use osf_core::cestino::{Luogo, NuovaSessione};
use osf_core::comandi::{Comando, InviaA};
use osf_core::dati::Campo;
use osf_core::passi::{Invio, ListaPassi, Passo};
use osf_core::{Impostazione, Modifica, Proprieta, Protocollo, Valore};
use osf_sincronia::unione::{Avviso, Esito, Scelta};

fn uguali(w: &Dispositivo, f: &Dispositivo) {
    assert_eq!(w.foto(), f.foto());
}

fn campi(e: &Esito) -> Vec<&str> {
    let nome = |c: &'_ osf_sincronia::unione::Conflitto| c.punto.campo.is_some();
    assert!(e.conflitti.iter().all(nome));
    e.conflitti.iter().map(|c| c.punto.campo.as_deref().unwrap()).collect()
}

fn nuova(d: &mut Dispositivo, cartella: &str, nome: &str) -> String {
    let cartella = d.id(cartella);
    let s = NuovaSessione {
        cartella: &cartella,
        nome,
        protocollo: Protocollo::Ssh,
        host: "nuovo.example.invalid",
        utente: "lab-user",
        porta: 22,
    };
    d.dati.albero.crea_sessione(&s).unwrap()
}

fn rinomina(d: &mut Dispositivo, percorso: &str, nome: &str) {
    let nodo = d.id(percorso);
    d.applica(Modifica::Rinomina {
        nodo,
        nome: nome.into(),
    });
}

fn elimina(d: &mut Dispositivo, percorso: &str) {
    let id = d.id(percorso);
    d.dati.albero.elimina(&id, 100).unwrap();
}

#[test]
fn campi_diversi_si_uniscono() {
    let (mut w, mut f, mut d) = coppia();
    w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    f.imposta(A, Proprieta::Colore, testo("rosso"));
    f.imposta(B, Proprieta::Porta, Valore::Intero(2022));
    w.sincronizza(&mut d);
    let e = f.sincronizza(&mut d).unwrap();
    assert!(e.conflitti.is_empty() && e.avvisi.is_empty());
    w.sincronizza(&mut d);
    uguali(&w, &f);
    assert_eq!(w.valore(A, Proprieta::Porta), Some(Valore::Intero(2222)));
    assert_eq!(w.valore(A, Proprieta::Colore), Some(testo("rosso")));
    let scritture = d.scritture;
    w.sincronizza(&mut d);
    f.sincronizza(&mut d);
    assert_eq!(d.scritture, scritture, "senza modifiche non si pubblica");
}

#[test]
fn stessa_proprieta_conserva_le_due_varianti_fino_alla_scelta() {
    for scelta in [Scelta::Locale, Scelta::Remoto] {
        let (mut w, mut f, mut d) = coppia();
        w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
        f.imposta(A, Proprieta::Porta, Valore::Intero(2022));
        w.sincronizza(&mut d);
        f.imposta(B, Proprieta::Colore, testo("blu"));
        // Resta aperto finche' non si sceglie, e il resto passa.
        for _ in 0..3 {
            let e = f.sincronizza(&mut d).unwrap();
            assert_eq!(campi(&e), ["p:Porta"]);
            assert!(w.sincronizza(&mut d).unwrap().conflitti.is_empty());
            assert_eq!(f.valore(A, Proprieta::Porta), Some(Valore::Intero(2022)));
            assert_eq!(w.valore(A, Proprieta::Porta), Some(Valore::Intero(2222)));
            assert_eq!(w.valore(B, Proprieta::Colore), Some(testo("blu")));
        }
        let e = f.sincronizza(&mut d).unwrap();
        let p = e.conflitti[0].punto.clone();
        assert!(f.scegli(&mut d, e, &p, scelta).conflitti.is_empty());
        assert!(w.sincronizza(&mut d).unwrap().conflitti.is_empty());
        uguali(&w, &f);
        let vince = if scelta == Scelta::Locale { 2022 } else { 2222 };
        assert_eq!(w.valore(A, Proprieta::Porta), Some(Valore::Intero(vince)));
    }
}

#[test]
fn stessa_modifica_nessuna_domanda() {
    let (mut w, mut f, mut d) = coppia();
    for x in [&mut w, &mut f] {
        x.imposta(A, Proprieta::Porta, Valore::Intero(2222));
        elimina(x, B);
    }
    f.dati
        .albero
        .cambia_luogo(
            &laboratorio().albero.trova(B).unwrap().id,
            Luogo::Cestino,
            Luogo::Cestino,
            999,
        )
        .unwrap();
    w.sincronizza(&mut d);
    assert!(f.sincronizza(&mut d).unwrap().conflitti.is_empty());
    w.sincronizza(&mut d);
    uguali(&w, &f);
}

#[test]
fn prima_unione_senza_doppioni_e_senza_scelte_nascoste() {
    let mut d = Deposito::nuovo();
    let mut w = Dispositivo::nuovo("windows", laboratorio());
    let mut f = Dispositivo::nuovo("fedora", laboratorio());
    // Dopo la copia: un valore diverso, uno presente da una parte sola e una sessione nuova.
    w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    f.imposta(B, Proprieta::Colore, testo("verde"));
    nuova(&mut f, PRODUZIONE, "nuova");
    let quante = f.dati.albero.len();
    w.sincronizza(&mut d);
    let e = f.sincronizza(&mut d).unwrap();
    assert_eq!(e.conflitti.len(), 2, "{:?}", e.conflitti);
    assert_eq!(f.dati.albero.len(), quante);
    assert_eq!(f.dati.profili.voci.len(), w.dati.profili.voci.len());
    let e = f.sincronizza(&mut d).unwrap();
    assert_eq!(
        e.conflitti.len(),
        2,
        "restano aperti anche ora che c'è una versione comune"
    );
    let p = e.conflitti[0].punto.clone();
    let e = f.scegli(&mut d, e, &p, Scelta::Locale);
    let p = e.conflitti[0].punto.clone();
    f.scegli(&mut d, e, &p, Scelta::Remoto);
    w.sincronizza(&mut d);
    uguali(&w, &f);
}

#[test]
fn eliminata_e_modificata() {
    for scelta in [Scelta::Locale, Scelta::Remoto] {
        let (mut w, mut f, mut d) = coppia();
        elimina(&mut f, PRODUZIONE);
        let id = w.id(A);
        w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
        w.sincronizza(&mut d);
        let e = f.sincronizza(&mut d).unwrap();
        // Una domanda sola, sulla cartella eliminata, con dentro tutto il suo contenuto.
        assert_eq!(campi(&e), ["fuori"]);
        assert_eq!(e.conflitti[0].con_lui.len(), 2);
        assert!(f.dati.albero.trova(PRODUZIONE).is_none());
        w.sincronizza(&mut d);
        assert!(w.dati.albero.trova(A).is_some());
        let e = f.sincronizza(&mut d).unwrap();
        let p = e.conflitti[0].punto.clone();
        f.scegli(&mut d, e, &p, scelta);
        w.sincronizza(&mut d);
        uguali(&w, &f);
        assert_eq!(w.dati.albero.nodo(&id).is_ok(), scelta == Scelta::Remoto);
        if scelta == Scelta::Locale {
            // Nel cestino con la modifica fatta di la'.
            let porta = w
                .dati
                .albero
                .tolto(&id)
                .unwrap()
                .nodo
                .impostazione(Proprieta::Porta)
                .clone();
            assert_eq!(porta, Impostazione::Fissa(Valore::Intero(2222)));
        }
    }
}

#[test]
fn cestino_svuotato_e_modificata() {
    let (mut w, mut f, mut d) = coppia();
    elimina(&mut f, A);
    f.dati.albero.svuota_cestino();
    w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    w.sincronizza(&mut d);
    let e = f.sincronizza(&mut d).unwrap();
    assert_eq!(e.conflitti.len(), 1);
    assert_eq!(e.conflitti[0].punto.campo, None);
    let p = e.conflitti[0].punto.clone();
    f.scegli(&mut d, e, &p, Scelta::Remoto);
    w.sincronizza(&mut d);
    uguali(&w, &f);
    assert_eq!(f.valore(A, Proprieta::Porta), Some(Valore::Intero(2222)));
}

#[test]
fn eliminazione_senza_modifiche_dall_altra_parte() {
    let (mut w, mut f, mut d) = coppia();
    let id = w.id(A);
    elimina(&mut f, A);
    f.sincronizza(&mut d);
    w.sincronizza(&mut d);
    assert!(w.dati.albero.tolto(&id).is_some());
    f.dati.albero.svuota_cestino();
    f.sincronizza(&mut d);
    w.sincronizza(&mut d);
    uguali(&w, &f);
    assert!(w.dati.albero.tolto(&id).is_none() && w.dati.albero.assente_per_scelta(&id));
}

#[test]
fn sessione_nuova_in_una_cartella_eliminata() {
    // Chiede chi sincronizza per secondo: una volta chi ha eliminato, una volta chi ha aggiunto.
    for (svuotato, chiede_chi_elimina, tieni) in (0..8).map(|n| (n & 1 == 1, n & 2 == 2, n & 4 == 4)) {
        let caso = format!("svuotato {svuotato}, chiede chi elimina {chiede_chi_elimina}, tieni {tieni}");
        let (mut aggiunge, mut elimina_, mut d) = coppia();
        let cartella = aggiunge.id(PRODUZIONE);
        let sotto = aggiunge.dati.albero.crea_cartella(Some(&cartella), "sotto").unwrap();
        let id = nuova(&mut aggiunge, "Azienda/Linux/Produzione/sotto", "nuova");
        elimina(&mut elimina_, PRODUZIONE);
        if svuotato {
            elimina_.dati.albero.svuota_cestino();
        }
        let (primo, secondo) = if chiede_chi_elimina {
            (&mut aggiunge, &mut elimina_)
        } else {
            (&mut elimina_, &mut aggiunge)
        };
        primo.sincronizza(&mut d);
        let prima = secondo.dati.clone();
        for _ in 0..2 {
            let e = secondo.sincronizza(&mut d).unwrap();
            assert_eq!(e.conflitti.len(), 1, "{caso}: {:?}", e.conflitti);
            assert_eq!(e.conflitti[0].punto.elemento, format!("nodo:{cartella}"), "{caso}");
            assert!(e.conflitti[0].con_lui.contains(&format!("nodo:{id}")), "{caso}");
            assert!(e.avvisi.is_empty(), "{caso}: {:?}", e.avvisi);
            assert_eq!(secondo.dati, prima, "{caso}: fino alla scelta nulla cambia");
            assert!(primo.sincronizza(&mut d).unwrap().conflitti.is_empty());
        }
        let e = secondo.sincronizza(&mut d).unwrap();
        let p = e.conflitti[0].punto.clone();
        let scelta = if tieni == chiede_chi_elimina {
            Scelta::Remoto
        } else {
            Scelta::Locale
        };
        let e = secondo.scegli(&mut d, e, &p, scelta);
        assert!(e.conflitti.is_empty() && e.avvisi.is_empty(), "{caso}: {e:?}");
        primo.sincronizza(&mut d);
        uguali(primo, secondo);
        let a = &primo.dati.albero;
        assert_eq!(
            a.trova("Azienda/Linux/Produzione/sotto/nuova").is_some(),
            tieni,
            "{caso}"
        );
        assert_eq!(a.trova(A).is_some(), tieni, "{caso}");
        // Scegliendo di eliminare, la sessione nuova si ritrova nel cestino.
        assert_eq!(a.tolto(&id).is_some() && a.tolto(&sotto).is_some(), !tieni, "{caso}");
    }
}

#[test]
fn cartella_eliminata_e_poi_ripristinata_a_mano() {
    let (mut w, mut f, mut d) = coppia();
    let cartella = f.id(PRODUZIONE);
    nuova(&mut w, PRODUZIONE, "nuova");
    elimina(&mut f, PRODUZIONE);
    w.sincronizza(&mut d);
    assert_eq!(f.sincronizza(&mut d).unwrap().conflitti.len(), 1);
    f.dati.albero.ripristina(&cartella, Luogo::Cestino).unwrap();
    assert!(f.sincronizza(&mut d).unwrap().conflitti.is_empty());
    w.sincronizza(&mut d);
    uguali(&w, &f);
    assert!(f.dati.albero.trova("Azienda/Linux/Produzione/nuova").is_some());
}

#[test]
fn sessione_spostata_in_una_cartella_eliminata() {
    for scelta in [Scelta::Locale, Scelta::Remoto] {
        let (mut w, mut f, mut d) = coppia();
        let (nodo, destinazione) = (w.id("Azienda/Rete/host-a"), w.id(PRODUZIONE));
        rinomina(&mut w, "Azienda/Rete/host-a", "spostata");
        w.applica(Modifica::Sposta { nodo, destinazione });
        elimina(&mut f, PRODUZIONE);
        w.sincronizza(&mut d);
        let e = f.sincronizza(&mut d).unwrap();
        assert_eq!(e.conflitti.len(), 1, "{:?}", e.conflitti);
        assert!(
            f.dati.albero.trova("Azienda/Rete/spostata").is_some(),
            "intanto resta dov'era"
        );
        let p = e.conflitti[0].punto.clone();
        f.scegli(&mut d, e, &p, scelta);
        w.sincronizza(&mut d);
        uguali(&w, &f);
        let dove = if scelta == Scelta::Locale {
            "Azienda/Rete"
        } else {
            PRODUZIONE
        };
        assert!(w.dati.albero.trova(&format!("{dove}/spostata")).is_some());
    }
}

#[test]
fn sessioni_nuove_con_lo_stesso_nome() {
    let (mut w, mut f, mut d) = coppia();
    nuova(&mut w, PRODUZIONE, "web");
    let sua = nuova(&mut f, PRODUZIONE, "WEB");
    w.sincronizza(&mut d);
    let e = f.sincronizza(&mut d).unwrap();
    let nome = "WEB (2)".to_owned();
    let elemento = format!("nodo:{sua}");
    assert_eq!(e.avvisi, [Avviso::Rinominato { elemento, nome }]);
    w.sincronizza(&mut d);
    uguali(&w, &f);
}

#[test]
fn cartelle_spostate_una_nell_altra() {
    let (mut w, mut f, mut d) = coppia();
    for x in [&mut w, &mut f] {
        for n in ["uno", "due"] {
            // Creata su una copia sola, poi sincronizzata.
            if x.nome == "windows" {
                let radice = x.id("Azienda");
                x.dati.albero.crea_cartella(Some(&radice), n).unwrap();
            }
        }
        x.sincronizza(&mut d);
    }
    let sposta = |x: &mut Dispositivo, n: &str, dove: &str| {
        let (nodo, destinazione) = (x.id(n), x.id(dove));
        x.applica(Modifica::Sposta { nodo, destinazione });
    };
    sposta(&mut w, "Azienda/uno", "Azienda/due");
    sposta(&mut f, "Azienda/due", "Azienda/uno");
    w.sincronizza(&mut d);
    let e = f.sincronizza(&mut d).unwrap();
    assert!(matches!(e.avvisi[..], [Avviso::SpostamentoAnnullato(_)]), "{e:?}");
    w.sincronizza(&mut d);
    uguali(&w, &f);
    assert!(w.dati.albero.trova("Azienda/due/uno").is_some());
}

#[test]
fn protocollo_e_passi_si_scelgono_insieme() {
    for scelta in [Scelta::Locale, Scelta::Remoto] {
        let (mut w, mut f, mut d) = coppia();
        let nodo = w.id(A);
        let passo = Passo {
            id: "passo-1".into(),
            attendi: "$".into(),
            invia: Invio::Testo("hostname".into()),
            a_capo: true,
        };
        w.applica(Modifica::ImpostaPassi {
            nodo: nodo.clone(),
            impostazione: Impostazione::Fissa(ListaPassi {
                passi: vec![passo],
                timeout: 10,
            }),
        });
        f.applica(Modifica::CambiaProtocollo {
            nodo: nodo.clone(),
            protocollo: Protocollo::Rdp,
        });
        w.sincronizza(&mut d);
        let e = f.sincronizza(&mut d).unwrap();
        assert_eq!(e.conflitti.len(), 1, "{:?}", e.conflitti);
        let p = e.conflitti[0].punto.clone();
        assert!(f.scegli(&mut d, e, &p, scelta).conflitti.is_empty());
        w.sincronizza(&mut d);
        uguali(&w, &f);
        let passi = !w.dati.albero.nodo(&nodo).unwrap().passi.eredita();
        assert_eq!(passi, scelta == Scelta::Remoto);
    }
}

#[test]
fn profilo_rinominato_e_assegnato() {
    let (mut w, mut f, mut d) = coppia();
    let p = w.dati.profili.voci["con-agente"].clone();
    w.dati.profili.imposta(Some("con-agente"), "agente", p).unwrap();
    f.imposta(B, Proprieta::Profilo, testo("con-agente"));
    w.sincronizza(&mut d);
    f.sincronizza(&mut d);
    w.sincronizza(&mut d);
    uguali(&w, &f);
    assert_eq!(w.valore(B, Proprieta::Profilo), Some(testo("agente")));
    // Eliminato da una parte, assegnato dall'altra: resta.
    w.dati.profili.voci.remove("con-chiave");
    f.imposta(A, Proprieta::Profilo, testo("con-chiave"));
    w.sincronizza(&mut d);
    f.sincronizza(&mut d);
    w.sincronizza(&mut d);
    uguali(&w, &f);
    assert!(w.dati.profili.voci.contains_key("con-chiave"));
}

#[test]
fn percorso_della_chiave_resta_locale() {
    let mut d = Deposito::nuovo();
    let mut w = Dispositivo::nuovo("windows", laboratorio());
    let mut f = Dispositivo::nuovo("fedora", laboratorio());
    f.dati.profili.voci.get_mut("con-chiave").unwrap().chiave = "/home/lab-user/lab".into();
    w.sincronizza(&mut d);
    assert!(f.sincronizza(&mut d).unwrap().conflitti.is_empty());
    w.dati.profili.voci.get_mut("con-chiave").unwrap().utente = "altro".into();
    w.sincronizza(&mut d);
    f.sincronizza(&mut d);
    let p = &f.dati.profili.voci["con-chiave"];
    assert_eq!((p.utente.as_str(), p.chiave.as_str()), ("altro", "/home/lab-user/lab"));
    assert_eq!(w.dati.profili.voci["con-chiave"].chiave, r"C:\chiavi\lab");
}

#[test]
fn identificativi_dei_profili_nati_separati() {
    let mut d = Deposito::nuovo();
    let mut w = Dispositivo::nuovo("windows", laboratorio());
    let mut f = Dispositivo::nuovo("fedora", laboratorio());
    let (suo, _) = f.dati.profili.identifica("con-agente").unwrap();
    w.sincronizza(&mut d);
    let mut copia = f.dati.clone();
    let sostituiti = copia.identifica_profili(Some(&d.foto())).unwrap();
    let nuovo = &w.dati.profili.voci["con-agente"].id;
    assert_eq!(sostituiti.into_iter().collect::<Vec<_>>(), [(suo, nuovo.clone())]);
    assert!(f.sincronizza(&mut d).unwrap().conflitti.is_empty());
    uguali(&w, &f);
}

#[test]
fn impronta_cambiata_si_chiede_sempre() {
    let (mut w, mut f, mut d) = coppia();
    let host = "ssh:host-a.example.invalid:22";
    w.dati.impronte.insert(host.into(), "SHA256:due".into());
    w.dati
        .impronte
        .insert("ssh:altro.example.invalid:22".into(), "SHA256:tre".into());
    w.sincronizza(&mut d);
    // Fedora non aveva cambiato nulla, ma una chiave diversa non si accetta da sola.
    let e = f.sincronizza(&mut d).unwrap();
    assert_eq!(campi(&e), ["impronta"]);
    assert_eq!(f.dati.impronte[host], "SHA256:uno");
    assert_eq!(f.dati.impronte.len(), 2, "un server nuovo si aggiunge");
    let p = e.conflitti[0].punto.clone();
    f.scegli(&mut d, e, &p, Scelta::Remoto);
    uguali(&w, &f);
}

#[test]
fn quick_commands() {
    let (mut w, mut f, mut d) = coppia();
    let comando = |testo: &str| Comando {
        nome: "spazio".into(),
        testo: testo.into(),
        invia_a: InviaA::Attiva,
        invio: true,
        conferma: false,
    };
    w.dati.insiemi.voci.insert("base".into(), vec![comando("df -h")]);
    w.sincronizza(&mut d);
    f.sincronizza(&mut d);
    uguali(&w, &f);
    // Eliminato di qua, assegnato di la'.
    w.dati.insiemi.voci.remove("base");
    f.imposta(PRODUZIONE, Proprieta::QuickCommands, testo("base"));
    f.dati.insiemi.gruppi.insert("web".into(), "base".into());
    w.sincronizza(&mut d);
    f.sincronizza(&mut d);
    w.sincronizza(&mut d);
    uguali(&w, &f);
    assert!(w.dati.insiemi.voci.contains_key("base"));
    // Modificato da entrambi.
    w.dati.insiemi.voci.insert("base".into(), vec![comando("df")]);
    f.dati.insiemi.voci.insert("base".into(), vec![comando("du")]);
    w.sincronizza(&mut d);
    assert_eq!(campi(&f.sincronizza(&mut d).unwrap()), ["comandi"]);
}

#[test]
fn rete_caduta_prima_di_pubblicare() {
    let (mut w, mut f, mut d) = coppia();
    w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    w.sincronizza(&mut d);
    f.imposta(B, Proprieta::Colore, testo("rosso"));
    f.sincronizza_se(&mut d, false);
    assert_eq!(f.valore(A, Proprieta::Porta), Some(Valore::Intero(2222)));
    // Prima di riprovare cambia ancora qualcosa da tutte e due le parti.
    f.imposta(A, Proprieta::Porta, Valore::Intero(2022));
    w.imposta(B, Proprieta::Porta, Valore::Intero(23));
    w.sincronizza(&mut d);
    assert!(f.sincronizza(&mut d).unwrap().conflitti.is_empty());
    w.sincronizza(&mut d);
    uguali(&w, &f);
    assert_eq!(w.valore(A, Proprieta::Porta), Some(Valore::Intero(2022)));
    assert_eq!(w.valore(B, Proprieta::Colore), Some(testo("rosso")));
}

#[test]
fn revisione_cresce_solo_se_cambia() {
    let (mut w, mut f, mut d) = coppia();
    let id = w.id(A);
    let prima = f.dati.albero.clone();
    w.applica(Modifica::ImpostaDato {
        nodo: id.clone(),
        campo: Campo::Host,
        valore: Some("altro.example.invalid".into()),
    });
    w.sincronizza(&mut d);
    f.sincronizza(&mut d);
    for n in f.dati.albero.nodi() {
        let atteso = prima.nodo(&n.id).unwrap().revisione + u64::from(n.id == id);
        assert_eq!(n.revisione, atteso);
    }
    rinomina(&mut f, PRODUZIONE, "Prod");
    f.sincronizza(&mut d);
    w.sincronizza(&mut d);
    uguali(&w, &f);
}
