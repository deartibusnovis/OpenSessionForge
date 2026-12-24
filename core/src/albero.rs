//! Albero di cartelle e sessioni con ereditarieta' delle proprieta' (R02).
//!
//! Regole da ARCHITECTURE.md:
//! - ogni nodo ha identificatore stabile, genitore e revisione; niente cicli ne' orfani;
//! - ogni proprieta' eredita, fissa un valore o disattiva esplicitamente;
//! - si cerca il primo valore esplicito dal nodo alla radice, poi il predefinito,
//!   restituendo valore e origine;
//! - prima di una modifica si calcolano le variazioni per ogni discendente,
//!   poi si applica tutto in un'unica transazione.

use std::collections::{BTreeMap, BTreeSet};
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::cestino::Tolto;
use crate::dati::{self, Campo, DatiPropri};
use crate::passi::{ErrorePassi, ListaPassi};
use crate::xsh::Sezione;

/// Identificatore stabile di un nodo.
pub type Id = String;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub enum Proprieta {
    Porta,
    Profilo,
    Timeout,
    /// RD Gateway: vale solo per le sessioni RDP (e si imposta sulle cartelle).
    Gateway,
    /// Suffisso DNS aggiunto ai nomi host corti (senza punto), tipicamente impostato su una
    /// cartella: Xshell non lo salva, lo prende dalla configurazione di rete del PC.
    SuffissoDns,
    /// Appunti condivisi con il desktop remoto, solo RDP: [`APPUNTI_DUE_VERSI`] o
    /// [`APPUNTI_VERSO_SERVER`]. Disattivata = niente appunti condivisi.
    Appunti,
    /// Colore con cui riconoscere le schede della sessione (R13): uno dei nomi in [`dati::COLORI`].
    Colore,
    /// Gruppo in cui stanno le schede della sessione (R13).
    Gruppo,
    /// Area di lavoro in cui si aprono le schede della sessione (R13).
    Area,
    /// Minuti senza tastiera ne' mouse dopo cui la sessione si blocca (R15).
    BloccoInattivita,
    /// Cosa puo' fare un agente AI nelle finestre della sessione (R17), solo SSH: [`AI_SOLA_LETTURA`] o
    /// [`AI_APERTURA`].
    /// Disattivata = mai, nemmeno con il consenso globale.
    AccessoAi,
    /// Se la sessione si puo' collegare: [`STATO_ATTIVO`], che vale anche dentro una cartella disattivata, o
    /// [`STATO_DISATTIVATO`]. Senza valore e' attiva.
    Stato,
    /// Nome dell'insieme di Quick Commands (R07) mostrato nella barra, solo SSH.
    QuickCommands,
}

pub const STATO_ATTIVO: &str = "attivo";
pub const STATO_DISATTIVATO: &str = "disattivato";

pub const AI_SOLA_LETTURA: &str = "sola lettura";
/// Come la sola lettura, e un agente puo' anche aprire la sessione da se'.
pub const AI_APERTURA: &str = "può aprirle";
pub const APPUNTI_DUE_VERSI: &str = "due versi";
pub const APPUNTI_VERSO_SERVER: &str = "solo dal PC al server";

/// Tempi a scelta per il blocco per inattivita', in minuti. «Mai» e' [`Impostazione::Disattiva`].
pub const MINUTI_BLOCCO: [i64; 3] = [1, 5, 15];

impl Proprieta {
    pub const TUTTE: [Proprieta; 13] = [
        Self::Porta,
        Self::Profilo,
        Self::Timeout,
        Self::Gateway,
        Self::SuffissoDns,
        Self::Appunti,
        Self::Colore,
        Self::Gruppo,
        Self::Area,
        Self::BloccoInattivita,
        Self::AccessoAi,
        Self::Stato,
        Self::QuickCommands,
    ];

    pub fn applicabile(self, tipo: &Tipo) -> bool {
        match (self, tipo) {
            (Self::Gateway | Self::Appunti, Tipo::Sessione(p)) => *p == Protocollo::Rdp,
            (Self::AccessoAi | Self::QuickCommands, Tipo::Sessione(p)) => *p == Protocollo::Ssh,
            _ => true,
        }
    }

    fn predefinito(self, tipo: &Tipo) -> Option<Valore> {
        match (self, tipo) {
            (Self::Porta, Tipo::Sessione(p)) => p.porta().map(Valore::Intero),
            (Self::Appunti, Tipo::Sessione(Protocollo::Rdp)) => Some(Valore::Testo(APPUNTI_DUE_VERSI.into())),
            _ => None,
        }
    }
}

