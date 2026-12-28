//! Il file cifrato: riservatezza, alterazioni, ritorni al passato e versioni diverse dell'app.

mod comune;

use comune::*;
use osf_core::Nodo;
use osf_core::xsh::Sezione;
use osf_sincronia::ErroreSincronia;
use osf_sincronia::cassa::{BLOCCO, apri, sigilla};
use osf_sincronia::chiave::Chiave;
use osf_sincronia::foto::{Dati, Formati, Foto};

const MARCATO: &str = "SEGRETO-SINTETICO-MARCATO";

#[test]
fn dispositivo_nuovo_con_il_solo_codice() {
    let (w, _, d) = coppia();
    let chiave = Chiave::da_codice(&d.chiave.codice()).unwrap();
    let aperta = apri(&chiave, d.file.as_ref().unwrap(), None).unwrap();
    assert_eq!(aperta.dispositivo, "windows");
    let dati = aperta.foto.sviluppa(&Dati::default()).unwrap();
    assert_eq!(Foto::scatta(&dati).unwrap(), w.foto());
}

#[test]
fn nulla_in_chiaro_e_dimensione_arrotondata() {
    let (_, _, d) = coppia();
    let file = d.file.unwrap();
    let grezzo = String::from_utf8_lossy(&file);
    for parola in ["example.invalid", "lab-user", "Azienda", "windows", "generazione"] {
        assert!(!grezzo.contains(parola), "{parola}");
    }
    assert_eq!((file.len() - 8 - 24 - 16) % BLOCCO, 0);
}

#[test]
fn nessun_segreto_nemmeno_nel_contenuto() {
    let mut dati = laboratorio();
    let mut n = Nodo::sessione("osf-1", "marcata", None, osf_core::Protocollo::Ssh);
    let chiavi = ["Password", "Passphrase", "ExpectSend_Send_0", "Pkcs11Pin"];
    n.originale = vec![Sezione {
        nome: "CONNECTION:AUTHENTICATION".into(),
        chiavi: chiavi.map(|k| (k.to_owned(), MARCATO.to_owned())).into(),
    }];
    dati.albero.aggiungi(n).unwrap();
    dati.identifica_profili(None).unwrap();
    let foto = Foto::scatta(&dati).unwrap();
    assert!(!serde_json::to_string(&foto).unwrap().contains(MARCATO));
}

#[test]
fn file_alterato_o_di_un_altra_chiave() {
    let (_, _, d) = coppia();
    let file = d.file.unwrap();
    for i in [0, 7, 8, 31, 32, file.len() / 2, file.len() - 1] {
        let mut rotto = file.clone();
        rotto[i] ^= 1;
        assert_eq!(apri(&d.chiave, &rotto, None).unwrap_err(), ErroreSincronia::NonApribile);
    }
    for troncato in [&file[..0], &file[..20], &file[..file.len() - 1]] {
        assert_eq!(
            apri(&d.chiave, troncato, None).unwrap_err(),
            ErroreSincronia::NonApribile
        );
    }
    let altra = Chiave::casuale().unwrap();
    assert_eq!(apri(&altra, &file, None).unwrap_err(), ErroreSincronia::NonApribile);
}

#[test]
fn versione_vecchia_ma_autentica() {
    let (mut w, _, mut d) = coppia();
    let vecchio = d.file.clone().unwrap();
    w.imposta(A, osf_core::Proprieta::Porta, osf_core::Valore::Intero(2222));
    w.sincronizza(&mut d);
    let superato = |r| matches!(r, Err(ErroreSincronia::Superato { .. }));
    assert!(superato(apri(&d.chiave, &vecchio, w.visto.as_ref())));
    // Stesso numero ma contenuto diverso: qualcuno e' ripartito da una copia vecchia.
    let primo = apri(&d.chiave, &vecchio, None).unwrap();
    let (ramo, _) = sigilla(
        &d.chiave,
        &primo.foto,
        w.foto().formati(&w.dati).unwrap(),
        "x",
        Some(&primo.visto),
    )
    .unwrap();
    assert!(superato(apri(&d.chiave, &ramo, w.visto.as_ref())));
    assert!(apri(&d.chiave, d.file.as_ref().unwrap(), w.visto.as_ref()).is_ok());
}

#[test]
fn formato_piu_recente_dell_app() {
    let (w, _, d) = coppia();
    let formati = Formati {
        archivio: Formati::NOTI.archivio + 1,
        ..w.foto().formati(&w.dati).unwrap()
    };
    let (file, _) = sigilla(&d.chiave, &w.foto(), formati, "nuova", None).unwrap();
    assert!(matches!(
        apri(&d.chiave, &file, None),
        Err(ErroreSincronia::AppVecchia(_))
    ));
}
