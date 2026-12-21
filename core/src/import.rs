//! Importazione in sola lettura di una cartella `Sessions` di Xshell 8.
//!
//! Xshell non eredita tra cartelle: porta, profilo e timeout sono ripetuti in
//! ogni `.xsh`. L'import li legge come valori locali, poi promuove sulla
//! cartella di primo livello il valore piu' frequente e lascia locale solo cio'
//! che differisce. Dopo la promozione verifica che ogni sessione risolva
//! esattamente il valore letto dal file: nessuna perdita silenziosa.

use std::collections::BTreeMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use crate::albero::{Albero, Errore, Id, Impostazione, Modifica, Nodo, Proprieta, Protocollo, Valore};
use crate::xsh::{self, Documento};

/// Sezioni presenti nei file Xshell 8 reali (verificate sui nomi, non sui valori).
const SEZIONI_NOTE: &[&str] = &[
    "SessionInfo",
    "CONNECTION",
    "CONNECTION:SSH",
    "CONNECTION:AUTHENTICATION",
    "CONNECTION:PROXY",
    "CONNECTION:TELNET",
    "CONNECTION:RLOGIN",
    "CONNECTION:SERIAL",
    "CONNECTION:RDP",
    "CONNECTION:FTP",
    "CONNECTION:KEEPALIVE",
    "CONNECTION:HWCERTIFICATES",
    "TERMINAL",
    "TERMINAL:WINDOW",
    "HIGHLIGHT",
    "USERINTERFACE",
    "LOGGING",
    "TRANSFER",
    "BELL",
    "TRACE",
    "ADVANCED",
];

/// Chiavi di `CONNECTION` note. Elenco parziale: una chiave fuori elenco rende
/// la sessione "parziale" finche' non viene censita, ma resta conservata.
const CHIAVI_CONNECTION: &[&str] = &[
    "Host",
    "Port",
    "Protocol",
    "AutoReconnect",
    "AutoReconnectInterval",
    "AutoReconnectLimit",
    "IPV",
    // Censite il 2026-12-21 sull'import reale (solo nomi): aspetto, descrizione e opzioni di rete
    // senza effetto sulle proprieta' R02; restano conservate nell'originale.
    "Description",
    "CustomIcon",
    "UseCustomIcon",
    "DefaultIcon",
    "FtpPort",
    "UseNaglesAlgorithm",
    "PasteDelay",
];

