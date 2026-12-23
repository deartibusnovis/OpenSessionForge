//! Prove con una finta `dcli` e soli dati sintetici.

use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::{Duration, Instant};

use osf_esterni::dashlane::Dashlane;
use osf_esterni::{ErroreEsterno, Stato, VaultEsterno};
use serde_json::{Value, json};

const ID_A: &str = "11111111-1111-1111-1111-11111111111a";
const ID_B: &str = "11111111-1111-1111-1111-11111111111b";
const MARCATO: &str = "SEGRETO SINTETICO=perch\u{e9}\"$%&";

/// Copia della finta `dcli` in una cartella sua, eliminata a fine prova.
struct Finta(PathBuf);

impl Finta {
    fn new(stato: Value) -> Self {
        static N: AtomicU32 = AtomicU32::new(0);
        let n = N.fetch_add(1, Ordering::Relaxed);
        let c = std::env::temp_dir().join(format!("osf esterni {}-{n}", std::process::id()));
        fs::create_dir_all(&c).unwrap();
        fs::copy(env!("CARGO_BIN_EXE_dcli-finto"), c.join("dcli.exe")).unwrap();
        fs::write(c.join("finto.json"), stato.to_string()).unwrap();
        Self(c)
    }

    fn dashlane(&self) -> Dashlane {
        Dashlane::new(Some(self.0.join("dcli.exe"))).unwrap()
    }

    fn chiamate(&self) -> String {
        fs::read_to_string(self.0.join("chiamate.txt")).unwrap_or_default()
    }
}

