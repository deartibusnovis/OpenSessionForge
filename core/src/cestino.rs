//! Creazione, duplicazione, eliminazione e ripristino di cartelle e sessioni.
//!
//! Cio' che si elimina esce dall'albero ma resta nell'archivio, nel cestino, con il suo identificatore:
//! un identificatore sta nell'albero o nel cestino, mai in entrambi. Svuotando il cestino resta solo il
//! ricordo di cio' che arrivava da Xshell, cosi' un reimport non lo riporta senza chiederlo.

use std::collections::BTreeMap;
use std::io;

use serde::{Deserialize, Serialize};

use crate::albero::{Albero, Errore, Id, Impostazione, Modifica, Nodo, Proprieta, Protocollo, Tipo, Valore};
use crate::dati::{self, Campo};
use crate::passi::id_casuale;

/// Prefisso degli identificatori creati nell'app: un import non puo' produrli.
const PREFISSO: &str = "osf-";

/// Un nodo nel cestino.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Eliminato {
    pub nodo: Nodo,
    /// La cartella o la sessione che l'utente ha eliminato: questo nodo, o una cartella che lo conteneva.
    pub con: Id,
    /// Percorso al momento dell'eliminazione.
    pub percorso: String,
    /// Secondi dal 1970.
    pub quando: i64,
}

/// Identificatore per una cartella o una sessione creata nell'app.
fn id_nuovo() -> Result<Id, Errore> {
    let casuale = id_casuale().map_err(|e: io::Error| Errore::NonValido(e.to_string()))?;
    Ok(format!("{PREFISSO}{casuale}"))
}

/// Vero se il nodo e' nato nell'app e non da un import.
pub fn nato_nell_app(id: &str) -> bool {
    id.starts_with(PREFISSO)
}

/// Dati di una sessione nuova.
pub struct NuovaSessione<'a> {
    pub cartella: &'a str,
    pub nome: &'a str,
    pub protocollo: Protocollo,
    pub host: &'a str,
    /// Vuoto = quello del profilo, se c'e'.
    pub utente: &'a str,
    pub porta: i64,
}

impl Albero {
    pub fn crea_cartella(&mut self, genitore: Option<&str>, nome: &str) -> Result<Id, Errore> {
        let nodo = Nodo::cartella(id_nuovo()?, nome, genitore.map(str::to_owned));
        self.crea(nodo)
    }

    /// Porta da proporre per una sessione nuova: quella della cartella, tranne quando e' la standard di
    /// un altro protocollo (l'import promuove la 22 anche sulle cartelle che contengono sessioni RDP).
    pub fn porta_proposta(&self, cartella: &str, protocollo: &Protocollo) -> Result<Option<i64>, Errore> {
        let standard = protocollo.porta();
        Ok(match self.risolvi(cartella, Proprieta::Porta)?.valore {
            Some(Valore::Intero(p)) if !porta_di_altri(p, protocollo) => Some(p),
            _ => standard,
        })
    }

    pub fn crea_sessione(&mut self, s: &NuovaSessione) -> Result<Id, Errore> {
        let mut nodo = Nodo::sessione(id_nuovo()?, s.nome, Some(s.cartella.to_owned()), s.protocollo.clone());
        dati::controlla(Campo::Host, s.host).map_err(Errore::NonValido)?;
        nodo.propri.imposta(Campo::Host, Some(s.host.to_owned()));
        if !s.utente.is_empty() {
            dati::controlla(Campo::Utente, s.utente).map_err(Errore::NonValido)?;
            nodo.propri.imposta(Campo::Utente, Some(s.utente.to_owned()));
        }
        let mut copia = self.clone();
        let id = copia.crea(nodo)?;
        let porta = Valore::Intero(s.porta);
        if copia.risolvi(&id, Proprieta::Porta)?.valore.as_ref() != Some(&porta) {
            copia.applica(&[Modifica::Imposta {
                nodo: id.clone(),
                proprieta: Proprieta::Porta,
                impostazione: Impostazione::Fissa(porta),
            }])?;
        }
        *self = copia;
        Ok(id)
    }

