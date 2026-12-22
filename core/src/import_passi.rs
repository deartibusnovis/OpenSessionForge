//! Lettura dei Login Prompts di Xshell (`ExpectSend_*`) come passi dopo il login (R10).
//!
//! Separata dall'importazione dell'albero: legge i file in sola lettura e restituisce proposte da
//! mostrare in anteprima, valide anche per sessioni gia' importate (gli identificatori derivano
//! dal percorso). Le risposte nascoste non vengono decifrate ne' riportate: diventano segreti da
//! compilare. Cio' che non si interpreta per intero non viene importato a meta', ma segnalato.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io;
use std::path::Path;

use crate::albero::{Albero, Errore, Id, Impostazione, Modifica, Nodo, Protocollo, Tipo};
use crate::import::id_stabile;
use crate::passi::{Fonte, Invio, ListaPassi, PASSI_MASSIMI, Passo, TIMEOUT_PREDEFINITO};
use crate::profili::utente_cifrato;
use crate::xsh::{self, Documento};

const SEZIONE: &str = "CONNECTION:AUTHENTICATION";

/// Login Prompts di una sessione.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PassiLetti {
    /// Identificatore della sessione nell'albero.
    pub sessione: Id,
    /// Percorso del file, relativo alla cartella letta.
    pub file: String,
    /// `None` se i Login Prompts sono spenti, assenti o non interpretabili (vedi `note`).
    pub lista: Option<ListaPassi>,
    /// Cosa controllare a mano. Non contiene mai i valori delle risposte.
    pub note: Vec<String>,
}

/// Proposta di mettere una lista su una cartella, cosi' i segreti si compilano una volta sola.
/// Decide l'utente: due risposte nascoste possono essere diverse anche se le liste sembrano uguali.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Gruppo {
    pub cartella: Id,
    /// Sessioni sotto la cartella che hanno questa lista.
    pub sessioni: Vec<Id>,
    pub lista: ListaPassi,
}

/// Legge tutti i `.xsh` sotto `radice` (la cartella `Sessions`). Non scrive nulla.
pub fn leggi_cartella(radice: &Path) -> io::Result<Vec<PassiLetti>> {
    let mut out = Vec::new();
    let mut coda = vec![(radice.to_path_buf(), String::new())];
    while let Some((dir, prefisso)) = coda.pop() {
        for voce in fs::read_dir(&dir)? {
            let voce = voce?;
            let nome = voce.file_name().to_string_lossy().into_owned();
            let rel = format!("{prefisso}{nome}");
            let tipo = voce.file_type()?;
            if tipo.is_dir() {
                coda.push((voce.path(), format!("{rel}/")));
            } else if tipo.is_file() && nome.to_ascii_lowercase().ends_with(".xsh") {
                let (lista, note) = match xsh::leggi(&fs::read(voce.path())?) {
                    Ok(doc) => leggi_documento(&doc, &rel),
                    Err(e) => (None, vec![e.to_string()]),
                };
                out.push(PassiLetti {
                    sessione: id_stabile("sessione", &rel),
                    file: rel,
                    lista,
                    note,
                });
            }
        }
    }
    out.sort_by(|a, b| a.file.cmp(&b.file));
    Ok(out)
}

