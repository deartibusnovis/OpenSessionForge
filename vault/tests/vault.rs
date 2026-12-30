//! Prove del vault con soli dati sintetici.

use std::collections::BTreeMap;
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};

use osf_vault::{
    Ambito, Avvio, Destinazione, ErroreVault, Esterno, Fornitore, Origine, Protocollo, Rapido, Segreto, Sincronia,
    Vault,
};
use serde_json::Value;

const MARCATO: &str = "SEGRETO-SINTETICO-perch\u{e9}";
const PRINCIPALE: &str = "principale di prova";

/// Cartella temporanea eliminata a fine prova.
struct Cartella(PathBuf);

impl Cartella {
    fn new() -> Self {
        static N: AtomicU32 = AtomicU32::new(0);
        let n = N.fetch_add(1, Ordering::Relaxed);
        let c = std::env::temp_dir().join(format!("osf-vault-{}-{n}", std::process::id()));
        fs::create_dir_all(&c).unwrap();
        Self(c)
    }

    fn file(&self) -> PathBuf {
        self.0.join("vault.osf")
    }

    fn json(&self) -> Value {
        serde_json::from_slice(&fs::read(self.file()).unwrap()).unwrap()
    }

    fn scrivi(&self, v: &Value) {
        fs::write(self.file(), serde_json::to_vec(v).unwrap()).unwrap();
    }
}

impl Drop for Cartella {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn s(v: &str) -> Segreto {
    Segreto::new(v)
}

fn profilo(id: &str) -> Ambito {
    Ambito::Profilo(id.into())
}

fn ssh(host: &str) -> Destinazione {
    Destinazione::new(Protocollo::Ssh, host, 22)
}

fn con_password(c: &Cartella) -> Vault {
    let mut v = Vault::crea(&c.file(), &s(PRINCIPALE)).unwrap();
    v.salva_password(profilo("id-del-p1"), &s(MARCATO), [ssh("host-a.example.invalid")])
        .unwrap();
    v
}

fn riapri(c: &Cartella, principale: &str) -> Result<Vault, ErroreVault> {
    let mut v = Vault::carica(&c.file())?;
    v.sblocca(&s(principale))?;
    Ok(v)
}

#[test]
fn salva_blocca_riapre() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    v.salva_passphrase(profilo("id-del-p1"), &s("passphrase-finta"))
        .unwrap();
    v.blocca();
    assert!(!v.aperto());
    assert!(matches!(
        v.password(&profilo("id-del-p1"), &ssh("host-a.example.invalid")),
        Err(ErroreVault::Chiuso)
    ));
    assert!(matches!(
        v.salva_passphrase(profilo("id-del-p1"), &s("x")),
        Err(ErroreVault::Chiuso)
    ));

    let v = riapri(&c, PRINCIPALE).unwrap();
    let p = v
        .password(&profilo("id-del-p1"), &ssh("host-a.example.invalid"))
        .unwrap();
    assert_eq!(p.esponi(), MARCATO);
    assert_eq!(
        v.passphrase(&profilo("id-del-p1")).unwrap().esponi(),
        "passphrase-finta"
    );
    assert_eq!(v.schede().unwrap().count(), 2);
}

#[test]
fn password_principale_errata_corta_o_accentata() {
    let c = Cartella::new();
    assert!(matches!(
        Vault::crea(&c.file(), &s("corta")),
        Err(ErroreVault::PrincipaleCorta)
    ));
    assert!(!c.file().exists());
    // «é» composta alla creazione, scomposta allo sblocco.
    Vault::crea(&c.file(), &s("perch\u{e9} no, davvero")).unwrap();
    assert!(riapri(&c, "perche\u{301} no, davvero").is_ok());
    assert!(matches!(
        riapri(&c, "perche no, davvero"),
        Err(ErroreVault::NonSbloccato)
    ));
    assert!(matches!(
        Vault::crea(&c.file(), &s(PRINCIPALE)),
        Err(ErroreVault::Esiste)
    ));
}

