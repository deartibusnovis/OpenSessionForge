//! I dati di un dispositivo come elementi con campi, uno per ogni cosa che si cambia da sola.
//!
//! Restano fuori i segreti, il percorso di una chiave su file (vale su un solo PC), le revisioni e la
//! cartella da cui si e' importato. Il profilo impostato su un nodo e' indicato con il suo identificativo:
//! cosi' una rinomina cambia un campo solo.
//!
//! Di una password collegata a Dashlane passa solo il collegamento, mai la password ne' gli host approvati. Quando
//! un dispositivo non sa quali collegamenti ha, perche' il vault e' chiuso, non li tocca: vedi [`Dati::ignora`].

use std::collections::{BTreeMap, BTreeSet};

use osf_core::archivio::{self, senza_segreti};
use osf_core::cestino::{Luogo, Tolto};
use osf_core::comandi::{self, Insiemi};
use osf_core::dati::DatiPropri;
use osf_core::passi::id_casuale;
use osf_core::profili::{self, Metodo, Profili, Profilo};
use osf_core::{Albero, Id, Impostazione, Nodo, Proprieta, Tipo, Valore};
use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::ErroreSincronia;

/// Campi di un elemento. Chi manca vale come non impostato.
pub type Campi = BTreeMap<String, Value>;

/// Elementi per chiave: il tipo, due punti e l'identificativo (`nodo:osf-…`).
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct Foto(pub(crate) BTreeMap<String, Campi>);

/// Archiviato o nel cestino.
pub const FUORI: &str = "fuori";
/// Percorso di cio' che e' stato cancellato per sempre: e' l'unico campo dell'elemento.
pub const CANCELLATO: &str = "cancellato";
pub(crate) const NOME: &str = "nome";
pub(crate) const GENITORE: &str = "genitore";
pub(crate) const TIPO: &str = "tipo";
pub(crate) const PASSI: &str = "passi";
pub(crate) const INSIEME: &str = "insieme";
const PROPRIETA: &str = "p:";
pub(crate) const COLLEGAMENTO: &str = "collegamento";
pub(crate) const VOCE: &str = "voce";
/// Con i collegamenti anche il formato dell'archivio sale di tanto: le app fino alla 0.1.66 non conoscono
/// [`Formati::collegamenti`], e cosi' dicono di essere vecchie invece di trovare dati che non capiscono.
const SALTO: u32 = 1000;

/// Voce di un vault esterno da cui si legge una password.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Collegamento {
    pub fornitore: String,
    pub voce: String,
    /// Solo da mostrare.
    pub titolo: String,
}

/// I collegamenti di questo dispositivo, per proprietario: `profilo:<id>` o `sessione:<id>`.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Collegamenti {
    pub voci: BTreeMap<String, Collegamento>,
    /// Chi ha una password salvata qui: un collegamento in arrivo non la sostituisce, e il fatto che qui manchi non
    /// lo toglie agli altri.
    pub occupati: BTreeSet<String>,
}

/// Cio' che si sincronizza, con i tipi del core.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Dati {
    pub albero: Albero,
    pub profili: Profili,
    pub insiemi: Insiemi,
    /// Come in `known_hosts.json`: `ssh:host:porta` e impronta.
    pub impronte: BTreeMap<String, String>,
    /// `None` = vault chiuso, non si sa quali siano.
    pub collegamenti: Option<Collegamenti>,
}

/// Formati che un'app deve conoscere per leggere i dati senza perderne.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Formati {
    pub archivio: u32,
    pub profili: u32,
    pub comandi: u32,
    #[serde(default)]
    pub collegamenti: u32,
}

impl Formati {
    pub const NOTI: Self = Self {
        archivio: archivio::VERSIONE,
        profili: profili::VERSIONE,
        comandi: comandi::VERSIONE,
        collegamenti: 1,
    };

    pub fn controlla(&self) -> Result<(), ErroreSincronia> {
        let salto = if self.collegamenti > 0 { SALTO } else { 0 };
        for (nome, serve, noto) in [
            ("archivio", self.archivio.saturating_sub(salto), Self::NOTI.archivio),
            ("profili", self.profili, Self::NOTI.profili),
            ("quick commands", self.comandi, Self::NOTI.comandi),
            ("collegamenti", self.collegamenti, Self::NOTI.collegamenti),
        ] {
            if serve > noto {
                return Err(ErroreSincronia::AppVecchia(format!("{nome} in formato {serve}")));
            }
        }
        Ok(())
    }
}

