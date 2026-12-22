//! Scaricamento di catalogo e zip: solo HTTPS, con limiti di tempo, dimensione e redirect.
//! La richiesta non porta identificativi ne' la versione installata.

use std::fmt;
use std::io::{ErrorKind, Read};
use std::time::Duration;

use reqwest::blocking::Client;
use reqwest::redirect::Policy;

#[derive(Debug)]
pub enum ErroreRete {
    /// Nessuna risposta: rete assente, proxy, DNS o certificato.
    Irraggiungibile(String),
    /// Il server ha risposto con un errore.
    Stato(u16),
    TroppoGrande,
    Annullato,
}

impl fmt::Display for ErroreRete {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Irraggiungibile(causa) => write!(f, "GitHub non è raggiungibile: {causa}"),
            Self::Stato(n) => write!(f, "GitHub ha risposto con l'errore {n}"),
            Self::TroppoGrande => f.write_str("il file ricevuto è più grande del previsto"),
            Self::Annullato => f.write_str("scaricamento annullato"),
        }
    }
}

impl std::error::Error for ErroreRete {}

/// La causa piu' interna, senza l'indirizzo: reqwest da solo dice "error sending request".
fn causa(e: reqwest::Error) -> ErroreRete {
    let e = e.without_url();
    let mut ultima: &dyn std::error::Error = &e;
    while let Some(sotto) = ultima.source() {
        ultima = sotto;
    }
    ErroreRete::Irraggiungibile(ultima.to_string())
}

/// Scarica un file di al massimo `limite` byte. `avanza` riceve i byte arrivati e risponde se
/// continuare. Bloccante: va chiamata fuori dal thread dell'interfaccia.
pub fn scarica(
    indirizzo: &str,
    limite: u64,
    solo_https: bool,
    avanza: &mut dyn FnMut(u64) -> bool,
) -> Result<Vec<u8>, ErroreRete> {
    // Se l'app ne ha gia' installato uno (rdp) resta quello. ring e' deprecato in rustls solo perche'
    // non ha algoritmi post-quantum: qui non c'e' nulla di riservato e il catalogo ha la sua firma.
    #[allow(deprecated)]
    let _ = rustls::crypto::ring::default_provider().install_default();
    let client = Client::builder()
        .https_only(solo_https)
        .redirect(Policy::limited(5))
        .connect_timeout(Duration::from_secs(10))
        // Vale per ogni attesa, non per l'intero scaricamento: uno zip su rete lenta deve finire.
        .timeout(Duration::from_secs(20))
        .user_agent("OpenSessionForge")
        .build()
        .map_err(causa)?;
    let risposta = client.get(indirizzo).send().map_err(causa)?;
    if !risposta.status().is_success() {
        return Err(ErroreRete::Stato(risposta.status().as_u16()));
    }
    let mut flusso = risposta.take(limite + 1);
    let mut file = Vec::new();
    let mut pezzo = vec![0; 64 * 1024];
    loop {
        match flusso.read(&mut pezzo) {
            Ok(0) => return Ok(file),
            Ok(n) => file.extend_from_slice(&pezzo[..n]),
            Err(e) if e.kind() == ErrorKind::Interrupted => continue,
            Err(e) => return Err(ErroreRete::Irraggiungibile(e.to_string())),
        }
        if file.len() as u64 > limite {
            return Err(ErroreRete::TroppoGrande);
        }
        if !avanza(file.len() as u64) {
            return Err(ErroreRete::Annullato);
        }
    }
}

#[cfg(test)]
mod prove {
    use super::*;
    use std::io::Write;
    use std::net::TcpListener;

    const LIMITE: u64 = 100_000;

    fn prova(risposta: Vec<u8>) -> Result<Vec<u8>, ErroreRete> {
        scarica(&server(risposta), LIMITE, false, &mut |_| true)
    }

    /// Server HTTP di prova su loopback: una risposta sola, poi chiude.
    fn server(risposta: Vec<u8>) -> String {
        let ascolto = TcpListener::bind("127.0.0.1:0").unwrap();
        let indirizzo = format!("http://{}/versioni.json", ascolto.local_addr().unwrap());
        std::thread::spawn(move || {
            let (mut c, _) = ascolto.accept().unwrap();
            let mut richiesta = [0; 2048];
            let _ = c.read(&mut richiesta);
            let _ = c.write_all(&risposta);
        });
        indirizzo
    }

    fn http(stato: &str, corpo: &[u8]) -> Vec<u8> {
        [
            format!("HTTP/1.1 {stato}\r\nConnection: close\r\n\r\n").as_bytes(),
            corpo,
        ]
        .concat()
    }

    #[test]
    fn scarica_il_file() {
        assert_eq!(prova(http("200 OK", b"ciao")).unwrap(), b"ciao");
    }

    #[test]
    fn errore_del_server() {
        let e = prova(http("404 Not Found", b"")).unwrap_err();
        assert!(matches!(e, ErroreRete::Stato(404)), "{e}");
    }

    #[test]
    fn file_senza_fine_interrotto_al_limite() {
        let e = prova(http("200 OK", &vec![b'x'; 300_000])).unwrap_err();
        assert!(matches!(e, ErroreRete::TroppoGrande), "{e}");
    }

    #[test]
    fn http_in_chiaro_rifiutato() {
        assert!(matches!(
            scarica(&server(http("200 OK", b"ciao")), LIMITE, true, &mut |_| true),
            Err(ErroreRete::Irraggiungibile(_))
        ));
    }
}