#[test]
fn nessun_segreto_ne_nome_in_chiaro() {
    let c = Cartella::new();
    let v = con_password(&c);
    assert!(!format!("{v:?} {:?}", s(MARCATO)).contains("SEGRETO"));
    for f in fs::read_dir(&c.0).unwrap() {
        let testo = String::from_utf8(fs::read(f.unwrap().path()).unwrap()).unwrap();
        for cercato in ["SEGRETO", "host-a", "example", "id-del-p1", "profilo", "principale"] {
            assert!(!testo.contains(cercato), "{cercato} in chiaro");
        }
    }
    assert_eq!(fs::read_dir(&c.0).unwrap().count(), 1, "nessun file temporaneo residuo");
}

#[test]
fn la_password_va_solo_agli_host_approvati() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    let p1 = profilo("id-del-p1");
    assert!(v.password(&p1, &ssh(" HOST-A.example.invalid. ")).is_ok());
    for altra in [
        ssh("host-b.example.invalid"),
        Destinazione::new(Protocollo::Ssh, "host-a.example.invalid", 2222),
        Destinazione::new(Protocollo::Rdp, "host-a.example.invalid", 22),
    ] {
        assert!(matches!(v.password(&p1, &altra), Err(ErroreVault::HostNonApprovato(d)) if d == altra));
    }
    v.approva(&p1, [ssh("host-b.example.invalid")]).unwrap();
    // Aggiornare la password conserva le approvazioni.
    v.salva_password(p1.clone(), &s("nuova-finta"), []).unwrap();
    let mut v = riapri(&c, PRINCIPALE).unwrap();
    for h in ["host-a.example.invalid", "host-b.example.invalid"] {
        assert_eq!(v.password(&p1, &ssh(h)).unwrap().esponi(), "nuova-finta");
    }
    v.revoca(&p1, &ssh("host-a.example.invalid")).unwrap();
    assert!(matches!(
        v.password(&p1, &ssh("host-a.example.invalid")),
        Err(ErroreVault::HostNonApprovato(_))
    ));
}

#[test]
fn elimina_i_segreti_di_un_profilo() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    v.salva_passphrase(profilo("id-del-p1"), &s("x")).unwrap();
    v.salva_passphrase(Ambito::Sessione("id-del-p1".into()), &s("resta"))
        .unwrap();
    // Un passo dei comandi dopo il login (R10) segue le stesse regole di una password.
    let passo = Ambito::Passo("id-del-p1".into());
    v.salva_password(passo.clone(), &s("invio-finto"), [ssh("host-a.example.invalid")])
        .unwrap();
    assert!(matches!(
        v.password(&passo, &ssh("host-b.example.invalid")),
        Err(ErroreVault::HostNonApprovato(_))
    ));
    assert_eq!(v.elimina(&profilo("id-del-p1")).unwrap(), 2);
    assert_eq!(v.elimina(&profilo("id-del-p1")).unwrap(), 0);
    let v = riapri(&c, PRINCIPALE).unwrap();
    assert!(matches!(v.passphrase(&profilo("id-del-p1")), Err(ErroreVault::Assente)));
    assert!(v.password(&passo, &ssh("host-a.example.invalid")).is_ok());
    assert!(v.passphrase(&Ambito::Sessione("id-del-p1".into())).is_ok());
}

#[test]
fn cambio_della_password_principale() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    let vecchio = c.json();
    let nuova = "un'altra principale";
    assert!(matches!(
        v.cambia_principale(&s("password sbagliata"), &s(nuova)),
        Err(ErroreVault::NonSbloccato)
    ));
    v.cambia_principale(&s(PRINCIPALE), &s(nuova)).unwrap();
    assert!(matches!(riapri(&c, PRINCIPALE), Err(ErroreVault::NonSbloccato)));
    let v = riapri(&c, nuova).unwrap();
    let a = ssh("host-a.example.invalid");
    assert_eq!(v.password(&profilo("id-del-p1"), &a).unwrap().esponi(), MARCATO);

    // Vecchia password piu' vecchia intestazione non aprono i dati nuovi.
    let mut misto = c.json();
    misto["kdf"] = vecchio["kdf"].clone();
    misto["chiave"] = vecchio["chiave"].clone();
    c.scrivi(&misto);
    assert!(matches!(riapri(&c, PRINCIPALE), Err(ErroreVault::Alterato)));
}

