//! File CSV per importare password in Dashlane, che la sua CLI non sa scrivere.
//! Colonne e fine riga sono quelle del modello ufficiale, collegato da
//! <https://support.dashlane.com/hc/en-us/articles/33050358427666>, verificato il 22 dicembre 2026.
//!
//! Il file e' in chiaro. Qui si azzera solo la memoria: chi chiama avvisa l'utente e offre di eliminarlo.

use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::path::Path;

use osf_vault::Segreto;
use zeroize::Zeroizing;

const INTESTAZIONE: &str = "Type,name,url,username,password,note,totp,collections\r\n";
/// Raccolta di Dashlane in cui finiscono le voci, per ritrovarle.
pub const RACCOLTA: &str = "OpenSessionForge";

pub struct VoceCsv {
    pub nome: String,
    pub url: String,
    pub utente: String,
    pub password: Segreto,
    pub nota: String,
}

fn campo(testo: &mut String, valore: &str) {
    testo.push('"');
    for c in valore.chars() {
        if c == '"' {
            testo.push('"');
        }
        testo.push(c);
    }
    testo.push('"');
}

pub fn componi(voci: &[VoceCsv]) -> Zeroizing<String> {
    // Spazio per il caso peggiore: crescendo, la stringa lascerebbe in memoria copie non azzerate.
    let spazio = voci.iter().fold(INTESTAZIONE.len(), |n, v| {
        let campi = [&v.nome, &v.url, &v.utente, v.password.esponi(), &v.nota];
        n + 64 + campi.iter().map(|c| c.len() * 2).sum::<usize>()
    });
    let mut testo = Zeroizing::new(String::with_capacity(spazio));
    testo.push_str(INTESTAZIONE);
    for v in voci {
        testo.push_str("Login");
        for c in [&v.nome, &v.url, &v.utente, v.password.esponi(), &v.nota, "", RACCOLTA] {
            testo.push(',');
            campo(&mut testo, c);
        }
        testo.push_str("\r\n");
    }
    debug_assert!(testo.len() <= spazio);
    testo
}

/// Scrive il file, sostituendo quello che c'e'. Se non riesce non ne lascia uno a meta'.
pub fn scrivi(percorso: &Path, voci: &[VoceCsv]) -> io::Result<()> {
    let testo = componi(voci);
    let mut opzioni = OpenOptions::new();
    opzioni.write(true).create(true).truncate(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut opzioni, 0o600);
    let mut file = opzioni.open(percorso)?;
    let esito = file.write_all(testo.as_bytes()).and_then(|()| file.sync_all());
    if esito.is_err() {
        drop(file);
        let _ = fs::remove_file(percorso);
    }
    esito
}

#[cfg(test)]
mod tests {
    use super::*;

    fn voce(password: &str) -> VoceCsv {
        VoceCsv {
            nome: "Linux, lab".into(),
            url: "host-a.example.invalid".into(),
            utente: "lab-user".into(),
            password: Segreto::new(password),
            nota: "Host: SSH host-a.example.invalid:22".into(),
        }
    }

    #[test]
    fn formato_del_modello() {
        assert_eq!(
            componi(&[voce(" a,\"b\"\u{e9}=1 ")]).as_str(),
            "Type,name,url,username,password,note,totp,collections\r\n\
             Login,\"Linux, lab\",\"host-a.example.invalid\",\"lab-user\",\" a,\"\"b\"\"\u{e9}=1 \",\
             \"Host: SSH host-a.example.invalid:22\",\"\",\"OpenSessionForge\"\r\n"
        );
    }

    #[test]
    fn la_memoria_basta_dal_principio() {
        let voci: Vec<_> = (0..50).map(|_| voce(&"\"".repeat(200))).collect();
        let vuoto = componi(&[]).capacity();
        assert_eq!(vuoto, INTESTAZIONE.len());
        let testo = componi(&voci);
        assert!(testo.len() > 50 * 400 && testo.len() <= testo.capacity());
    }

    #[test]
    fn scrive_sostituendo() {
        let file = std::env::temp_dir().join(format!("osf-csv-{}.csv", std::process::id()));
        fs::write(&file, "x".repeat(5000)).unwrap();
        scrivi(&file, &[voce("SEGRETO-SINTETICO")]).unwrap();
        assert_eq!(
            fs::read_to_string(&file).unwrap(),
            componi(&[voce("SEGRETO-SINTETICO")]).as_str()
        );
        fs::remove_file(&file).unwrap();
        assert!(scrivi(&std::env::temp_dir().join("osf-assente/x.csv"), &[]).is_err());
    }
}