pub(crate) fn incoerente(e: impl ToString) -> ErroreSincronia {
    ErroreSincronia::Incoerente(e.to_string())
}

pub(crate) fn chiave(tipo: &str, id: &str) -> String {
    format!("{tipo}:{id}")
}

fn valore(v: &impl Serialize) -> Result<Value, ErroreSincronia> {
    serde_json::to_value(v).map_err(incoerente)
}

fn leggi<T: DeserializeOwned>(v: Value) -> Result<T, ErroreSincronia> {
    serde_json::from_value(v).map_err(incoerente)
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct CampoFuori {
    pub luogo: Luogo,
    pub con: Id,
    pub percorso: String,
    pub quando: i64,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Accesso {
    metodo: Metodo,
    /// Solo cio' che vale su ogni PC: impronta dell'agente o nota di Dashlane.
    chiave: String,
}

/// Il campo di una proprieta' ereditabile, come si trova nei conflitti.
pub fn campo_proprieta(p: Proprieta) -> String {
    format!("{PROPRIETA}{p:?}")
}

/// L'inverso di [`campo_proprieta`].
pub fn proprieta_del_campo(campo: &str) -> Option<Proprieta> {
    Proprieta::TUTTE.into_iter().find(|p| campo_proprieta(*p) == campo)
}

/// Il profilo o l'insieme di Quick Commands a cui rimanda un elemento.
pub(crate) fn rimandi(k: &str, c: &Campi) -> Vec<String> {
    if k.starts_with("gruppo:") || k.starts_with("area:") {
        let nome = c.get(INSIEME).and_then(Value::as_str);
        return nome.map(|n| chiave("insieme", n)).into_iter().collect();
    }
    let testo = |p: Proprieta| c.get(&campo_proprieta(p))?.get("Fissa")?.get("Testo")?.as_str();
    let id = c
        .get(&campo_proprieta(Proprieta::Profilo))
        .and_then(|v| v.get("id")?.as_str());
    let profilo = id.map(|i| chiave("profilo", i));
    let insieme = testo(Proprieta::QuickCommands).map(|n| chiave("insieme", n));
    profilo.into_iter().chain(insieme).collect()
}

pub(crate) fn e_collegamento(k: &str) -> bool {
    k.split_once(':').is_some_and(|(tipo, _)| tipo == COLLEGAMENTO)
}

/// Vero se due collegamenti portano alla stessa voce.
pub(crate) fn stessa_voce(k: &str, a: Option<&Value>, b: Option<&Value>) -> bool {
    let dove = |v: Option<&Value>| Some((v?.get("fornitore")?.clone(), v?.get("voce")?.clone()));
    e_collegamento(k) && dove(a).is_some() && dove(a) == dove(b)
}

/// Vero se c'e' e non e' solo il ricordo di una cancellazione.
pub(crate) fn vivo(c: &Campi) -> bool {
    !c.contains_key(CANCELLATO)
}

impl Dati {
    /// Vero se di questo elemento il dispositivo non sa dire nulla: ne' che c'e', ne' che e' stato tolto.
    pub fn ignora(&self, k: &str) -> bool {
        let Some(di) = k.strip_prefix(COLLEGAMENTO).and_then(|r| r.strip_prefix(':')) else {
            return false;
        };
        self.collegamenti.as_ref().is_none_or(|c| c.occupati.contains(di))
    }

    /// Da chiamare prima di ogni [`Foto::scatta`]: ogni profilo riceve un identificativo. Con `remoto`, alla prima
    /// sincronizzazione, i profili con lo stesso nome prendono quello gia' pubblicato. Restituisce gli
    /// identificativi sostituiti: i segreti del vault legati al vecchio vanno spostati sul nuovo.
    pub fn identifica_profili(&mut self, remoto: Option<&Foto>) -> Result<BTreeMap<String, String>, ErroreSincronia> {
        let pubblicati: BTreeMap<&str, &str> = remoto
            .iter()
            .flat_map(|r| &r.0)
            .filter_map(|(k, c)| Some((c.get(NOME)?.as_str()?, k.strip_prefix("profilo:")?)))
            .collect();
        let locali: BTreeSet<String> = self.profili.voci.values().map(|p| p.id.clone()).collect();
        let mut sostituiti = BTreeMap::new();
        for (nome, p) in &mut self.profili.voci {
            let gia_pubblicato = pubblicati.values().any(|i| *i == p.id);
            if let Some(id) = pubblicati.get(nome.as_str())
                && !gia_pubblicato
                && !locali.contains(*id)
            {
                let vecchio = std::mem::replace(&mut p.id, (*id).to_owned());
                if !vecchio.is_empty() {
                    sostituiti.insert(vecchio, p.id.clone());
                }
            } else if p.id.is_empty() {
                p.id = id_casuale().map_err(|_| ErroreSincronia::Crittografia)?;
            }
        }
        // Come nel vault: se il nuovo ha gia' una password resta quella.
        if let Some(c) = &mut self.collegamenti {
            for (vecchio, nuovo) in &sostituiti {
                let (vecchio, nuovo) = (chiave("profilo", vecchio), chiave("profilo", nuovo));
                if c.voci.contains_key(&nuovo) || c.occupati.contains(&nuovo) {
                    continue;
                }
                if let Some(v) = c.voci.remove(&vecchio) {
                    c.voci.insert(nuovo, v);
                } else if c.occupati.remove(&vecchio) {
                    c.occupati.insert(nuovo);
                }
            }
        }
        Ok(sostituiti)
    }
}

impl Foto {
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn elementi(&self) -> impl Iterator<Item = (&str, &Campi)> {
        self.0.iter().map(|(k, c)| (k.as_str(), c))
    }

    pub fn elemento(&self, k: &str) -> Option<&Campi> {
        self.0.get(k)
    }

    /// Cio' che un'app deve conoscere per leggere questa foto. `locale` come in [`Foto::sviluppa`].
    pub fn formati(&self, locale: &Dati) -> Result<Formati, ErroreSincronia> {
        let d = self.sviluppa(locale)?;
        let collegamenti = self.0.keys().any(|k| e_collegamento(k));
        Ok(Formati {
            archivio: archivio::versione_minima(&d.albero) + if collegamenti { SALTO } else { 0 },
            profili: d.profili.versione_minima(),
            comandi: d.insiemi.versione_minima(),
            collegamenti: collegamenti.into(),
        })
    }

    /// Questa foto, con gli elementi scelti da `quali` presi da `altra`: compresi quelli che li' mancano.
    pub(crate) fn con(&self, altra: &Self, quali: impl Fn(&str) -> bool) -> Self {
        let resta = self.0.iter().filter(|(k, _)| !quali(k));
        let presi = altra.0.iter().filter(|(k, _)| quali(k));
        Self(resta.chain(presi).map(|(k, c)| (k.clone(), c.clone())).collect())
    }

    pub fn scatta(d: &Dati) -> Result<Self, ErroreSincronia> {
        let mut f = BTreeMap::new();
        for (nome, p) in &d.profili.voci {
            if p.id.is_empty() {
                return Err(incoerente(format!("il profilo «{nome}» non ha un identificativo")));
            }
            let accesso = Accesso {
                metodo: p.metodo,
                chiave: if p.metodo == Metodo::Chiave {
                    String::new()
                } else {
                    p.chiave.clone()
                },
            };
            let campi = Campi::from([
                (NOME.into(), json!(nome)),
                ("utente".into(), json!(p.utente)),
                ("accesso".into(), valore(&accesso)?),
            ]);
            if f.insert(chiave("profilo", &p.id), campi).is_some() {
                return Err(incoerente(format!(
                    "il profilo «{nome}» ha l'identificativo di un altro"
                )));
            }
        }
        for n in d.albero.nodi() {
            f.insert(chiave("nodo", &n.id), campi_nodo(n, &d.profili)?);
        }
        for t in d.albero.fuori() {
            let mut campi = campi_nodo(&t.nodo, &d.profili)?;
            let fuori = CampoFuori {
                luogo: t.luogo,
                con: t.con.clone(),
                percorso: t.percorso.clone(),
                quando: t.quando,
            };
            campi.insert(FUORI.into(), valore(&fuori)?);
            f.insert(chiave("nodo", &t.nodo.id), campi);
        }
        for (id, percorso) in d.albero.cancellati() {
            let campi = Campi::from([(CANCELLATO.into(), json!(percorso))]);
            f.entry(chiave("nodo", id)).or_insert(campi);
        }
        for (nome, comandi) in &d.insiemi.voci {
            let campi = Campi::from([("comandi".into(), valore(comandi)?)]);
            f.insert(chiave("insieme", nome), campi);
        }
        for (tipo, voci) in [("gruppo", &d.insiemi.gruppi), ("area", &d.insiemi.aree)] {
            for (nome, insieme) in voci {
                f.insert(chiave(tipo, nome), Campi::from([(INSIEME.into(), json!(insieme))]));
            }
        }
        for (host, impronta) in &d.impronte {
            let campi = Campi::from([("impronta".into(), json!(impronta))]);
            f.insert(chiave("impronta", host), campi);
        }
        for (di, c) in d.collegamenti.iter().flat_map(|c| &c.voci) {
            f.insert(chiave(COLLEGAMENTO, di), Campi::from([(VOCE.into(), valore(c)?)]));
        }
        Ok(Self(f))
    }

    /// I dati da salvare su questo dispositivo. Da `locale` arrivano i percorsi delle chiavi su file e le
    /// revisioni, che non si sincronizzano.
    pub fn sviluppa(&self, locale: &Dati) -> Result<Dati, ErroreSincronia> {
        let mut d = Dati::default();
        let mut collegati = BTreeMap::new();
        let percorsi: BTreeMap<&str, &str> = locale
            .profili
            .voci
            .values()
            .filter(|p| p.metodo == Metodo::Chiave)
            .map(|p| (p.id.as_str(), p.chiave.as_str()))
            .collect();
        let mut nomi = BTreeMap::new();
        let mut nodi = BTreeMap::new();
        let (mut fuori, mut cancellati) = (Vec::new(), BTreeMap::new());
        for (k, campi) in &self.0 {
            let (tipo, id) = k.split_once(':').ok_or_else(|| incoerente(k))?;
            let mut c = Lettore(k, campi.clone());
            match tipo {
                "profilo" => {
                    let nome: String = c.prendi(NOME)?;
                    let a: Accesso = c.prendi("accesso")?;
                    let p = Profilo {
                        id: id.to_owned(),
                        utente: c.prendi("utente")?,
                        metodo: a.metodo,
                        chiave: match a.metodo {
                            Metodo::Chiave => percorsi.get(id).copied().unwrap_or_default().to_owned(),
                            _ => a.chiave,
                        },
                    };
                    nomi.insert(id.to_owned(), nome.clone());
                    if d.profili.voci.insert(nome.clone(), p).is_some() {
                        return Err(incoerente(format!("due profili si chiamano «{nome}»")));
                    }
                }
                "insieme" => {
                    d.insiemi.voci.insert(id.to_owned(), c.prendi("comandi")?);
                }
                "gruppo" => {
                    d.insiemi.gruppi.insert(id.to_owned(), c.prendi(INSIEME)?);
                }
                "area" => {
                    d.insiemi.aree.insert(id.to_owned(), c.prendi(INSIEME)?);
                }
                "impronta" => {
                    d.impronte.insert(id.to_owned(), c.prendi("impronta")?);
                }
                COLLEGAMENTO => {
                    collegati.insert(id.to_owned(), c.prendi(VOCE)?);
                }
                "nodo" if !vivo(campi) => {
                    cancellati.insert(id.to_owned(), c.prendi(CANCELLATO)?);
                }
                "nodo" => {
                    nodi.insert(id.to_owned(), c);
                    continue;
                }
                _ => return Err(incoerente(k)),
            }
            c.vuoto()?;
        }
        let mut dentro = BTreeMap::new();
        for (id, mut c) in nodi {
            let posto: Option<CampoFuori> = c.forse(FUORI)?;
            let mut n = leggi_nodo(&id, c, &nomi)?;
            let prima = locale.albero.nodo(&id).ok();
            if let Some(prima) = prima.or_else(|| locale.albero.tolto(&id).map(|t| &t.nodo)) {
                n.revisione = prima.revisione;
                // Lo stesso contenuto resta com'era, revisione compresa.
                if n != senza_segreti(prima) {
                    n.revisione += 1;
                }
            }
            match posto {
                None => {
                    dentro.insert(id, n);
                }
                Some(p) => fuori.push(Tolto {
                    nodo: n,
                    con: p.con,
                    percorso: p.percorso,
                    quando: p.quando,
                    luogo: p.luogo,
                }),
            }
        }
        // Dalla radice in giu': `aggiungi` vuole il genitore gia' presente.
        while !dentro.is_empty() {
            let prima = dentro.len();
            for (id, n) in std::mem::take(&mut dentro) {
                if n.genitore.as_ref().is_none_or(|g| d.albero.nodo(g).is_ok()) {
                    d.albero.aggiungi(n).map_err(incoerente)?;
                } else {
                    dentro.insert(id, n);
                }
            }
            if dentro.len() == prima {
                return Err(incoerente("cartelle mancanti o contenute una nell'altra"));
            }
        }
        d.albero.carica_fuori(fuori, cancellati).map_err(incoerente)?;
        d.albero.verifica_passi().map_err(incoerente)?;
        d.collegamenti = locale.collegamenti.as_ref().map(|c| Collegamenti {
            voci: collegati,
            occupati: c.occupati.clone(),
        });
        Ok(d)
    }
}

/// Toglie i campi via via: cio' che resta alla fine e' sconosciuto, e ignorarlo lo perderebbe.
struct Lettore<'a>(&'a str, Campi);

impl Lettore<'_> {
    fn forse<T: DeserializeOwned>(&mut self, campo: &str) -> Result<Option<T>, ErroreSincronia> {
        self.1.remove(campo).map(leggi).transpose()
    }

    fn prendi<T: DeserializeOwned>(&mut self, campo: &str) -> Result<T, ErroreSincronia> {
        let manca = format!("{}: manca {campo}", self.0);
        self.forse(campo)?.ok_or_else(|| incoerente(manca))
    }

    fn vuoto(&self) -> Result<(), ErroreSincronia> {
        match self.1.keys().next() {
            None => Ok(()),
            Some(c) => Err(incoerente(format!("{}: campo sconosciuto {c}", self.0))),
        }
    }
}

