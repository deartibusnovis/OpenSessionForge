//! Aggiornamento completo con versioni finte: server su loopback, zip e catalogo firmati con una
//! chiave di prova, `osf-aggiorna` vero e un'app finta. Gira su Linux e Windows.
#![cfg(feature = "pubblica")]

use std::fs;
use std::io::{Cursor, Read, Write};
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::{Duration, Instant};

use base64ct::{Base64, Encoding};
use ed25519_dalek::SigningKey;
use osf_aggiornamento::installa::{CONTENUTO, Installazione};
use osf_aggiornamento::*;
use sha2::{Digest, Sha256};
use zip::write::SimpleFileOptions;

const FINTA: &str = env!("CARGO_BIN_EXE_finta-app");
const AGGIORNA: &str = env!("CARGO_BIN_EXE_osf-aggiorna");

struct Banco {
    radice: PathBuf,
    inst: Installazione,
    dati: PathBuf,
}

/// Cartella con spazi e accenti, come capita su un PC vero.
fn banco() -> Banco {
    static N: AtomicU32 = AtomicU32::new(0);
    let n = N.fetch_add(1, Ordering::Relaxed);
    let radice = std::env::temp_dir().join(format!("osf prova è {} {n}", std::process::id()));
    let _ = fs::remove_dir_all(&radice);
    let suffisso = std::env::consts::EXE_SUFFIX;
    let inst = Installazione {
        app: radice.join("OpenSessionForge-9.9.1"),
        eseguibile: format!("OpenSessionForge{suffisso}"),
        aggiornatore: format!("osf-aggiorna{suffisso}"),
    };
    let dati = radice.join("dati");
    for (nome, byte) in file(&inst, "9.9.1 buona") {
        let p = inst.app.join(nome);
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(&p, byte).unwrap();
        eseguibile(&p);
    }
    fs::create_dir_all(&dati).unwrap();
    fs::write(dati.join("archivio.json"), "dati finti").unwrap();
    Banco { radice, inst, dati }
}

