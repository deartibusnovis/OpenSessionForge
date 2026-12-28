//! Un file in un repo GitHub privato, con le API REST: `git` non serve. Il token vale per quel repo soltanto.

use std::fmt;
use std::io::Read;
use std::sync::{Mutex, PoisonError};
use std::time::Duration;

use base64ct::{Base64, Encoding};
use reqwest::Method;
use reqwest::blocking::{Client, Response};
use reqwest::redirect::Policy;
use serde_json::{Value, json};
use zeroize::Zeroizing;

use crate::cassa::FILE_MAX;
use crate::deposito::{Deposito, ErroreDeposito, Letto};

const API: &str = "https://api.github.com";
/// Nome del file nel repo.
pub const FILE: &str = "opensessionforge.osfsync";
/// Le risposte JSON portano il file in base64, quindi piu' lungo di un terzo.
const RISPOSTA_MAX: u64 = FILE_MAX as u64 * 3 / 2;

/// `proprietario/nome` di un repo.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Repo(String);

impl Repo {
    /// Accetta anche l'indirizzo della pagina o quello per clonare.
    pub fn leggi(testo: &str) -> Option<Self> {
        let t = testo.trim();
        let t = ["https://github.com/", "github.com/", "git@github.com:"]
            .iter()
            .find_map(|p| t.strip_prefix(p))
            .unwrap_or(t);
        let t = t.trim_end_matches('/');
        let (proprietario, nome) = t.strip_suffix(".git").unwrap_or(t).split_once('/')?;
        let valido = |s: &str| {
            !s.is_empty()
                && s.len() <= 100
                && !s.starts_with('.')
                && s.chars().all(|c| c.is_ascii_alphanumeric() || "-_.".contains(c))
        };
        (valido(proprietario) && valido(nome)).then(|| Self(format!("{proprietario}/{nome}")))
    }

    pub fn nome(&self) -> &str {
        &self.0
    }
}

/// Una versione del file, cioe' un commit che lo ha cambiato.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Versione {
    pub commit: String,
    /// `AAAA-MM-GGThh:mm:ssZ`.
    pub quando: String,
}

pub struct GitHub {
    client: Client,
    api: String,
    repo: Repo,
    token: Zeroizing<String>,
    /// Giorno in cui scade il token (`AAAA-MM-GG`), dall'ultima risposta. `None` se non scade.
    scadenza: Mutex<Option<String>>,
}

impl fmt::Debug for GitHub {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("GitHub")
            .field("repo", &self.repo)
            .finish_non_exhaustive()
    }
}

/// La causa piu' interna, senza l'indirizzo: contiene il nome del repo.
fn causa(e: reqwest::Error) -> ErroreDeposito {
    let e = e.without_url();
    let mut ultima: &dyn std::error::Error = &e;
    while let Some(sotto) = ultima.source() {
        ultima = sotto;
    }
    ErroreDeposito::Irraggiungibile(ultima.to_string())
}

fn testo<'a>(v: &'a Value, campo: &str) -> Result<&'a str, ErroreDeposito> {
    let manca = || ErroreDeposito::Risposta(format!("manca {campo}"));
    v.get(campo).and_then(Value::as_str).ok_or_else(manca)
}

fn corpo(r: Response) -> Result<Vec<u8>, ErroreDeposito> {
    let mut dati = Vec::new();
    let letto = r.take(RISPOSTA_MAX + 1).read_to_end(&mut dati);
    letto.map_err(|e| ErroreDeposito::Irraggiungibile(e.to_string()))?;
    if dati.len() as u64 > RISPOSTA_MAX {
        return Err(ErroreDeposito::TroppoGrande);
    }
    Ok(dati)
}

fn in_json(r: Response) -> Result<Value, ErroreDeposito> {
    serde_json::from_slice(&corpo(r)?).map_err(|e| ErroreDeposito::Risposta(e.to_string()))
}

impl GitHub {
    pub fn nuovo(repo: Repo, token: &str) -> Result<Self, ErroreDeposito> {
        Self::con_api(API, true, repo, token)
    }

    /// Per le prove, contro un server finto.
    #[doc(hidden)]
    pub fn con_api(api: &str, solo_https: bool, repo: Repo, token: &str) -> Result<Self, ErroreDeposito> {
        // Se l'app ne ha gia' installato uno resta quello.
        #[allow(deprecated)]
        let _ = rustls::crypto::ring::default_provider().install_default();
        let client = Client::builder()
            .https_only(solo_https)
            // Un repo rinominato risponde con un redirect. Verso un altro host reqwest toglie il token.
            .redirect(Policy::limited(3))
            .connect_timeout(Duration::from_secs(10))
            .timeout(Duration::from_secs(30))
            .user_agent("OpenSessionForge")
            .build()
            .map_err(causa)?;
        Ok(Self {
            client,
            api: api.to_owned(),
            repo,
            token: Zeroizing::new(token.trim().to_owned()),
            scadenza: Mutex::new(None),
        })
    }

