//! Lettura degli insiemi di Quick Commands di Xshell 8 (`QuickButton Files\*.qbl`), in sola lettura, e delle
//! sessioni che li usano (`USERINTERFACE/QuickCommandSet`).
//!
//! Formato verificato sui nomi delle chiavi e sui codici, non sui testi: stesso INI dei `.xsh`, con `[Info]` (`Count`) e
//! `[QuickButton]` (`Button_N_Name`, `_Type`, `_Action`, `_Param`, `_Dest`). Osservati solo
//! `Type=1` (manda un testo) e `Dest=0` (scheda attiva): gli altri tipi non si importano, si segnalano.
//! La sessione rimanda a una sottocartella (`\\nome`): i suoi `.qbl` sono i gruppi, comprimibili, dello stesso insieme.

use std::collections::BTreeMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use crate::albero::{Albero, Impostazione, Modifica, Nodo, Proprieta, Protocollo, Tipo, Valore};
use crate::comandi::{Comando, Insiemi, InviaA, controlla};
use crate::dati::NOME_MAX;
use crate::xsh::{self, Documento};

const CARTELLA: &str = "QuickButton Files";
const SEZIONE: &str = "QuickButton";
const COMANDI_MAX: usize = 1000;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InsiemeLetto {
    /// Percorso relativo senza estensione, normalizzato: e' cio' a cui rimandano le sessioni.
    pub chiave: String,
    pub nome: String,
    pub comandi: Vec<Comando>,
}

#[derive(Debug, Default)]
pub struct Letti {
    pub insiemi: Vec<InsiemeLetto>,
    /// Cosa controllare a mano. Non contiene mai il testo dei comandi.
    pub note: Vec<String>,
}

/// Un insieme letto con il nome che avra' nell'app.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Proposta {
    pub chiave: String,
    pub nome: String,
    pub comandi: Vec<Comando>,
    /// C'e' gia', uguale: non si copia, ma le sessioni possono usarlo.
    pub presente: bool,
}

/// Cartella `QuickButton Files`, cercata risalendo dalla cartella delle sessioni importate.
pub fn cartella_insiemi(sorgente: &Path) -> Option<PathBuf> {
    sorgente
        .ancestors()
        .take(6)
        .map(|c| c.join(CARTELLA))
        .find(|c| c.is_dir())
}

/// Confronto come su Windows: maiuscole indifferenti, `.qbl` e barra iniziale facoltativi.
fn chiave(percorso: &str) -> String {
    let p = percorso.trim().replace('/', "\\").to_lowercase();
    let radice = format!("{}\\", CARTELLA.to_lowercase());
    let p = p.rfind(&radice).map_or(p.as_str(), |i| &p[i + radice.len()..]);
    let p = p.trim_matches('\\');
    p.strip_suffix(".qbl").unwrap_or(p).to_owned()
}

/// Legge tutti i `.qbl` sotto `radice`. Non scrive nulla.
pub fn leggi_cartella(radice: &Path) -> io::Result<Letti> {
    let mut out = Letti::default();
    let mut file = Vec::new();
    let mut coda = vec![(radice.to_path_buf(), String::new())];
    while let Some((dir, prefisso)) = coda.pop() {
        for voce in fs::read_dir(&dir)? {
            let voce = voce?;
            let nome = voce.file_name().to_string_lossy().into_owned();
            let rel = format!("{prefisso}{nome}");
            let tipo = voce.file_type()?;
            if tipo.is_dir() {
                coda.push((voce.path(), format!("{rel}\\")));
            } else if tipo.is_file() && nome.to_ascii_lowercase().ends_with(".qbl") {
                file.push((rel, voce.path()));
            }
        }
    }
    file.sort();
    for (rel, percorso) in file {
        let senza = &rel[..rel.len() - 4];
        let doc = match xsh::leggi(&fs::read(percorso)?) {
            Ok(d) => d,
            Err(e) => {
                out.note.push(format!("{senza}: {e}"));
                continue;
            }
        };
        let comandi = leggi_documento(&doc, senza, &mut out.note);
        if comandi.is_empty() {
            out.note.push(format!("{senza}: nessun comando da importare"));
            continue;
        }
        // Un file sciolto e' un insieme; quelli di una sottocartella ne formano uno solo, con il suo nome.
        let insieme = senza.rsplit_once('\\').map_or(senza, |(cartella, _)| cartella);
        let chiave = chiave(insieme);
        match out
            .insiemi
            .iter_mut()
            .find(|i| i.chiave == chiave && senza.contains('\\'))
        {
            Some(i) => i.comandi.extend(comandi),
            None => out.insiemi.push(InsiemeLetto {
                chiave,
                nome: insieme.rsplit('\\').next().unwrap_or(insieme).to_owned(),
                comandi,
            }),
        }
    }
    Ok(out)
}

