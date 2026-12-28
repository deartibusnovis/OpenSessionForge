//! Unione a tre versioni: l'ultima comune, la locale e la remota.
//!
//! Il confronto e' per campo. Un conflitto non si risolve da solo: il locale tiene il suo valore, il
//! remoto il suo, e il campo resta aperto finche' l'utente non sceglie con [`Esito::scegli`].

use std::collections::{BTreeMap, BTreeSet};

use osf_core::Tipo;
use osf_core::cestino::Luogo;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::ErroreSincronia;
use crate::foto::{
    Campi, CampoFuori, FUORI, Foto, GENITORE, NOME, PASSI, TIPO, incoerente, rimandi, stessa_voce, vivo,
};

/// Un campo di un elemento, o l'elemento intero se `campo` manca (da una parte non c'e' piu').
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub struct Punto {
    pub elemento: String,
    pub campo: Option<String>,
}

/// Cio' che il dispositivo ricorda fra una sincronizzazione e l'altra. Vuota la prima volta.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Base {
    /// L'ultima versione remota vista o pubblicata.
    pub foto: Foto,
    /// Conflitti in attesa di una scelta.
    #[serde(with = "a_coppie")]
    pub aperti: Aperti,
}

pub type Aperti = BTreeMap<Punto, Option<Trattenuto>>;

/// Una modifica che un lato non riceve ancora, perche' finirebbe in una cartella che li' e' stata eliminata.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Trattenuto {
    /// Chi non l'ha ricevuta.
    pub lato: Scelta,
    /// Il valore che ha intanto.
    pub valore: Option<Value>,
}

/// JSON ammette solo testo come chiave.
mod a_coppie {
    use super::{Aperti, Punto, Trattenuto};
    use serde::{Deserialize, Deserializer, Serialize, Serializer};