/// Cambia un carattere base64 al centro, che codifica sempre bit significativi.
fn altera(v: &mut Value) {
    let mut t = v.as_str().unwrap().to_owned().into_bytes();
    let i = t.len() / 2;
    t[i] = if t[i] == b'A' { b'B' } else { b'A' };
    *v = String::from_utf8(t).unwrap().into();
}

#[test]
fn file_alterato_rifiutato() {
    let c = Cartella::new();
    con_password(&c);
    let buono = c.json();
    let id = buono["voci"].as_object().unwrap().keys().next().unwrap().clone();
    let campi = [
        "/id".to_owned(),
        "/kdf/sale".into(),
        "/chiave/nonce".into(),
        "/chiave/dati".into(),
        "/indice/nonce".into(),
        "/indice/dati".into(),
        format!("/voci/{id}/nonce"),
        format!("/voci/{id}/dati"),
    ];
    for campo in &campi {
        let mut v = buono.clone();
        altera(v.pointer_mut(campo).unwrap());
        c.scrivi(&v);
        let esito =
            riapri(&c, PRINCIPALE).and_then(|v| v.password(&profilo("id-del-p1"), &ssh("host-a.example.invalid")));
        assert!(
            matches!(esito, Err(ErroreVault::NonSbloccato | ErroreVault::Alterato)),
            "{campo}"
        );
    }
}

#[test]
fn voci_tolte_scambiate_o_vecchie_rifiutate() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    let prima = c.json();
    let id1 = prima["voci"].as_object().unwrap().keys().next().unwrap().clone();
    v.salva_password(profilo("id-del-p1"), &s("nuova-finta"), []).unwrap();
    v.salva_password(profilo("p2"), &s("altra-finta"), []).unwrap();
    let buono = c.json();
    let id2 = buono["voci"]
        .as_object()
        .unwrap()
        .keys()
        .find(|k| **k != id1)
        .unwrap()
        .clone();

    let mut tolta = buono.clone();
    tolta["voci"].as_object_mut().unwrap().remove(&id2);
    let mut scambiate = buono.clone();
    scambiate["voci"][&id1] = buono["voci"][&id2].clone();
    scambiate["voci"][&id2] = buono["voci"][&id1].clone();
    let mut vecchia = buono.clone();
    vecchia["voci"][&id1] = prima["voci"][&id1].clone();
    for (nome, v) in [("tolta", tolta), ("scambiate", scambiate), ("vecchia", vecchia)] {
        c.scrivi(&v);
        assert!(matches!(riapri(&c, PRINCIPALE), Err(ErroreVault::Alterato)), "{nome}");
    }
    c.scrivi(&buono);
    assert!(riapri(&c, PRINCIPALE).is_ok());
}

#[test]
fn file_ostile_o_di_altra_versione() {
    let c = Cartella::new();
    con_password(&c);
    let buono = c.json();
    for (campo, valore) in [
        ("memoria_kib", 4_000_000_000_u32),
        ("memoria_kib", 8),
        ("passaggi", 4_000_000),
        ("passaggi", 1),
        ("corsie", 0),
        ("corsie", 5000),
    ] {
        let mut v = buono.clone();
        v["kdf"][campo] = valore.into();
        c.scrivi(&v);
        assert!(
            matches!(Vault::carica(&c.file()), Err(ErroreVault::ParametriNonValidi)),
            "{campo}={valore}"
        );
    }
    let mut v = buono.clone();
    v["versione"] = 4.into();
    v["campo_futuro"] = true.into();
    c.scrivi(&v);
    assert!(matches!(
        Vault::carica(&c.file()),
        Err(ErroreVault::VersioneNonSupportata(4))
    ));
    let mut v = buono;
    v["password"] = "scritta a mano".into();
    c.scrivi(&v);
    assert!(matches!(Vault::carica(&c.file()), Err(ErroreVault::Formato(_))));
    fs::write(c.file(), b"non un vault").unwrap();
    assert!(matches!(Vault::carica(&c.file()), Err(ErroreVault::Formato(_))));
}