    /// Copia di una sessione nella stessa cartella, con un nome libero. I segreti appartengono
    /// all'originale: la copia e i suoi passi hanno identificatori nuovi, quindi nessun segreto.
    pub fn duplica(&mut self, id: &str) -> Result<Id, Errore> {
        let da = self.nodo(id)?;
        if da.tipo == Tipo::Cartella {
            return Err(Errore::NonValido("Si duplicano solo le sessioni.".into()));
        }
        let mut copia = da.clone();
        copia.id = id_nuovo()?;
        copia.revisione = 1;
        copia.nome = self.nome_libero(copia.genitore.as_deref(), &copia.nome);
        if let Impostazione::Fissa(l) = &mut copia.passi {
            for p in &mut l.passi {
                p.id = id_casuale().map_err(|e| Errore::NonValido(e.to_string()))?;
            }
        }
        self.crea(copia)
    }

    /// Modifiche per spostare una sessione. I valori ereditati diventano quelli della cartella nuova, ma
    /// una porta standard non diventa quella di un altro protocollo.
    pub fn spostamento(&self, id: &str, cartella: &str) -> Result<Vec<Modifica>, Errore> {
        let Tipo::Sessione(protocollo) = &self.nodo(id)?.tipo else {
            return Err(Errore::NonValido("Si spostano solo le sessioni.".into()));
        };
        let mut m = vec![Modifica::Sposta {
            nodo: id.to_owned(),
            destinazione: cartella.to_owned(),
        }];
        let mut copia = self.clone();
        copia.applica(&m)?;
        if let Some(Valore::Intero(p)) = copia.risolvi(id, Proprieta::Porta)?.valore
            && self.nodo(id)?.impostazione(Proprieta::Porta).eredita()
            && porta_di_altri(p, protocollo)
            && let Some(standard) = protocollo.porta()
        {
            m.push(Modifica::Imposta {
                nodo: id.to_owned(),
                proprieta: Proprieta::Porta,
                impostazione: Impostazione::Fissa(Valore::Intero(standard)),
            });
        }
        Ok(m)
    }

    fn crea(&mut self, nodo: Nodo) -> Result<Id, Errore> {
        dati::controlla_nome(&nodo.nome).map_err(Errore::NonValido)?;
        self.controlla_libero(nodo.genitore.as_deref(), &nodo.nome, &nodo.id)?;
        let id = nodo.id.clone();
        self.aggiungi(nodo)?;
        Ok(id)
    }

    /// Mette nel cestino un nodo e tutto cio' che contiene.
    pub fn elimina(&mut self, id: &str, quando: i64) -> Result<(), Errore> {
        self.nodo(id)?;
        let mut eliminati = Vec::new();
        for n in std::iter::once(id.to_owned()).chain(self.discendenti(id).into_iter().map(|n| n.id.clone())) {
            eliminati.push((self.percorso(&n)?, n));
        }
        for (percorso, n) in eliminati {
            let nodo = self.nodi.remove(&n).expect("elencato sopra");
            let voce = Eliminato {
                nodo,
                con: id.to_owned(),
                percorso,
                quando,
            };
            self.cestino.insert(n, voce);
        }
        Ok(())
    }

    /// I nodi nel cestino.
    pub fn eliminati(&self) -> impl Iterator<Item = &Eliminato> {
        self.cestino.values()
    }

    pub fn nel_cestino(&self, id: &str) -> Option<&Eliminato> {
        self.cestino.get(id)
    }

    /// Vero se l'utente l'ha eliminato, anche se il cestino e' stato svuotato.
    pub fn eliminato(&self, id: &str) -> bool {
        self.cestino.contains_key(id) || self.tolti.contains_key(id)
    }

    /// Percorsi di cio' che arrivava da Xshell e non e' piu' nemmeno nel cestino.
    pub(crate) fn tolti(&self) -> &BTreeMap<Id, String> {
        &self.tolti
    }

    pub(crate) fn percorso_eliminato(&self, id: &str) -> Option<&str> {
        let nel_cestino = self.cestino.get(id).map(|e| &e.percorso);
        nel_cestino.or_else(|| self.tolti.get(id)).map(String::as_str)
    }

    /// Riporta nell'albero tutto cio' che e' stato eliminato insieme a `con`.
    pub fn ripristina(&mut self, con: &str) -> Result<(), Errore> {
        let ids: Vec<Id> = self
            .cestino
            .iter()
            .filter(|(_, e)| e.con == con)
            .map(|(id, _)| id.clone())
            .collect();
        if ids.is_empty() {
            return Err(Errore::NodoInesistente(con.to_owned()));
        }
        let mut copia = self.clone();
        for id in ids {
            copia.riporta(&id)?;
        }
        *self = copia;
        Ok(())
    }