    pub fn serialize<S: Serializer>(a: &Aperti, s: S) -> Result<S::Ok, S::Error> {
        a.iter().collect::<Vec<_>>().serialize(s)
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<Aperti, D::Error> {
        Ok(Vec::<(Punto, Option<Trattenuto>)>::deserialize(d)?
            .into_iter()
            .collect())
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Conflitto {
    pub punto: Punto,
    /// `None` = non impostato, o elemento assente.
    pub locale: Option<Value>,
    pub remoto: Option<Value>,
    /// Altri elementi che seguono la stessa scelta: il contenuto di una cartella eliminata, comprese le voci
    /// che l'altra parte ci ha aggiunto.
    pub con_lui: Vec<String>,
}

/// Una correzione fatta per tenere coerente l'albero. Nessuna perde dati; vanno mostrate all'utente.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub enum Avviso {
    /// Tolto da una parte, ma l'altra lo usa ancora: e' tornato.
    Riportato(String),
    /// Due elementi con lo stesso nome nello stesso posto: questo ne ha preso un altro.
    Rinominato { elemento: String, nome: String },
    /// Due spostamenti avrebbero messo due cartelle una nell'altra: vale quello remoto.
    SpostamentoAnnullato(String),
    /// La sua cartella non esiste piu' da nessuna parte: ne ha un'altra, o sta in cima all'albero.
    Spostato(String),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Esito {
    /// Da salvare su questo dispositivo.
    pub locale: Foto,
    /// Da pubblicare, se diversa da quella scaricata.
    pub remoto: Foto,
    pub aperti: Aperti,
    pub conflitti: Vec<Conflitto>,
    pub avvisi: Vec<Avviso>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum Scelta {
    Locale,
    Remoto,
}

fn punto(elemento: &str, campo: Option<&str>) -> Punto {
    Punto {
        elemento: elemento.to_owned(),
        campo: campo.map(str::to_owned),
    }
}

fn in_json(c: Option<&Campi>) -> Option<Value> {
    c.map(|c| Value::Object(c.clone().into_iter().collect()))
}

fn metti<T>(m: &mut BTreeMap<String, T>, k: &str, v: Option<T>) {
    match v {
        Some(v) => m.insert(k.to_owned(), v),
        None => m.remove(k),
    };
}

fn fuori(c: Option<&Campi>) -> Option<CampoFuori> {
    serde_json::from_value(c?.get(FUORI)?.clone()).ok()
}

/// Vero se il tipo ammette i passi dopo il login, o se passi non ce ne sono.
fn passi_ammessi(c: &Campi) -> bool {
    let tipo = c.get(TIPO).and_then(|t| serde_json::from_value(t.clone()).ok());
    !c.contains_key(PASSI) || matches!(tipo, Some(Tipo::Cartella | Tipo::Sessione(osf_core::Protocollo::Ssh)))
}

struct Unione<'a> {
    base: &'a Base,
    locale: Foto,
    remoto: Foto,
    aperti: Aperti,
}

impl Unione<'_> {
    /// Chi aspettava `p`, se intanto non l'ha cambiato: riceve il valore dell'altro, e [`Unione::trattieni`] decide di nuovo.
    fn rilascia(&self, p: &Punto, l: &Option<Value>, r: &Option<Value>) -> Option<Scelta> {
        let t = self.base.aperti.get(p)?.as_ref()?;
        let suo = if t.lato == Scelta::Locale { l } else { r };
        (*suo == t.valore).then_some(t.lato)
    }

    fn elemento(&mut self, k: &str, l: Option<&Campi>, r: Option<&Campi>) {
        let b = self.base.foto.0.get(k);
        let (nuovo_l, nuovo_r) = match (l, r) {
            (Some(l), Some(r)) if vivo(l) && vivo(r) => {
                let (l, r) = self.campi(k, b.filter(|b| vivo(b)), l, r);
                (Some(l), Some(r))
            }
            _ => {
                let p = punto(k, None);
                let aperto = self.base.aperti.contains_key(&p);
                let rilasciato = self.rilascia(&p, &in_json(l), &in_json(r));
                if rilasciato == Some(Scelta::Locale) {
                    (r.cloned(), r.cloned())
                } else if rilasciato == Some(Scelta::Remoto) {
                    (l.cloned(), l.cloned())
                } else if l == r || !aperto && l == b {
                    (r.cloned(), r.cloned())
                } else if !aperto && r == b {
                    (l.cloned(), l.cloned())
                } else {
                    self.aperti.insert(p, None);
                    (l.cloned(), r.cloned())
                }
            }
        };
        metti(&mut self.locale.0, k, nuovo_l);
        metti(&mut self.remoto.0, k, nuovo_r);
    }

    /// Senza una versione comune (`b` assente) ogni differenza e' un conflitto: non si sa quale sia la piu' recente.
    fn campi(&mut self, k: &str, b: Option<&Campi>, l: &Campi, r: &Campi) -> (Campi, Campi) {
        let (mut nuovo_l, mut nuovo_r) = (l.clone(), r.clone());
        let nomi: BTreeSet<&String> = l.keys().chain(r.keys()).collect();
        for c in &nomi {
            let (vl, vr) = (l.get(*c), r.get(*c));
            if vl == vr {
                continue;
            }
            let p = punto(k, Some(c));
            let comune = b.filter(|_| !self.base.aperti.contains_key(&p)).map(|b| b.get(*c));
            let tolto_da_entrambi = || {
                let (l, r) = (fuori(Some(l))?, fuori(Some(r))?);
                (c.as_str() == FUORI && l.luogo == r.luogo).then_some(())
            };
            let rilasciato = self.rilascia(&p, &vl.cloned(), &vr.cloned());
            if rilasciato == Some(Scelta::Locale) {
                metti(&mut nuovo_l, c, vr.cloned());
            } else if rilasciato == Some(Scelta::Remoto) {
                metti(&mut nuovo_r, c, vl.cloned());
            } else if tolto_da_entrambi().is_some() || comune == Some(vl) && !k.starts_with("impronta:") {
                metti(&mut nuovo_l, c, vr.cloned());
            } else if comune == Some(vr) {
                metti(&mut nuovo_r, c, vl.cloned());
            } else if stessa_voce(k, vl, vr) {
                // Cambia solo il titolo, che ognuno ha letto da Dashlane: non e' una domanda.
                metti(&mut nuovo_l, c, vr.cloned());
            } else {
                self.aperti.insert(p, None);
            }
        }
        if let Some(b) = b {
            // Tolto da una parte e modificato dall'altra.
            let modificato = |da: &Campi, altro: &Campi| {
                nomi.iter()
                    .any(|c| c.as_str() != FUORI && da.get(*c) != b.get(*c) && da.get(*c) != altro.get(*c))
            };
            let tolto = |da: &Campi| da.contains_key(FUORI) && !b.contains_key(FUORI);
            if tolto(l) && !r.contains_key(FUORI) && modificato(r, l)
                || tolto(r) && !l.contains_key(FUORI) && modificato(l, r)
            {
                self.apri(k, &[FUORI], (l, r), (&mut nuovo_l, &mut nuovo_r));
            }
        }
        if !passi_ammessi(&nuovo_l) || !passi_ammessi(&nuovo_r) {
            self.apri(k, &[TIPO, PASSI], (l, r), (&mut nuovo_l, &mut nuovo_r));
        }
        (nuovo_l, nuovo_r)
    }

    /// Ognuno torna al suo valore, e i campi restano da scegliere.
    fn apri(&mut self, k: &str, campi: &[&str], prima: (&Campi, &Campi), dopo: (&mut Campi, &mut Campi)) {
        for c in campi {
            metti(dopo.0, c, prima.0.get(*c).cloned());
            metti(dopo.1, c, prima.1.get(*c).cloned());
            self.aperti.insert(punto(k, Some(c)), None);
        }
    }

    /// Una cartella eliminata con il suo contenuto e' una scelta sola: se una voce e' in conflitto lo sono tutte.
    fn estendi_gruppi(&mut self, l: &Foto, r: &Foto) {
        let aperti: Vec<String> = self
            .aperti
            .keys()
            .filter(|p| p.campo.as_deref() == Some(FUORI))
            .map(|p| p.elemento.clone())
            .collect();
        for (questa, altra) in [(l, r), (r, l)] {
            let gruppi: BTreeSet<_> = aperti
                .iter()
                .filter(|k| fuori(altra.0.get(*k)).is_none())
                .filter_map(|k| fuori(questa.0.get(k)))
                .map(|f| (f.con, f.quando))
                .collect();
            if gruppi.is_empty() {
                continue;
            }
            for (k, c) in &questa.0 {
                let altro = altra.0.get(k).filter(|a| vivo(a) && !a.contains_key(FUORI));
                let (Some(f), Some(_)) = (fuori(Some(c)), altro) else {
                    continue;
                };
                if gruppi.contains(&(f.con, f.quando)) {
                    for (nuova, vecchia) in [(&mut self.locale, l), (&mut self.remoto, r)] {
                        let suo = vecchia.0[k].get(FUORI).cloned();
                        if let Some(campi) = nuova.0.get_mut(k) {
                            metti(campi, FUORI, suo);
                        }
                    }
                    self.aperti.insert(punto(k, Some(FUORI)), None);
                }
            }
        }
    }
}

impl Unione<'_> {
    fn lati(&mut self, lato: Scelta) -> (&mut Foto, &mut Foto) {
        match lato {
            Scelta::Locale => (&mut self.locale, &mut self.remoto),
            Scelta::Remoto => (&mut self.remoto, &mut self.locale),
        }
    }

    /// Da una parte una cartella non c'e' piu', dall'altra ha ricevuto qualcosa: l'eliminazione diventa una
    /// domanda e, finche' non c'e' risposta, chi ha eliminato non riceve le voci nuove.
    fn trattieni(&mut self, l: &Foto, r: &Foto) {
        let mut fatti = BTreeSet::new();
        loop {
            let trovato =
                [(Scelta::Locale, l, r), (Scelta::Remoto, r, l)]
                    .into_iter()
                    .find_map(|(lato, suo, altro)| {
                        let foto = if lato == Scelta::Locale {
                            &self.locale
                        } else {
                            &self.remoto
                        };
                        foto.0.iter().find_map(|(k, c)| {
                            let g = genitore(c).filter(|_| nell_albero(k, c))?;
                            let conteso = !dentro(foto, &g) && !dentro(suo, &g) && dentro(altro, &g);
                            (conteso && !fatti.contains(&(lato as u8, k.clone())))
                                .then(|| (lato, suo, altro, k.clone(), g))
                        })
                    });
            let Some((lato, suo, altro, k, g)) = trovato else { break };
            fatti.insert((lato as u8, k.clone()));
            self.riapri_eliminazione(lato, suo, altro, &g);
            let prima = suo.0.get(&k).filter(|c| vivo(c));
            let (questa, _) = self.lati(lato);
            let mut punti = Vec::new();
            match (prima, questa.0.get_mut(&k)) {
                (Some(prima), Some(adesso)) => {
                    for c in [GENITORE, FUORI] {
                        if adesso.get(c) != prima.get(c) {
                            metti(adesso, c, prima.get(c).cloned());
                            punti.push((punto(&k, Some(c)), prima.get(c).cloned()));
                        }
                    }
                }
                _ => {
                    metti(&mut questa.0, &k, suo.0.get(&k).cloned());
                    punti.push((punto(&k, None), in_json(suo.0.get(&k))));
                }
            }
            for (p, valore) in punti {
                self.aperti.insert(p, Some(Trattenuto { lato, valore }));
            }
        }
    }

    /// Ognuno torna ad avere la cartella `g` com'era, con le cartelle che la contengono e cio' che era stato
    /// tolto insieme.
    fn riapri_eliminazione(&mut self, lato: Scelta, suo: &Foto, altro: &Foto, g: &str) {
        let ramo = altro.0.iter().filter(|(k, c)| {
            let in_ramo = *k == g || antenati(altro, k).any(|a| a == g) || antenati(altro, g).any(|a| a == **k);
            in_ramo && nell_albero(k, c) && !dentro(suo, k)
        });
        for (k, c) in ramo {
            let p = if suo.0.get(k).is_some_and(vivo) {
                punto(k, Some(FUORI))
            } else {
                punto(k, None)
            };
            // Cio' che era gia' trattenuto o aggiunto dall'altra parte segue le sue regole.
            let aspettava = self.base.aperti.get(&p).is_some_and(Option::is_some);
            if self.aperti.contains_key(&p) || aspettava || !self.base.foto.0.contains_key(k) {
                continue;
            }
            let (questa, altra) = self.lati(lato);
            if p.campo.is_some() {
                for (nuova, vecchia) in [(questa, suo), (altra, altro)] {
                    if let Some(campi) = nuova.0.get_mut(k) {
                        metti(campi, FUORI, vecchia.0[k].get(FUORI).cloned());
                    }
                }
            } else {
                metti(&mut questa.0, k, suo.0.get(k).cloned());
                metti(&mut altra.0, k, Some(c.clone()));
            }
            self.aperti.insert(p, None);
        }
    }
}

fn genitore(c: &Campi) -> Option<String> {
    testo(c, GENITORE).map(|g| format!("nodo:{g}"))
}

fn dentro(f: &Foto, k: &str) -> bool {
    f.0.get(k).is_some_and(|c| nell_albero(k, c))
}

/// Dal genitore in su. Una foto letta da un dispositivo non ha cicli.
fn antenati<'a>(f: &'a Foto, k: &str) -> impl Iterator<Item = String> + 'a {
    let sopra = |k: &String| f.0.get(k).and_then(genitore);
    std::iter::successors(sopra(&k.to_owned()), sopra)
}

