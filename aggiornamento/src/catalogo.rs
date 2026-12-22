//! Formato, firma e verifica del catalogo delle versioni.

use std::fmt;
use std::net::Ipv4Addr;
use std::str::FromStr;

use base64ct::{Base64, Encoding};
use ed25519_dalek::{Signature, Signer, SigningKey, VerifyingKey};
use serde::{Deserialize, Serialize};

/// Versione del formato della busta.
pub const FORMATO: u32 = 1;
/// Un catalogo piu' grande si rifiuta senza leggerlo.
pub const DIMENSIONE_MASSIMA: usize = 256 * 1024;
const PRODOTTO: &str = "OpenSessionForge";
/// Lega la firma a questo uso: la stessa chiave non puo' valere per un altro tipo di file.
const CONTESTO: &[u8] = b"OpenSessionForge catalogo versioni v1\n";

/// Numero di versione `a.b.c`. Si confronta per numeri: 0.1.10 viene dopo 0.1.9.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(try_from = "String", into = "String")]
pub struct Versione(pub u32, pub u32, pub u32);

impl FromStr for Versione {
    type Err = String;

    fn from_str(s: &str) -> Result<Self, String> {
        let errore = || format!("versione non valida: {s:?}");
        let numeri = s
            .split('.')
            .map(|p| {
                let cifre = !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit());
                if cifre {
                    p.parse().map_err(|_| errore())
                } else {
                    Err(errore())
                }
            })
            .collect::<Result<Vec<u32>, _>>()?;
        match numeri[..] {
            [a, b, c] => Ok(Self(a, b, c)),
            _ => Err(errore()),
        }
    }
}

impl TryFrom<String> for Versione {
    type Error = String;

    fn try_from(s: String) -> Result<Self, String> {
        s.parse()
    }
}

impl From<Versione> for String {
    fn from(v: Versione) -> Self {
        v.to_string()
    }
}

impl fmt::Display for Versione {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}.{}.{}", self.0, self.1, self.2)
    }
}

