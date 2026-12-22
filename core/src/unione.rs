//! Reimport da Xshell su un archivio gia' in uso (R01, R12): si aggiunge cio' che manca, senza
//! toccare cio' che c'e'. Gli identificatori derivano dal percorso relativo, quindi una sessione
//! gia' importata si riconosce anche dopo modifiche fatte nell'app. Cio' che l'utente ha eliminato non
//! torna da solo.

use std::collections::BTreeSet;

use crate::albero::{Albero, Errore, Id, Impostazione, Modifica, Nodo, Proprieta, Tipo};
use crate::cestino::nato_nell_app;

/// Cosa succede alle sessioni dell'archivio rispetto a una cartella letta di nuovo.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Confronto {
    /// Solo nella cartella letta: l'unione le aggiunge.
    pub nuove: Vec<String>,
    /// In entrambi: l'unione le lascia come sono.
    pub presenti: usize,
    /// Solo nell'archivio: l'unione le tiene, la sostituzione le toglie.
    pub assenti: Vec<String>,
    /// Nella cartella letta, ma eliminate nell'app: tornano solo quelle scelte.
    pub eliminate: Vec<Eliminata>,
    /// Vero se le due parti non hanno nulla in comune: forse e' la cartella sbagliata.
    pub estranea: bool,
}

/// Una sessione eliminata nell'app che la cartella letta contiene ancora.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct Eliminata {
    pub percorso: String,
    pub id: Id,
    /// Ancora nel cestino: tornerebbe com'era nell'app, altrimenti come in Xshell.
    pub nel_cestino: bool,
}

fn e_sessione(n: &&Nodo) -> bool {
    n.tipo != Tipo::Cartella
}

pub fn confronta(attuale: &Albero, letto: &Albero) -> Result<Confronto, Errore> {
    let mut c = Confronto::default();
    for n in letto.nodi().filter(e_sessione) {
        if attuale.nodo(&n.id).is_ok() {
            c.presenti += 1;
        } else if let Some(percorso) = attuale.percorso_eliminato(&n.id) {
            c.eliminate.push(Eliminata {
                percorso: percorso.to_owned(),
                id: n.id.clone(),
                nel_cestino: attuale.nel_cestino(&n.id).is_some(),
            });
        } else {
            c.nuove.push(letto.percorso(&n.id)?);
        }
    }
    let mut importate = false;
    for n in attuale.nodi().filter(e_sessione).filter(|n| letto.nodo(&n.id).is_err()) {
        importate |= !nato_nell_app(&n.id);
        c.assenti.push(attuale.percorso(&n.id)?);
    }
    c.estranea = importate && c.presenti == 0 && c.eliminate.is_empty();
    c.nuove.sort();
    c.assenti.sort();
    c.eliminate.sort();
    Ok(c)
}

/// L'archivio letto al posto dell'attuale. Nel cestino resta solo cio' che l'archivio letto non contiene.
pub fn sostituisci(attuale: &Albero, letto: &Albero) -> Albero {
    let mut nuovo = letto.clone();
    nuovo.eredita_cestino(attuale);
    nuovo
}

/// Nodi di `letto` da aggiungere, dall'alto verso il basso: ogni nodo trova gia' il suo genitore. Una
/// cartella eliminata torna solo se contiene una sessione da aggiungere.
fn da_aggiungere<'a>(attuale: &Albero, letto: &'a Albero, riprendi: &[Id]) -> Result<Vec<&'a Nodo>, Errore> {
    let mut servono = BTreeSet::new();
    for n in letto.nodi().filter(|n| attuale.nodo(&n.id).is_err()) {
        let mut catena = vec![n];
        while let Some(g) = &catena[catena.len() - 1].genitore {
            catena.push(letto.nodo(g)?);
        }
        let serve = if e_sessione(&n) {
            !attuale.eliminato(&n.id) || riprendi.contains(&n.id)
        } else {
            !catena.iter().any(|c| attuale.eliminato(&c.id))
        };
        if serve {
            let livelli = catena.len();
            servono.extend(catena.iter().enumerate().map(|(i, c)| (livelli - i, &c.id)));
        }
    }
    servono.into_iter().map(|(_, id)| letto.nodo(id)).collect()
}

/// L'archivio attuale con le cartelle e le sessioni che gli mancano. Un valore che la cartella di
/// destinazione cambierebbe si fissa sul nodo aggiunto: una sessione nuova si collega come in Xshell.
/// Cio' che Xshell non imposta (gateway, suffisso DNS, profilo assente) si eredita dall'archivio.
/// Delle sessioni eliminate nell'app tornano solo quelle in `riprendi`: dal cestino, se ci sono ancora.
pub fn unisci(attuale: &Albero, letto: &Albero, riprendi: &[Id]) -> Result<Albero, Errore> {
    let mut unito = attuale.clone();
    for n in da_aggiungere(attuale, letto, riprendi)? {
        if unito.nodo(&n.id).is_ok() {
            continue;
        }
        if unito.nel_cestino(&n.id).is_some() {
            unito.riporta(&n.id)?;
            continue;
        }
        let mut nuovo = n.clone();
        nuovo.nome = unito.nome_libero(n.genitore.as_deref(), &n.nome);
        unito.aggiungi(nuovo)?;
        let mut correzioni = Vec::new();
        // Gli appunti non esistono in Xshell: il predefinito non deve riaccendere cio' che una
        // cartella ha spento.
        for p in Proprieta::TUTTE.into_iter().filter(|p| *p != Proprieta::Appunti) {
            let atteso = letto.risolvi(&n.id, p)?.valore;
            if let Some(v) = atteso
                && unito.risolvi(&n.id, p)?.valore.as_ref() != Some(&v)
            {
                correzioni.push(Modifica::Imposta {
                    nodo: n.id.clone(),
                    proprieta: p,
                    impostazione: Impostazione::Fissa(v),
                });
            }
        }
        if !correzioni.is_empty() {
            unito.applica(&correzioni)?;
        }
    }
    Ok(unito)
}