fn testo<'a>(c: &'a Campi, campo: &str) -> Option<&'a str> {
    c.get(campo).and_then(Value::as_str)
}

fn nell_albero(k: &str, c: &Campi) -> bool {
    k.starts_with("nodo:") && vivo(c) && !c.contains_key(FUORI)
}

/// Rende valida una foto unita campo per campo. `scaricata` e' la versione remota di partenza.
fn ripara(f: &mut Foto, scaricata: &Foto, fonti: &[&Foto], avvisi: &mut Vec<Avviso>) -> Result<(), ErroreSincronia> {
    // Ogni giro riporta una cartella o annulla uno spostamento, quindi finisce.
    for _ in 0..=2 * f.0.len() + scaricata.0.len() {
        if !riporta_cartella(f, scaricata, fonti, avvisi)? && !annulla_ciclo(f, scaricata, avvisi) {
            riporta_rimandi(f, fonti, avvisi)?;
            sistema_gruppi(f)?;
            libera_nomi(f, scaricata, avvisi);
            return Ok(());
        }
    }
    Err(incoerente("cartelle non ricostruibili"))
}

/// Prende da una delle versioni un elemento che qui manca.
fn recupera(f: &mut Foto, k: &str, fonti: &[&Foto], avvisi: &mut Vec<Avviso>) -> Result<(), ErroreSincronia> {
    let trovato = fonti.iter().filter_map(|v| v.0.get(k)).find(|c| vivo(c));
    let campi = trovato.ok_or_else(|| incoerente(format!("manca {k}")))?;
    f.0.insert(k.to_owned(), campi.clone());
    avvisi.push(Avviso::Riportato(k.to_owned()));
    Ok(())
}