/// Contenuto firmato. I campi sconosciuti si ignorano: una versione vecchia dell'app deve poter
/// leggere cataloghi scritti dopo di lei. Un cambio incompatibile alza [`FORMATO`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Catalogo {
    pub prodotto: String,
    pub versione: Versione,
    /// Data di uscita, `AAAA-MM-GG`.
    pub data: String,
    pub pacchetti: Vec<Pacchetto>,
    pub novita: Vec<Nota>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Pacchetto {
    pub piattaforma: String,
    /// Solo il nome del file: l'indirizzo lo costruisce l'app.
    pub nome: String,
    pub dimensione: u64,
    /// SHA-256 in esadecimale minuscolo.
    pub sha256: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Nota {
    pub versione: Versione,
    pub data: String,
    pub voci: Vec<String>,
}

/// Il file pubblicato. `dati` e' il catalogo come testo, cosi' si verificano esattamente i byte
/// firmati; firma e contenuto stanno nello stesso file e non possono arrivare spaiati.
#[derive(Serialize, Deserialize)]
struct Busta {
    formato: u32,
    dati: String,
    firme: Vec<Firma>,
}

#[derive(Serialize, Deserialize)]
struct Firma {
    chiave: String,
    firma: String,
}

/// Una chiave pubblica accettata.
pub struct ChiaveFidata {
    id: String,
    chiave: VerifyingKey,
}

impl ChiaveFidata {
    pub fn da_base64(id: &str, base64: &str) -> Result<Self, ErroreCatalogo> {
        let mut byte = [0; 32];
        let letti = Base64::decode(base64, &mut byte).map(<[u8]>::len);
        if letti != Ok(32) {
            return Err(ErroreCatalogo::Chiave);
        }
        let chiave = VerifyingKey::from_bytes(&byte).map_err(|_| ErroreCatalogo::Chiave)?;
        Ok(Self { id: id.into(), chiave })
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum ErroreCatalogo {
    TroppoGrande,
    /// Non e' un catalogo, o e' rovinato.
    Illeggibile,
    /// Formato piu' nuovo di quello che questa versione conosce.
    FormatoNuovo(u32),
    /// Nessuna firma valida di una chiave accettata.
    Firma,
    /// Firmato, ma con un contenuto che non si puo' usare.
    Contenuto(String),
    Chiave,
}

impl fmt::Display for ErroreCatalogo {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::TroppoGrande => f.write_str("l'elenco delle versioni è troppo grande"),
            Self::Illeggibile => f.write_str("l'elenco delle versioni non è leggibile"),
            Self::FormatoNuovo(n) => write!(f, "l'elenco delle versioni usa il formato {n}, più nuovo di questa app"),
            Self::Firma => f.write_str("l'elenco delle versioni non ha una firma valida"),
            Self::Contenuto(cosa) => write!(f, "l'elenco delle versioni non è valido: {cosa}"),
            Self::Chiave => f.write_str("chiave di firma non valida"),
        }
    }
}

impl std::error::Error for ErroreCatalogo {}

fn messaggio(dati: &str) -> Vec<u8> {
    [CONTESTO, dati.as_bytes()].concat()
}

/// Controlla la firma e poi il contenuto. Niente di cio' che sta in `dati` viene interpretato
/// prima che la firma sia valida.
pub fn verifica(file: &[u8], chiavi: &[ChiaveFidata]) -> Result<Catalogo, ErroreCatalogo> {
    if file.len() > DIMENSIONE_MASSIMA {
        return Err(ErroreCatalogo::TroppoGrande);
    }
    // Prima il solo numero di formato: una busta futura puo' avere campi diversi.
    #[derive(Deserialize)]
    struct Intestazione {
        formato: u32,
    }
    let Intestazione { formato } = serde_json::from_slice(file).map_err(|_| ErroreCatalogo::Illeggibile)?;
    if formato != FORMATO {
        return Err(ErroreCatalogo::FormatoNuovo(formato));
    }
    let busta: Busta = serde_json::from_slice(file).map_err(|_| ErroreCatalogo::Illeggibile)?;
    let messaggio = messaggio(&busta.dati);
    let valida = busta.firme.iter().any(|f| {
        let mut byte = [0; 64];
        if Base64::decode(&f.firma, &mut byte).map(<[u8]>::len) != Ok(64) {
            return false;
        }
        let firma = Signature::from_bytes(&byte);
        chiavi
            .iter()
            .any(|c| c.id == f.chiave && c.chiave.verify_strict(&messaggio, &firma).is_ok())
    });
    if !valida {
        return Err(ErroreCatalogo::Firma);
    }
    let catalogo: Catalogo = serde_json::from_str(&busta.dati).map_err(|e| ErroreCatalogo::Contenuto(e.to_string()))?;
    controlla(&catalogo).map_err(ErroreCatalogo::Contenuto)?;
    Ok(catalogo)
}

/// Firma un catalogo. Rifiuta di firmare cio' che l'app poi scarterebbe.
pub fn firma(catalogo: &Catalogo, id: &str, chiave: &SigningKey) -> Result<String, ErroreCatalogo> {
    controlla(catalogo).map_err(ErroreCatalogo::Contenuto)?;
    let dati = serde_json::to_string(catalogo).map_err(|_| ErroreCatalogo::Illeggibile)?;
    let firma = Base64::encode_string(&chiave.sign(&messaggio(&dati)).to_bytes());
    let busta = Busta {
        formato: FORMATO,
        dati,
        firme: vec![Firma {
            chiave: id.into(),
            firma,
        }],
    };
    let file = serde_json::to_string_pretty(&busta).map_err(|_| ErroreCatalogo::Illeggibile)?;
    if file.len() > DIMENSIONE_MASSIMA {
        Err(ErroreCatalogo::TroppoGrande)
    } else {
        Ok(file + "\n")
    }
}

fn controlla(c: &Catalogo) -> Result<(), String> {
    if c.prodotto != PRODOTTO {
        return Err(format!("prodotto {:?}", c.prodotto));
    }
    let note = c.novita.iter().map(|n| &n.data);
    if let Some(data) = std::iter::once(&c.data).chain(note).find(|d| !data_valida(d)) {
        return Err(format!("data {data:?}"));
    }
    for p in &c.pacchetti {
        let nome = p.nome.bytes().all(|b| b.is_ascii_alphanumeric() || b"-_.".contains(&b));
        if !nome || p.nome.is_empty() || p.nome.starts_with('.') || p.nome.contains("..") {
            return Err(format!("nome di pacchetto {:?}", p.nome));
        }
        if p.sha256.len() != 64 || !p.sha256.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f')) {
            return Err(format!("impronta di {}", p.nome));
        }
        if p.dimensione == 0 {
            return Err(format!("dimensione di {}", p.nome));
        }
    }
    if c.novita
        .iter()
        .flat_map(|n| &n.voci)
        .any(|v| v.trim().is_empty() || v.chars().any(char::is_control))
    {
        return Err("novità vuota o con caratteri di controllo".into());
    }
    Ok(())
}

fn data_valida(d: &str) -> bool {
    let b = d.as_bytes();
    b.len() == 10
        && b.iter().enumerate().all(|(i, c)| {
            if i == 4 || i == 7 {
                *c == b'-'
            } else {
                c.is_ascii_digit()
            }
        })
}

/// Rete di sicurezza per i testi che diventano pubblici: trova indirizzi IPv4, percorsi, e-mail e
/// nomi host. Non sostituisce la rilettura: un nome host corto non si distingue da una parola.
pub fn dato_riservato(testo: &str) -> Option<String> {
    let confine = |c: char| c.is_whitespace() || "«»\"'`()[]{}<>,;".contains(c);
    testo
        .split(confine)
        .map(|p| p.trim_end_matches(['.', ':', '!', '?']))
        .find(|p| {
            let host = p.split([':', '/']).next().unwrap_or("");
            let minuscolo = host.to_ascii_lowercase();
            p.contains('@')
                || p.contains(":\\")
                || p.contains("\\\\")
                || p.contains("/home/")
                || p.contains("/Users/")
                || host.parse::<Ipv4Addr>().is_ok()
                || [
                    ".local",
                    ".lan",
                    ".internal",
                    ".intra",
                    ".corp",
                    ".it",
                    ".com",
                    ".net",
                    ".org",
                ]
                .iter()
                .any(|s| minuscolo.ends_with(s))
        })
        .map(Into::into)
}