fn leggi_documento(doc: &Documento, rel: &str) -> (Option<ListaPassi>, Vec<String>) {
    let valore = |k: &str| doc.valore(SEZIONE, k);
    if doc.valore("CONNECTION", "Protocol") != Some("SSH") || valore("UseExpectSend") != Some("1") {
        return (None, Vec::new());
    }
    let scarta = |motivo: String| (None, vec![format!("Login Prompts non importati: {motivo}")]);
    let n = match valore("ExpectSend_Count").map(str::parse::<usize>) {
        Some(Ok(0)) | None => return (None, Vec::new()),
        Some(Ok(n)) if n <= PASSI_MASSIMI => n,
        Some(Ok(_)) => return scarta(format!("piu' di {PASSI_MASSIMI} righe")),
        Some(Err(_)) => return scarta("ExpectSend_Count non valido".into()),
    };
    let mut passi = Vec::with_capacity(n);
    let mut note = Vec::new();
    for i in 0..n {
        let riga = i + 1;
        let (Some(attendi), Some(invia)) = (
            valore(&format!("ExpectSend_Expect_{i}")),
            valore(&format!("ExpectSend_Send_{i}")),
        ) else {
            return scarta(format!("riga {riga} incompleta"));
        };
        // Solo uno 0 esplicito dice che la risposta e' visibile: nel dubbio e' un segreto.
        let visibile = valore(&format!("ExpectSend_Hide_{i}")) == Some("0");
        let sospetta = parla_di_segreti(attendi) || utente_cifrato(invia);
        let invia = if visibile && !sospetta {
            Invio::Testo(invia.to_owned())
        } else if invia.is_empty() {
            // In Xshell quella riga non manda nessun segreto: se diventasse «da compilare», la
            // sessione finirebbe nel gruppo di chi una password ce l'ha e la riceverebbe anche lei.
            return scarta(format!("riga {riga}: risposta segreta vuota"));
        } else {
            note.push(if visibile {
                format!("riga {riga}: risposta visibile trattata come segreto, da compilare")
            } else {
                format!("riga {riga}: risposta nascosta, da compilare")
            });
            Invio::Segreto {
                fonte: Fonte::Passo,
                conferma: false,
            }
        };
        passi.push(Passo {
            id: id_stabile("passo", &format!("{rel}#{i}")),
            attendi: attendi.to_owned(),
            invia,
            a_capo: true,
        });
    }
    let mut lista = ListaPassi {
        passi,
        timeout: TIMEOUT_PREDEFINITO,
    };
    if let Err(e) = lista.controlla() {
        return scarta(e.to_string());
    }
    for i in lista.segreti_dopo_un_salto() {
        if let Invio::Segreto { conferma, .. } = &mut lista.passi[i].invia {
            *conferma = true;
            note.push(format!("riga {}: segreto dopo un salto, conferma accesa", i + 1));
        }
    }
    (Some(lista), note)
}

/// Vero se il testo atteso sembra una richiesta di password: la risposta va trattata da segreto.
pub fn parla_di_segreti(attendi: &str) -> bool {
    let a = attendi.to_lowercase();
    // «assword» copre sia Password sia la forma abbreviata usata per ignorare la maiuscola.
    ["assword", "passphrase", "passcode", "secret", "token", "otp"]
        .iter()
        .any(|p| a.contains(p))
}

/// Contenuto della lista senza gli identificatori, che sono diversi per ogni sessione.
fn contenuto(l: &ListaPassi) -> (Vec<(&str, &Invio, bool)>, u32) {
    let passi = l
        .passi
        .iter()
        .map(|p| (p.attendi.as_str(), &p.invia, p.a_capo))
        .collect();
    (passi, l.timeout)
}

fn stessa(a: &ListaPassi, b: &ListaPassi) -> bool {
    contenuto(a) == contenuto(b)
}

/// Copia della lista con identificatori propri della cartella.
fn per_cartella(l: &ListaPassi, cartella: &str) -> ListaPassi {
    let mut l = l.clone();
    for (i, p) in l.passi.iter_mut().enumerate() {
        p.id = id_stabile("passo", &format!("{cartella}#{i}"));
    }
    l
}

/// Liste letti di sessioni SSH presenti nell'albero.
fn liste<'a>(albero: &Albero, letti: &'a [PassiLetti]) -> BTreeMap<&'a str, &'a ListaPassi> {
    letti
        .iter()
        .filter(|l| albero.nodo(&l.sessione).is_ok_and(e_ssh))
        .filter_map(|l| Some((l.sessione.as_str(), l.lista.as_ref()?)))
        .collect()
}

fn e_ssh(n: &Nodo) -> bool {
    n.tipo == Tipo::Sessione(Protocollo::Ssh)
}

/// Vero se le sessioni stanno tutte nella stessa sottocartella: la lista va proposta li', non sopra.
fn in_una_sottocartella(albero: &Albero, cartella: &str, sessioni: &[Id]) -> bool {
    albero
        .nodi()
        .filter(|n| n.genitore.as_deref() == Some(cartella) && n.tipo == Tipo::Cartella)
        .any(|c| {
            let sotto: BTreeSet<&str> = albero.discendenti(&c.id).iter().map(|n| n.id.as_str()).collect();
            sessioni.iter().all(|s| sotto.contains(s.as_str()))
        })
}

