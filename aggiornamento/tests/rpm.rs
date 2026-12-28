//! Aggiornamento da .rpm con pacchetti e chiavi finti: `pkexec` e `dnf` sono sostituiti. Il giro vero,
//! con dnf e polkit, lo prova `app/tool/prova_rpm.sh` su Fedora.

use std::cell::RefCell;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};

use base64ct::{Base64, Encoding};
use ed25519_dalek::SigningKey;
use osf_aggiornamento::rpm::installa_da_root;
use osf_aggiornamento::*;
use sha2::{Digest, Sha256};

const FINTO: &[u8] = b"pacchetto finto";

fn cartella() -> PathBuf {
    static N: AtomicU32 = AtomicU32::new(0);
    let n = N.fetch_add(1, Ordering::Relaxed);
    let c = std::env::temp_dir().join(format!("osf rpm è {} {n}", std::process::id()));
    let _ = fs::remove_dir_all(&c);
    fs::create_dir_all(&c).unwrap();
    c
}

fn catalogo(piattaforma: &str, chiave: u8) -> String {
    let c = Catalogo {
        prodotto: "OpenSessionForge".into(),
        versione: Versione(9, 9, 9),
        data: "2026-01-31".into(),
        pacchetti: vec![Pacchetto {
            piattaforma: piattaforma.into(),
            nome: "opensessionforge-9.9.9-1.x86_64.rpm".into(),
            dimensione: FINTO.len() as u64,
            sha256: Sha256::digest(FINTO).iter().map(|b| format!("{b:02x}")).collect(),
        }],
        novita: vec![],
    };
    firma(&c, "finta", &SigningKey::from_bytes(&[chiave; 32])).unwrap()
}

/// Esito e contenuto dei file passati a `dnf`.
fn prova(catalogo: &str, pacchetto: &[u8], installata: Versione) -> (Result<(), String>, Vec<Vec<u8>>) {
    let c = cartella();
    let (elenco, rpm) = (c.join("versioni.json"), c.join("pacchetto.rpm"));
    fs::write(&elenco, catalogo).unwrap();
    fs::write(&rpm, pacchetto).unwrap();
    let sicura = c.join("sicura");
    fs::create_dir(&sicura).unwrap();
    let pubblica = SigningKey::from_bytes(&[7; 32]).verifying_key();
    let chiavi = [ChiaveFidata::da_base64("finta", &Base64::encode_string(pubblica.as_bytes())).unwrap()];
    let installati = RefCell::new(vec![]);
    let esito = installa_da_root(&elenco, &rpm, &chiavi, installata, &sicura, &|file: &Path| {
        assert!(
            file.starts_with(&sicura),
            "dnf riceve la copia, non il file dell'utente"
        );
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let modo = fs::metadata(file.parent().unwrap()).unwrap().permissions().mode();
            assert_eq!(modo & 0o777, 0o700);
        }
        installati.borrow_mut().push(fs::read(file).unwrap());
        Ok(())
    });
    assert_eq!(fs::read_dir(&sicura).unwrap().count(), 0, "la copia sparisce");
    fs::remove_dir_all(c).unwrap();
    (esito, installati.into_inner())
}

#[test]
fn da_root_solo_un_pacchetto_firmato_e_piu_recente() {
    let buono = catalogo(PIATTAFORMA_RPM, 7);
    let vecchia = Versione(9, 9, 8);
    assert_eq!(prova(&buono, FINTO, vecchia), (Ok(()), vec![FINTO.to_vec()]));

    for (caso, catalogo, pacchetto, installata) in [
        ("altra chiave", catalogo(PIATTAFORMA_RPM, 8), FINTO, vecchia),
        (
            "pacchetto cambiato",
            buono.clone(),
            b"pacchetto finta".as_slice(),
            vecchia,
        ),
        ("stessa versione", buono.clone(), FINTO, Versione(9, 9, 9)),
        ("versione vecchia", buono, FINTO, Versione(10, 0, 0)),
        ("solo Windows", catalogo("windows-x64", 7), FINTO, vecchia),
    ] {
        let (esito, installati) = prova(&catalogo, pacchetto, installata);
        assert!(esito.is_err() && installati.is_empty(), "{caso}");
    }
}

#[cfg(unix)]
mod app {
    use super::*;
    use osf_aggiornamento::rpm::{INSTALLATORE, Rpm};
    use std::os::unix::fs::PermissionsExt;

    fn script(file: &Path, testo: &str) {
        fs::write(file, format!("#!/bin/sh\n{testo}\n")).unwrap();
        fs::set_permissions(file, PermissionsExt::from_mode(0o755)).unwrap();
    }

    /// Un finto `pkexec` al posto della richiesta di password.
    fn banco(pkexec: &str) -> (PathBuf, Rpm, PathBuf) {
        let c = cartella();
        let rpm = Rpm {
            app: c.join("app"),
            pkexec: c.join("pkexec"),
            lavoro: c.join("cache/aggiornamento"),
        };
        fs::create_dir(&rpm.app).unwrap();
        script(&rpm.pkexec, pkexec);
        let dati = c.join("dati");
        fs::create_dir(&dati).unwrap();
        fs::write(dati.join("archivio.json"), "dati finti").unwrap();
        rpm.prepara(b"elenco", FINTO).unwrap();
        (c, rpm, dati)
    }

    #[test]
    fn installa_e_copia_i_dati() {
        let (c, rpm, dati) = banco(r#"printf '%s\n' "$1" >"$0.diario"; cat "$2" "$3" >>"$0.diario""#);
        rpm.installa(&dati, "9.9.9").unwrap();
        let atteso = format!("{}\nelencopacchetto finto", rpm.app.join(INSTALLATORE).display());
        assert_eq!(fs::read_to_string(c.join("pkexec.diario")).unwrap(), atteso);
        let copia = dati.join("copie/prima-di-9.9.9/archivio.json");
        assert_eq!(fs::read_to_string(copia).unwrap(), "dati finti");
        assert!(!rpm.lavoro.exists(), "file scaricati tolti");
        fs::remove_dir_all(c).unwrap();
    }

    #[test]
    fn motivi_degli_errori() {
        for (pkexec, atteso) in [
            ("exit 126", "password non data"),
            ("exit 127", "autorizzazione"),
            (
                "echo prima >&2; echo 'manca una libreria.' >&2; exit 1",
                "manca una libreria",
            ),
            ("exit 1", "non si installa"),
        ] {
            let (c, rpm, dati) = banco(pkexec);
            let errore = rpm.installa(&dati, "9.9.9").unwrap_err();
            assert!(errore.contains(atteso), "{errore}");
            assert!(rpm.lavoro.exists(), "si può riprovare");
            fs::remove_dir_all(c).unwrap();
        }
    }

    #[test]
    fn riapre_solo_dopo_la_chiusura() {
        use std::time::Duration;
        let (c, rpm, _) = banco("exit 0");
        fs::copy(env!("CARGO_BIN_EXE_osf-aggiorna"), rpm.app.join("osf-aggiorna")).unwrap();
        let segno = c.join("riaperta");
        script(
            &rpm.app.join("opensessionforge"),
            &format!("touch '{}'", segno.display()),
        );
        let canale = rpm.riapri().unwrap();
        std::thread::sleep(Duration::from_millis(300));
        assert!(!segno.exists(), "l'app è ancora aperta");
        drop(canale);
        for _ in 0..100 {
            if segno.exists() {
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        assert!(segno.exists());
        fs::remove_dir_all(c).unwrap();
    }
}
