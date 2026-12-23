//! File di chiave privata: controllo del formato e chiavi note da proporre.
//!
//! Si trattano solo percorsi. Il contenuto si legge quanto basta a riconoscere il formato
//! dall'intestazione, e non si conserva, non si registra e non compare nei messaggi.

use std::fs::{self, File};
use std::io::{self, Read};
use std::path::{Path, PathBuf};

/// Oltre questa dimensione un file non e' una chiave: non si legge.
const MASSIMO: u64 = 64 * 1024;
/// Numero di chiavi usate di recente da ricordare.
const RECENTI: usize = 10;
/// Numero massimo di file esaminati in una cartella.
const MASSIMO_FILE: usize = 200;

/// Intestazioni lette da osf-ssh (OpenSSH, PKCS#1, PKCS#8, SEC1).
const PRIVATE: [&str; 5] = [
    "-----BEGIN OPENSSH PRIVATE KEY-----",
    "-----BEGIN RSA PRIVATE KEY-----",
    "-----BEGIN PRIVATE KEY-----",
    "-----BEGIN ENCRYPTED PRIVATE KEY-----",
    "-----BEGIN EC PRIVATE KEY-----",
];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stato {
    Privata,
    Mancante,
    Cartella,
    Illeggibile,
    Pubblica,
    NonRiconosciuta,
}

impl Stato {
    /// Avviso da mostrare; `None` se la chiave e' utilizzabile.
    pub fn avviso(self) -> Option<&'static str> {
        Some(match self {
            Self::Privata => return None,
            Self::Mancante => "Il file della chiave non esiste in questo percorso.",
            Self::Cartella => "Il percorso è una cartella: serve il file della chiave privata.",
            Self::Illeggibile => "Il file della chiave non si può leggere (permessi o file in uso).",
            Self::Pubblica => {
                "Questa è una chiave pubblica: serve quella privata, di solito lo stesso nome senza .pub."
            }
            Self::NonRiconosciuta => {
                "Formato della chiave non riconosciuto: se viene da Xshell, esportala in formato OpenSSH."
            }
        })
    }
}

/// Vero se la chiave privata e' protetta da passphrase. Lo dice l'intestazione, senza decifrare.
pub fn cifrata(file: &Path) -> bool {
    if esamina(file) != Stato::Privata {
        return false;
    }
    let Ok(contenuto) = fs::read(file) else {
        return false;
    };
    testo_cifrato(&String::from_utf8_lossy(&contenuto))
}

/// Come [`cifrata`], per una chiave gia' letta.
pub fn testo_cifrato(testo: &str) -> bool {
    if testo.trim_start().starts_with("PuTTY-User-Key-File-") {
        return !testo.lines().any(|r| r.trim() == "Encryption: none");
    }
    let mut righe = testo.lines().skip_while(|r| !PRIVATE.contains(r));
    match righe.next() {
        // Il blocco OpenSSH comincia con "openssh-key-v1" e il nome del cifrario: "none" se in chiaro.
        Some("-----BEGIN OPENSSH PRIVATE KEY-----") => !righe
            .next()
            .unwrap_or_default()
            .starts_with("b3BlbnNzaC1rZXktdjEAAAAABG5v"),
        Some("-----BEGIN ENCRYPTED PRIVATE KEY-----") => true,
        _ => righe
            .next()
            .is_some_and(|r| r.starts_with("Proc-Type:") && r.contains("ENCRYPTED")),
    }
}

/// Riconosce il file dall'intestazione, senza decifrarlo.
pub fn esamina(file: &Path) -> Stato {
    let dati = match fs::metadata(file) {
        Ok(d) => d,
        Err(e) if matches!(e.kind(), io::ErrorKind::PermissionDenied) => return Stato::Illeggibile,
        Err(_) => return Stato::Mancante,
    };
    if dati.is_dir() {
        return Stato::Cartella;
    }
    if !dati.is_file() || dati.len() > MASSIMO {
        return Stato::NonRiconosciuta;
    }
    let mut contenuto = Vec::new();
    let Ok(f) = File::open(file) else {
        return Stato::Illeggibile;
    };
    if f.take(MASSIMO).read_to_end(&mut contenuto).is_err() {
        return Stato::Illeggibile;
    }
    let testo = String::from_utf8_lossy(&contenuto);
    if testo.trim_start().starts_with("PuTTY-User-Key-File-") || testo.lines().any(|r| PRIVATE.contains(&r)) {
        return Stato::Privata;
    }
    let inizio = testo.trim_start();
    if [
        "ssh-",
        "ecdsa-sha2-",
        "sk-ssh-",
        "sk-ecdsa-",
        "---- BEGIN SSH2 PUBLIC KEY",
    ]
    .iter()
    .any(|p| inizio.starts_with(p))
        || inizio.lines().next().is_some_and(|r| r.ends_with("PUBLIC KEY-----"))
    {
        return Stato::Pubblica;
    }
    Stato::NonRiconosciuta
}