#[test]
fn due_istanze_non_si_sovrascrivono() {
    let c = Cartella::new();
    let mut uno = con_password(&c);
    let mut due = riapri(&c, PRINCIPALE).unwrap();
    uno.salva_password(profilo("p2"), &s("prima"), []).unwrap();
    assert!(matches!(
        due.salva_password(profilo("p3"), &s("dopo"), []),
        Err(ErroreVault::ModificatoAltrove)
    ));
    due.sblocca(&s(PRINCIPALE)).unwrap();
    due.salva_password(profilo("p3"), &s("dopo"), []).unwrap();
    assert_eq!(due.schede().unwrap().count(), 3);
}

#[test]
fn scrittura_fallita_non_cambia_lo_stato() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    // Una cartella al posto del file temporaneo fa fallire la scrittura.
    fs::create_dir(c.0.join("vault.osf.tmp")).unwrap();
    assert!(matches!(
        v.salva_password(profilo("p2"), &s("persa"), []),
        Err(ErroreVault::Io(_))
    ));
    assert!(v.cambia_principale(&s(PRINCIPALE), &s("un'altra principale")).is_err());
    assert_eq!(v.schede().unwrap().count(), 1);
    let a = ssh("host-a.example.invalid");
    assert_eq!(v.password(&profilo("id-del-p1"), &a).unwrap().esponi(), MARCATO);
    assert!(riapri(&c, PRINCIPALE).is_ok());
}

#[test]
fn segreti_vuoti_o_enormi_rifiutati() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    for x in [String::new(), "x".repeat(osf_vault::SEGRETO_MASSIMO + 1)] {
        assert!(matches!(
            v.salva_passphrase(profilo("id-del-p1"), &s(&x)),
            Err(ErroreVault::SegretoNonValido)
        ));
    }
}

#[test]
fn la_dimensione_non_rivela_la_lunghezza() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    v.salva_passphrase(profilo("id-del-p1"), &s("x")).unwrap();
    let j = c.json();
    let lunghezze: Vec<usize> = j["voci"]
        .as_object()
        .unwrap()
        .values()
        .map(|v| v["dati"].as_str().unwrap().len())
        .collect();
    assert_eq!(lunghezze.len(), 2);
    assert_eq!(lunghezze[0], lunghezze[1]);
}

fn dashlane(voce: &str) -> Esterno {
    Esterno {
        fornitore: Fornitore::Dashlane,
        voce: voce.into(),
        titolo: "TITOLO-SINTETICO".into(),
    }
}

#[test]
fn collegamento_esterno_solo_verso_host_approvati() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    let (p1, a) = (profilo("id-del-p1"), ssh("host-a.example.invalid"));
    assert_eq!(c.json()["versione"], 1);

    v.collega(p1.clone(), dashlane("VOCE-SINTETICA"), []).unwrap();
    assert_eq!(c.json()["versione"], 2);
    // La password di prima non c'e' piu', e il file non dice ne' titolo ne' voce.
    let testo = fs::read_to_string(c.file()).unwrap();
    assert!(!testo.contains("SINTETIC") && !testo.contains("dashlane"));

    v.blocca();
    assert!(matches!(v.origine(&p1, &a), Err(ErroreVault::Chiuso)));
    let mut v = riapri(&c, PRINCIPALE).unwrap();
    match v.origine(&p1, &a).unwrap() {
        Origine::Esterno(e) => assert_eq!(e, dashlane("VOCE-SINTETICA")),
        o => panic!("{o:?}"),
    }
    assert!(matches!(v.password(&p1, &a), Err(ErroreVault::NelVaultEsterno)));
    assert!(matches!(
        v.origine(&p1, &ssh("altro.example.invalid")),
        Err(ErroreVault::HostNonApprovato(_))
    ));

    // Il collegamento sopravvive al cambio della password principale.
    v.cambia_principale(&s(PRINCIPALE), &s("un'altra principale")).unwrap();
    assert_eq!(c.json()["versione"], 2);
    let mut v = riapri(&c, "un'altra principale").unwrap();
    assert!(matches!(v.origine(&p1, &a), Ok(Origine::Esterno(_))));

    // Una password digitata lo sostituisce, e il file torna leggibile dalle versioni precedenti.
    v.salva_password(p1.clone(), &s(MARCATO), []).unwrap();
    assert_eq!(v.password(&p1, &a).unwrap().esponi(), MARCATO);
    assert_eq!(c.json()["versione"], 1);
    riapri(&c, "un'altra principale").unwrap();
}

