//! Il collegamento a GitHub contro un server finto, che risponde come la documentazione delle API.

use std::collections::BTreeMap;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::{Arc, Mutex};

use base64ct::{Base64, Encoding};
use osf_sincronia::deposito::{Deposito, ErroreDeposito};
use osf_sincronia::github::{FILE, GitHub, Repo};
use serde_json::{Value, json};

const TOKEN: &str = "token-sintetico";

struct Finto {
    privato: bool,
    file: Option<(String, Vec<u8>)>,
    /// Risposta forzata per un metodo: stato e intestazioni.
    forza: BTreeMap<&'static str, (u16, &'static str)>,
    richieste: Vec<String>,
    messaggi: Vec<String>,
}

struct Server {
    api: String,
    stato: Arc<Mutex<Finto>>,
}

fn rispondi(
    s: &mut Finto,
    metodo: &str,
    percorso: &str,
    testate: &BTreeMap<String, String>,
    dati: &[u8],
) -> (u16, String, Vec<u8>) {
    let j = |n: u16, v: Value| (n, String::new(), v.to_string().into_bytes());
    if testate.get("authorization").map(String::as_str) != Some("Bearer token-sintetico") {
        return j(401, json!({"message": "Bad credentials"}));
    }
    assert_eq!(testate["user-agent"], "OpenSessionForge");
    if let Some((n, t)) = s.forza.get(metodo) {
        return (*n, (*t).to_owned(), b"{}".to_vec());
    }
    let contenuti = format!("/repos/lab/dati/contents/{FILE}");
    match (metodo, percorso) {
        ("GET", p) if p == format!("/repos/lab/dati/commits?path={FILE}&per_page=2&page=1") => {
            let c = |sha: &str, ora: &str| json!({"sha": sha, "commit": {"committer": {"date": ora}}});
            j(
                200,
                json!([c("ab12", "2026-12-28T10:41:00Z"), c("cd34", "2026-12-28T10:40:00Z")]),
            )
        }
        ("GET", p) if p == format!("{contenuti}?ref=ab12") => {
            j(200, json!({"sha": "sha0", "encoding": "base64", "content": "dW5v\n"}))
        }
        ("GET", "/repos/lab/dati") => j(200, json!({"private": s.privato})),
        ("GET", p) if p == contenuti => match &s.file {
            None => j(404, json!({"message": "Not Found"})),
            // Oltre 1 MB il contenuto non c'e'.
            Some((sha, f)) if f.len() > 1 << 20 => j(200, json!({"sha": sha, "encoding": "none", "content": ""})),
            Some((sha, f)) => {
                let b64 = Base64::encode_string(f);
                let righe: Vec<&str> = b64
                    .as_bytes()
                    .chunks(60)
                    .map(|c| std::str::from_utf8(c).unwrap())
                    .collect();
                j(
                    200,
                    json!({"sha": sha, "encoding": "base64", "content": righe.join("\n") + "\n"}),
                )
            }
        },
        ("GET", p) if p.starts_with("/repos/lab/dati/git/blobs/") => {
            assert_eq!(testate["accept"], "application/vnd.github.raw+json");
            let (sha, f) = s.file.as_ref().unwrap();
            assert!(p.ends_with(sha.as_str()));
            (200, String::new(), f.clone())
        }
        ("PUT", p) if p == contenuti => {
            let v: Value = serde_json::from_slice(dati).unwrap();
            let attuale = s.file.as_ref().map(|(sha, _)| sha.as_str());
            if v.get("sha").and_then(Value::as_str) != attuale {
                return j(
                    if attuale.is_some() { 409 } else { 422 },
                    json!({"message": "does not match"}),
                );
            }
            s.messaggi.push(v["message"].as_str().unwrap().to_owned());
            let sha = format!("sha{}", s.messaggi.len());
            let f = Base64::decode_vec(v["content"].as_str().unwrap()).unwrap();
            s.file = Some((sha.clone(), f));
            j(200, json!({"content": {"sha": sha}}))
        }
        _ => j(404, json!({"message": "Not Found"})),
    }
}