/// Chiavi private direttamente dentro `cartella` (nessuna sottocartella), in ordine di nome.
pub fn in_cartella(cartella: &Path) -> Vec<PathBuf> {
    let Ok(voci) = fs::read_dir(cartella) else {
        return Vec::new();
    };
    let mut trovate: Vec<PathBuf> = voci
        .flatten()
        .take(MASSIMO_FILE)
        .map(|v| v.path())
        .filter(|p| p.extension().is_none_or(|e| e != "pub") && esamina(p) == Stato::Privata)
        .collect();
    trovate.sort();
    trovate
}

/// File delle chiavi usate di recente, accanto all'archivio.
pub fn percorso_accanto(archivio: &Path) -> PathBuf {
    archivio.with_file_name("chiavi_recenti.json")
}

/// Percorsi usati di recente, dal piu' nuovo. Un file assente o rovinato vale come elenco vuoto.
pub fn recenti(file: &Path) -> Vec<String> {
    fs::read(file)
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default()
}

/// Mette `chiave` in testa alle recenti.
pub fn ricorda(file: &Path, chiave: &str) -> io::Result<()> {
    let mut elenco = recenti(file);
    elenco.retain(|c| c != chiave);
    elenco.insert(0, chiave.to_owned());
    elenco.truncate(RECENTI);
    if let Some(cartella) = file.parent() {
        fs::create_dir_all(cartella)?;
    }
    let temporaneo = file.with_extension("json.tmp");
    fs::write(&temporaneo, serde_json::to_vec_pretty(&elenco)?)?;
    fs::rename(&temporaneo, file)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cartella(nome: &str) -> PathBuf {
        let c = std::env::temp_dir().join(format!("osf-chiavi-{nome}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&c);
        fs::create_dir_all(&c).unwrap();
        c
    }

    #[test]
    fn riconosce_i_formati_dall_intestazione() {
        let c = cartella("formati");
        let scrivi = |nome: &str, testo: &str| {
            let p = c.join(nome);
            fs::write(&p, testo).unwrap();
            p
        };
        // Solo intestazioni sintetiche: nessuna chiave vera.
        for (i, h) in PRIVATE.iter().enumerate() {
            assert_eq!(
                esamina(&scrivi(&format!("k{i}"), &format!("{h}\r\nAAAA\r\n"))),
                Stato::Privata,
                "{h}"
            );
        }
        assert_eq!(esamina(&scrivi("p.ppk", "PuTTY-User-Key-File-3: x\n")), Stato::Privata);
        assert_eq!(esamina(&scrivi("k.pub", "ssh-ed25519 AAAA lab\n")), Stato::Pubblica);
        assert_eq!(
            esamina(&scrivi("k2.pub", "-----BEGIN PUBLIC KEY-----\n")),
            Stato::Pubblica
        );
        assert_eq!(esamina(&scrivi("x.pri", "\u{1}\u{2}binario")), Stato::NonRiconosciuta);
        assert_eq!(esamina(&c), Stato::Cartella);
        assert_eq!(esamina(&c.join("assente")), Stato::Mancante);
        assert!(Stato::Mancante.avviso().is_some() && Stato::Privata.avviso().is_none());

        let ossh = |corpo: &str| format!("{}\n{corpo}\n", PRIVATE[0]);
        for (nome, testo, attesa) in [
            ("c0", ossh("b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ"), false),
            ("c1", ossh("b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHI"), true),
            ("c2", format!("{}\nAAAA\n", PRIVATE[3]), true),
            ("c3", format!("{}\nProc-Type: 4,ENCRYPTED\n", PRIVATE[1]), true),
            ("c4", format!("{}\nAAAA\n", PRIVATE[1]), false),
            ("c5", "PuTTY-User-Key-File-3: x\nEncryption: none\n".into(), false),
            ("c6", "PuTTY-User-Key-File-3: x\nEncryption: aes256-cbc\n".into(), true),
        ] {
            let p = scrivi(nome, &testo);
            assert_eq!(cifrata(&p), attesa, "{nome}");
            fs::remove_file(p).unwrap();
        }

        fs::create_dir(c.join("sotto")).unwrap();
        scrivi("sotto/k9", PRIVATE[0]);
        let nomi: Vec<_> = in_cartella(&c)
            .iter()
            .map(|p| p.file_name().unwrap().to_string_lossy().into_owned())
            .collect();
        assert_eq!(nomi, ["k0", "k1", "k2", "k3", "k4", "p.ppk"]);
        fs::remove_dir_all(&c).unwrap();
    }

    #[test]
    fn recenti_senza_doppioni_e_limitate() {
        let c = cartella("recenti");
        let f = c.join("chiavi_recenti.json");
        assert!(recenti(&f).is_empty());
        for i in 0..12 {
            ricorda(&f, &format!("/chiavi/{i}")).unwrap();
        }
        ricorda(&f, "/chiavi/5").unwrap();
        let r = recenti(&f);
        assert_eq!(
            (r.len(), r[0].as_str(), r[1].as_str()),
            (RECENTI, "/chiavi/5", "/chiavi/11")
        );
        assert_eq!(r.iter().filter(|c| *c == "/chiavi/5").count(), 1);
        fs::remove_dir_all(&c).unwrap();
    }
}
