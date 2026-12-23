//! Prove R03 contro un OpenSSH di laboratorio avviato dal test.
//!
//! Richiede Linux, root, `sshd`, `ssh-keygen`, `oathtool`, `pam_oath` e l'utente `lab-user`.
//! Si attiva con `OSF_SSH_LAB=1`; senza, i test escono subito (sono saltati).
//! Password, passphrase, chiavi, CA e segreto TOTP sono generati a ogni esecuzione
//! in una cartella temporanea: nulla di tutto cio' finisce nel repository.

#![cfg(unix)]

use std::fs;
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::Duration;

use osf_ssh::agente::Agenti;
use osf_ssh::{
    Destinazione, Domanda, ErroreSsh, EventoShell, Fattore, LetturaShell, Profilo, Risponditore, ScritturaShell,
    Segreto, connetti,
};

const UTENTE: &str = "lab-user";

/// Ogni prova cambia la password di `lab-user`: una alla volta.
static TURNO: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

fn attivo() -> bool {
    std::env::var("OSF_SSH_LAB").as_deref() == Ok("1")
}

fn casuale() -> String {
    let mut f = fs::File::open("/dev/urandom").unwrap();
    let mut b = [0u8; 16];
    std::io::Read::read_exact(&mut f, &mut b).unwrap();
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn esegui(cmd: &mut Command) -> String {
    let out = cmd.output().unwrap_or_else(|e| panic!("{cmd:?}: {e}"));
    assert!(
        out.status.success(),
        "{cmd:?}: {}",
        String::from_utf8_lossy(&out.stderr)
    );
    String::from_utf8_lossy(&out.stdout).into_owned()
}

fn porta_libera() -> u16 {
    TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port()
}

/// Materiale crittografico e segreti del laboratorio, generati per l'esecuzione.
struct Lab {
    dir: PathBuf,
    password: String,
    passphrase: String,
    otp_hex: String,
    impronta_host: String,
}

impl Lab {
    fn prepara() -> Lab {
        let dir = std::env::temp_dir().join(format!("osf-ssh-lab-{}", casuale()));
        fs::create_dir_all(&dir).unwrap();
        fs::create_dir_all("/run/sshd").unwrap();
        let k = |nome: &str, pass: &str| {
            esegui(
                Command::new("ssh-keygen")
                    .args(["-q", "-t", "ed25519", "-N", pass, "-C", "lab", "-f"])
                    .arg(dir.join(nome)),
            );
        };
        let password = casuale();
        let passphrase = casuale();
        k("host", "");
        k("utente", &passphrase);
        k("ca", "");
        k("cert", "");
        // Certificato utente firmato dalla CA, valido un'ora, solo per lab-user.
        esegui(
            Command::new("ssh-keygen")
                .args(["-q", "-s"])
                .arg(dir.join("ca"))
                .args(["-I", "osf-lab", "-n", UTENTE, "-V", "+1h"])
                .arg(dir.join("cert.pub")),
        );
        fs::copy(dir.join("utente.pub"), dir.join("authorized_keys")).unwrap();

        // Password sintetica di lab-user, cambiata a ogni esecuzione.
        let mut chpasswd = Command::new("chpasswd").stdin(Stdio::piped()).spawn().unwrap();
        std::io::Write::write_all(
            chpasswd.stdin.as_mut().unwrap(),
            format!("{UTENTE}:{password}\n").as_bytes(),
        )
        .unwrap();
        assert!(chpasswd.wait().unwrap().success());

        // TOTP sintetico per il secondo fattore (pam_oath), servizio PAM dedicato.
        let otp_hex = casuale();
        let oath = dir.join("users.oath");
        fs::write(&oath, format!("HOTP/T30 {UTENTE} - {otp_hex}\n")).unwrap();
        fs::write("/etc/pam.d/osf-lab-otp", format!("auth required pam_oath.so usersfile={} window=2\naccount required pam_permit.so\nsession required pam_permit.so\n", oath.display())).unwrap();
        // Con OpenSSH 9.6 il servizio PAM prende il nome dall'eseguibile: un collegamento basta.
        let link = dir.join("osf-lab-otp");
        std::os::unix::fs::symlink(Path::new("/usr/sbin/sshd"), &link).unwrap();

        let impronta_host = esegui(
            Command::new("ssh-keygen")
                .args(["-l", "-E", "sha256", "-f"])
                .arg(dir.join("host.pub")),
        )
        .split_whitespace()
        .nth(1)
        .unwrap()
        .to_string();
        Lab {
            dir,
            password,
            passphrase,
            otp_hex,
            impronta_host,
        }
    }

    /// Avvia un sshd con le opzioni date; restituisce processo e porta.
    fn sshd(&self, eseguibile: &str, opzioni: &[&str]) -> (Server, u16) {
        let porta = porta_libera();
        let mut cmd = Command::new(eseguibile);
        cmd.args(["-D", "-e", "-f", "/dev/null"]);
        // In sshd vince la prima occorrenza di un'opzione: quelle dello scenario vanno prima.
        for o in opzioni {
            cmd.args(["-o", o]);
        }
        cmd.arg("-o")
            .arg(format!("HostKey={}", self.dir.join("host").display()))
            .args(["-o", "ListenAddress=127.0.0.1", "-o"])
            .arg(format!("Port={porta}"))
            .args([
                "-o",
                "StrictModes=no",
                "-o",
                "UsePAM=yes",
                "-o",
                "PermitRootLogin=no",
                "-o",
            ])
            .arg(format!("AllowUsers={UTENTE}"))
            .arg("-o")
            .arg(format!(
                "AuthorizedKeysFile={}",
                self.dir.join("authorized_keys").display()
            ))
            .args([
                "-o",
                "PasswordAuthentication=no",
                "-o",
                "KbdInteractiveAuthentication=no",
                "-o",
                "PubkeyAuthentication=no",
            ]);
        let figlio = cmd.stdout(Stdio::null()).stderr(Stdio::null()).spawn().unwrap();
        // Attende che sshd ascolti.
        for _ in 0..50 {
            if std::net::TcpStream::connect(("127.0.0.1", porta)).is_ok() {
                break;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        (Server(figlio), porta)
    }

    /// Vuole la chiave e poi il codice TOTP.
    fn sshd_con_otp(&self) -> (Server, u16) {
        // Servizio PAM dedicato al TOTP. OpenSSH >= 9.8 (es. Ubuntu 26.04) ha PAMServiceName;
        // OpenSSH 9.6 no: li' il nome del servizio e' quello dell'eseguibile, quindi basta un collegamento.
        let collegamento = self.dir.join("osf-lab-otp");
        let pam_service_name = Command::new("/usr/sbin/sshd")
            .args(["-T", "-f", "/dev/null", "-o", "PAMServiceName=osf-lab-otp", "-o"])
            .arg(format!("HostKey={}", self.dir.join("host").display()))
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .unwrap()
            .success();
        let mut opzioni = vec![
            "PubkeyAuthentication=yes",
            "KbdInteractiveAuthentication=yes",
            "AuthenticationMethods=publickey,keyboard-interactive",
        ];
        let eseguibile = if pam_service_name {
            opzioni.push("PAMServiceName=osf-lab-otp");
            "/usr/sbin/sshd"
        } else {
            collegamento.to_str().unwrap()
        };
        self.sshd(eseguibile, &opzioni)
    }

    fn destinazione(&self, porta: u16) -> Destinazione {
        Destinazione {
            host: "127.0.0.1".into(),
            porta,
            impronta_host: self.impronta_host.clone(),
            timeout: Duration::from_secs(10),
        }
    }

    fn otp(&self) -> String {
        esegui(Command::new("oathtool").args(["--totp", &self.otp_hex]))
            .trim()
            .to_string()
    }
}

impl Drop for Lab {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.dir);
        let _ = fs::remove_file("/etc/pam.d/osf-lab-otp");
    }
}

struct Server(Child);

impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

/// Risponditore di prova: registra le domande e risponde con valori fissi.
struct Risposte {
    valori: Vec<String>,
    domande: Vec<Domanda>,
}

impl Risponditore for Risposte {
    fn rispondi(&mut self, _istruzioni: &str, domande: &[Domanda]) -> Option<Vec<Segreto>> {
        self.domande.extend_from_slice(domande);
        if self.valori.is_empty() {
            return None;
        }
        Some(domande.iter().map(|_| Segreto::new(self.valori.remove(0))).collect())
    }
}

fn nessuna_risposta() -> Risposte {
    Risposte {
        valori: vec![],
        domande: vec![],
    }
}

fn profilo(fattori: Vec<Fattore>) -> Profilo {
    Profilo {
        utente: UTENTE.into(),
        fattori,
    }
}

/// Scrive un comando nella shell e legge finche' compare `atteso`.
async fn chiedi(shell: &mut (LetturaShell, ScritturaShell), comando: &str, atteso: &str) -> String {
    shell.1.scrivi(comando.as_bytes()).await.unwrap();
    let mut testo = String::new();
    while !testo.contains(atteso) {
        match tokio::time::timeout(Duration::from_secs(10), shell.0.leggi())
            .await
            .unwrap()
        {
            Some(EventoShell::Dati(d)) => testo.push_str(&String::from_utf8_lossy(&d)),
            altro => panic!("evento inatteso {altro:?}, finora {testo:?}"),
        }
    }
    testo
}

#[tokio::test]
async fn piu_shell_sulla_stessa_connessione() {
    if !attivo() {
        eprintln!("saltato: impostare OSF_SSH_LAB=1");
        return;
    }
    let _turno = TURNO.lock().await;
    let lab = Lab::prepara();
    let (_s, porta) = lab.sshd(
        "/usr/sbin/sshd",
        &[
            "PasswordAuthentication=yes",
            "AuthenticationMethods=password",
            "MaxSessions=2",
        ],
    );
    let p = profilo(vec![Fattore::Password(Segreto::new(lab.password.clone()))]);
    let s = connetti(&lab.destinazione(porta), &p, &mut nessuna_risposta())
        .await
        .unwrap();
    let attesa = Duration::from_secs(10);
    let mut prima = s.apri_shell("xterm-256color", 80, 24).await.unwrap();
    let mut seconda = s.apri_altra_shell("xterm-256color", 100, 30, attesa).await.unwrap();
    // Stessa connessione, shell e misure distinte.
    let chi = "echo \"<porta $(echo $SSH_CONNECTION | cut -d' ' -f2)> $(stty size) fine-$((6*7))\"\n";
    let a = chiedi(&mut prima, chi, "fine-42").await;
    let b = chiedi(&mut seconda, chi, "fine-42").await;
    let da = |t: &str| {
        let porta = t.rsplit("<porta ").next().unwrap();
        porta.split('>').next().unwrap().to_owned()
    };
    assert!(da(&a).parse::<u16>().is_ok(), "{a:?}");
    assert_eq!(da(&a), da(&b), "{a:?} {b:?}");
    assert!(a.contains("24 80") && b.contains("30 100"), "{a:?} {b:?}");

    // Oltre il limite del server: rifiuto subito, e le altre continuano.
    assert!(s.apri_altra_shell("xterm-256color", 80, 24, attesa).await.is_err());
    // Chiusa una, il posto si libera e la prima non se ne accorge. Scrivere in quella chiusa non fa danni.
    seconda.1.chiudi().await.unwrap();
    let _ = seconda.1.scrivi(b"x").await;
    let _ = seconda.1.ridimensiona(90, 20).await;
    let _ = seconda.1.chiudi().await;
    tokio::time::sleep(Duration::from_secs(1)).await;
    chiedi(&mut prima, "echo viva-$((6*7))\n", "viva-42").await;
    let mut terza = s.apri_altra_shell("xterm-256color", 80, 24, attesa).await.unwrap();
    chiedi(&mut terza, "echo viva-$((6*7))\n", "viva-42").await;
    s.chiudi().await;
}

async fn whoami(
    lab: &Lab,
    porta: u16,
    p: &Profilo,
    r: &mut Risposte,
) -> Result<(String, Vec<&'static str>), ErroreSsh> {
    let s = connetti(&lab.destinazione(porta), p, r).await?;
    let chi = s.esegui("whoami").await?.trim().to_string();
    let metodi = s.metodi_usati.clone();
    s.chiudi().await;
    Ok((chi, metodi))
}

#[tokio::test]
async fn r03_metodi_e_interruzioni() {
    if !attivo() {
        eprintln!("saltato: impostare OSF_SSH_LAB=1 (serve root, sshd, pam_oath, utente lab-user)");
        return;
    }
    let _turno = TURNO.lock().await;
    let lab = Lab::prepara();
    let chiave = || Fattore::Chiave {
        privata: lab.dir.join("utente"),
        passphrase: Some(Segreto::new(lab.passphrase.clone())),
    };

    // 1. Password
    let (_s, porta) = lab.sshd(
        "/usr/sbin/sshd",
        &["PasswordAuthentication=yes", "AuthenticationMethods=password"],
    );
    let p = profilo(vec![Fattore::Password(Segreto::new(lab.password.clone()))]);
    assert_eq!(
        whoami(&lab, porta, &p, &mut nessuna_risposta()).await.unwrap(),
        (UTENTE.into(), vec!["password"])
    );
    let sbagliata = profilo(vec![Fattore::Password(Segreto::new("non-questa"))]);
    assert!(matches!(
        whoami(&lab, porta, &sbagliata, &mut nessuna_risposta()).await,
        Err(ErroreSsh::FattoreRifiutato {
            indice: 0,
            metodo: "password"
        })
    ));

    // Shell interattiva con PTY: dimensioni iniziali, resize e uscita. Timeout di connessione
    // corto: la sessione inattiva deve restare aperta oltre quel tempo (bug visto sulla 0.1).
    let mut corta = lab.destinazione(porta);
    corta.timeout = Duration::from_secs(2);
    let s = connetti(&corta, &p, &mut nessuna_risposta()).await.unwrap();
    let (mut lettura, scrittura) = s.apri_shell("xterm-256color", 80, 24).await.unwrap();
    scrittura.scrivi(b"stty size; echo fine-$((6*7))\n").await.unwrap();
    let mut testo = String::new();
    while !testo.contains("fine-42") {
        match tokio::time::timeout(Duration::from_secs(10), lettura.leggi())
            .await
            .unwrap()
        {
            Some(osf_ssh::EventoShell::Dati(d)) => testo.push_str(&String::from_utf8_lossy(&d)),
            altro => panic!("evento inatteso {altro:?}, finora {testo:?}"),
        }
    }
    assert!(testo.contains("24 80"), "{testo:?}");
    tokio::time::sleep(Duration::from_secs(5)).await;
    scrittura.ridimensiona(132, 40).await.unwrap();
    scrittura.scrivi(b"stty size; exit 3\n").await.unwrap();
    let mut uscita = None;
    while let Ok(Some(ev)) = tokio::time::timeout(Duration::from_secs(10), lettura.leggi()).await {
        match ev {
            osf_ssh::EventoShell::Dati(d) => testo.push_str(&String::from_utf8_lossy(&d)),
            osf_ssh::EventoShell::Uscita(c) => uscita = Some(c),
        }
    }
    assert!(testo.contains("40 132"), "{testo:?}");
    assert_eq!(uscita, Some(3));
    s.chiudi().await;

    // Chiave dell'host diversa da quella attesa: rifiuto prima di qualunque fattore.
    let mut dest = lab.destinazione(porta);
    dest.impronta_host = "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA".into();
    let e = connetti(&dest, &p, &mut nessuna_risposta()).await.err().unwrap();
    assert!(
        matches!(e, ErroreSsh::HostNonAttendibile { ref ricevuta } if *ricevuta == lab.impronta_host),
        "{e:?}"
    );

    // 2. Richiesta interattiva (PAM, prompt della password senza eco)
    let (_s, porta) = lab.sshd(
        "/usr/sbin/sshd",
        &[
            "KbdInteractiveAuthentication=yes",
            "AuthenticationMethods=keyboard-interactive",
        ],
    );
    let p = profilo(vec![Fattore::TastieraInterattiva]);
    let mut r = Risposte {
        valori: vec![lab.password.clone()],
        domande: vec![],
    };
    assert_eq!(
        whoami(&lab, porta, &p, &mut r).await.unwrap(),
        (UTENTE.into(), vec!["keyboard-interactive"])
    );
    assert!(
        r.domande.iter().all(|d| !d.eco),
        "la password non va mostrata: {:?}",
        r.domande
    );
    // Annullamento dall'utente.
    assert_eq!(
        whoami(&lab, porta, &p, &mut nessuna_risposta()).await.err(),
        Some(ErroreSsh::Annullato)
    );

    // 3. Chiave con passphrase
    let (_s, porta) = lab.sshd(
        "/usr/sbin/sshd",
        &["PubkeyAuthentication=yes", "AuthenticationMethods=publickey"],
    );
    let p = profilo(vec![chiave()]);
    assert_eq!(
        whoami(&lab, porta, &p, &mut nessuna_risposta()).await.unwrap(),
        (UTENTE.into(), vec!["publickey"])
    );
    let senza_pass = profilo(vec![Fattore::Chiave {
        privata: lab.dir.join("utente"),
        passphrase: None,
    }]);
    assert!(matches!(
        whoami(&lab, porta, &senza_pass, &mut nessuna_risposta()).await,
        Err(ErroreSsh::Chiave(_))
    ));

    // La stessa chiave gia' in memoria, come arriva da Dashlane.
    let testo = std::fs::read_to_string(lab.dir.join("utente")).unwrap();
    let Fattore::Chiave { passphrase, .. } = chiave() else {
        unreachable!()
    };
    let in_memoria = |passphrase| {
        profilo(vec![Fattore::ChiaveInMemoria {
            privata: Segreto::new(testo.as_str()),
            passphrase,
        }])
    };
    assert_eq!(
        whoami(&lab, porta, &in_memoria(passphrase), &mut nessuna_risposta())
            .await
            .unwrap(),
        (UTENTE.into(), vec!["publickey"])
    );
    assert!(matches!(
        whoami(&lab, porta, &in_memoria(None), &mut nessuna_risposta()).await,
        Err(ErroreSsh::Chiave(_))
    ));

    // 4. Certificato OpenSSH firmato dalla CA di laboratorio (nessuna authorized_keys)
    let ca = format!("TrustedUserCAKeys={}", lab.dir.join("ca.pub").display());
    let (_s, porta) = lab.sshd(
        "/usr/sbin/sshd",
        &[
            "PubkeyAuthentication=yes",
            "AuthenticationMethods=publickey",
            "AuthorizedKeysFile=none",
            &ca,
        ],
    );
    let p = profilo(vec![Fattore::Certificato {
        privata: lab.dir.join("cert"),
        certificato: lab.dir.join("cert-cert.pub"),
        passphrase: None,
    }]);
    assert_eq!(
        whoami(&lab, porta, &p, &mut nessuna_risposta()).await.unwrap(),
        (UTENTE.into(), vec!["publickey"])
    );
    // La stessa chiave senza certificato non basta.
    let nuda = profilo(vec![Fattore::Chiave {
        privata: lab.dir.join("cert"),
        passphrase: None,
    }]);
    assert!(matches!(
        whoami(&lab, porta, &nuda, &mut nessuna_risposta()).await,
        Err(ErroreSsh::FattoreRifiutato { .. })
    ));

    // 5. Chiave seguita da MFA (TOTP via pam_oath)
    let (_s, porta) = lab.sshd_con_otp();
    let p = profilo(vec![chiave(), Fattore::TastieraInterattiva]);
    let mut r = Risposte {
        valori: vec![lab.otp()],
        domande: vec![],
    };
    assert_eq!(
        whoami(&lab, porta, &p, &mut r).await.unwrap(),
        (UTENTE.into(), vec!["publickey", "keyboard-interactive"])
    );

    // Manca il secondo fattore nel profilo: interruzione esplicita.
    let solo_chiave = profilo(vec![chiave()]);
    let e = whoami(&lab, porta, &solo_chiave, &mut nessuna_risposta())
        .await
        .err()
        .unwrap();
    assert!(
        matches!(e, ErroreSsh::FattoreMancante { ref richiesti } if richiesti.iter().any(|m| m == "keyboard-interactive")),
        "{e:?}"
    );

    // OTP sbagliato: rifiutato.
    let mut r = Risposte {
        valori: vec!["000000".into()],
        domande: vec![],
    };
    assert!(whoami(&lab, porta, &p, &mut r).await.is_err());
}

/// Una cartella di prova con nomi e contenuti scomodi.
fn semina(dir: &Path) -> Vec<(String, Vec<u8>)> {
    let binario: Vec<u8> = (0..3_000_017u32)
        .map(|i| (i.wrapping_mul(2_654_435_761) >> 24) as u8)
        .collect();
    let file = vec![
        ("binario.bin".to_owned(), binario),
        ("vuoto".to_owned(), Vec::new()),
        ("perché €.txt".to_owned(), "più\r\nrighe\n".into()),
        ("sotto/日本 語/a b.txt".to_owned(), b"x".to_vec()),
    ];
    for (n, c) in &file {
        let p = dir.join(n);
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(p, c).unwrap();
    }
    fs::create_dir_all(dir.join("cartella vuota")).unwrap();
    file
}

fn controlla(dir: &Path, file: &[(String, Vec<u8>)]) {
    for (n, c) in file {
        assert!(fs::read(dir.join(n)).unwrap() == *c, "{n}");
    }
    assert!(dir.join("cartella vuota").is_dir());
}

/// File provvisori rimasti sotto `dir`.
fn resti(dir: &Path) -> String {
    esegui(Command::new("find").arg(dir).args(["-name", ".osf-*"]))
}

#[tokio::test]
async fn sftp_copie_conflitti_e_interruzioni() {
    use osf_ssh::sftp::{Azione, Esito, Guasto};
    use std::os::unix::ffi::OsStrExt;
    use std::os::unix::fs::{MetadataExt, PermissionsExt, chown, symlink};
    use tokio_util::sync::CancellationToken;

    if !attivo() {
        eprintln!("saltato: impostare OSF_SSH_LAB=1");
        return;
    }
    let _turno = TURNO.lock().await;
    let lab = Lab::prepara();
    let base = [
        "PasswordAuthentication=yes",
        "AuthenticationMethods=password",
        "MaxSessions=2",
    ];
    let p = profilo(vec![Fattore::Password(Segreto::new(lab.password.clone()))]);
    let attesa = Duration::from_secs(10);
    let mai = CancellationToken::new();

    // Un server senza SFTP lo dice subito, e la connessione resta usabile.
    let (_senza, porta) = lab.sshd("/usr/sbin/sshd", &base);
    let s = connetti(&lab.destinazione(porta), &p, &mut nessuna_risposta())
        .await
        .unwrap();
    assert!(s.apri_sftp(attesa).await.is_err());
    assert_eq!(s.esegui("echo viva").await.unwrap(), "viva\n");
    s.chiudi().await;

    let (server, porta) = lab.sshd(
        "/usr/sbin/sshd",
        &[&base[..], &["Subsystem=sftp internal-sftp"]].concat(),
    );
    let s = connetti(&lab.destinazione(porta), &p, &mut nessuna_risposta())
        .await
        .unwrap();
    // Accanto a una shell, sulla stessa connessione.
    let mut shell = s.apri_shell("xterm-256color", 80, 24).await.unwrap();
    let f = s.apri_sftp(attesa).await.unwrap();
    assert!(s.apri_sftp(attesa).await.is_err(), "MaxSessions");

    // La cartella remota sta fuori dal laboratorio, che e' di root: qui scrive lab-user.
    let casa = PathBuf::from(std::ffi::OsStr::from_bytes(&f.assoluto(b".").await.unwrap()));
    let id = fs::metadata(&casa).unwrap();
    let remota = casa.join(format!("osf-{}", casuale()));
    fs::create_dir(&remota).unwrap();
    chown(&remota, Some(id.uid()), Some(id.gid())).unwrap();
    let r = |n: &str| [remota.as_os_str().as_bytes(), b"/", n.as_bytes()].concat();
    let qui = remota.as_os_str().as_bytes().to_vec();

    // Andata e ritorno: contenuti, nomi, cartelle vuote e date.
    let origine = lab.dir.join("origine");
    let file = semina(&origine);
    let vecchio = std::time::UNIX_EPOCH + Duration::from_secs(1_000_000_000);
    fs::File::options()
        .write(true)
        .open(origine.join("binario.bin"))
        .unwrap()
        .set_modified(vecchio)
        .unwrap();
    symlink(&origine, origine.join("giro")).unwrap();
    esegui(Command::new("mkfifo").arg(origine.join("pipe")));
    let piano = f
        .prepara_carico(std::slice::from_ref(&origine), &qui, &mai)
        .await
        .unwrap();
    assert_eq!((piano.file.len(), piano.conflitti().count()), (4, 0));
    let mut visti = Vec::new();
    let e = f.esegui(&piano, &[], &mai, &mut |a| visti.push(a)).await;
    assert_eq!((e.copiati, e.saltati, e.annullata, e.interrotta), (4, 0, false, false));
    assert_eq!(e.errori.len(), 2, "giro e pipe: {:?}", e.errori);
    let ultimo = visti.last().unwrap();
    assert_eq!((ultimo.file, ultimo.byte), (4, ultimo.byte_totali));
    assert!(visti.is_sorted_by_key(|a| a.byte), "{visti:?}");
    controlla(&remota.join("origine"), &file);
    let m = fs::metadata(remota.join("origine/binario.bin")).unwrap();
    assert_eq!(m.mtime(), 1_000_000_000);

    // Un nome che non e' UTF-8, uno che proverebbe a uscire, un collegamento rotto e uno buono.
    fs::write(
        remota.join("origine").join(std::ffi::OsStr::from_bytes(b"l\xe0.txt")),
        "latin1",
    )
    .unwrap();
    symlink("niente", remota.join("origine/rotto")).unwrap();
    symlink("perché €.txt", remota.join("origine/buono")).unwrap();
    let voci = f.elenca(&r("origine")).await.unwrap();
    let voce = |n: &str| voci.iter().find(|v| v.nome == n.as_bytes()).unwrap();
    assert!(voce("sotto").cartella && !voce("sotto").normale);
    assert!(voce("buono").normale && voce("buono").collegamento);
    assert!(!voce("rotto").normale && !voce("rotto").cartella);
    assert_eq!(voce("binario.bin").dimensione, 3_000_017);

    let arrivo = lab.dir.join("arrivo");
    fs::create_dir(&arrivo).unwrap();
    let piano = f.prepara_scarico(&[r("origine")], &arrivo, &mai).await.unwrap();
    let e = f.esegui(&piano, &[], &mai, &mut |_| {}).await;
    assert_eq!((e.copiati, e.errori.len()), (6, 1), "{:?}", e.errori);
    controlla(&arrivo.join("origine"), &file);
    assert_eq!(fs::read(arrivo.join("origine/l\u{fffd}.txt")).unwrap(), b"latin1");
    let m = fs::metadata(arrivo.join("origine/binario.bin")).unwrap();
    assert_eq!(m.mtime(), 1_000_000_000);

    // Conflitti: i permessi del file sostituito restano, un collegamento resta un collegamento.
    let nuovi = lab.dir.join("nuovi");
    fs::create_dir(&nuovi).unwrap();
    for n in ["a.txt", "b.txt", "c.txt", "a (2).txt", "legame"] {
        fs::write(nuovi.join(n), format!("nuovo {n}")).unwrap();
        if n != "a (2).txt" && n != "legame" {
            fs::write(remota.join(n), "vecchio").unwrap();
            chown(remota.join(n), Some(id.uid()), Some(id.gid())).unwrap();
        }
    }
    fs::set_permissions(remota.join("b.txt"), fs::Permissions::from_mode(0o640)).unwrap();
    symlink("c.txt", remota.join("legame")).unwrap();
    let scelti: Vec<PathBuf> = ["a.txt", "b.txt", "c.txt", "a (2).txt", "legame"]
        .iter()
        .map(|n| nuovi.join(n))
        .collect();
    let piano = f.prepara_carico(&scelti, &qui, &mai).await.unwrap();
    let conflitti: Vec<_> = piano.conflitti().map(|(f, _)| f.mostrato.clone()).collect();
    assert_eq!(conflitti, ["a.txt", "b.txt", "c.txt", "legame"]);
    let azioni = [
        Azione::Rinomina,
        Azione::Sovrascrivi,
        Azione::Salta,
        Azione::Sovrascrivi,
    ];
    let e = f.esegui(&piano, &azioni, &mai, &mut |_| {}).await;
    assert_eq!((e.copiati, e.saltati), (4, 1), "{e:?}");
    let leggi = |n: &str| fs::read_to_string(remota.join(n)).unwrap();
    assert_eq!(leggi("a.txt"), "vecchio");
    assert_eq!(leggi("a (3).txt"), "nuovo a.txt");
    assert_eq!(leggi("a (2).txt"), "nuovo a (2).txt");
    assert_eq!(leggi("b.txt"), "nuovo b.txt");
    assert_eq!(fs::metadata(remota.join("b.txt")).unwrap().mode() & 0o7777, 0o640);
    assert_eq!(leggi("c.txt"), "nuovo legame");
    assert!(remota.join("legame").is_symlink());

    // Di un altro utente: sostituendolo cambierebbe proprietario, quindi resta com'era.
    fs::write(remota.join("a.txt"), "di root").unwrap();
    chown(remota.join("a.txt"), Some(0), Some(0)).unwrap();
    let piano = f.prepara_carico(&scelti[..1], &qui, &mai).await.unwrap();
    let e = f.esegui(&piano, &[Azione::Sovrascrivi], &mai, &mut |_| {}).await;
    assert_eq!((e.copiati, e.errori.len()), (0, 1), "{e:?}");
    assert_eq!(leggi("a.txt"), "di root");
    // Senza una scelta un file esistente non si tocca.
    assert_eq!(f.esegui(&piano, &[], &mai, &mut |_| {}).await.saltati, 1);
    // Comparso dopo il piano: idem.
    let piano = f.prepara_scarico(&[r("b.txt")], &arrivo, &mai).await.unwrap();
    fs::write(arrivo.join("b.txt"), "appena creato").unwrap();
    let e = f.esegui(&piano, &[], &mai, &mut |_| {}).await;
    assert_eq!((e.copiati, e.errori.len()), (0, 1), "{e:?}");
    assert_eq!(fs::read_to_string(arrivo.join("b.txt")).unwrap(), "appena creato");
    let piano = f.prepara_scarico(&[r("b.txt")], &arrivo, &mai).await.unwrap();
    let e = f.esegui(&piano, &[Azione::Sovrascrivi], &mai, &mut |_| {}).await;
    assert_eq!(e.copiati, 1, "{e:?}");
    assert_eq!(fs::read_to_string(arrivo.join("b.txt")).unwrap(), "nuovo b.txt");
    assert_eq!(resti(&remota) + &resti(&arrivo), "");

    // Cartella senza permesso di scrittura.
    let piano = f.prepara_carico(&scelti[..1], b"/etc", &mai).await.unwrap();
    let e = f.esegui(&piano, &[], &mai, &mut |_| {}).await;
    assert!(e.errori[0].1.contains("permesso negato"), "{e:?}");

    // Annullata a meta', nei due sensi: il file di prima resta e non rimangono provvisori.
    let grande = nuovi.join("grande.bin");
    fs::File::create(&grande).unwrap().set_len(300_000_000).unwrap();
    fs::write(remota.join("grande.bin"), "vecchio").unwrap();
    chown(remota.join("grande.bin"), Some(id.uid()), Some(id.gid())).unwrap();
    let ferma = |e: Esito| assert_eq!((e.copiati, e.annullata, e.interrotta), (0, true, false), "{e:?}");
    let piano = f
        .prepara_carico(std::slice::from_ref(&grande), &qui, &mai)
        .await
        .unwrap();
    let annulla = CancellationToken::new();
    let e = f
        .esegui(&piano, &[Azione::Sovrascrivi], &annulla, &mut |a| {
            if a.byte > 20_000_000 {
                annulla.cancel();
            }
        })
        .await;
    ferma(e);
    assert_eq!(leggi("grande.bin"), "vecchio");
    fs::File::create(remota.join("altro.bin"))
        .unwrap()
        .set_len(300_000_000)
        .unwrap();
    let piano = f.prepara_scarico(&[r("altro.bin")], &arrivo, &mai).await.unwrap();
    let annulla = CancellationToken::new();
    let e = f
        .esegui(&piano, &[], &annulla, &mut |a| {
            if a.byte > 20_000_000 {
                annulla.cancel();
            }
        })
        .await;
    ferma(e);
    assert!(!arrivo.join("altro.bin").exists());
    assert_eq!(resti(&remota) + &resti(&arrivo), "");
    assert_eq!(
        f.prepara_scarico(&[r("origine")], &arrivo, &annulla).await.err(),
        Some(Guasto::Annullata)
    );

    // Dopo tutto questo la shell accanto risponde ancora, e chiudere i file non la tocca.
    chiedi(&mut shell, "echo viva-$((6*7))\n", "viva-42").await;
    f.chiudi().await;
    tokio::time::timeout(attesa, f.finita()).await.unwrap();
    chiedi(&mut shell, "echo viva-$((6*7))\n", "viva-42").await;

    // Caduta a meta': lo si sa subito e il file di prima resta. sshd libera il posto di un canale chiuso
    // solo quando finisce il suo processo: con MaxSessions=2 puo' servire un secondo tentativo.
    let mut f = s.apri_sftp(attesa).await;
    for _ in 0..20 {
        if f.is_ok() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
        f = s.apri_sftp(attesa).await;
    }
    let f = f.unwrap();
    let piano = f
        .prepara_carico(std::slice::from_ref(&grande), &qui, &mai)
        .await
        .unwrap();
    let mut server = Some(server);
    let e = f
        .esegui(&piano, &[Azione::Sovrascrivi], &mai, &mut |a| {
            if a.byte > 20_000_000 && server.take().is_some() {
                esegui(Command::new("pkill").args(["-9", "-u", UTENTE]));
            }
        })
        .await;
    assert!(e.interrotta && e.copiati == 0, "{e:?}");
    assert_eq!(leggi("grande.bin"), "vecchio");
    tokio::time::timeout(attesa, f.finita()).await.unwrap();
    fs::remove_dir_all(&remota).unwrap();
}

#[tokio::test]
async fn sftp_rinomina_duplica_ed_elimina() {
    use std::os::unix::ffi::OsStrExt;
    use std::os::unix::fs::{MetadataExt, PermissionsExt, chown, symlink};
    use tokio_util::sync::CancellationToken;

    if !attivo() {
        eprintln!("saltato: impostare OSF_SSH_LAB=1");
        return;
    }
    let _turno = TURNO.lock().await;
    let lab = Lab::prepara();
    let (_server, porta) = lab.sshd(
        "/usr/sbin/sshd",
        &[
            "PasswordAuthentication=yes",
            "AuthenticationMethods=password",
            "Subsystem=sftp internal-sftp",
        ],
    );
    let p = profilo(vec![Fattore::Password(Segreto::new(lab.password.clone()))]);
    let s = connetti(&lab.destinazione(porta), &p, &mut nessuna_risposta())
        .await
        .unwrap();
    let f = s.apri_sftp(Duration::from_secs(10)).await.unwrap();
    let mai = CancellationToken::new();
    let casa = PathBuf::from(std::ffi::OsStr::from_bytes(&f.assoluto(b".").await.unwrap()));
    let id = fs::metadata(&casa).unwrap();
    let remota = casa.join(format!("osf-{}", casuale()));
    let di_lab = |p: &Path| std::os::unix::fs::lchown(p, Some(id.uid()), Some(id.gid())).unwrap();
    let r = |n: &str| [remota.as_os_str().as_bytes(), b"/", n.as_bytes()].concat();
    let scrivi = |n: &str, testo: &str| {
        fs::write(remota.join(n), testo).unwrap();
        di_lab(&remota.join(n));
    };
    let cartella = |n: &str| {
        fs::create_dir(remota.join(n)).unwrap();
        di_lab(&remota.join(n));
    };
    cartella("");
    cartella("orig");
    cartella("orig/privata");
    cartella("altra");
    scrivi("orig/script.sh", "#!/bin/sh");
    scrivi("orig/privata/chiave", "riservato");
    let modo = |n: &str, m: u32| fs::set_permissions(remota.join(n), fs::Permissions::from_mode(m)).unwrap();
    modo("orig/script.sh", 0o750);
    modo("orig/privata", 0o700);
    modo("orig/privata/chiave", 0o600);
    let permessi = |n: &str| fs::metadata(remota.join(n)).unwrap().mode() & 0o7777;
    let leggi = |n: &str| fs::read_to_string(remota.join(n)).unwrap();

    // Nella stessa cartella la copia prende un altro nome; i permessi non si allargano.
    let piano = f.prepara_duplicato(&[r("orig")], &r(""), &mai).await.unwrap();
    let e = f.esegui(&piano, &[], &mai, &mut |_| {}).await;
    assert_eq!((e.copiati, e.errori.len()), (2, 0), "{e:?}");
    assert_eq!(leggi("orig (2)/privata/chiave"), "riservato");
    assert_eq!(permessi("orig (2)/privata"), 0o700);
    assert_eq!(permessi("orig (2)/privata/chiave"), 0o600);
    assert_eq!(permessi("orig (2)/script.sh"), 0o750);
    // Dentro se stessa, anche passando da un collegamento, girerebbe senza fine.
    symlink("orig/privata", remota.join("scorciatoia")).unwrap();
    for dove in ["orig", "orig/privata", "scorciatoia"] {
        let piano = f.prepara_duplicato(&[r("orig")], &r(dove), &mai).await.unwrap();
        assert_eq!((piano.file.len(), piano.esclusi.len()), (0, 1), "{dove}");
    }
    // Altrove, su un file che c'e' gia'.
    scrivi("nota.txt", "nuova");
    scrivi("altra/nota.txt", "vecchia");
    let piano = f.prepara_duplicato(&[r("nota.txt")], &r("altra"), &mai).await.unwrap();
    assert_eq!(piano.conflitti().count(), 1);
    assert_eq!(f.esegui(&piano, &[], &mai, &mut |_| {}).await.saltati, 1);
    assert_eq!(leggi("altra/nota.txt"), "vecchia");
    let e = f
        .esegui(&piano, &[osf_ssh::sftp::Azione::Sovrascrivi], &mai, &mut |_| {})
        .await;
    assert_eq!(e.copiati, 1, "{e:?}");
    assert_eq!(
        (leggi("altra/nota.txt"), leggi("nota.txt")),
        ("nuova".into(), "nuova".into())
    );

    // Rinominare non sostituisce e non sposta.
    f.rinomina(&r("nota.txt"), "perché.txt").await.unwrap();
    assert_eq!(leggi("perché.txt"), "nuova");
    f.rinomina(&r("altra"), "altra2").await.unwrap();
    scrivi("a.txt", "a");
    for nome in ["perché.txt", "altra2", "", ".", "..", "../fuori", "x/y"] {
        assert!(f.rinomina(&r("a.txt"), nome).await.is_err(), "{nome}");
    }
    assert_eq!((leggi("a.txt"), leggi("perché.txt")), ("a".into(), "nuova".into()));

    // Eliminando una cartella i collegamenti si tolgono, cio' a cui portano resta.
    let salva = lab.dir.join("salva");
    fs::create_dir(&salva).unwrap();
    fs::write(salva.join("resta.txt"), "resto").unwrap();
    chown(&salva, Some(id.uid()), Some(id.gid())).unwrap();
    for n in ["orig/fuori", "legame"] {
        symlink(&salva, remota.join(n)).unwrap();
    }
    for i in 0..100 {
        scrivi(&format!("orig/privata/{i}"), "");
    }
    let piano = f.prepara_elimina(&[r("orig"), r("legame")], &mai).await.unwrap();
    assert_eq!((piano.file(), piano.cartelle(), piano.illeggibili()), (104, 2, 0));
    assert!(remota.join("orig/script.sh").exists(), "preparare non toglie nulla");
    let mut ultimo = Default::default();
    let e = f.elimina(piano, &mai, &mut |a| ultimo = a).await;
    assert_eq!((e.copiati, e.errori.len(), e.annullata), (106, 0, false), "{e:?}");
    assert_eq!((ultimo.file, ultimo.file_totali), (106, 106));
    assert!(!remota.join("orig").exists() && !remota.join("legame").is_symlink());
    assert_eq!(fs::read_to_string(salva.join("resta.txt")).unwrap(), "resto");

    // Arrivato dopo il piano: resta, con la sua cartella e il motivo.
    let piano = f.prepara_elimina(&[r("orig (2)")], &mai).await.unwrap();
    scrivi("orig (2)/privata/nuovo", "appena arrivato");
    let e = f.elimina(piano, &mai, &mut |_| {}).await;
    assert_eq!((e.copiati, e.errori.len()), (2, 2), "{e:?}");
    assert_eq!(leggi("orig (2)/privata/nuovo"), "appena arrivato");
    // Di root: lo dice, e annullata prima di partire non toglie nulla del resto.
    fs::create_dir(remota.join("di-root")).unwrap();
    fs::write(remota.join("di-root/x"), "x").unwrap();
    let piano = f.prepara_elimina(&[r("di-root")], &mai).await.unwrap();
    let e = f.elimina(piano, &mai, &mut |_| {}).await;
    assert_eq!((e.copiati, e.errori[0].1.as_str()), (0, "permesso negato"), "{e:?}");
    assert!(remota.join("di-root/x").exists());
    cartella("tante");
    for i in 0..500 {
        scrivi(&format!("tante/{i}"), "");
    }
    let piano = f.prepara_elimina(&[r("tante")], &mai).await.unwrap();
    let annulla = CancellationToken::new();
    // Fermata appena partita: il gruppo gia' chiesto al server finisce, il conto resta giusto.
    let e = f.elimina(piano, &annulla, &mut |_| annulla.cancel()).await;
    assert!(e.annullata && e.copiati > 0 && e.copiati < 500, "{e:?}");
    assert_eq!(
        fs::read_dir(remota.join("tante")).unwrap().count() as u64,
        500 - e.copiati
    );
    s.chiudi().await;
    fs::remove_dir_all(&remota).unwrap();
}

/// `ssh-agent` di prova con il suo socket; si ferma alla fine.
struct AgenteProva(Child, PathBuf);

impl AgenteProva {
    fn avvia(lab: &Lab) -> Self {
        let socket = lab.dir.join("agente.sock");
        // Senza finestra di conferma: una chiave aggiunta con `-c` si vede rifiutare ogni firma.
        let figlio = Command::new("ssh-agent")
            .args(["-D", "-a"])
            .arg(&socket)
            .env("SSH_ASKPASS", "/bin/false")
            .env("SSH_ASKPASS_REQUIRE", "force")
            .stdout(Stdio::null())
            .spawn()
            .unwrap();
        for _ in 0..50 {
            if socket.exists() {
                break;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        Self(figlio, socket)
    }

    fn aggiungi(&self, opzioni: &[&str], chiave: &Path) {
        esegui(
            Command::new("ssh-add")
                .env("SSH_AUTH_SOCK", &self.1)
                .arg("-q")
                .args(opzioni)
                .arg(chiave),
        );
    }
}

impl Drop for AgenteProva {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

#[tokio::test]
async fn chiavi_da_un_agente() {
    if !attivo() {
        eprintln!("saltato: impostare OSF_SSH_LAB=1");
        return;
    }
    let _turno = TURNO.lock().await;
    let lab = Lab::prepara();
    let mut autorizzate = String::new();
    // «estranea» sta nell'agente ma non sul server, «conferma» chiede una conferma che nessuno da'.
    for (nome, tipo) in [
        ("ed", "ed25519"),
        ("rsa", "rsa"),
        ("ecdsa", "ecdsa"),
        ("conferma", "ed25519"),
        ("estranea", "ed25519"),
    ] {
        esegui(
            Command::new("ssh-keygen")
                .args(["-q", "-t", tipo, "-N", "", "-C", nome, "-f"])
                .arg(lab.dir.join(nome)),
        );
        if nome != "estranea" {
            autorizzate += &fs::read_to_string(lab.dir.join(format!("{nome}.pub"))).unwrap();
        }
    }
    fs::write(lab.dir.join("authorized_keys"), autorizzate).unwrap();

    let agente = AgenteProva::avvia(&lab);
    for nome in ["ed", "rsa", "ecdsa", "estranea"] {
        agente.aggiungi(&[], &lab.dir.join(nome));
    }
    agente.aggiungi(&["-c"], &lab.dir.join("conferma"));
    let agenti = Agenti::percorso(&agente.1);
    let chiavi = agenti.chiavi().await.unwrap();
    let elenco: Vec<_> = chiavi.iter().map(|c| (c.commento.as_str(), c.tipo.as_str())).collect();
    assert_eq!(
        elenco,
        [
            ("ed", "ssh-ed25519"),
            ("rsa", "ssh-rsa"),
            ("ecdsa", "ecdsa-sha2-nistp256"),
            ("estranea", "ssh-ed25519"),
            ("conferma", "ssh-ed25519"),
        ]
    );
    // I file delle chiavi private spariscono: da qui in poi le ha solo l'agente.
    for nome in ["ed", "rsa", "ecdsa", "conferma", "estranea"] {
        fs::remove_file(lab.dir.join(nome)).unwrap();
    }
    let con = |nome: &str| {
        let impronta = chiavi.iter().find(|c| c.commento == nome).unwrap().impronta.clone();
        Fattore::Agente {
            impronta,
            agenti: agenti.clone(),
        }
    };

    // Pochi tentativi ammessi: provare tutte le chiavi dell'agente farebbe chiudere la connessione.
    let (_s, porta) = lab.sshd(
        "/usr/sbin/sshd",
        &[
            "PubkeyAuthentication=yes",
            "AuthenticationMethods=publickey",
            "MaxAuthTries=2",
        ],
    );
    for nome in ["ed", "rsa", "ecdsa"] {
        assert_eq!(
            whoami(&lab, porta, &profilo(vec![con(nome)]), &mut nessuna_risposta())
                .await
                .unwrap(),
            (UTENTE.into(), vec!["publickey"]),
            "{nome}"
        );
    }
    // Rifiutata dal server, senza passare ad altro.
    assert_eq!(
        whoami(
            &lab,
            porta,
            &profilo(vec![con("estranea"), Fattore::TastieraInterattiva]),
            &mut nessuna_risposta()
        )
        .await
        .unwrap_err(),
        ErroreSsh::FattoreRifiutato {
            indice: 0,
            metodo: "publickey"
        }
    );
    let errore = |e: ErroreSsh| match e {
        ErroreSsh::Agente(t) => t,
        altro => panic!("errore inatteso {altro:?}"),
    };
    let e = whoami(&lab, porta, &profilo(vec![con("conferma")]), &mut nessuna_risposta()).await;
    assert_eq!(errore(e.unwrap_err()), "l'agente SSH ha rifiutato la firma");

    // Chiave e poi OTP.
    let (_s2, porta_otp) = lab.sshd_con_otp();
    let mut otp = Risposte {
        valori: vec![lab.otp()],
        domande: vec![],
    };
    let p = profilo(vec![con("ed"), Fattore::TastieraInterattiva]);
    assert_eq!(
        whoami(&lab, porta_otp, &p, &mut otp).await.unwrap().1,
        ["publickey", "keyboard-interactive"]
    );

    // Tolta la chiave, e poi fermato l'agente.
    let solo_ed = profilo(vec![con("ed")]);
    esegui(
        Command::new("ssh-add")
            .env("SSH_AUTH_SOCK", &agente.1)
            .args(["-q", "-D"]),
    );
    assert!(agenti.chiavi().await.unwrap().is_empty());
    let e = whoami(&lab, porta, &solo_ed, &mut nessuna_risposta()).await;
    assert!(errore(e.unwrap_err()).ends_with("non è nell'agente SSH"));
    let socket = agente.1.clone();
    drop(agente);
    let _ = fs::remove_file(socket);
    let e = whoami(&lab, porta, &solo_ed, &mut nessuna_risposta()).await;
    assert_eq!(errore(e.unwrap_err()), "nessun agente SSH attivo");
}