#[test]
fn chiave_e_token_della_sincronizzazione() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    v.collega(profilo("id-del-p2"), dashlane("VOCE-SINTETICA"), []).unwrap();
    assert_eq!(c.json()["versione"], 2);
    v.salva_sincronia(Sincronia::Token, &s(MARCATO)).unwrap();
    v.salva_sincronia(Sincronia::Chiave, &s("CODICE-SINTETICO")).unwrap();
    assert_eq!(c.json()["versione"], 3);
    let testo = fs::read_to_string(c.file()).unwrap();
    assert!(!testo.contains("SINTETICO") && !testo.contains("sincronia"));

    let mut v = riapri(&c, PRINCIPALE).unwrap();
    assert_eq!(v.sincronia(Sincronia::Token).unwrap().esponi(), MARCATO);
    assert_eq!(v.sincronia(Sincronia::Chiave).unwrap().esponi(), "CODICE-SINTETICO");
    // Non diventa mai la password di una connessione.
    let token = Ambito::Sincronia(Sincronia::Token);
    assert!(v.password(&token, &ssh("host-a.example.invalid")).is_err());

    // Spenta la sincronizzazione, il file torna leggibile dalle versioni precedenti.
    v.elimina(&token).unwrap();
    assert_eq!(c.json()["versione"], 3);
    v.elimina(&Ambito::Sincronia(Sincronia::Chiave)).unwrap();
    assert_eq!(c.json()["versione"], 2);
    assert!(matches!(v.sincronia(Sincronia::Token), Err(ErroreVault::Assente)));
}

#[test]
fn segreti_seguono_i_profili_rinominati() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    let a = ssh("host-a.example.invalid");
    v.salva_password(profilo("occupato"), &s("altra"), [a.clone()]).unwrap();
    let nuovi = [("id-del-p1", "comune"), ("assente", "x")];
    let nuovi = nuovi.map(|(v, n)| (v.to_owned(), n.to_owned())).into();
    assert_eq!(v.rinomina_profili(&nuovi).unwrap(), 1);
    assert_eq!(v.rinomina_profili(&nuovi).unwrap(), 0);

    let mut v = riapri(&c, PRINCIPALE).unwrap();
    // Con l'host gia' approvato, e solo sotto il nuovo identificativo.
    assert_eq!(v.password(&profilo("comune"), &a).unwrap().esponi(), MARCATO);
    assert!(matches!(
        v.password(&profilo("id-del-p1"), &a),
        Err(ErroreVault::Assente)
    ));

    // Dove c'e' gia' un segreto non si sovrascrive nulla.
    let sopra = [("comune".to_owned(), "occupato".to_owned())].into();
    assert_eq!(v.rinomina_profili(&sopra).unwrap(), 0);
    assert_eq!(v.password(&profilo("occupato"), &a).unwrap().esponi(), "altra");
    assert_eq!(v.password(&profilo("comune"), &a).unwrap().esponi(), MARCATO);
}

