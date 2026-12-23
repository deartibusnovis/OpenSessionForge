//! Installazione di `dcli` da un server finto su loopback, con la finta `dcli` al posto del programma.

use std::fs;
use std::io::{Read, Write};
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};

use osf_aggiornamento::ErroreRete;
use osf_esterni::dashlane::Dashlane;
use osf_esterni::installa::{ErroreInstalla, Fonte, metti, percorso};
use sha2::{Digest, Sha256};

const NOME: &str = "dcli-win-x64-signed.exe";

struct Cartella(PathBuf);

impl Cartella {
    fn new() -> Self {
        static N: AtomicU32 = AtomicU32::new(0);
        let n = N.fetch_add(1, Ordering::Relaxed);
        Self(std::env::temp_dir().join(format!("osf strumenti {}-{n}", std::process::id())))
    }

    fn versione_finta(&self, v: &str) {
        fs::create_dir_all(&self.0).unwrap();
        fs::write(self.0.join("finto.json"), format!("{{\"versione\":\"{v}\"}}")).unwrap();
    }

    fn file(&self) -> Vec<String> {
        let mut f: Vec<_> = fs::read_dir(&self.0)
            .unwrap()
            .map(|f| f.unwrap().file_name().into_string().unwrap())
            .collect();
        f.sort();
        f
    }
}

impl Drop for Cartella {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn finta() -> Vec<u8> {
    fs::read(env!("CARGO_BIN_EXE_dcli-finto")).unwrap()
}

/// Pubblica `file` come `versione`, con l'impronta di `dichiarato`.
fn server(versione: &str, file: Vec<u8>, dichiarato: &[u8]) -> Fonte {
    let ascolto = TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}", ascolto.local_addr().unwrap());
    let sha: String = Sha256::digest(dichiarato).iter().map(|b| format!("{b:02x}")).collect();
    let elenco = serde_json::json!({
        "tag_name": format!("v{versione}"),
        "assets": [{"name": NOME, "size": dichiarato.len(), "digest": format!("sha256:{sha}")}],
    })
    .to_string();
    let atteso = format!("GET /scarico/v{versione}/{NOME} ");
    std::thread::spawn(move || {
        for c in ascolto.incoming() {
            let mut c = c.unwrap();
            let mut richiesta = [0; 2048];
            let n = c.read(&mut richiesta).unwrap_or(0);
            let testo = String::from_utf8_lossy(&richiesta[..n]);
            let (stato, corpo) = if testo.starts_with("GET /ultima ") {
                ("200 OK", elenco.as_bytes())
            } else if testo.starts_with(&atteso) {
                ("200 OK", &file[..])
            } else {
                ("404 Not Found", &b""[..])
            };
            let _ = write!(c, "HTTP/1.1 {stato}\r\nConnection: close\r\n\r\n");
            let _ = c.write_all(corpo);
        }
    });
    Fonte {
        ultima: format!("{base}/ultima"),
        scarico: format!("{base}/scarico"),
        solo_https: false,
    }
}

fn buona(_: &Path) -> Result<(), String> {
    Ok(())
}

#[test]
fn installa_e_aggiorna() {
    let c = Cartella::new();
    let f = server("6.2652.0", finta(), &finta());
    let p = f.ultima().unwrap();
    let mut arrivati = 0;
    let dati = f
        .scarica(&p, &mut |n| {
            arrivati = n;
            true
        })
        .unwrap();
    assert_eq!(arrivati, p.dimensione);
    let dcli = metti(&dati, &p.versione, &c.0, buona).unwrap();
    assert_eq!(dcli, percorso(&c.0));
    assert_eq!(Dashlane::new(Some(dcli)).unwrap().versione().unwrap(), p.versione);

    c.versione_finta("6.2700.0");
    let nuova = server("6.2700.0", finta(), &finta()).ultima().unwrap().versione;
    assert!(nuova > p.versione);
    metti(&dati, &nuova, &c.0, buona).unwrap();
    assert!(!c.file().contains(&"dcli-nuovo.exe".to_owned()));
}

#[test]
fn se_un_controllo_fallisce_resta_quello_di_prima() {
    let c = Cartella::new();
    fs::create_dir_all(&c.0).unwrap();
    fs::write(percorso(&c.0), "di prima").unwrap();
    let v = "6.2652.0".parse().unwrap();

    // Firma sbagliata: il file non si esegue nemmeno.
    let r = metti(&finta(), &v, &c.0, |_| Err("firmato da «Altri»".into()));
    assert!(matches!(r, Err(ErroreInstalla::Firma(_))));
    assert_eq!(c.file(), ["dcli.exe"]);

    let r = metti(&finta(), &"6.2653.0".parse().unwrap(), &c.0, buona);
    assert!(matches!(r, Err(ErroreInstalla::NonParte(_))));
    let r = metti(b"non un programma", &v, &c.0, buona);
    assert!(matches!(r, Err(ErroreInstalla::NonParte(_))));
    assert_eq!(fs::read_to_string(percorso(&c.0)).unwrap(), "di prima");
    assert!(!c.file().contains(&"dcli-nuovo.exe".to_owned()));
}

#[test]
fn file_diverso_da_quello_pubblicato() {
    let mut alterato = finta();
    alterato[100] ^= 1;
    for corpo in [alterato, finta()[1..].to_vec()] {
        let f = server("6.2652.0", corpo, &finta());
        let r = f.scarica(&f.ultima().unwrap(), &mut |_| true);
        assert!(matches!(r, Err(ErroreInstalla::Impronta)));
    }
    let f = server("6.2652.0", [finta(), vec![0]].concat(), &finta());
    let r = f.scarica(&f.ultima().unwrap(), &mut |_| true);
    assert!(matches!(r, Err(ErroreInstalla::Rete(ErroreRete::TroppoGrande))));
    let r = f.scarica(&f.ultima().unwrap(), &mut |_| false);
    assert!(matches!(r, Err(ErroreInstalla::Rete(ErroreRete::Annullato))));
}

#[cfg(windows)]
#[test]
fn senza_firma_o_di_altri() {
    use osf_esterni::firma::{FIRMATARIO, controlla};
    let e = controlla(Path::new(env!("CARGO_BIN_EXE_dcli-finto")), FIRMATARIO).unwrap_err();
    assert!(e.starts_with("firma non valida"), "{e}");
    assert!(controlla(Path::new("C:\\assente.exe"), FIRMATARIO).is_err());
}

/// Con il file vero di Dashlane: scarica 97 MB, quindi solo a richiesta (`--ignored`).
#[cfg(windows)]
#[test]
#[ignore]
fn quello_vero_di_dashlane() {
    use osf_esterni::firma::{FIRMATARIO, controlla};
    let c = Cartella::new();
    let f = Fonte::produzione();
    let p = f.ultima().unwrap();
    let dati = f.scarica(&p, &mut |_| true).unwrap();
    let dcli = metti(&dati, &p.versione, &c.0, |f| controlla(f, FIRMATARIO)).unwrap();

    // Firma valida, ma di un altro.
    let e = controlla(&dcli, "Altri").unwrap_err();
    assert_eq!(e, "firmato da «Dashlane USA, Inc.» e non da «Altri»");

    // Un byte cambiato: la firma non vale piu'.
    let mut alterato = dati;
    let meta = alterato.len() / 2;
    alterato[meta] ^= 1;
    let r = metti(&alterato, &p.versione, &c.0, |f| controlla(f, FIRMATARIO));
    assert!(matches!(r, Err(ErroreInstalla::Firma(_))), "{r:?}");
    assert!(controlla(&dcli, FIRMATARIO).is_ok());
}