/// Un nodo dell'albero sta in una cartella tolta: la cartella torna, con cio' che era stato tolto insieme.
fn riporta_cartella(
    f: &mut Foto,
    scaricata: &Foto,
    fonti: &[&Foto],
    avvisi: &mut Vec<Avviso>,
) -> Result<bool, ErroreSincronia> {
    let genitori = f.0.iter().filter(|(k, c)| nell_albero(k, c));
    let mancante = genitori
        .filter_map(|(_, c)| testo(c, GENITORE))
        .map(|g| format!("nodo:{g}"))
        .find(|g| !f.0.get(g).is_some_and(|c| nell_albero(g, c)));
    let Some(g) = mancante else { return Ok(false) };
    if !f.0.get(&g).is_some_and(vivo) {
        if !fonti.iter().any(|v| v.0.get(&g).is_some_and(vivo)) {
            lascia_cartella(f, scaricata, &g, avvisi);
            return Ok(true);
        }
        recupera(f, &g, fonti, avvisi)?;
    }
    if let Some(tolta) = fuori(f.0.get(&g)) {
        for (k, c) in &mut f.0 {
            if fuori(Some(c)).is_some_and(|x| (x.con, x.quando) == (tolta.con.clone(), tolta.quando)) {
                c.remove(FUORI);
                avvisi.push(Avviso::Riportato(k.clone()));
            }
        }
    }
    Ok(true)
}