/// Cartelle su cui conviene mettere una lista: dall'alto, la lista piu' frequente nel ramo se la
/// usano almeno due sessioni, sulla cartella piu' vicina che le contiene tutte e se non e' gia'
/// quella proposta piu' in alto.
pub fn proponi(albero: &Albero, letti: &[PassiLetti]) -> Vec<Gruppo> {
    let liste = liste(albero, letti);
    let mut out = Vec::new();
    let mut coda: Vec<(&Nodo, Option<&ListaPassi>)> = albero
        .nodi()
        .filter(|n| n.genitore.is_none() && n.tipo == Tipo::Cartella)
        .map(|n| (n, None))
        .collect();
    while let Some((cartella, mut sopra)) = coda.pop() {
        let mut gruppi: Vec<(&ListaPassi, Vec<Id>)> = Vec::new();
        for n in albero.discendenti(&cartella.id) {
            let Some(l) = liste.get(n.id.as_str()) else { continue };
            match gruppi.iter_mut().find(|(g, _)| stessa(g, l)) {
                Some((_, s)) => s.push(n.id.clone()),
                None => gruppi.push((l, vec![n.id.clone()])),
            }
        }
        // A parita' vince la lista della sessione con l'identificatore minore: esito ripetibile.
        for (_, s) in &mut gruppi {
            s.sort();
        }
        gruppi.sort_by(|a, b| b.1.len().cmp(&a.1.len()).then_with(|| a.1.cmp(&b.1)));
        if let Some((lista, sessioni)) = gruppi.into_iter().next()
            && sessioni.len() >= 2
            && !sopra.is_some_and(|s| stessa(s, lista))
            && !in_una_sottocartella(albero, &cartella.id, &sessioni)
        {
            sopra = Some(lista);
            out.push(Gruppo {
                cartella: cartella.id.clone(),
                sessioni,
                lista: per_cartella(lista, &cartella.id),
            });
        }
        coda.extend(
            albero
                .nodi()
                .filter(|n| n.genitore.as_deref() == Some(cartella.id.as_str()) && n.tipo == Tipo::Cartella)
                .map(|n| (n, sopra)),
        );
    }
    out.sort_by(|a, b| a.cartella.cmp(&b.cartella));
    out
}

/// Modifiche per importare i passi mettendo sulle cartelle solo i gruppi scelti dall'utente.
///
/// Ogni sessione letta esegue poi esattamente i propri passi: chi li ha uguali alla cartella li
/// eredita, gli altri tengono la lista propria. Una sessione SSH senza Login Prompts sotto una
/// cartella scelta viene disattivata, cosi' non riceve passi che in Xshell non aveva. Le liste
/// gia' impostate nell'app non si toccano.
pub fn modifiche(albero: &Albero, letti: &[PassiLetti], scelti: &[Gruppo]) -> Result<Vec<Modifica>, Errore> {
    let liste = liste(albero, letti);
    let mut su_cartella: BTreeMap<&str, &ListaPassi> = BTreeMap::new();
    for g in scelti {
        if albero.nodo(&g.cartella)?.passi.eredita() {
            su_cartella.insert(&g.cartella, &g.lista);
        }
    }
    let mut out: Vec<Modifica> = su_cartella
        .iter()
        .map(|(id, l)| Modifica::ImpostaPassi {
            nodo: (*id).to_owned(),
            impostazione: Impostazione::Fissa((*l).clone()),
        })
        .collect();
    let sotto: BTreeSet<&str> = su_cartella
        .keys()
        .flat_map(|c| albero.discendenti(c))
        .map(|n| n.id.as_str())
        .collect();
    for n in albero.nodi().filter(|n| e_ssh(n) && n.passi.eredita()) {
        let propria = liste.get(n.id.as_str()).copied();
        if propria.is_none() && !sotto.contains(n.id.as_str()) {
            continue;
        }
        let ereditata = ereditata(albero, n, &su_cartella)?;
        let impostazione = match (propria, &ereditata) {
            (Some(p), Some(e)) if stessa(p, e) => continue,
            (None, None) => continue,
            (Some(p), _) => Impostazione::Fissa(p.clone()),
            (None, Some(_)) => Impostazione::Disattiva,
        };
        out.push(Modifica::ImpostaPassi {
            nodo: n.id.clone(),
            impostazione,
        });
    }
    Ok(out)
}

/// Lista che la sessione erediterebbe con le cartelle scelte.
fn ereditata(
    albero: &Albero,
    n: &Nodo,
    su_cartella: &BTreeMap<&str, &ListaPassi>,
) -> Result<Option<ListaPassi>, Errore> {
    let mut genitore = n.genitore.as_deref();
    while let Some(id) = genitore {
        if let Some(l) = su_cartella.get(id) {
            return Ok(Some((*l).clone()));
        }
        let c = albero.nodo(id)?;
        match &c.passi {
            Impostazione::Fissa(l) => return Ok(Some(l.clone())),
            Impostazione::Disattiva => return Ok(None),
            Impostazione::Eredita => genitore = c.genitore.as_deref(),
        }
    }
    Ok(None)
}