#[test]
fn riapertura_rapida() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    let sfida = Rapido::nuova_sfida().unwrap();
    let r = v.rapido(sfida, b"firma-sintetica").unwrap();
    assert_eq!(r.sfida(), &sfida);
    assert_eq!(format!("{r:?}"), "Rapido(***)");

    // Riapre anche dopo altre modifiche, e su disco non e' cambiato il formato.
    v.salva_password(profilo("id-del-p2"), &s(MARCATO), [ssh("host-b.example.invalid")])
        .unwrap();
    v.blocca();
    assert!(matches!(v.rapido(sfida, b"firma-sintetica"), Err(ErroreVault::Chiuso)));
    let aperto = r.apri(b"firma-sintetica").unwrap();
    let p = aperto
        .password(&profilo("id-del-p2"), &ssh("host-b.example.invalid"))
        .unwrap();
    assert_eq!(p.esponi(), MARCATO);
    assert_eq!(c.json()["versione"], 1);

    // Un'altra firma non apre.
    for altra in [&b"firma-sintetica2"[..], b""] {
        assert!(matches!(r.apri(altra), Err(ErroreVault::RapidoScaduto)));
    }

    // Un indice alterato si riconosce come con la password principale.
    let buono = c.json();
    let mut alterato = buono.clone();
    alterato["voci"] = serde_json::json!({});
    c.scrivi(&alterato);
    assert!(matches!(r.apri(b"firma-sintetica"), Err(ErroreVault::Alterato)));
    c.scrivi(&buono);

    // Dopo il cambio della password principale serve quella nuova, anche con la firma giusta.
    let mut v = r.apri(b"firma-sintetica").unwrap();
    v.cambia_principale(&s(PRINCIPALE), &s("un'altra principale")).unwrap();
    assert!(matches!(r.apri(b"firma-sintetica"), Err(ErroreVault::RapidoScaduto)));

    // Un altro vault nello stesso percorso non si apre.
    fs::remove_file(c.file()).unwrap();
    con_password(&c);
    assert!(matches!(r.apri(b"firma-sintetica"), Err(ErroreVault::RapidoScaduto)));
}

#[test]
fn esportazione_solo_con_la_principale() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    let altro = profilo("id-altro");
    v.salva_password(altro.clone(), &s("SEGRETO-SINTETICO-altro"), [])
        .unwrap();
    let prima = fs::read(c.file()).unwrap();

    // Il vault e' aperto, ma senza la password principale non esce nulla.
    let ambiti = [altro.clone()];
    let r = Vault::esporta(&c.file(), &s("password sbagliata"), &ambiti);
    assert!(matches!(r, Err(ErroreVault::NonSbloccato)));

    let e = Vault::esporta(&c.file(), &s(PRINCIPALE), &ambiti).unwrap();
    assert_eq!(e.len(), 1);
    assert_eq!(e[0].esponi(), "SEGRETO-SINTETICO-altro");
    assert_eq!(fs::read(c.file()).unwrap(), prima);

    // Passphrase, voci assenti e password gia' altrove non si esportano.
    let chiave = profilo("solo-chiave");
    v.salva_passphrase(chiave.clone(), &s(MARCATO)).unwrap();
    let r = Vault::esporta(&c.file(), &s(PRINCIPALE), &[altro.clone(), chiave]);
    assert!(matches!(r, Err(ErroreVault::Assente)));
    let esterno = Esterno {
        fornitore: Fornitore::Dashlane,
        voce: "id-esterno".into(),
        titolo: "Linux lab".into(),
    };
    v.collega(altro.clone(), esterno, []).unwrap();
    let r = Vault::esporta(&c.file(), &s(PRINCIPALE), &[altro]);
    assert!(matches!(r, Err(ErroreVault::NelVaultEsterno)));
}