fn eseguibile(_p: &Path) {
    #[cfg(unix)]
    fs::set_permissions(_p, std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
}

fn file(inst: &Installazione, comportamento: &str) -> Vec<(String, Vec<u8>)> {
    let elenco = format!(
        "{}\r\n{}\r\ndata\r\n{CONTENUTO}\r\n",
        inst.eseguibile, inst.aggiornatore
    );
    vec![
        (inst.eseguibile.clone(), fs::read(FINTA).unwrap()),
        (inst.aggiornatore.clone(), fs::read(AGGIORNA).unwrap()),
        ("data/comportamento.txt".into(), comportamento.into()),
        (CONTENUTO.into(), elenco.into()),
    ]
}

/// Zip con barre rovesciate, come quelli di Compress-Archive.
fn zip_di(voci: &[(String, Vec<u8>)]) -> Vec<u8> {
    let mut z = zip::ZipWriter::new(Cursor::new(Vec::new()));
    let opzioni = SimpleFileOptions::default().unix_permissions(0o755);
    for (nome, byte) in voci {
        z.start_file(format!("OpenSessionForge-9.9.2\\{}", nome.replace('/', "\\")), opzioni)
            .unwrap();
        z.write_all(byte).unwrap();
    }
    z.finish().unwrap().into_inner()
}

/// Pubblica una 9.9.2 finta su loopback.
fn pubblica(zip: Vec<u8>, alterato: bool) -> Fonte {
    let chiave = SigningKey::from_bytes(&[7; 32]);
    let impronta = Sha256::digest(&zip).iter().map(|b| format!("{b:02x}")).collect();
    let catalogo = Catalogo {
        prodotto: "OpenSessionForge".into(),
        versione: Versione(9, 9, 2),
        data: "2026-01-31".into(),
        pacchetti: vec![Pacchetto {
            piattaforma: "prova".into(),
            nome: "finta.zip".into(),
            dimensione: zip.len() as u64,
            sha256: impronta,
        }],
        novita: vec![],
    };
    let catalogo = firma(&catalogo, "prova", &chiave).unwrap();
    let mut zip = zip;
    if alterato {
        *zip.last_mut().unwrap() ^= 1;
    }
    let ascolto = TcpListener::bind("127.0.0.1:0").unwrap();
    let release = format!("http://{}", ascolto.local_addr().unwrap());
    std::thread::spawn(move || {
        for c in ascolto.incoming() {
            let mut c = c.unwrap();
            let mut richiesta = [0; 2048];
            let n = c.read(&mut richiesta).unwrap();
            let richiesta = String::from_utf8_lossy(&richiesta[..n]).into_owned();
            let corpo = match richiesta.split(' ').nth(1).unwrap() {
                "/latest/download/versioni.json" => catalogo.as_bytes(),
                "/download/v9.9.2/finta.zip" => &zip[..],
                altro => panic!("{altro}"),
            };
            let testa = format!(
                "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                corpo.len()
            );
            let _ = c.write_all(testa.as_bytes()).and_then(|()| c.write_all(corpo));
        }
    });
    let pubblica = Base64::encode_string(chiave.verifying_key().as_bytes());
    Fonte {
        release,
        chiavi: vec![ChiaveFidata::da_base64("prova", &pubblica).unwrap()],
        solo_https: false,
    }
}

impl Banco {
    /// Fa cio' che fa l'app: cerca, scarica, prepara, avvia `osf-aggiorna` e "si chiude".
    fn aggiorna(&self, comportamento: &str) {
        let fonte = pubblica(zip_di(&file(&self.inst, comportamento)), false);
        let avviso = fonte.cerca(Versione(9, 9, 1), "prova").unwrap().unwrap();
        let mut ultimo = 0;
        let zip = fonte
            .scarica_pacchetto(&avviso, &mut |n| {
                ultimo = n;
                true
            })
            .unwrap();
        assert_eq!(ultimo, zip.len() as u64);
        self.inst.prepara(&zip).unwrap();
        // Solo la versione muta deve scadere. Alle altre serve margine: su un PC carico un eseguibile
        // appena scritto puo' metterci piu' di qualche secondo a partire.
        let attesa = if comportamento.ends_with("muta") { "3" } else { "60" };
        // Le variabili arrivano all'app finta attraverso osf-aggiorna, avviato qui a mano per passarle.
        let mut figlio = std::process::Command::new(self.inst.lavoro().join(&self.inst.aggiornatore))
            .args([
                self.inst.app.as_os_str(),
                self.inst.eseguibile.as_ref(),
                self.dati.as_os_str(),
                "9.9.2".as_ref(),
            ])
            .env("OSF_PROVA_DATI", &self.dati)
            .env("OSF_PROVA_ATTESA", attesa)
            .current_dir(self.inst.lavoro())
            .stdin(std::process::Stdio::piped())
            .spawn()
            .unwrap();
        std::thread::sleep(Duration::from_millis(300));
        assert!(
            self.inst.lavoro().join("nuova").exists(),
            "finché l'app è aperta non si tocca nulla"
        );
        drop(figlio.stdin.take());
        figlio.wait().unwrap();
    }

    fn versione(&self) -> String {
        fs::read_to_string(self.inst.app.join("data/comportamento.txt")).unwrap()
    }

    fn diario(&self, righe: usize) -> Vec<String> {
        let inizio = Instant::now();
        loop {
            let testo = fs::read_to_string(self.dati.with_extension("diario")).unwrap_or_default();
            let lette: Vec<String> = testo.lines().map(|r| r.trim().to_string()).collect();
            if lette.len() >= righe || inizio.elapsed() > Duration::from_secs(10) {
                return lette;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
    }

    fn archivio(&self) -> String {
        fs::read_to_string(self.dati.join("archivio.json")).unwrap()
    }
}

impl Drop for Banco {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.radice);
    }
}

#[test]
fn aggiornamento_riuscito() {
    let b = banco();
    fs::write(b.dati.join("vault-avvio.json"), "chiave finta").unwrap();
    b.aggiorna("9.9.2 buona");
    assert_eq!(b.versione(), "9.9.2 buona");
    // La chiave per l'apertura del vault all'avvio resta dov'e', senza copie.
    assert!(b.dati.join("vault-avvio.json").exists());
    assert!(!b.dati.join("copie/prima-di-9.9.2/vault-avvio.json").exists());
    assert_eq!(b.diario(1), ["9.9.2 avviata"]);
    assert_eq!(b.archivio(), "dati finti");
    let copia = b.dati.join("copie/prima-di-9.9.2/archivio.json");
    assert_eq!(fs::read_to_string(copia).unwrap(), "dati finti");
    assert!(
        b.inst.precedente().join(&b.inst.eseguibile).exists(),
        "la versione di prima resta avviabile"
    );
    // All'avvio dopo, la cartella di lavoro sparisce e non c'e' nulla da segnalare.
    assert_eq!(b.inst.avviata(), None);
    assert!(!b.inst.lavoro().exists());
    // Un secondo aggiornamento sostituisce la versione tenuta da parte.
    b.aggiorna("9.9.2 buona");
    assert_eq!(b.diario(2).len(), 2);
}

#[test]
fn versione_che_si_chiude_subito() {
    let b = banco();
    b.aggiorna("9.9.2 rotta");
    assert_eq!(b.versione(), "9.9.1 buona");
    assert_eq!(b.archivio(), "dati finti", "tornano anche i dati");
    let diario = b.diario(2);
    assert_eq!(diario[0], "9.9.2 rotta");
    assert!(
        diario[1].starts_with("9.9.1 avviata la 9.9.2 si è chiusa all'avvio"),
        "{diario:?}"
    );
}

#[test]
fn versione_che_non_risponde() {
    let b = banco();
    b.aggiorna("9.9.2 muta");
    assert_eq!(b.versione(), "9.9.1 buona");
    assert!(b.diario(1)[0].contains("non ha risposto"));
}

#[test]
fn zip_alterato_rifiutato() {
    let b = banco();
    let fonte = pubblica(zip_di(&file(&b.inst, "9.9.2 buona")), true);
    let avviso = fonte.cerca(Versione(9, 9, 1), "prova").unwrap().unwrap();
    let e = fonte.scarica_pacchetto(&avviso, &mut |_| true).unwrap_err().to_string();
    assert!(e.contains("non corrisponde"), "{e}");
}

#[test]
fn zip_incompleto_o_ostile() {
    let b = banco();
    let voci = file(&b.inst, "9.9.2 buona");
    assert!(b.inst.prepara(&zip_di(&voci[1..])).unwrap_err().contains("mancano"));
    for nome in ["../fuori.txt", "C:/fuori.txt"] {
        let mut ostili = file(&b.inst, "9.9.2 buona");
        ostili.push((nome.into(), b"x".to_vec()));
        let e = b.inst.prepara(&zip_di(&ostili)).unwrap_err();
        assert!(e.contains("percorso non valido"), "{e}");
    }
    assert!(!b.inst.lavoro().exists(), "nessun resto");
    assert_eq!(b.versione(), "9.9.1 buona");
}

#[test]
fn cartella_con_file_dell_utente() {
    let b = banco();
    fs::write(b.inst.app.join("appunti.txt"), "x").unwrap();
    let e = b.inst.prepara(&zip_di(&file(&b.inst, "9.9.2 buona"))).unwrap_err();
    assert!(e.contains("appunti.txt"), "{e}");
    fs::remove_file(b.inst.app.join("appunti.txt")).unwrap();
    fs::remove_file(b.inst.app.join(CONTENUTO)).unwrap();
    assert!(b.inst.controlla().unwrap_err().contains("zip di rilascio"));
}

#[test]
fn cartella_precedente_estranea_non_si_elimina() {
    let b = banco();
    fs::create_dir(b.inst.precedente()).unwrap();
    fs::write(b.inst.precedente().join("importante.txt"), "x").unwrap();
    b.aggiorna_senza_controllo();
    assert_eq!(b.versione(), "9.9.1 buona");
    assert!(b.inst.precedente().join("importante.txt").exists());
}

impl Banco {
    fn aggiorna_senza_controllo(&self) {
        self.inst.prepara(&zip_di(&file(&self.inst, "9.9.2 buona"))).unwrap();
        assert!(
            self.inst
                .sostituisci(&self.dati, "9.9.2", Duration::from_secs(3))
                .is_err()
        );
    }
}
