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
    // Servizio PAM dedicato al TOTP. OpenSSH >= 9.8 (es. Ubuntu 26.04) ha PAMServiceName;
    // OpenSSH 9.6 no: li' il nome del servizio e' quello dell'eseguibile, quindi basta un collegamento.
    let collegamento = lab.dir.join("osf-lab-otp");
    let pam_service_name = Command::new("/usr/sbin/sshd")
        .args(["-T", "-f", "/dev/null", "-o", "PAMServiceName=osf-lab-otp", "-o"])
        .arg(format!("HostKey={}", lab.dir.join("host").display()))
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
    let (_s, porta) = lab.sshd(eseguibile, &opzioni);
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