/// Una voce ripresa dal cestino puo' stare in una cartella che non esiste piu' da nessuna parte: va dove sta
/// nella versione remota, altrimenti in cima all'albero.
fn lascia_cartella(f: &mut Foto, scaricata: &Foto, cartella: &str, avvisi: &mut Vec<Avviso>) {
    for (k, c) in &mut f.0 {
        if nell_albero(k, c) && testo(c, GENITORE).is_some_and(|g| cartella.strip_prefix("nodo:") == Some(g)) {
            let remoto = scaricata.0.get(k).and_then(|s| s.get(GENITORE)).cloned();
            let altrove = remoto.filter(|g| Some(g) != c.get(GENITORE));
            metti(c, GENITORE, altrove);
            avvisi.push(Avviso::Spostato(k.clone()));
        }
    }
}

fn annulla_ciclo(f: &mut Foto, scaricata: &Foto, avvisi: &mut Vec<Avviso>) -> bool {
    let sopra = |k: &str| f.0.get(k).and_then(|c| testo(c, GENITORE)).map(|g| format!("nodo:{g}"));
    let mut buoni = BTreeSet::new();
    let mut ciclo = Vec::new();
    for k in f.0.iter().filter(|(k, c)| nell_albero(k, c)).map(|(k, _)| k) {
        let mut catena = vec![k.clone()];
        while let Some(g) = sopra(&catena[catena.len() - 1]).filter(|g| !buoni.contains(g)) {
            if let Some(i) = catena.iter().position(|x| *x == g) {
                ciclo = catena.split_off(i);
                break;
            }
            catena.push(g);
        }
        if !ciclo.is_empty() {
            break;
        }
        buoni.extend(catena);
    }
    // Nella versione remota non ci sono cicli: almeno uno di questi li' ha un altro genitore.
    for k in &ciclo {
        let prima = scaricata.0.get(k).and_then(|c| c.get(GENITORE)).cloned();
        let campi = f.0.get_mut(k).expect("appena trovato");
        if campi.get(GENITORE) != prima.as_ref() {
            metti(campi, GENITORE, prima);
            avvisi.push(Avviso::SpostamentoAnnullato(k.clone()));
        }
    }
    !ciclo.is_empty()
}