const PROMUOVIBILI: [Proprieta; 3] = [Proprieta::Porta, Proprieta::Profilo, Proprieta::Timeout];

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Esito {
    Importata,
    /// Importata, con l'elenco di cio' che non e' stato interpretato.
    Parziale(Vec<String>),
    Esclusa(String),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Rapporto {
    /// Percorso relativo alla cartella importata, con `/`.
    pub file: String,
    pub esito: Esito,
}

#[derive(Debug)]
pub struct Importazione {
    pub albero: Albero,
    pub rapporto: Vec<Rapporto>,
}

#[derive(Debug)]
pub enum ErroreImport {
    Io(io::Error),
    Albero(Errore),
    /// La promozione avrebbe cambiato il valore effettivo di una sessione.
    PerditaValore {
        sessione: String,
        proprieta: Proprieta,
    },
}

impl From<io::Error> for ErroreImport {
    fn from(e: io::Error) -> Self {
        Self::Io(e)
    }
}

impl From<Errore> for ErroreImport {
    fn from(e: Errore) -> Self {
        Self::Albero(e)
    }
}

/// Identificatore stabile derivato dal percorso relativo: reimportare la stessa
/// cartella produce gli stessi id, quindi nessun duplicato.
pub fn id_stabile(tipo: &str, relativo: &str) -> Id {
    // FNV-1a a 64 bit: stabile tra versioni e piattaforme.
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in tipo.bytes().chain([0u8]).chain(relativo.bytes()) {
        h ^= u64::from(b);
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
    format!("{tipo}-{h:016x}")
}

/// Importa ricorsivamente `radice` (tipicamente la cartella `Sessions`).
/// Le cartelle di primo livello diventano radici dell'albero. Non scrive nulla.
pub fn importa_cartella(radice: &Path) -> Result<Importazione, ErroreImport> {
    let mut albero = Albero::new();
    let mut rapporto = Vec::new();
    let mut valori_letti: BTreeMap<Id, BTreeMap<Proprieta, Impostazione>> = BTreeMap::new();
    let mut radici = Vec::new();

    let mut coda: Vec<(PathBuf, Option<Id>)> = vec![(radice.to_path_buf(), None)];
    while let Some((dir, genitore)) = coda.pop() {
        let mut voci: Vec<_> = fs::read_dir(&dir)?.collect::<Result<_, _>>()?;
        voci.sort_by_key(|v| v.file_name());
        for voce in voci {
            let percorso = voce.path();
            let rel = relativo(radice, &percorso);
            let nome = voce.file_name().to_string_lossy().into_owned();
            let tipo = voce.file_type()?;
            if tipo.is_symlink() {
                rapporto.push(Rapporto {
                    file: rel,
                    esito: Esito::Esclusa("collegamento simbolico ignorato".into()),
                });
            } else if tipo.is_dir() {
                let id = id_stabile("cartella", &rel);
                albero.aggiungi(Nodo::cartella(id.clone(), nome, genitore.clone()))?;
                if genitore.is_none() {
                    radici.push(id.clone());
                }
                coda.push((percorso, Some(id)));
            } else if nome.to_ascii_lowercase().ends_with(".xsh") {
                let Some(g) = genitore.clone() else {
                    rapporto.push(Rapporto {
                        file: rel,
                        esito: Esito::Esclusa("sessione fuori da una cartella".into()),
                    });
                    continue;
                };
                let esito = importa_file(&mut albero, &percorso, &rel, &nome, g, &mut valori_letti)?;
                rapporto.push(Rapporto { file: rel, esito });
            }
        }
    }

    promuovi(&mut albero, &radici)?;
    verifica_nessuna_perdita(&albero, &valori_letti)?;
    rapporto.sort_by(|a, b| a.file.cmp(&b.file));
    Ok(Importazione { albero, rapporto })
}

fn importa_file(
    albero: &mut Albero,
    percorso: &Path,
    rel: &str,
    nome: &str,
    genitore: Id,
    valori_letti: &mut BTreeMap<Id, BTreeMap<Proprieta, Impostazione>>,
) -> Result<Esito, ErroreImport> {
    let byte = fs::read(percorso)?;
    let doc = match xsh::leggi(&byte) {
        Ok(d) => d,
        Err(e) => return Ok(Esito::Esclusa(e.to_string())),
    };
    let mut note: Vec<String> = doc
        .avvisi
        .iter()
        .map(|a| format!("riga {}: {}", a.riga, a.motivo))
        .collect();
    let protocollo = match doc.valore("CONNECTION", "Protocol") {
        Some("SSH") => Protocollo::Ssh,
        Some("RDP") => Protocollo::Rdp,
        Some(altro) => Protocollo::Altro(altro.to_string()),
        None => return Ok(Esito::Esclusa("manca CONNECTION/Protocol".into())),
    };
    for s in &doc.sezioni {
        if !SEZIONI_NOTE.contains(&s.nome.as_str()) {
            note.push(format!("sezione sconosciuta conservata: [{}]", s.nome));
        } else if s.nome == "CONNECTION" {
            for (k, _) in &s.chiavi {
                if !CHIAVI_CONNECTION.contains(&k.as_str()) {
                    note.push(format!("chiave non censita conservata: CONNECTION/{k}"));
                }
            }
        }
    }
    let (proprieta, errori_valori) = estrai_proprieta(&doc, &protocollo);
    note.extend(errori_valori);

    let stem = nome.rsplit_once('.').map_or(nome, |(s, _)| s);
    let id = id_stabile("sessione", rel);
    let mut nodo = Nodo::sessione(id.clone(), stem, Some(genitore), protocollo);
    nodo.proprieta = proprieta.clone();
    nodo.originale = doc.sezioni;
    albero.aggiungi(nodo)?;
    valori_letti.insert(id, proprieta);
    Ok(if note.is_empty() {
        Esito::Importata
    } else {
        Esito::Parziale(note)
    })
}

/// Mappatura R02 decisa il 2026-12-21:
/// porta = CONNECTION/Port, profilo = CONNECTION:AUTHENTICATION/AuthProfile,
/// timeout = CONNECTION:KEEPALIVE/SendKeepAliveInterval. Il gateway non esiste in Xshell.
fn estrai_proprieta(doc: &Documento, protocollo: &Protocollo) -> (BTreeMap<Proprieta, Impostazione>, Vec<String>) {
    let mut out = BTreeMap::new();
    let mut errori = Vec::new();

    let porta = match doc.valore("CONNECTION", "Port").map(str::parse::<i64>) {
        Some(Ok(p)) if (1..=65535).contains(&p) => Some(p),
        Some(_) => {
            errori.push("CONNECTION/Port non valida: uso il predefinito".into());
            None
        }
        None => None,
    };
    let predefinita = match protocollo {
        Protocollo::Ssh => Some(22),
        Protocollo::Rdp => Some(3389),
        Protocollo::Altro(_) => None,
    };
    if let Some(p) = porta.or(predefinita) {
        out.insert(Proprieta::Porta, Impostazione::Fissa(Valore::Intero(p)));
    }

    let profilo = match (
        doc.valore("CONNECTION:AUTHENTICATION", "UseAuthProfile"),
        doc.valore("CONNECTION:AUTHENTICATION", "AuthProfile"),
    ) {
        (Some("1"), Some(nome)) if !nome.is_empty() => Impostazione::Fissa(Valore::Testo(nome.to_string())),
        _ => Impostazione::Disattiva,
    };
    out.insert(Proprieta::Profilo, profilo);

    let timeout = match (
        doc.valore("CONNECTION:KEEPALIVE", "SendKeepAlive"),
        doc.valore("CONNECTION:KEEPALIVE", "SendKeepAliveInterval"),
    ) {
        (Some("1"), Some(v)) => match v.parse::<i64>() {
            Ok(t) if t > 0 => Impostazione::Fissa(Valore::Intero(t)),
            _ => {
                errori.push("CONNECTION:KEEPALIVE/SendKeepAliveInterval non valido: keepalive disattivato".into());
                Impostazione::Disattiva
            }
        },
        _ => Impostazione::Disattiva,
    };
    out.insert(Proprieta::Timeout, timeout);
    (out, errori)
}

/// Sposta sulla radice il valore piu' frequente tra le sessioni sottostanti.
fn promuovi(albero: &mut Albero, radici: &[Id]) -> Result<(), ErroreImport> {
    for radice in radici {
        let sessioni: Vec<Nodo> = albero
            .discendenti(radice)
            .into_iter()
            .filter(|n| matches!(n.tipo, crate::Tipo::Sessione(_)))
            .cloned()
            .collect();
        let mut modifiche = Vec::new();
        for p in PROMUOVIBILI {
            // Conteggio stabile: a parita', vince il valore incontrato per primo in ordine di id.
            let mut conti: Vec<(Impostazione, usize)> = Vec::new();
            for s in &sessioni {
                let imp = s.impostazione(p);
                if *imp == Impostazione::Eredita {
                    continue;
                }
                match conti.iter_mut().find(|(v, _)| v == imp) {
                    Some((_, c)) => *c += 1,
                    None => conti.push((imp.clone(), 1)),
                }
            }
            let Some((vincente, _)) = conti.iter().fold(None::<&(Impostazione, usize)>, |m, x| match m {
                Some(b) if b.1 >= x.1 => Some(b),
                _ => Some(x),
            }) else {
                continue;
            };
            modifiche.push(Modifica::Imposta {
                nodo: radice.clone(),
                proprieta: p,
                impostazione: vincente.clone(),
            });
            for s in sessioni.iter().filter(|s| s.impostazione(p) == vincente) {
                modifiche.push(Modifica::Imposta {
                    nodo: s.id.clone(),
                    proprieta: p,
                    impostazione: Impostazione::Eredita,
                });
            }
        }
        albero.applica(&modifiche)?;
    }
    Ok(())
}

fn verifica_nessuna_perdita(
    albero: &Albero,
    valori_letti: &BTreeMap<Id, BTreeMap<Proprieta, Impostazione>>,
) -> Result<(), ErroreImport> {
    for (id, props) in valori_letti {
        for (p, imp) in props {
            let atteso = match imp {
                Impostazione::Fissa(v) => Some(v.clone()),
                _ => None,
            };
            if albero.risolvi(id, *p)?.valore != atteso {
                return Err(ErroreImport::PerditaValore {
                    sessione: albero.percorso(id)?,
                    proprieta: *p,
                });
            }
        }
    }
    Ok(())
}

fn relativo(radice: &Path, p: &Path) -> String {
    p.strip_prefix(radice)
        .unwrap_or(p)
        .components()
        .map(|c| c.as_os_str().to_string_lossy())
        .collect::<Vec<_>>()
        .join("/")
}

/// Importa un singolo file `.xsh` sotto una cartella esistente dell'albero.
pub fn importa_file_singolo(albero: &mut Albero, file: &Path, cartella: &Id) -> Result<Esito, ErroreImport> {
    let nome = file
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();
    let rel = format!("{}/{}", albero.percorso(cartella)?, nome);
    let mut letti = BTreeMap::new();
    importa_file(albero, file, &rel, &nome, cartella.clone(), &mut letti)
}