fn servi(flusso: TcpStream, stato: &Mutex<Finto>) -> Option<()> {
    let mut r = BufReader::new(flusso);
    let mut riga = String::new();
    r.read_line(&mut riga).ok()?;
    let mut parti = riga.split_whitespace();
    let (metodo, percorso) = (parti.next()?.to_owned(), parti.next()?.to_owned());
    let mut testate = BTreeMap::new();
    loop {
        let mut t = String::new();
        r.read_line(&mut t).ok()?;
        let Some((n, v)) = t.trim().split_once(": ") else { break };
        testate.insert(n.to_lowercase(), v.to_owned());
    }
    let mut dati = vec![0; testate.get("content-length").map_or(0, |n| n.parse().unwrap())];
    r.read_exact(&mut dati).ok()?;
    let (n, extra, corpo) = {
        let mut s = stato.lock().unwrap();
        s.richieste.push(format!("{metodo} {percorso}"));
        rispondi(&mut s, &metodo, &percorso, &testate, &dati)
    };
    let testa = format!(
        "HTTP/1.1 {n} X\r\ngithub-authentication-token-expiration: 2027-12-27 19:00:00 UTC\r\n{extra}Content-Length: {}\r\nConnection: close\r\n\r\n",
        corpo.len()
    );
    let f = r.get_mut();
    f.write_all(testa.as_bytes()).ok()?;
    f.write_all(&corpo).ok()
}

impl Server {
    fn nuovo() -> Self {
        let ascolto = TcpListener::bind("127.0.0.1:0").unwrap();
        let api = format!("http://{}", ascolto.local_addr().unwrap());
        let stato = Arc::new(Mutex::new(Finto {
            privato: true,
            file: None,
            forza: BTreeMap::new(),
            richieste: Vec::new(),
            messaggi: Vec::new(),
        }));
        let s = stato.clone();
        std::thread::spawn(move || {
            for f in ascolto.incoming().flatten() {
                servi(f, &s);
            }
        });
        Self { api, stato }
    }

    fn client(&self, repo: &str, token: &str) -> GitHub {
        GitHub::con_api(&self.api, false, Repo::leggi(repo).unwrap(), token).unwrap()
    }

    fn forza(&self, metodo: &'static str, stato: u16, testate: &'static str) {
        self.stato.lock().unwrap().forza.insert(metodo, (stato, testate));
    }
}

#[test]
fn nomi_di_repo() {
    for buono in [
        "lab/dati",
        " https://github.com/lab/dati/ ",
        "https://github.com/lab/dati.git",
        "git@github.com:lab/dati.git",
    ] {
        assert_eq!(Repo::leggi(buono).unwrap().nome(), "lab/dati", "{buono}");
    }
    for cattivo in [
        "",
        "lab",
        "lab/",
        "/dati",
        "lab/dati/altro",
        "lab/../x",
        "lab/..",
        "lab/da ti",
        "lab/d?x=1",
        "http://github.com/lab/dati",
    ] {
        assert!(Repo::leggi(cattivo).is_none(), "{cattivo}");
    }
}

#[test]
fn scrive_e_rilegge() {
    let s = Server::nuovo();
    let g = s.client("lab/dati", &format!(" {TOKEN}\n"));
    assert_eq!(g.scadenza(), None);
    assert_eq!(g.leggi().unwrap(), None);
    assert_eq!(g.scadenza().as_deref(), Some("2027-12-27"));
    let uno = g
        .scrivi(b"primo file, un po' lungo per avere due righe in base64", None)
        .unwrap();
    let letto = g.leggi().unwrap().unwrap();
    assert_eq!(letto.versione, uno);
    assert_eq!(letto.file, b"primo file, un po' lungo per avere due righe in base64");
    // Oltre 1 MB passa dall'altra strada.
    let grande: Vec<u8> = (0..1_500_000_u32).map(|i| (i % 251) as u8).collect();
    let due = g.scrivi(&grande, Some(&uno)).unwrap();
    let letto = g.leggi().unwrap().unwrap();
    assert!(letto.file == grande && letto.versione == due);
    let stato = s.stato.lock().unwrap();
    assert!(stato.richieste.last().unwrap().contains("/git/blobs/"));
    // Nella storia del repo nessun nome, ne' di dispositivo ne' di sessione.
    assert!(stato.messaggi.iter().all(|m| m == "Sincronizzazione"));
}