/// Profili e insiemi di Quick Commands tolti da una parte mentre l'altra li assegnava.
fn riporta_rimandi(f: &mut Foto, fonti: &[&Foto], avvisi: &mut Vec<Avviso>) -> Result<(), ErroreSincronia> {
    let usati: BTreeSet<String> = f.0.iter().flat_map(|(k, c)| rimandi(k, c)).collect();
    for k in usati.into_iter().filter(|k| !f.0.contains_key(k)).collect::<Vec<_>>() {
        // Un insieme gia' mancante in partenza resta com'e': l'app lo tratta come vuoto.
        if k.starts_with("profilo:") || fonti.iter().any(|v| v.0.contains_key(&k)) {
            recupera(f, &k, fonti, avvisi)?;
        }
    }
    Ok(())
}

/// Chi era stato tolto con una cartella che ora non e' piu' li' diventa una voce a se'.
fn sistema_gruppi(f: &mut Foto) -> Result<(), ErroreSincronia> {
    let radici: BTreeMap<String, _> =
        f.0.iter()
            .filter_map(|(k, c)| Some((k.strip_prefix("nodo:")?.to_owned(), fuori(Some(c))?)))
            .collect();
    for (id, tolto) in &radici {
        let capo = radici.get(&tolto.con);
        if capo.is_none_or(|x| x.con != tolto.con || x.luogo != tolto.luogo) {
            let campi = f.0.get_mut(&format!("nodo:{id}")).expect("appena letto");
            let solo = CampoFuori {
                con: id.clone(),
                luogo: tolto.luogo,
                percorso: tolto.percorso.clone(),
                quando: tolto.quando,
            };
            campi.insert(FUORI.into(), serde_json::to_value(solo).map_err(incoerente)?);
        }
    }
    Ok(())
}

/// Nomi uguali nello stesso posto: resta chi aveva gia' quel nome nella versione remota.
fn libera_nomi(f: &mut Foto, scaricata: &Foto, avvisi: &mut Vec<Avviso>) {
    let posto = |k: &str, c: &Campi| {
        let nome = testo(c, NOME)?;
        if nell_albero(k, c) {
            Some((testo(c, GENITORE).unwrap_or_default().to_owned(), nome.to_lowercase()))
        } else {
            // Un profilo si cerca per nome esatto.
            k.starts_with("profilo:")
                .then(|| ("profilo:".to_owned(), nome.to_owned()))
        }
    };
    let mut occupati = BTreeSet::new();
    let mut nuovi = Vec::new();
    for (k, c) in &f.0 {
        let Some(p) = posto(k, c) else { continue };
        if scaricata.0.get(k).and_then(|s| posto(k, s)).as_ref() == Some(&p) {
            occupati.insert(p);
        } else {
            nuovi.push((k.clone(), p));
        }
    }
    for (k, (dove, _)) in nuovi {
        let campi = f.0.get_mut(&k).expect("appena letto");
        let nome = testo(campi, NOME).unwrap_or_default().to_owned();
        let libero = (1..)
            .map(|n| if n == 1 { nome.clone() } else { format!("{nome} ({n})") })
            .find(|n| {
                let n = if dove == "profilo:" {
                    n.clone()
                } else {
                    n.to_lowercase()
                };
                occupati.insert((dove.clone(), n))
            })
            .expect("i numeri non finiscono");
        if libero != nome {
            campi.insert(NOME.into(), json!(libero));
            avvisi.push(Avviso::Rinominato {
                elemento: k,
                nome: libero,
            });
        }
    }
}