    fn chiedi(
        &self,
        metodo: Method,
        percorso: &str,
        formato: &str,
        dati: Option<&Value>,
    ) -> Result<Response, ErroreDeposito> {
        let mut r = self
            .client
            .request(metodo, format!("{}/repos/{}{percorso}", self.api, self.repo.0))
            .header("Accept", format!("application/vnd.github.{formato}"))
            .header("X-GitHub-Api-Version", "2022-11-28")
            .bearer_auth(self.token.as_str());
        if let Some(d) = dati {
            r = r.body(d.to_string());
        }
        let risposta = r.send().map_err(causa)?;
        let intestazione = |n: &str| risposta.headers().get(n).and_then(|v| v.to_str().ok());
        let limite = intestazione("x-ratelimit-remaining") == Some("0") || intestazione("retry-after").is_some();
        // «2027-12-27 19:00:00 UTC»
        let giorno = intestazione("github-authentication-token-expiration").and_then(|s| s.get(..10));
        *self.scadenza.lock().unwrap_or_else(PoisonError::into_inner) = giorno.map(str::to_owned);
        match risposta.status().as_u16() {
            200..=299 => Ok(risposta),
            401 => Err(ErroreDeposito::TokenRifiutato),
            429 => Err(ErroreDeposito::TroppeRichieste),
            403 if limite => Err(ErroreDeposito::TroppeRichieste),
            403 => Err(ErroreDeposito::SolaLettura),
            n => Err(ErroreDeposito::Stato(n)),
        }
    }

    /// Giorno in cui scade il token, `AAAA-MM-GG`, saputo dopo la prima richiesta.
    pub fn scadenza(&self) -> Option<String> {
        self.scadenza.lock().unwrap_or_else(PoisonError::into_inner).clone()
    }

    /// Il repo esiste, il token lo comprende ed e' privato. Si ripete a ogni lettura, perche' un repo puo'
    /// diventare pubblico.
    pub fn controlla(&self) -> Result<(), ErroreDeposito> {
        let r = match self.chiedi(Method::GET, "", "json", None) {
            Err(ErroreDeposito::Stato(404)) => return Err(ErroreDeposito::RepoAssente),
            r => r?,
        };
        // In dubbio vale come pubblico.
        if in_json(r)?.get("private") == Some(&Value::Bool(true)) {
            Ok(())
        } else {
            Err(ErroreDeposito::RepoPubblico)
        }
    }

    /// Le versioni del file, dalla piu' recente, `quante` per pagina (da 1). L'ultima pagina ne ha di meno.
    pub fn versioni(&self, pagina: u32, quante: u32) -> Result<Vec<Versione>, ErroreDeposito> {
        let percorso = format!("/commits?path={FILE}&per_page={quante}&page={pagina}");
        let r = in_json(self.chiedi(Method::GET, &percorso, "json", None)?)?;
        let elenco = r.as_array().ok_or_else(|| ErroreDeposito::Risposta("commit".into()))?;
        let versione = |c: &Value| {
            let data = c.pointer("/commit/committer").unwrap_or(&Value::Null);
            Ok(Versione {
                commit: testo(c, "sha")?.to_owned(),
                quando: testo(data, "date")?.to_owned(),
            })
        };
        elenco.iter().map(versione).collect()
    }

    /// Il file com'era in quel commit; `None` se li' non c'era.
    pub fn versione(&self, commit: &str) -> Result<Option<Vec<u8>>, ErroreDeposito> {
        if commit.is_empty() || !commit.chars().all(|c| c.is_ascii_hexdigit()) {
            return Err(ErroreDeposito::Risposta("commit".into()));
        }
        let d = self.descrizione(&format!("?ref={commit}"))?;
        d.map(|d| self.contenuto(&d)).transpose()
    }

    fn contenuto(&self, descrizione: &Value) -> Result<Vec<u8>, ErroreDeposito> {
        if testo(descrizione, "encoding")? == "base64" {
            let righe: String = testo(descrizione, "content")?.split_whitespace().collect();
            return Base64::decode_vec(&righe).map_err(|_| ErroreDeposito::Risposta("base64".into()));
        }
        let blob = format!("/git/blobs/{}", testo(descrizione, "sha")?);
        corpo(self.chiedi(Method::GET, &blob, "raw+json", None)?)
    }

    /// Descrizione del file, con il contenuto se sta sotto 1 MB.
    fn descrizione(&self, quale: &str) -> Result<Option<Value>, ErroreDeposito> {
        match self.chiedi(Method::GET, &format!("/contents/{FILE}{quale}"), "object+json", None) {
            Ok(r) => in_json(r).map(Some),
            Err(ErroreDeposito::Stato(404)) => Ok(None),
            Err(e) => Err(e),
        }
    }
}

impl Deposito for GitHub {
    fn leggi(&self) -> Result<Option<Letto>, ErroreDeposito> {
        self.controlla()?;
        let Some(d) = self.descrizione("")? else {
            return Ok(None);
        };
        Ok(Some(Letto {
            file: self.contenuto(&d)?,
            versione: testo(&d, "sha")?.to_owned(),
        }))
    }

    fn scrivi(&self, file: &[u8], prima: Option<&str>) -> Result<String, ErroreDeposito> {
        let mut dati = json!({"message": "Sincronizzazione", "content": Base64::encode_string(file)});
        if let Some(sha) = prima {
            dati["sha"] = json!(sha);
        }
        match self.chiedi(Method::PUT, &format!("/contents/{FILE}"), "json", Some(&dati)) {
            Ok(r) => {
                let v = in_json(r)?;
                Ok(testo(v.get("content").unwrap_or(&Value::Null), "sha")?.to_owned())
            }
            // Senza il permesso di scrivere GitHub puo' rispondere anche 404.
            Err(ErroreDeposito::Stato(404)) => Err(ErroreDeposito::SolaLettura),
            // La documentazione non dice quale errore arriva se la versione e' cambiata: si guarda.
            Err(ErroreDeposito::Stato(n @ (409 | 422))) => {
                let adesso = self.descrizione("")?;
                let adesso = adesso.as_ref().map(|d| testo(d, "sha")).transpose()?;
                Err(if adesso == prima {
                    ErroreDeposito::Stato(n)
                } else {
                    ErroreDeposito::Cambiato
                })
            }
            Err(e) => Err(e),
        }
    }
}