#[test]
fn non_sostituisce_cio_che_non_ha_letto() {
    let s = Server::nuovo();
    let g = s.client("lab/dati", TOKEN);
    let uno = g.scrivi(b"uno", None).unwrap();
    g.scrivi(b"due", Some(&uno)).unwrap();
    assert_eq!(g.scrivi(b"tre", Some(&uno)), Err(ErroreDeposito::Cambiato));
    assert_eq!(g.scrivi(b"tre", None), Err(ErroreDeposito::Cambiato));
    s.stato.lock().unwrap().file = None;
    assert_eq!(g.scrivi(b"tre", Some("sha2")), Err(ErroreDeposito::Cambiato));
    // Stesso codice ma versione invariata: il motivo e' un altro, e riprovare all'infinito non serve.
    for n in [409, 422] {
        s.forza("PUT", n, "");
        assert_eq!(g.scrivi(b"tre", None), Err(ErroreDeposito::Stato(n)));
    }
}

#[test]
fn rifiuta_un_repo_pubblico() {
    let s = Server::nuovo();
    let g = s.client("lab/dati", TOKEN);
    g.scrivi(b"uno", None).unwrap();
    s.stato.lock().unwrap().privato = false;
    assert_eq!(g.leggi(), Err(ErroreDeposito::RepoPubblico));
    assert_eq!(g.controlla(), Err(ErroreDeposito::RepoPubblico));
}

#[test]
fn errori_riconosciuti() {
    let s = Server::nuovo();
    assert_eq!(
        s.client("lab/dati", "sbagliato").leggi(),
        Err(ErroreDeposito::TokenRifiutato)
    );
    assert_eq!(s.client("lab/altro", TOKEN).leggi(), Err(ErroreDeposito::RepoAssente));
    let g = s.client("lab/dati", TOKEN);
    for (n, testate, atteso) in [
        (403, "", ErroreDeposito::SolaLettura),
        (404, "", ErroreDeposito::SolaLettura),
        (403, "x-ratelimit-remaining: 0\r\n", ErroreDeposito::TroppeRichieste),
        (403, "Retry-After: 60\r\n", ErroreDeposito::TroppeRichieste),
        (429, "", ErroreDeposito::TroppeRichieste),
        (500, "", ErroreDeposito::Stato(500)),
    ] {
        s.forza("PUT", n, testate);
        assert_eq!(g.scrivi(b"x", None), Err(atteso), "{n} {testate}");
    }
    assert!(!format!("{g:?}").contains(TOKEN));

    let chiuso = TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap();
    let g = GitHub::con_api(
        &format!("http://{chiuso}"),
        false,
        Repo::leggi("lab/dati").unwrap(),
        TOKEN,
    )
    .unwrap();
    let Err(ErroreDeposito::Irraggiungibile(causa)) = g.leggi() else {
        panic!()
    };
    assert!(!causa.contains("lab"), "{causa}");
}

#[test]
fn versioni_precedenti() {
    let s = Server::nuovo();
    let g = s.client("lab/dati", TOKEN);
    let v = g.versioni(1, 2).unwrap();
    assert_eq!(v.len(), 2);
    assert_eq!(
        (v[0].commit.as_str(), v[0].quando.as_str()),
        ("ab12", "2026-12-28T10:41:00Z")
    );
    assert_eq!(g.versione("ab12").unwrap().as_deref(), Some(b"uno".as_slice()));
    assert_eq!(g.versione("cd34").unwrap(), None);
    let prima = s.stato.lock().unwrap().richieste.len();
    assert!(g.versione("../altro").is_err());
    assert_eq!(s.stato.lock().unwrap().richieste.len(), prima);
}
