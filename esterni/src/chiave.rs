//! Una chiave privata scritta in una nota: si riconosce dalle righe di inizio e fine, anche con altro testo intorno.

use osf_vault::Segreto;
use zeroize::Zeroizing;

const PEM: &str = "PRIVATE KEY-----";
const PUTTY: &str = "PuTTY-User-Key-File-";

/// Testi che compaiono in ogni nota con una chiave, per farla trovare a `dcli`.
pub(crate) const SEGNI: [&str; 2] = [PEM, PUTTY];

fn inizio(riga: &str) -> bool {
    riga.starts_with("-----BEGIN ") && riga.ends_with(PEM) || riga.starts_with(PUTTY)
}

fn fine(riga: &str, putty: bool) -> bool {
    if putty {
        riga.starts_with("Private-MAC:")
    } else {
        riga.starts_with("-----END ") && riga.ends_with(PEM)
    }
}

/// La prima chiave del testo, con righe terminate da `\n` e senza gli spazi aggiunti incollandola.
/// `None` se manca o se e' interrotta.
pub(crate) fn estrai(testo: &str) -> Option<Segreto> {
    let mut righe = testo.lines().map(str::trim).skip_while(|r| !inizio(r)).peekable();
    let putty = righe.peek()?.starts_with(PUTTY);
    // La capienza basta gia': crescendo, il testo lascerebbe copie non azzerate.
    let mut chiave = Zeroizing::new(String::with_capacity(testo.len() + 1));
    for riga in righe {
        chiave.push_str(riga);
        chiave.push('\n');
        if fine(riga, putty) {
            return Some(Segreto::new(chiave.as_str()));
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    const PULITA: &str = "-----BEGIN OPENSSH PRIVATE KEY-----\nU0lOVEVUSUNB\n-----END OPENSSH PRIVATE KEY-----\n";

    fn letta(testo: &str) -> Option<String> {
        estrai(testo).map(|s| s.esponi().to_owned())
    }

    #[test]
    fn prende_solo_la_chiave() {
        assert_eq!(letta(PULITA).as_deref(), Some(PULITA));
        let sporca = format!(
            "lab, non usare\r\n\r\n  {}\r\naltro",
            PULITA.trim().replace('\n', " \r\n\t")
        );
        assert_eq!(letta(&sporca).as_deref(), Some(PULITA));
        // Due chiavi: vale la prima.
        let seconda = PULITA.replace("OPENSSH", "RSA");
        assert_eq!(letta(&format!("{PULITA}{seconda}")).as_deref(), Some(PULITA));
        let ppk = "PuTTY-User-Key-File-3: ssh-ed25519\nEncryption: none\nPrivate-Lines: 1\nU0lO\nPrivate-MAC: 00\n";
        assert_eq!(letta(&format!("{ppk}note")).as_deref(), Some(ppk));
    }

    #[test]
    fn una_chiave_interrotta_non_vale() {
        assert_eq!(letta(""), None);
        assert_eq!(letta("password: x"), None);
        assert_eq!(letta(PULITA.split("-----END").next().unwrap()), None);
        assert_eq!(
            letta("-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----"),
            None
        );
    }
}