/// Nome host da usare per la connessione: a un nome corto (senza punti, non un indirizzo IP)
/// si aggiunge il suffisso DNS, se presente.
pub fn host_completo(host: &str, suffisso: Option<&str>) -> String {
    let host = host.trim();
    let suffisso = suffisso.map(|s| s.trim().trim_matches('.')).unwrap_or_default();
    if host.is_empty() || suffisso.is_empty() || host.contains('.') || host.contains(':') {
        return host.to_owned();
    }
    format!("{host}.{suffisso}")
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub enum Valore {
    Intero(i64),
    Testo(String),
}

/// Impostazione locale di una proprieta' su un nodo.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash, Default, Serialize, Deserialize)]
pub enum Impostazione<T = Valore> {
    #[default]
    Eredita,
    Fissa(T),
    /// Disattivazione esplicita: ferma la ricerca e non restituisce valori.
    Disattiva,
}

impl<T> Impostazione<T> {
    pub fn eredita(&self) -> bool {
        matches!(self, Self::Eredita)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub enum Protocollo {
    Ssh,
    Rdp,
    /// File su una connessione SSH: stessa porta, stessi profili e stessa approvazione degli host.
    Sftp,
    Altro(String),
}

impl Protocollo {
    /// Dal nome usato da Xshell e dall'app: "SSH", "RDP", "SFTP" o altro.
    pub fn da_nome(nome: &str) -> Self {
        match nome {
            "SSH" => Self::Ssh,
            "RDP" => Self::Rdp,
            "SFTP" => Self::Sftp,
            altro => Self::Altro(altro.to_owned()),
        }
    }

    pub fn nome(&self) -> &str {
        match self {
            Self::Ssh => "SSH",
            Self::Rdp => "RDP",
            Self::Sftp => "SFTP",
            Self::Altro(a) => a,
        }
    }

    /// Porta standard, se il protocollo e' tra quelli supportati.
    pub fn porta(&self) -> Option<i64> {
        match self {
            Self::Ssh | Self::Sftp => Some(22),
            Self::Rdp => Some(3389),
            Self::Altro(_) => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum Tipo {
    Cartella,
    Sessione(Protocollo),
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Nodo {
    pub id: Id,
    pub nome: String,
    pub genitore: Option<Id>,
    pub tipo: Tipo,
    pub revisione: u64,
    /// Solo le proprieta' non ereditate.
    pub proprieta: BTreeMap<Proprieta, Impostazione>,
    /// Passi dopo il login (R10), ereditabili come le altre proprieta'. La lista propria sostituisce
    /// per intero quella ereditata. Fuori da `proprieta` perche' il valore ha un altro tipo.
    #[serde(default, skip_serializing_if = "Impostazione::eredita")]
    pub passi: Impostazione<ListaPassi>,
    /// Host, utente e descrizione scritti nell'app, al posto di quelli importati.
    #[serde(default, skip_serializing_if = "DatiPropri::vuoti")]
    pub propri: DatiPropri,
    /// Contenuto originale del file sorgente, conservato integralmente.
    pub originale: Vec<Sezione>,
}

impl Nodo {
    pub fn cartella(id: impl Into<Id>, nome: impl Into<String>, genitore: Option<Id>) -> Self {
        Self::nuovo(id.into(), nome.into(), genitore, Tipo::Cartella)
    }

    pub fn sessione(id: impl Into<Id>, nome: impl Into<String>, genitore: Option<Id>, p: Protocollo) -> Self {
        Self::nuovo(id.into(), nome.into(), genitore, Tipo::Sessione(p))
    }

    fn nuovo(id: Id, nome: String, genitore: Option<Id>, tipo: Tipo) -> Self {
        Self {
            id,
            nome,
            genitore,
            tipo,
            revisione: 1,
            proprieta: BTreeMap::new(),
            passi: Impostazione::Eredita,
            propri: DatiPropri::default(),
            originale: Vec::new(),
        }
    }

    pub fn impostazione(&self, p: Proprieta) -> &Impostazione {
        static EREDITA: Impostazione = Impostazione::Eredita;
        self.proprieta.get(&p).unwrap_or(&EREDITA)
    }
}

/// Da dove arriva un valore risolto.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum Origine {
    /// Primo nodo, risalendo verso la radice, con impostazione esplicita.
    Nodo(Id),
    Predefinito,
    NonApplicabile,
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Risolto<T = Valore> {
    pub valore: Option<T>,
    pub origine: Origine,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Errore {
    NodoInesistente(Id),
    IdDuplicato(Id),
    GenitoreNonCartella(Id),
    Ciclo {
        nodo: Id,
        destinazione: Id,
    },
    NonApplicabile {
        nodo: Id,
        proprieta: Proprieta,
    },
    RadiceNonSpostabile(Id),
    PassiNonApplicabili(Id),
    PassiNonValidi {
        nodo: Id,
        errore: ErrorePassi,
    },
    /// Due nodi hanno un passo con lo stesso identificatore: condividerebbero il segreto.
    PassoDuplicato(String),
    /// Valore rifiutato, con il motivo da mostrare all'utente.
    NonValido(String),
}

impl fmt::Display for Errore {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{self:?}")
    }
}

impl std::error::Error for Errore {}

/// Una modifica richiesta dall'utente.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Modifica {
    Imposta {
        nodo: Id,
        proprieta: Proprieta,
        impostazione: Impostazione,
    },
    ImpostaPassi {
        nodo: Id,
        impostazione: Impostazione<ListaPassi>,
    },
    Sposta {
        nodo: Id,
        destinazione: Id,
    },
    Rinomina {
        nodo: Id,
        nome: String,
    },
    CambiaProtocollo {
        nodo: Id,
        protocollo: Protocollo,
    },
    /// `None` = torna al valore importato.
    ImpostaDato {
        nodo: Id,
        campo: Campo,
        valore: Option<String>,
    },
}

/// Fin dove propagare una proprieta' impostata su una cartella. Chi non ha un valore proprio la
/// eredita gia': propagare vuol dire togliere i valori propri sotto, cosi' tornano a ereditare.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Portata {
    /// Solo la cartella: i valori propri sotto restano.
    Cartella,
    /// Tutte le sottocartelle, a ogni livello, ma non le sessioni.
    Sottocartelle,
    /// Le sessioni direttamente nella cartella.
    Sessioni,
    /// Sottocartelle e sessioni di tutto il ramo.
    Ramo,
}

impl Portata {
    /// Vero se il discendente `n` di `cartella` rientra nella portata.
    fn comprende(self, cartella: &str, n: &Nodo) -> bool {
        match self {
            Portata::Cartella => false,
            Portata::Sottocartelle => n.tipo == Tipo::Cartella,
            Portata::Sessioni => n.tipo != Tipo::Cartella && n.genitore.as_deref() == Some(cartella),
            Portata::Ramo => true,
        }
    }
}

/// Effetto di una modifica su un nodo, mostrato in anteprima prima di applicarla.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub enum Variazione {
    /// Il percorso (identita' visibile) del nodo cambia.
    Identita { nodo: Id, prima: String, dopo: String },
    /// Il nodo spostato cambia cartella di destinazione.
    Destinazione { nodo: Id, prima: Option<Id>, dopo: Id },
    /// Il valore risolto di una proprieta' cambia.
    Valore {
        nodo: Id,
        proprieta: Proprieta,
        prima: Risolto,
        dopo: Risolto,
    },
}

/// Cambio della lista di passi effettiva di un nodo ([`Albero::anteprima_passi`]).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VariazionePassi {
    pub nodo: Id,
    pub prima: Risolto<ListaPassi>,
    pub dopo: Risolto<ListaPassi>,
}

/// I passi si eseguono nella shell: valgono per le sessioni SSH e si impostano anche sulle cartelle.
fn accetta_passi(tipo: &Tipo) -> bool {
    matches!(tipo, Tipo::Cartella | Tipo::Sessione(Protocollo::Ssh))
}

fn controlla_passi(nodo: &Id, tipo: &Tipo, i: &Impostazione<ListaPassi>) -> Result<(), Errore> {
    if !accetta_passi(tipo) && !i.eredita() {
        return Err(Errore::PassiNonApplicabili(nodo.clone()));
    }
    if let Impostazione::Fissa(l) = i {
        l.controlla().map_err(|errore| Errore::PassiNonValidi {
            nodo: nodo.clone(),
            errore,
        })?;
    }
    Ok(())
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Albero {
    pub(crate) nodi: BTreeMap<Id, Nodo>,
    /// Cio' che l'utente ha archiviato o eliminato e puo' ripristinare (modulo `cestino`).
    pub(crate) fuori: BTreeMap<Id, Tolto>,
    /// Percorsi importati eliminati per sempre: un reimport li elenca invece di riportarli.
    pub(crate) cancellati: BTreeMap<Id, String>,
}

impl Albero {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn aggiungi(&mut self, nodo: Nodo) -> Result<(), Errore> {
        if self.nodi.contains_key(&nodo.id) {
            return Err(Errore::IdDuplicato(nodo.id));
        }
        if let Some(g) = &nodo.genitore {
            self.richiedi_cartella(g)?;
        }
        controlla_passi(&nodo.id, &nodo.tipo, &nodo.passi)?;
        self.cancellati.remove(&nodo.id);
        self.nodi.insert(nodo.id.clone(), nodo);
        Ok(())
    }

    pub fn nodo(&self, id: &str) -> Result<&Nodo, Errore> {
        self.nodi.get(id).ok_or_else(|| Errore::NodoInesistente(id.to_string()))
    }

    pub fn nodi(&self) -> impl Iterator<Item = &Nodo> {
        self.nodi.values()
    }

    pub fn len(&self) -> usize {
        self.nodi.len()
    }

    pub fn is_empty(&self) -> bool {
        self.nodi.is_empty()
    }

    /// Percorso leggibile, es. `Azienda/Linux/Produzione/host-a`.
    pub fn percorso(&self, id: &str) -> Result<String, Errore> {
        let mut parti = Vec::new();
        for n in self.antenati(id)? {
            parti.push(n.nome.as_str());
        }
        parti.reverse();
        Ok(parti.join("/"))
    }

    /// Cerca un nodo per percorso.
    pub fn trova(&self, percorso: &str) -> Option<&Nodo> {
        self.nodi
            .values()
            .find(|n| self.percorso(&n.id).ok().as_deref() == Some(percorso))
    }

    /// Nodo stesso seguito dagli antenati fino alla radice.
    fn antenati(&self, id: &str) -> Result<Vec<&Nodo>, Errore> {
        let mut out = Vec::new();
        let mut cur = Some(self.nodo(id)?);
        while let Some(n) = cur {
            if out.len() > self.nodi.len() {
                // Non deve succedere: aggiungi e sposta impediscono i cicli.
                return Err(Errore::Ciclo {
                    nodo: id.to_string(),
                    destinazione: n.id.clone(),
                });
            }
            out.push(n);
            cur = match &n.genitore {
                Some(g) => Some(self.nodo(g)?),
                None => None,
            };
        }
        Ok(out)
    }

    pub fn discendenti(&self, id: &str) -> Vec<&Nodo> {
        let mut out = Vec::new();
        let mut coda = vec![id.to_string()];
        while let Some(c) = coda.pop() {
            for n in self.nodi.values().filter(|n| n.genitore.as_deref() == Some(c.as_str())) {
                coda.push(n.id.clone());
                out.push(n);
            }
        }
        out
    }

    /// Modifiche che tolgono il valore proprio di `p` ai nodi sotto `id` compresi in `portata`.
    pub fn propaga(&self, id: &str, p: Proprieta, portata: Portata) -> Vec<Modifica> {
        self.discendenti(id)
            .into_iter()
            .filter(|n| !n.impostazione(p).eredita() && portata.comprende(id, n))
            .map(|n| Modifica::Imposta {
                nodo: n.id.clone(),
                proprieta: p,
                impostazione: Impostazione::Eredita,
            })
            .collect()
    }

    /// Vero se la sessione o la cartella e' disattivata, da se' o da una cartella sopra.
    pub fn disattivato(&self, id: &str) -> Result<bool, Errore> {
        let stato = self.risolvi(id, Proprieta::Stato)?.valore;
        Ok(stato == Some(Valore::Testo(STATO_DISATTIVATO.into())))
    }

    /// Modifiche che attivano o disattivano `id` e cio' che contiene. Disattivando una cartella cadono le
    /// eccezioni attive al suo interno; riattivandola, cio' che era disattivato da se' resta com'e'.
    pub fn cambia_stato(&self, id: &str, attivo: bool) -> Result<Vec<Modifica>, Errore> {
        let imposta = |nodo: &str, impostazione| Modifica::Imposta {
            nodo: nodo.to_owned(),
            proprieta: Proprieta::Stato,
            impostazione,
        };
        let acceso = Impostazione::Fissa(Valore::Testo(STATO_ATTIVO.into()));
        let sopra = match &self.nodo(id)?.genitore {
            Some(g) => self.disattivato(g)?,
            None => false,
        };
        let proprio = match (attivo, sopra) {
            (true, true) => acceso.clone(),
            (false, false) => Impostazione::Fissa(Valore::Testo(STATO_DISATTIVATO.into())),
            _ => Impostazione::Eredita,
        };
        let mut modifiche = vec![imposta(id, proprio)];
        if !attivo {
            let eccezioni = self.discendenti(id);
            let eccezioni = eccezioni.iter().filter(|n| *n.impostazione(Proprieta::Stato) == acceso);
            modifiche.extend(eccezioni.map(|n| imposta(&n.id, Impostazione::Eredita)));
        }
        Ok(modifiche)
    }

    /// Come [`Albero::propaga`], per la lista dei passi dopo il login.
    pub fn propaga_passi(&self, id: &str, portata: Portata) -> Vec<Modifica> {
        self.discendenti(id)
            .into_iter()
            .filter(|n| !n.passi.eredita() && portata.comprende(id, n))
            .map(|n| Modifica::ImpostaPassi {
                nodo: n.id.clone(),
                impostazione: Impostazione::Eredita,
            })
            .collect()
    }

    /// Modifiche che riportano com'erano adesso le proprieta' toccate da `modifiche`.
    pub fn inverse(&self, modifiche: &[Modifica]) -> Result<Vec<Modifica>, Errore> {
        modifiche
            .iter()
            .rev()
            .map(|m| match m {
                Modifica::Imposta { nodo, proprieta, .. } => Ok(Modifica::Imposta {
                    nodo: nodo.clone(),
                    proprieta: *proprieta,
                    impostazione: self.nodo(nodo)?.impostazione(*proprieta).clone(),
                }),
                Modifica::ImpostaPassi { nodo, .. } => Ok(Modifica::ImpostaPassi {
                    nodo: nodo.clone(),
                    impostazione: self.nodo(nodo)?.passi.clone(),
                }),
                Modifica::Sposta { nodo, .. } => Ok(Modifica::Sposta {
                    nodo: nodo.clone(),
                    destinazione: self
                        .nodo(nodo)?
                        .genitore
                        .clone()
                        .ok_or_else(|| Errore::RadiceNonSpostabile(nodo.clone()))?,
                }),
                Modifica::Rinomina { nodo, .. } => Ok(Modifica::Rinomina {
                    nodo: nodo.clone(),
                    nome: self.nodo(nodo)?.nome.clone(),
                }),
                Modifica::CambiaProtocollo { nodo, .. } => Ok(Modifica::CambiaProtocollo {
                    nodo: nodo.clone(),
                    protocollo: self.protocollo(nodo)?.clone(),
                }),
                Modifica::ImpostaDato { nodo, campo, .. } => Ok(Modifica::ImpostaDato {
                    nodo: nodo.clone(),
                    campo: *campo,
                    valore: self.nodo(nodo)?.propri.valore(*campo).map(str::to_owned),
                }),
            })
            .collect()
    }

    /// Sostituisce il testo `vecchio` con `nuovo` nelle impostazioni locali di `p` (rinomina di
    /// un profilo), anche tra archiviati e cestino. Restituisce il numero di nodi modificati.
    pub fn sostituisci_testo(&mut self, p: Proprieta, vecchio: &str, nuovo: &str) -> usize {
        self.sostituisci_testi(p, &BTreeMap::from([(vecchio.to_owned(), nuovo.to_owned())]))
    }

    /// Come [`Albero::sostituisci_testo`] per piu' nomi insieme, che cosi' si possono anche scambiare.
    pub fn sostituisci_testi(&mut self, p: Proprieta, nomi: &BTreeMap<String, String>) -> usize {
        let mut n = 0;
        let fuori = self.fuori.values_mut().map(|t| &mut t.nodo);
        for nodo in self.nodi.values_mut().chain(fuori) {
            if let Some(Impostazione::Fissa(Valore::Testo(t))) = nodo.proprieta.get_mut(&p)
                && let Some(nuovo) = nomi.get(t)
            {
                *t = nuovo.clone();
                nodo.revisione += 1;
                n += 1;
            }
        }
        n
    }

    /// Risolve una proprieta' risalendo dal nodo alla radice.
    pub fn risolvi(&self, id: &str, p: Proprieta) -> Result<Risolto, Errore> {
        let nodo = self.nodo(id)?;
        if !p.applicabile(&nodo.tipo) {
            return Ok(Risolto {
                valore: None,
                origine: Origine::NonApplicabile,
            });
        }
        Ok(self
            .primo_esplicito(id, |n| n.impostazione(p))?
            .unwrap_or_else(|| Risolto {
                valore: p.predefinito(&nodo.tipo),
                origine: Origine::Predefinito,
            }))
    }

    /// Lista di passi effettiva: la prima esplicita dal nodo alla radice, mai una somma.
    pub fn risolvi_passi(&self, id: &str) -> Result<Risolto<ListaPassi>, Errore> {
        if !accetta_passi(&self.nodo(id)?.tipo) {
            return Ok(Risolto {
                valore: None,
                origine: Origine::NonApplicabile,
            });
        }
        Ok(self.primo_esplicito(id, |n| &n.passi)?.unwrap_or(Risolto {
            valore: None,
            origine: Origine::Predefinito,
        }))
    }

    fn primo_esplicito<'a, T: Clone + 'a>(
        &'a self,
        id: &str,
        leggi: impl Fn(&'a Nodo) -> &'a Impostazione<T>,
    ) -> Result<Option<Risolto<T>>, Errore> {
        for n in self.antenati(id)? {
            let valore = match leggi(n) {
                Impostazione::Eredita => continue,
                Impostazione::Fissa(v) => Some(v.clone()),
                Impostazione::Disattiva => None,
            };
            return Ok(Some(Risolto {
                valore,
                origine: Origine::Nodo(n.id.clone()),
            }));
        }
        Ok(None)
    }

    /// Nodi la cui lista di passi effettiva cambierebbe, anche per uno spostamento. Va mostrata
    /// insieme ad [`Albero::anteprima`], che riguarda solo le altre proprieta'.
    pub fn anteprima_passi(&self, modifiche: &[Modifica]) -> Result<Vec<VariazionePassi>, Errore> {
        let copia = self.con(modifiche)?;
        let mut out = Vec::new();
        for id in self.nodi.keys() {
            let (prima, dopo) = (self.risolvi_passi(id)?, copia.risolvi_passi(id)?);
            if prima != dopo {
                out.push(VariazionePassi {
                    nodo: id.clone(),
                    prima,
                    dopo,
                });
            }
        }
        Ok(out)
    }

    /// Un segreto appartiene al suo passo: lo stesso identificatore non puo' stare in due posti.
    pub fn verifica_passi(&self) -> Result<(), Errore> {
        let mut visti = BTreeSet::new();
        for n in self.nodi.values().chain(self.fuori.values().map(|t| &t.nodo)) {
            if let Impostazione::Fissa(l) = &n.passi {
                for p in &l.passi {
                    if !visti.insert(&p.id) {
                        return Err(Errore::PassoDuplicato(p.id.clone()));
                    }
                }
            }
        }
        Ok(())
    }

    /// Copia dell'albero con le modifiche applicate e controllate.
    fn con(&self, modifiche: &[Modifica]) -> Result<Self, Errore> {
        let mut copia = self.clone();
        for m in modifiche {
            copia.applica_una(m)?;
        }
        copia.verifica_passi()?;
        Ok(copia)
    }

    /// Calcola le variazioni senza toccare l'albero.
    pub fn anteprima(&self, modifiche: &[Modifica]) -> Result<Vec<Variazione>, Errore> {
        let mut copia = self.clone();
        let mut strutturali = Vec::new();
        for m in modifiche {
            strutturali.extend(copia.applica_una(m)?);
        }
        let mut out = strutturali;
        for n in self.nodi.values() {
            let prima_p = self.percorso(&n.id)?;
            let dopo_p = copia.percorso(&n.id)?;
            if prima_p != dopo_p {
                out.push(Variazione::Identita {
                    nodo: n.id.clone(),
                    prima: prima_p,
                    dopo: dopo_p,
                });
            }
            for p in Proprieta::TUTTE {
                let prima = self.risolvi(&n.id, p)?;
                let dopo = copia.risolvi(&n.id, p)?;
                if prima.valore != dopo.valore || prima.origine != dopo.origine {
                    out.push(Variazione::Valore {
                        nodo: n.id.clone(),
                        proprieta: p,
                        prima,
                        dopo,
                    });
                }
            }
        }
        out.sort();
        Ok(out)
    }

    /// Applica tutte le modifiche in un'unica transazione: o tutte o nessuna.
    pub fn applica(&mut self, modifiche: &[Modifica]) -> Result<Vec<Variazione>, Errore> {
        let variazioni = self.anteprima(modifiche)?;
        *self = self.con(modifiche)?;
        Ok(variazioni)
    }

    fn applica_una(&mut self, m: &Modifica) -> Result<Vec<Variazione>, Errore> {
        match m {
            Modifica::Imposta {
                nodo,
                proprieta,
                impostazione,
            } => {
                let n = self
                    .nodi
                    .get_mut(nodo)
                    .ok_or_else(|| Errore::NodoInesistente(nodo.clone()))?;
                if !proprieta.applicabile(&n.tipo) && *impostazione != Impostazione::Eredita {
                    return Err(Errore::NonApplicabile {
                        nodo: nodo.clone(),
                        proprieta: *proprieta,
                    });
                }
                if let Impostazione::Fissa(v) = impostazione {
                    dati::controlla_valore(*proprieta, v).map_err(Errore::NonValido)?;
                }
                match impostazione {
                    Impostazione::Eredita => n.proprieta.remove(proprieta),
                    altra => n.proprieta.insert(*proprieta, altra.clone()),
                };
                n.revisione += 1;
                Ok(Vec::new())
            }
            Modifica::ImpostaPassi { nodo, impostazione } => {
                let n = self
                    .nodi
                    .get_mut(nodo)
                    .ok_or_else(|| Errore::NodoInesistente(nodo.clone()))?;
                controlla_passi(nodo, &n.tipo, impostazione)?;
                n.passi = impostazione.clone();
                n.revisione += 1;
                Ok(Vec::new())
            }
            Modifica::Sposta { nodo, destinazione } => {
                self.richiedi_cartella(destinazione)?;
                let attuale = self.nodo(nodo)?.genitore.clone();
                if attuale.is_none() {
                    return Err(Errore::RadiceNonSpostabile(nodo.clone()));
                }
                let ciclo = destinazione == nodo || self.antenati(destinazione)?.iter().any(|a| &a.id == nodo);
                if ciclo {
                    return Err(Errore::Ciclo {
                        nodo: nodo.clone(),
                        destinazione: destinazione.clone(),
                    });
                }
                self.controlla_libero(Some(destinazione), &self.nodo(nodo)?.nome, nodo)?;
                let n = self.nodi.get_mut(nodo).expect("verificato sopra");
                n.genitore = Some(destinazione.clone());
                n.revisione += 1;
                Ok(vec![Variazione::Destinazione {
                    nodo: nodo.clone(),
                    prima: attuale,
                    dopo: destinazione.clone(),
                }])
            }
            Modifica::Rinomina { nodo, nome } => {
                dati::controlla_nome(nome).map_err(Errore::NonValido)?;
                self.controlla_libero(self.nodo(nodo)?.genitore.as_deref(), nome, nodo)?;
                let n = self.nodi.get_mut(nodo).expect("verificato sopra");
                n.nome = nome.clone();
                n.revisione += 1;
                Ok(Vec::new())
            }
            Modifica::CambiaProtocollo { nodo, protocollo } => {
                self.protocollo(nodo)?;
                let n = self.nodi.get_mut(nodo).expect("verificato sopra");
                let tipo = Tipo::Sessione(protocollo.clone());
                // Un valore che il protocollo nuovo non ammette non si butta via in silenzio.
                if !accetta_passi(&tipo) && !n.passi.eredita() {
                    return Err(Errore::NonValido(
                        "La sessione ha passi propri dopo il login, che valgono solo per SSH: togli prima quelli."
                            .into(),
                    ));
                }
                if n.proprieta.keys().any(|p| !p.applicabile(&tipo)) {
                    return Err(Errore::NonValido(
                        "La sessione ha un gateway proprio, che vale solo per RDP: togli prima quello.".into(),
                    ));
                }
                n.tipo = tipo;
                n.revisione += 1;
                Ok(Vec::new())
            }
            Modifica::ImpostaDato { nodo, campo, valore } => {
                if let Some(v) = valore {
                    dati::controlla(*campo, v).map_err(Errore::NonValido)?;
                }
                self.protocollo(nodo)?;
                let n = self.nodi.get_mut(nodo).expect("verificato sopra");
                n.propri.imposta(*campo, valore.clone());
                n.revisione += 1;
                Ok(Vec::new())
            }
        }
    }

    /// Modifiche per passare a `nuovo`. Una porta che era quella standard del protocollo di prima
    /// diventa quella standard del nuovo, ereditata se arriva gia' cosi' dalle cartelle.
    pub fn cambio_protocollo(&self, id: &str, nuovo: Protocollo) -> Result<Vec<Modifica>, Errore> {
        let prima = Tipo::Sessione(self.protocollo(id)?.clone());
        let dopo = Tipo::Sessione(nuovo.clone());
        let mut m = vec![Modifica::CambiaProtocollo {
            nodo: id.to_owned(),
            protocollo: nuovo,
        }];
        let standard = Proprieta::Porta.predefinito(&prima);
        if standard.is_some() && self.risolvi(id, Proprieta::Porta)?.valore != standard {
            return Ok(m);
        }
        let porta = |impostazione| Modifica::Imposta {
            nodo: id.to_owned(),
            proprieta: Proprieta::Porta,
            impostazione,
        };
        m.push(porta(Impostazione::Eredita));
        if let Some(p) = Proprieta::Porta.predefinito(&dopo)
            && self.con(&m)?.risolvi(id, Proprieta::Porta)?.valore != Some(p.clone())
        {
            m[1] = porta(Impostazione::Fissa(p));
        }
        Ok(m)
    }

    fn protocollo(&self, id: &str) -> Result<&Protocollo, Errore> {
        match &self.nodo(id)?.tipo {
            Tipo::Sessione(p) => Ok(p),
            Tipo::Cartella => Err(Errore::NonValido("Una cartella non ha questo dato.".into())),
        }
    }

    fn richiedi_cartella(&self, id: &str) -> Result<(), Errore> {
        match self.nodo(id)?.tipo {
            Tipo::Cartella => Ok(()),
            _ => Err(Errore::GenitoreNonCartella(id.to_string())),
        }
    }
}

#[cfg(test)]
mod test {
    use super::*;

    fn base() -> Albero {
        let mut a = Albero::new();
        a.aggiungi(Nodo::cartella("r", "R", None)).unwrap();
        a.aggiungi(Nodo::cartella("c", "C", Some("r".into()))).unwrap();
        a.aggiungi(Nodo::sessione("s", "S", Some("c".into()), Protocollo::Ssh))
            .unwrap();
        a
    }

    #[test]
    fn disattiva_ferma_la_ricerca_e_conserva_l_origine() {
        let mut a = base();
        a.applica(&[
            Modifica::Imposta {
                nodo: "r".into(),
                proprieta: Proprieta::Profilo,
                impostazione: Impostazione::Fissa(Valore::Testo("P".into())),
            },
            Modifica::Imposta {
                nodo: "c".into(),
                proprieta: Proprieta::Profilo,
                impostazione: Impostazione::Disattiva,
            },
        ])
        .unwrap();
        let r = a.risolvi("s", Proprieta::Profilo).unwrap();
        assert_eq!(
            r,
            Risolto {
                valore: None,
                origine: Origine::Nodo("c".into())
            }
        );
    }

    #[test]
    fn propaga_per_portata_e_annulla() {
        // r > (s1, c > (s2, d > s3)); tutti con un profilo proprio tranne r.
        let mut a = Albero::new();
        a.aggiungi(Nodo::cartella("r", "R", None)).unwrap();
        a.aggiungi(Nodo::cartella("c", "C", Some("r".into()))).unwrap();
        a.aggiungi(Nodo::cartella("d", "D", Some("c".into()))).unwrap();
        for (s, g) in [("s1", "r"), ("s2", "c"), ("s3", "d")] {
            a.aggiungi(Nodo::sessione(s, s, Some(g.into()), Protocollo::Ssh))
                .unwrap();
        }
        let imposta = |nodo: &str, v: &str| Modifica::Imposta {
            nodo: nodo.into(),
            proprieta: Proprieta::Profilo,
            impostazione: Impostazione::Fissa(Valore::Testo(v.into())),
        };
        let propri: Vec<_> = ["c", "d", "s1", "s2", "s3"].iter().map(|n| imposta(n, n)).collect();
        a.applica(&propri).unwrap();
        let originale = a.clone();

        for (portata, ereditano) in [
            (Portata::Cartella, vec![]),
            (Portata::Sottocartelle, vec!["c", "d"]),
            (Portata::Sessioni, vec!["s1"]),
            (Portata::Ramo, vec!["c", "d", "s1", "s2", "s3"]),
        ] {
            let mut m = vec![imposta("r", "Q")];
            m.extend(a.propaga("r", Proprieta::Profilo, portata));
            let indietro = a.inverse(&m).unwrap();
            a.applica(&m).unwrap();
            for n in ["c", "d", "s1", "s2", "s3"] {
                let atteso = if ereditano.contains(&n) { "Q" } else { n };
                let r = a.risolvi(n, Proprieta::Profilo).unwrap();
                assert_eq!(r.valore, Some(Valore::Testo(atteso.into())), "{portata:?} {n}");
            }
            a.applica(&indietro).unwrap();
            for n in originale.nodi() {
                assert_eq!(a.nodo(&n.id).unwrap().proprieta, n.proprieta, "{portata:?} {}", n.id);
            }
        }
    }

    #[test]
    fn valore_vuoto_locale_e_valido() {
        let mut a = base();
        let vuoto = Impostazione::Fissa(Valore::Testo(String::new()));
        a.applica(&[Modifica::Imposta {
            nodo: "s".into(),
            proprieta: Proprieta::Profilo,
            impostazione: vuoto,
        }])
        .unwrap();
        assert_eq!(
            a.risolvi("s", Proprieta::Profilo).unwrap().valore,
            Some(Valore::Testo(String::new()))
        );
    }

    #[test]
    fn predefinito_porta_per_protocollo() {
        let a = base();
        assert_eq!(
            a.risolvi("s", Proprieta::Porta).unwrap(),
            Risolto {
                valore: Some(Valore::Intero(22)),
                origine: Origine::Predefinito
            }
        );
    }

    #[test]
    fn impedisce_cicli_e_lascia_l_albero_intatto() {
        let mut a = base();
        let prima = a.clone();
        let err = a
            .applica(&[Modifica::Sposta {
                nodo: "c".into(),
                destinazione: "c".into(),
            }])
            .unwrap_err();
        assert!(matches!(err, Errore::Ciclo { .. }));
        a.aggiungi(Nodo::cartella("d", "D", Some("c".into()))).unwrap();
        let prima_d = a.clone();
        assert!(
            a.applica(&[Modifica::Sposta {
                nodo: "c".into(),
                destinazione: "d".into()
            }])
            .is_err()
        );
        assert_eq!(a, prima_d);
        assert_ne!(a, prima);
    }

    #[test]
    fn transazione_tutto_o_niente() {
        let mut a = base();
        let prima = a.clone();
        let res = a.applica(&[
            Modifica::Imposta {
                nodo: "r".into(),
                proprieta: Proprieta::Porta,
                impostazione: Impostazione::Fissa(Valore::Intero(2200)),
            },
            Modifica::Imposta {
                nodo: "inesistente".into(),
                proprieta: Proprieta::Porta,
                impostazione: Impostazione::Disattiva,
            },
        ]);
        assert!(res.is_err());
        assert_eq!(a, prima);
    }

    #[test]
    fn suffisso_dns_solo_sui_nomi_corti() {
        assert_eq!(
            host_completo("srv-a", Some("lab.example.invalid")),
            "srv-a.lab.example.invalid"
        );
        assert_eq!(
            host_completo("srv-a", Some(".lab.example.invalid")),
            "srv-a.lab.example.invalid"
        );
        assert_eq!(
            host_completo("srv-a.altro.example.invalid", Some("lab.example.invalid")),
            "srv-a.altro.example.invalid"
        );
        assert_eq!(host_completo("192.0.2.10", Some("lab.example.invalid")), "192.0.2.10");
        assert_eq!(host_completo("2001:db8::1", Some("lab.example.invalid")), "2001:db8::1");
        assert_eq!(host_completo("srv-a", None), "srv-a");
        assert_eq!(host_completo("srv-a", Some("  ")), "srv-a");
    }

    #[test]
    fn gateway_non_applicabile_a_ssh() {
        let mut a = base();
        let gw = Impostazione::Fissa(Valore::Testo("gw.example.invalid".into()));
        assert!(
            a.applica(&[Modifica::Imposta {
                nodo: "s".into(),
                proprieta: Proprieta::Gateway,
                impostazione: gw
            }])
            .is_err()
        );
        assert_eq!(
            a.risolvi("s", Proprieta::Gateway).unwrap().origine,
            Origine::NonApplicabile
        );
    }

    #[test]
    fn rifiuta_orfani_e_duplicati() {
        let mut a = base();
        assert!(a.aggiungi(Nodo::cartella("x", "X", Some("manca".into()))).is_err());
        assert!(a.aggiungi(Nodo::cartella("r", "R2", None)).is_err());
        assert!(a.aggiungi(Nodo::cartella("y", "Y", Some("s".into()))).is_err());
    }
}