impl Drop for Finta {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn voci(password: &str) -> Value {
    json!([
        {
            "id": format!("{{{ID_B}}}"), "title": "Router lab", "login": "", "email": "lab-user@example.invalid",
            "url": "https://host-b.example.invalid", "password": "SEGRETO-B", "note": "SEGRETO-NOTA",
            "otpSecret": "SEGRETO-OTP",
        },
        {
            "id": format!("{{{ID_A}}}"), "title": "host-a", "login": "lab-user", "password": password,
            "url": {"forma": "inattesa"},
        },
        {"id": "non-un-uuid", "title": "host strano", "password": "SEGRETO-C"},
    ])
}

#[test]
fn legge_una_password_senza_passarla_negli_argomenti() {
    let f = Finta::new(json!({"voci": voci(MARCATO)}));
    let d = f.dashlane();
    assert_eq!(d.stato(), Ok(Stato::Pronto));
    assert_eq!(d.password(ID_A).unwrap().esponi(), MARCATO);
    assert_eq!(f.chiamate(), format!("status\nread dl://{ID_A}/password\n"));
}

#[test]
fn la_ricerca_scarta_i_segreti() {
    let f = Finta::new(json!({"voci": voci(MARCATO)}));
    let d = f.dashlane();
    let trovate = d.cerca(" HOST ").unwrap();
    assert_eq!(
        trovate.iter().map(|v| v.id.as_str()).collect::<Vec<_>>(),
        [ID_A, ID_B],
        "in ordine di titolo, senza quella con un identificativo non valido"
    );
    assert_eq!((trovate[0].utente.as_str(), trovate[0].url.as_str()), ("lab-user", ""));
    assert_eq!(trovate[1].utente, "lab-user@example.invalid");
    assert!(!format!("{trovate:?}").contains("SEGRETO"));
    assert_eq!(d.cerca("nessuna-voce").unwrap(), []);
    // Un trattino iniziale o un uguale restano testo da cercare.
    assert_eq!(d.cerca("--output=console").unwrap(), []);
    assert_eq!(d.cerca("x"), Err(ErroreEsterno::RicercaNonValida));
    assert_eq!(d.cerca("a\nb"), Err(ErroreEsterno::RicercaNonValida));
}

#[test]
fn senza_titolo_si_riconosce_dal_sito_o_dall_utente() {
    let voce = |n: u8, resto: Value| {
        let mut v = json!({"id": format!("{{11111111-1111-1111-1111-{n:012}}}"), "password": "SEGRETO"});
        v.as_object_mut().unwrap().extend(resto.as_object().unwrap().clone());
        v
    };
    let f = Finta::new(json!({"voci": [
        voce(1, json!({"title": "", "login": "lab-user", "url": "https://u:SEGRETO@a.example.invalid:8443/x?t=SEGRETO"})),
        voce(2, json!({"title": "  ", "login": "lab-user", "url": "b.example.invalid"})),
        voce(3, json!({"login": "lab-user"})),
    ]}));
    let trovate = f.dashlane().cerca("lab-user").unwrap();
    assert_eq!(
        trovate.iter().map(|v| v.titolo.as_str()).collect::<Vec<_>>(),
        ["a.example.invalid:8443", "b.example.invalid", "lab-user"]
    );
}

#[test]
fn dice_perche_non_si_legge() {
    let f = Finta::new(json!({"bloccato": true, "voci": voci(MARCATO)}));
    assert_eq!(f.dashlane().stato(), Ok(Stato::Bloccato));
    assert_eq!(f.dashlane().password(ID_A).unwrap_err(), ErroreEsterno::Bloccato);
    assert_eq!(f.dashlane().cerca("host"), Err(ErroreEsterno::Bloccato));
    assert_eq!(f.dashlane().sincronizza(), Err(ErroreEsterno::Bloccato));

    let f = Finta::new(json!({"accesso": false}));
    assert_eq!(f.dashlane().stato(), Ok(Stato::SenzaAccesso));
    assert_eq!(f.dashlane().password(ID_A).unwrap_err(), ErroreEsterno::SenzaAccesso);

    let f = Finta::new(json!({"voci": []}));
    assert_eq!(f.dashlane().password(ID_A).unwrap_err(), ErroreEsterno::VoceAssente);
    // Un identificativo manomesso non arriva nemmeno al programma.
    let prima = f.chiamate();
    assert_eq!(
        f.dashlane().password("--debug").unwrap_err(),
        ErroreEsterno::VoceAssente
    );
    assert_eq!(f.chiamate(), prima);

    let assente = std::env::temp_dir().join("osf-dcli-che-non-esiste.exe");
    assert_eq!(Dashlane::new(Some(assente)).err(), Some(ErroreEsterno::Mancante));
}

#[test]
fn un_avviso_non_diventa_una_password() {
    let f = Finta::new(json!({"voci": voci("\u{1b}[33mwarn: \u{1b}[0mavviso\nSEGRETO")}));
    let e = f.dashlane().password(ID_A).unwrap_err();
    assert_eq!(e, ErroreEsterno::RispostaNonValida);
    assert!(!e.to_string().contains("SEGRETO"));
}

#[test]
fn password_cambiata_dopo_la_sincronizzazione() {
    let f = Finta::new(json!({"voci": voci("SEGRETO-VECCHIO"), "dopo_sync": voci("SEGRETO-NUOVO")}));
    let d = f.dashlane();
    assert_eq!(d.password(ID_A).unwrap().esponi(), "SEGRETO-VECCHIO");
    d.sincronizza().unwrap();
    assert_eq!(d.password(ID_A).unwrap().esponi(), "SEGRETO-NUOVO");
}

#[test]
fn le_note_con_una_chiave_senza_il_contenuto() {
    // Sintetica: non e' una chiave valida.
    let chiave = "-----BEGIN OPENSSH PRIVATE KEY-----\nU0VHUkVUTy1TSU5URVRJQ08=\n-----END OPENSSH PRIVATE KEY-----";
    let note = json!([
        {"id": format!("{{{ID_B}}}"), "title": "lab SSH", "content": format!("dal PC di prova\r\n{chiave}\r\n")},
        {"id": format!("{{{ID_A}}}"), "content": "-----BEGIN RSA PRIVATE KEY-----\nSEGRETO"},
        {"id": "{11111111-1111-1111-1111-11111111111c}", "title": "altro", "content": "SEGRETO-NOTA"},
    ]);
    let f = Finta::new(json!({"note": note}));
    let d = f.dashlane();
    let trovate = d.note_con_chiave().unwrap();
    assert_eq!(
        trovate
            .iter()
            .map(|v| (v.id.as_str(), v.titolo.as_str()))
            .collect::<Vec<_>>(),
        [(ID_A, ""), (ID_B, "lab SSH")]
    );
    assert!(!format!("{trovate:?}").contains("SEGRETO"));
    assert_eq!(d.chiave(ID_B).unwrap().esponi(), format!("{chiave}\n"));
    assert_eq!(d.chiave(ID_A).unwrap_err(), ErroreEsterno::SenzaChiave);
    assert_eq!(
        d.chiave("11111111-1111-1111-1111-11111111111d").unwrap_err(),
        ErroreEsterno::NotaAssente
    );
    assert_eq!(d.chiave("--debug").unwrap_err(), ErroreEsterno::NotaAssente);
    assert!(!f.chiamate().contains("SEGRETO") && !f.chiamate().contains("--debug"));

    let f = Finta::new(json!({"bloccato": true}));
    assert_eq!(f.dashlane().note_con_chiave(), Err(ErroreEsterno::Bloccato));
    assert_eq!(f.dashlane().chiave(ID_A).unwrap_err(), ErroreEsterno::Bloccato);
}

#[test]
fn un_programma_fermo_si_interrompe() {
    let f = Finta::new(json!({"ritardo_ms": 20_000}));
    let inizio = Instant::now();
    let d = f.dashlane().con_limite(Duration::from_millis(500));
    assert_eq!(d.password(ID_A).unwrap_err(), ErroreEsterno::Lento);
    assert!(inizio.elapsed() < Duration::from_secs(5));
}

#[test]
fn un_output_lungo_si_legge_per_intero() {
    let molte: Vec<Value> = (0..5000)
        .map(|i| json!({"id": format!("{{11111111-1111-1111-1111-{i:012}}}"), "title": format!("host {i}"), "password": "SEGRETO-SINTETICO"}))
        .collect();
    let f = Finta::new(json!({"voci": molte}));
    assert_eq!(f.dashlane().cerca("host").unwrap().len(), 5000);
}