#[test]
fn collegamenti_dalla_sincronizzazione() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    let propria = v.schede().unwrap().next().unwrap().ambito.clone();
    let host = ssh("host-a.example.invalid");
    for (id, voce) in [("resta", "v1"), ("cambia", "v2"), ("via", "v3"), ("titolo", "v4")] {
        v.collega(profilo(id), dashlane(voce), [host.clone()]).unwrap();
    }
    let titolo = Esterno {
        titolo: "Altro titolo".into(),
        ..dashlane("v4")
    };
    let voluti = BTreeMap::from([
        (profilo("resta"), dashlane("v1")),
        (profilo("cambia"), dashlane("v9")),
        (profilo("titolo"), titolo.clone()),
        (profilo("nuovo"), dashlane("v5")),
        (propria.clone(), dashlane("v6")),
    ]);
    // «cambia» conta due volte: tolto e rimesso.
    assert_eq!(v.allinea_collegamenti(&voluti).unwrap(), 5);
    let prima = fs::read(c.file()).unwrap();
    assert_eq!(v.allinea_collegamenti(&voluti).unwrap(), 0);
    assert_eq!(
        fs::read(c.file()).unwrap(),
        prima,
        "niente da cambiare, niente scrittura"
    );

    let v = riapri(&c, PRINCIPALE).unwrap();
    let origine = |id: &str| v.origine(&profilo(id), &host);
    for (id, voce) in [("resta", dashlane("v1")), ("titolo", titolo)] {
        assert!(matches!(origine(id), Ok(Origine::Esterno(e)) if e == voce), "{id}");
    }
    // Voce nuova: gli host approvati per quella di prima non valgono.
    for id in ["cambia", "nuovo"] {
        assert!(matches!(origine(id), Err(ErroreVault::HostNonApprovato(_))), "{id}");
    }
    assert!(matches!(origine("via"), Err(ErroreVault::Assente)));
    let sua = v.schede().unwrap().find(|s| s.ambito == propria).unwrap();
    assert!(sua.esterno.is_none(), "la password salvata qui resta");
}

#[test]
fn apertura_all_avvio() {
    let c = Cartella::new();
    let mut v = con_password(&c);
    assert!(Avvio::leggi(&c.file()).unwrap().is_none());
    let custodito = Avvio::nuovo_custodito().unwrap();
    v.avvio(b"riferimento", &custodito).unwrap().scrivi(&c.file()).unwrap();
    let file = osf_vault::percorso_avvio(&c.file());
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(fs::metadata(&file).unwrap().permissions().mode() & 0o777, 0o600);
    }

    // Come al prossimo avvio: solo i file e il custodito.
    let mut a = Avvio::leggi(&c.file()).unwrap().unwrap();
    assert!(a.pronto() && v.e_di(&a));
    assert_eq!(a.riferimento().unwrap(), b"riferimento");
    let aperto = a.apri(&c.file(), &custodito).unwrap();
    assert_eq!(aperto.schede().unwrap().count(), v.schede().unwrap().count());
    assert!(matches!(a.apri(&c.file(), &[0; 32]), Err(ErroreVault::RapidoScaduto)));

    // La copia della chiave non basta a chi ha una firma di Hello, e viceversa.
    let r = v.rapido(custodito, b"").unwrap();
    assert!(r.apri(&custodito).is_err());

    // Sospesa: la scelta resta, la chiave no.
    a.sospendi();
    a.scrivi(&c.file()).unwrap();
    let sospesa = Avvio::leggi(&c.file()).unwrap().unwrap();
    assert!(!sospesa.pronto());
    assert!(!fs::read_to_string(&file).unwrap().contains("nel_file"));
    assert!(matches!(
        sospesa.apri(&c.file(), &custodito),
        Err(ErroreVault::RapidoScaduto)
    ));

    // Dopo il cambio della password principale la copia di prima non apre.
    let vecchia = v.avvio(b"riferimento", &custodito).unwrap();
    v.cambia_principale(&s(PRINCIPALE), &s("un'altra principale")).unwrap();
    assert!(matches!(
        vecchia.apri(&c.file(), &custodito),
        Err(ErroreVault::RapidoScaduto)
    ));
    v.blocca();
    assert!(matches!(v.avvio(b"riferimento", &custodito), Err(ErroreVault::Chiuso)));

    Avvio::elimina(&c.file()).unwrap();
    Avvio::elimina(&c.file()).unwrap();
    assert!(Avvio::leggi(&c.file()).unwrap().is_none());
    con_altro_vault(&c, &vecchia);
}

/// Un vault nuovo nello stesso posto non e' quello della scelta.
fn con_altro_vault(c: &Cartella, vecchia: &Avvio) {
    fs::remove_file(c.file()).unwrap();
    assert!(!con_password(c).e_di(vecchia));
}