/// Unisce le modifiche locali e quelle remote fatte dopo `base`.
///
/// Ordine d'uso: salvare [`Esito::locale`] insieme a una [`Base`] con la foto **scaricata** e
/// [`Esito::aperti`]; pubblicare [`Esito::remoto`] se e' cambiata; a pubblicazione riuscita, sostituire
/// nella base la foto con quella pubblicata. Se la rete cade in mezzo non si perde nulla.
pub fn unisci(base: &Base, locale: &Foto, scaricata: &Foto) -> Result<Esito, ErroreSincronia> {
    let mut u = Unione {
        base,
        locale: Foto::default(),
        remoto: Foto::default(),
        aperti: Aperti::new(),
    };
    let chiavi: BTreeSet<&String> = locale.0.keys().chain(scaricata.0.keys()).collect();
    for k in chiavi {
        u.elemento(k, locale.0.get(k), scaricata.0.get(k));
    }
    u.estendi_gruppi(locale, scaricata);
    u.trattieni(locale, scaricata);
    u.estendi_gruppi(locale, scaricata);
    let Unione {
        locale: mut nuovo,
        mut remoto,
        aperti,
        ..
    } = u;
    let fonti = [scaricata, locale, &base.foto];
    let mut avvisi = Vec::new();
    ripara(&mut nuovo, scaricata, &fonti, &mut avvisi)?;
    ripara(&mut remoto, scaricata, &fonti, &mut Vec::new())?;
    avvisi.sort();
    avvisi.dedup();
    let mut esito = Esito {
        locale: nuovo,
        remoto,
        aperti,
        conflitti: Vec::new(),
        avvisi,
    };
    esito.elenca();
    Ok(esito)
}

impl Esito {
    fn valori(&self, p: &Punto) -> (Option<Value>, Option<Value>) {
        let v = |f: &Foto| {
            let c = f.0.get(&p.elemento)?;
            match &p.campo {
                Some(campo) => c.get(campo).cloned(),
                None => serde_json::to_value(c).ok(),
            }
        };
        (v(&self.locale), v(&self.remoto))
    }

    /// Cio' che le riparazioni hanno reso uguale non e' piu' in conflitto.
    fn elenca(&mut self) {
        let aperti = std::mem::take(&mut self.aperti);
        self.aperti = aperti
            .into_iter()
            .filter(|(p, _)| {
                let (l, r) = self.valori(p);
                l != r
            })
            .collect();
        let mut conflitti = Vec::new();
        let mut visti = BTreeSet::new();
        for p in self.aperti.keys() {
            if visti.contains(p) {
                continue;
            }
            let gruppo = self.gruppo(p);
            // Il capo del gruppo e' cio' che l'utente ha eliminato, non la prima voce in ordine.
            let capo = gruppo.iter().find(|x| self.capo(x, &gruppo)).unwrap_or(p).clone();
            let (locale, remoto) = self.valori(&capo);
            let altri: BTreeSet<_> = gruppo
                .iter()
                .map(|x| &x.elemento)
                .filter(|e| **e != capo.elemento)
                .collect();
            conflitti.push(Conflitto {
                locale,
                remoto,
                con_lui: altri.into_iter().cloned().collect(),
                punto: capo,
            });
            visti.extend(gruppo);
        }
        self.conflitti = conflitti;
    }

    fn tolto(&self, p: &Punto) -> Option<CampoFuori> {
        fuori(self.locale.0.get(&p.elemento)).or_else(|| fuori(self.remoto.0.get(&p.elemento)))
    }

    /// Le cartelle che lo contengono, dal lato in cui sta nell'albero.
    fn sopra(&self, p: &Punto) -> BTreeSet<String> {
        let foto = [&self.locale, &self.remoto]
            .into_iter()
            .filter(|f| dentro(f, &p.elemento));
        foto.filter_map(|f| f.0.get(&p.elemento).and_then(genitore)).collect()
    }

    fn capo(&self, p: &Punto, gruppo: &[Punto]) -> bool {
        self.aperti[p].is_none() && self.sopra(p).iter().all(|s| gruppo.iter().all(|x| x.elemento != *s))
    }

    /// Vero se i due punti aperti sono la stessa domanda.
    fn insieme(&self, a: &Punto, b: &Punto) -> bool {
        let di = |p: &Punto, campi: &[&str]| p.campo.as_deref().is_some_and(|c| campi.contains(&c));
        if a.elemento == b.elemento {
            // Un protocollo senza shell e dei passi dopo il login non possono stare insieme.
            return di(a, &[TIPO, PASSI]) && di(b, &[TIPO, PASSI])
                || self.aperti[a].is_some() && self.aperti[b].is_some();
        }
        let eliminato = |p: &Punto| p.campo.is_none() || di(p, &[FUORI]);
        let con = |p: &Punto| self.tolto(p).map(|f| (f.con, f.quando));
        let sotto = |x: &Punto, y: &Punto| {
            (eliminato(x) || self.aperti[x].is_some()) && eliminato(y) && self.sopra(x).contains(&y.elemento)
        };
        di(a, &[FUORI]) && di(b, &[FUORI]) && con(a) == con(b) || sotto(a, b) || sotto(b, a)
    }