fn leggi_documento(doc: &Documento, insieme: &str, note: &mut Vec<String>) -> Vec<Comando> {
    let mut out = Vec::new();
    let valore = |k: &str| doc.valore(SEZIONE, k);
    let n = match valore("Count")
        .or_else(|| doc.valore("Info", "Count"))
        .map(|c| c.trim().parse::<usize>())
    {
        Some(Ok(n)) if n <= COMANDI_MAX => n,
        None => 0,
        _ => {
            note.push(format!("{insieme}: numero di comandi non valido"));
            return out;
        }
    };
    for i in 0..n {
        let campo = |k: &str| valore(&format!("Button_{i}_{k}")).unwrap_or_default();
        let riga = i + 1;
        if campo("Type").trim() != "1" || !campo("Param").trim().is_empty() {
            note.push(format!("{insieme}, comando {riga}: non manda un testo, non importato"));
            continue;
        }
        let (testo, invio) = testo(campo("Action"));
        let nome = accorcia(campo("Name"));
        let c = Comando {
            nome: if nome.is_empty() {
                format!("Comando {riga}")
            } else {
                nome
            },
            testo,
            invia_a: InviaA::Attiva,
            invio,
            conferma: false,
        };
        if controlla(insieme, &c).is_err() {
            note.push(format!(
                "{insieme}, comando {riga}: testo vuoto o con caratteri di controllo, non importato"
            ));
            continue;
        }
        if c.testo.contains('\t') {
            // Nella shell un Tab completa il nome invece di rientrare la riga.
            note.push(format!(
                "{insieme}, comando {riga}: contiene una tabulazione, controllalo"
            ));
        }
        if campo("Dest").trim() != "0" {
            note.push(format!(
                "{insieme}, comando {riga}: destinazione da scegliere, per ora la scheda attiva"
            ));
        }
        out.push(c);
    }
    out
}

fn accorcia(nome: &str) -> String {
    let pulito: String = nome.chars().filter(|c| !c.is_control()).collect();
    pulito
        .trim()
        .chars()
        .take(NOME_MAX)
        .collect::<String>()
        .trim_end()
        .to_owned()
}

/// Toglie un livello di sequenze con la barra rovesciata; quelle che non conosce restano com'erano.
fn sciogli(t: &str) -> String {
    let mut out = String::with_capacity(t.len());
    let mut c = t.chars().peekable();
    while let Some(x) = c.next() {
        let sciolto = match (x, c.peek()) {
            ('\\', Some('r')) => Some('\r'),
            ('\\', Some('n')) => Some('\n'),
            ('\\', Some('t')) => Some('\t'),
            ('\\', Some(y @ ('\\' | '"' | '\''))) => Some(*y),
            _ => None,
        };
        if sciolto.is_some() {
            c.next();
        }
        out.push(sciolto.unwrap_or(x));
    }
    out
}

/// Il testo com'e' nel file e se finisce con Invio. I livelli sono due: quello del file (un a capo scritto nel
/// riquadro di Xshell e' `\r\n`, una barra e' `\\`) e quello di Xshell, dove l'utente scrive `\n` per Invio.
/// Nei file veri la barra e' raddoppiata solo davanti a `n`; `\\[`, `\\u`, `\\.` di uno script restano com'erano.
/// Il secondo livello tocca solo gli a capo: `\"` in uno script deve restare `\"`.
fn testo(grezzo: &str) -> (String, bool) {
    let t = sciogli(grezzo)
        .replace("\\\\", "\0")
        .replace("\\r", "\r")
        .replace("\\n", "\n")
        .replace("\\t", "\t")
        .replace('\0', "\\");
    let t = t.replace("\r\n", "\n").replace('\r', "\n");
    match t.strip_suffix('\n') {
        Some(s) => (s.to_owned(), true),
        None => (t, false),
    }
}