    /// Riporta un nodo dov'era, con le cartelle eliminate che lo contenevano. Se il nome e' stato
    /// ripreso nel frattempo ne prende uno libero.
    pub(crate) fn riporta(&mut self, id: &str) -> Result<(), Errore> {
        // Toglierlo subito dal cestino ferma anche un file alterato in cui due cartelle si contengono.
        let Some(Eliminato { mut nodo, percorso, .. }) = self.cestino.remove(id) else {
            return self.nodo(id).map(|_| ());
        };
        if let Some(g) = &nodo.genitore {
            nodo.genitore = if self.nodi.contains_key(g) || self.cestino.contains_key(g) {
                self.riporta(g)?;
                Some(g.clone())
            } else {
                self.cartelle_per(&percorso)?
            };
        }
        nodo.nome = self.nome_libero(nodo.genitore.as_deref(), &nodo.nome);
        nodo.revisione += 1;
        self.aggiungi(nodo)
    }

    /// La cartella che conterrebbe `percorso`, creando i livelli che mancano.
    fn cartelle_per(&mut self, percorso: &str) -> Result<Option<Id>, Errore> {
        let mut sopra: Option<Id> = None;
        for nome in percorso
            .rsplit_once('/')
            .map_or("", |(c, _)| c)
            .split('/')
            .filter(|n| !n.is_empty())
        {
            let trovata = self
                .nodi
                .values()
                .find(|n| n.tipo == Tipo::Cartella && n.genitore == sopra && n.nome == nome)
                .map(|n| n.id.clone());
            sopra = Some(match trovata {
                Some(id) => id,
                None => {
                    let nome = self.nome_libero(sopra.as_deref(), nome);
                    self.crea_cartella(sopra.as_deref(), &nome)?
                }
            });
        }
        Ok(sopra)
    }

    /// Cancella per sempre cio' che e' nel cestino, ricordando gli identificatori importati.
    pub fn svuota_cestino(&mut self) {
        for (id, e) in std::mem::take(&mut self.cestino) {
            if !nato_nell_app(&id) {
                self.tolti.insert(id, e.percorso);
            }
        }
    }

    /// Prende da `altro` cestino e ricordo delle eliminazioni, tranne cio' che qui c'e' gia'.
    pub(crate) fn eredita_cestino(&mut self, altro: &Albero) {
        let manca = |id: &Id| !self.nodi.contains_key(id);
        let cestino = altro.cestino.iter().filter(|(id, _)| manca(id));
        self.cestino = cestino.map(|(id, e)| (id.clone(), e.clone())).collect();
        let tolti = altro.tolti.iter().filter(|(id, _)| manca(id));
        self.tolti = tolti.map(|(id, p)| (id.clone(), p.clone())).collect();
    }

    /// Ricostruisce il cestino letto dall'archivio.
    pub(crate) fn carica_cestino(&mut self, voci: Vec<Eliminato>, tolti: BTreeMap<Id, String>) -> Result<(), Errore> {
        for e in voci {
            let id = e.nodo.id.clone();
            if self.nodi.contains_key(&id) || self.cestino.contains_key(&id) {
                return Err(Errore::IdDuplicato(id));
            }
            self.cestino.insert(id, e);
        }
        self.tolti = tolti;
        Ok(())
    }

    /// `nome`, o «nome (2)», «nome (3)»... se nella cartella c'e' gia'.
    pub(crate) fn nome_libero(&self, genitore: Option<&str>, nome: &str) -> String {
        let mut libero = nome.to_owned();
        let mut n = 2;
        while self.controlla_libero(genitore, &libero, "").is_err() {
            libero = format!("{nome} ({n})");
            n += 1;
        }
        libero
    }

    /// Errore se nella cartella un nodo diverso da `escluso` ha gia' quel nome.
    pub(crate) fn controlla_libero(&self, genitore: Option<&str>, nome: &str, escluso: &str) -> Result<(), Errore> {
        let minuscolo = nome.to_lowercase();
        let occupato = self
            .nodi
            .values()
            .any(|n| n.id != escluso && n.genitore.as_deref() == genitore && n.nome.to_lowercase() == minuscolo);
        if occupato {
            return Err(Errore::NonValido(format!(
                "Qui c'è già un elemento che si chiama «{nome}»."
            )));
        }
        Ok(())
    }
}

/// Vero se `porta` e' quella standard di un protocollo diverso.
fn porta_di_altri(porta: i64, protocollo: &Protocollo) -> bool {
    protocollo.porta() != Some(porta)
        && [Protocollo::Ssh, Protocollo::Rdp]
            .iter()
            .any(|p| p.porta() == Some(porta))
}