    /// I punti aperti che si decidono insieme a `p`, lui compreso.
    fn gruppo(&self, p: &Punto) -> Vec<Punto> {
        let mut gruppo = Vec::new();
        let mut da_vedere = vec![p];
        let mut restano: BTreeSet<&Punto> = self.aperti.keys().filter(|x| *x != p).collect();
        if !self.aperti.contains_key(p) {
            return gruppo;
        }
        while let Some(x) = da_vedere.pop() {
            let vicini: Vec<&Punto> = restano.iter().copied().filter(|y| self.insieme(x, y)).collect();
            for y in vicini {
                restano.remove(y);
                da_vedere.push(y);
            }
            gruppo.push(x.clone());
        }
        gruppo.sort();
        gruppo
    }

    /// Chiude un conflitto e rifa' l'unione, perche' una scelta puo' spostare cartelle o liberare nomi. `base` e' quella
    /// salvata dopo questa unione. L'esito nuovo si salva e si pubblica come il primo. `None` se il punto non e'
    /// in attesa di una scelta. `adesso`, in secondi dal 1970, data cio' che la scelta manda nel cestino.
    pub fn scegli(&self, base: &Base, p: &Punto, scelta: Scelta, adesso: i64) -> Result<Option<Self>, ErroreSincronia> {
        let gruppo = self.gruppo(p);
        if gruppo.is_empty() {
            return Ok(None);
        }
        let mut locale = self.locale.clone();
        let mut aperti = self.aperti.clone();
        for p in &gruppo {
            let trattenuto = aperti.remove(p).flatten();
            let remoto = self.remoto.0.get(&p.elemento);
            // Vince chi ha eliminato la cartella: cio' che l'altro ci ha messo la segue nel cestino, non sparisce.
            if p.campo.is_none() && trattenuto.is_some_and(|t| t.lato == scelta) {
                let (vincente, altro) = match scelta {
                    Scelta::Locale => (&self.locale, &self.remoto),
                    Scelta::Remoto => (&self.remoto, &self.locale),
                };
                let mut campi = altro.0[&p.elemento].clone();
                let posto = nel_cestino(vincente, altro, &p.elemento, adesso);
                campi.insert(FUORI.into(), serde_json::to_value(posto).map_err(incoerente)?);
                locale.0.insert(p.elemento.clone(), campi);
                continue;
            }
            if scelta == Scelta::Locale {
                continue;
            }
            match &p.campo {
                None => metti(&mut locale.0, &p.elemento, remoto.cloned()),
                Some(c) => {
                    let v = remoto.and_then(|r| r.get(c)).cloned();
                    if let Some(l) = locale.0.get_mut(&p.elemento) {
                        metti(l, c, v);
                    }
                }
            }
        }
        let base = Base {
            foto: base.foto.clone(),
            aperti,
        };
        unisci(&base, &locale, &base.foto).map(Some)
    }
}

/// Il posto nel cestino di una voce trattenuta: con la cartella che la conteneva, se e' ancora li', altrimenti da sola.
fn nel_cestino(vincente: &Foto, altro: &Foto, k: &str, adesso: i64) -> CampoFuori {
    let nome = |k: &str| {
        altro
            .0
            .get(k)
            .and_then(|c| testo(c, NOME))
            .unwrap_or_default()
            .to_owned()
    };
    let mut nomi: Vec<String> = antenati(altro, k).map(|a| nome(&a)).collect();
    nomi.reverse();
    nomi.push(nome(k));
    let cartella = antenati(altro, k).find_map(|a| fuori(vincente.0.get(&a)));
    CampoFuori {
        percorso: nomi.join("/"),
        luogo: cartella.as_ref().map_or(Luogo::Cestino, |c| c.luogo),
        quando: cartella.as_ref().map_or(adesso, |c| c.quando),
        con: cartella.map_or_else(|| k.trim_start_matches("nodo:").to_owned(), |c| c.con),
    }
}