/// Da' a ogni insieme un nome libero. Uno uguale a quello gia' presente con lo stesso nome non si copia.
pub fn proponi(esistenti: &Insiemi, letti: &[InsiemeLetto]) -> Vec<Proposta> {
    let mut presi = esistenti.voci.clone();
    letti
        .iter()
        .map(|l| {
            let base = accorcia(&l.nome);
            let base = if base.is_empty() { "Xshell".to_owned() } else { base };
            let mut nome = base.clone();
            let mut n = 1;
            let presente = loop {
                match presi.get(&nome) {
                    None => break false,
                    Some(c) if *c == l.comandi => break true,
                    Some(_) => {
                        n += 1;
                        let coda = format!(" ({n})");
                        nome = format!(
                            "{}{coda}",
                            base.chars().take(NOME_MAX - coda.len()).collect::<String>().trim_end()
                        );
                    }
                }
            };
            presi.insert(nome.clone(), l.comandi.clone());
            Proposta {
                chiave: l.chiave.clone(),
                nome,
                comandi: l.comandi.clone(),
                presente,
            }
        })
        .collect()
}

/// Mette gli insiemi dove li usa Xshell: su una cartella se tutte le sue sessioni SSH hanno lo stesso, altrimenti
/// sulle singole sessioni. Cio' che ha gia' un valore, proprio o ereditato, non si tocca. Restituisce anche quante
/// sessioni rimandano a un insieme che non c'e'.
pub fn assegna(albero: &Albero, proposte: &[Proposta]) -> (Vec<Modifica>, usize) {
    let nomi: BTreeMap<&str, &str> = proposte.iter().map(|p| (p.chiave.as_str(), p.nome.as_str())).collect();
    let mut mancanti = 0;
    let mut voluti: BTreeMap<&str, Option<&str>> = BTreeMap::new();
    for n in albero.nodi().filter(|n| n.tipo == Tipo::Sessione(Protocollo::Ssh)) {
        let rimando = chiave(n.di_xshell("USERINTERFACE", "QuickCommandSet"));
        let nome = nomi
            .get(rimando.as_str())
            .or_else(|| nomi.get(rimando.rsplit_once('\\')?.0))
            .copied();
        if nome.is_none() && !rimando.is_empty() {
            mancanti += 1;
        }
        let libera = albero
            .risolvi(&n.id, Proprieta::QuickCommands)
            .is_ok_and(|r| r.origine == crate::Origine::Predefinito);
        voluti.insert(&n.id, nome.filter(|_| libera));
    }
    let mut out = Vec::new();
    let mut coda: Vec<&Nodo> = albero.nodi().filter(|n| n.genitore.is_none()).collect();
    while let Some(n) = coda.pop() {
        let sotto = albero.discendenti(&n.id);
        let mut insiemi = sotto.iter().chain([&n]).filter_map(|s| voluti.get(s.id.as_str()));
        let Some(Some(nome)) = insiemi.next() else {
            coda.extend(sotto.iter().filter(|s| s.genitore.as_ref() == Some(&n.id)));
            continue;
        };
        if insiemi.all(|i| *i == Some(nome)) && sotto.iter().all(|s| s.impostazione(Proprieta::QuickCommands).eredita())
        {
            out.push(Modifica::Imposta {
                nodo: n.id.clone(),
                proprieta: Proprieta::QuickCommands,
                impostazione: Impostazione::Fissa(Valore::Testo((*nome).to_owned())),
            });
        } else {
            coda.extend(sotto.iter().filter(|s| s.genitore.as_ref() == Some(&n.id)));
        }
    }
    (out, mancanti)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_capo_e_barre() {
        for (file, atteso, invio) in [
            (r"df -h\\n", "df -h", true),
            (r"df -h\n", "df -h", true),
            (r"df -h\\r\\n", "df -h", true),
            (r"a\\nb", "a\nb", false),
            (r"a\\rb\\r", "a\nb", true),
            ("uptime", "uptime", false),
            (r#"if a\r\n  echo \"b\"\r\n\r\nfi\\n"#, "if a\n  echo \"b\"\n\nfi", true),
            (
                r"PS1='\[\033[1m\]\u@\h:\w'\r\ns/\./\//\\n",
                "PS1='\\[\\033[1m\\]\\u@\\h:\\w'\ns/\\./\\//",
                true,
            ),
            (r"C:\\\\new\\n", r"C:\new", true),
            (r"grep '\\.log'\\n", r"grep '\.log'", true),
        ] {
            assert_eq!(testo(file), (atteso.to_owned(), invio), "{file}");
        }
    }

    #[test]
    fn rimandi_delle_sessioni() {
        for r in [
            r"\Lab\Linux",
            r"lab\linux.qbl",
            r"C:\Dati\QuickButton Files\Lab\Linux.qbl",
            "Lab/Linux",
        ] {
            assert_eq!(chiave(r), r"lab\linux", "{r}");
        }
        assert_eq!(chiave(""), "");
    }
}