fn campi_nodo(n: &Nodo, profili: &Profili) -> Result<Campi, ErroreSincronia> {
    let n = senza_segreti(n);
    let mut c = Campi::from([
        (NOME.into(), json!(n.nome)),
        (TIPO.into(), valore(&n.tipo)?),
        ("originale".into(), valore(&n.originale)?),
    ]);
    if let Some(g) = &n.genitore {
        c.insert(GENITORE.into(), json!(g));
    }
    if !n.passi.eredita() {
        c.insert(PASSI.into(), valore(&n.passi)?);
    }
    for (nome, v) in [
        ("host", &n.propri.host),
        ("utente", &n.propri.utente),
        ("descrizione", &n.propri.descrizione),
    ] {
        if let Some(v) = v {
            c.insert(nome.into(), json!(v));
        }
    }
    for (p, i) in n.proprieta.iter().filter(|(_, i)| !i.eredita()) {
        let v = match (p, i) {
            (Proprieta::Profilo, Impostazione::Fissa(Valore::Testo(nome))) if profili.voci.contains_key(nome) => {
                json!({"id": profili.voci[nome].id})
            }
            _ => valore(i)?,
        };
        c.insert(campo_proprieta(*p), v);
    }
    Ok(c)
}

fn leggi_nodo(id: &str, mut c: Lettore, nomi: &BTreeMap<String, String>) -> Result<Nodo, ErroreSincronia> {
    let tipo: Tipo = c.prendi(TIPO)?;
    let mut n = Nodo::cartella(id, c.prendi::<String>(NOME)?, c.forse(GENITORE)?);
    n.tipo = tipo;
    n.originale = c.prendi("originale")?;
    n.passi = c.forse(PASSI)?.unwrap_or_default();
    n.propri = DatiPropri {
        host: c.forse("host")?,
        utente: c.forse("utente")?,
        descrizione: c.forse("descrizione")?,
    };
    for p in Proprieta::TUTTE {
        let Some(v) = c.forse::<Value>(&campo_proprieta(p))? else {
            continue;
        };
        let i = match v.get("id").and_then(Value::as_str) {
            Some(id) if p == Proprieta::Profilo => {
                let nome = nomi.get(id).ok_or_else(|| incoerente("profilo mancante"))?;
                Impostazione::Fissa(Valore::Testo(nome.clone()))
            }
            _ => leggi(v)?,
        };
        n.proprieta.insert(p, i);
    }
    c.vuoto()?;
    Ok(senza_segreti(&n))
}
