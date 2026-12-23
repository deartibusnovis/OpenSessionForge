//! Reimport da Xshell su un archivio gia' in uso (R01, R12): si aggiunge cio' che manca, senza
//! toccare cio' che c'e'. Gli identificatori derivano dal percorso relativo, quindi una sessione
//! gia' importata si riconosce anche dopo modifiche fatte nell'app. Cio' che l'utente ha archiviato o
//! eliminato non torna da solo.

use std::collections::BTreeSet;

use crate::albero::{Albero, Errore, Id, Impostazione, Modifica, Nodo, Proprieta, Tipo};
use crate::cestino::{Luogo, nato_nell_app};

/// Cosa succede alle sessioni dell'archivio rispetto a una cartella letta di nuovo.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Confronto {
    /// Solo nella cartella letta: l'unione le aggiunge.
    pub nuove: Vec<String>,
    /// In entrambi: l'unione le lascia come sono.
    pub presenti: usize,
    /// Solo nell'archivio: l'unione le tiene, la sostituzione le toglie.
    pub assenti: Vec<String>,
    /// Nella cartella letta, ma archiviate o eliminate nell'app: tornano solo quelle scelte.
    pub messe_via: Vec<MessaVia>,
    /// Vero se le due parti non hanno nulla in comune: forse e' la cartella sbagliata.
    pub estranea: bool,
}

/// Una sessione archiviata o eliminata nell'app che la cartella letta contiene ancora.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct MessaVia {
    pub percorso: String,
    pub id: Id,
    /// Da dove tornerebbe com'era nell'app; `None` se cancellata per sempre: tornerebbe come in Xshell.
    pub luogo: Option<Luogo>,
}

fn e_sessione(n: &&Nodo) -> bool {
    n.tipo != Tipo::Cartella
}

pub fn confronta(attuale: &Albero, letto: &Albero) -> Result<Confronto, Errore> {
    let mut c = Confronto::default();
    for n in letto.nodi().filter(e_sessione) {
        if attuale.nodo(&n.id).is_ok() {
            c.presenti += 1;
        } else if let Some(percorso) = attuale.percorso_di_prima(&n.id) {
            c.messe_via.push(MessaVia {
                percorso: percorso.to_owned(),
                id: n.id.clone(),
                luogo: attuale.tolto(&n.id).map(|t| t.luogo),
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
    c.estranea = importate && c.presenti == 0 && c.messe_via.is_empty();
    c.nuove.sort();
    c.assenti.sort();
    c.messe_via.sort();
    Ok(c)
}

/// L'archivio letto al posto dell'attuale. Tra archiviati e cestino resta solo cio' che
/// l'archivio letto non contiene.
pub fn sostituisci(attuale: &Albero, letto: &Albero) -> Albero {
    let mut nuovo = letto.clone();
    nuovo.eredita_fuori(attuale);
    nuovo
}

/// Nodi di `letto` da aggiungere, dall'alto verso il basso: ogni nodo trova gia' il suo genitore. Una
/// cartella archiviata o eliminata torna solo se contiene una sessione da aggiungere.
fn da_aggiungere<'a>(attuale: &Albero, letto: &'a Albero, riprendi: &[Id]) -> Result<Vec<&'a Nodo>, Errore> {
    let mut servono = BTreeSet::new();
    for n in letto.nodi().filter(|n| attuale.nodo(&n.id).is_err()) {
        let mut catena = vec![n];
        while let Some(g) = &catena[catena.len() - 1].genitore {
            catena.push(letto.nodo(g)?);
        }
        let serve = if e_sessione(&n) {
            !attuale.assente_per_scelta(&n.id) || riprendi.contains(&n.id)
        } else {
            !catena.iter().any(|c| attuale.assente_per_scelta(&c.id))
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
/// Delle sessioni archiviate o eliminate nell'app tornano solo quelle in `riprendi`, com'erano nell'app
/// se non sono state cancellate per sempre.
pub fn unisci(attuale: &Albero, letto: &Albero, riprendi: &[Id]) -> Result<Albero, Errore> {
    let mut unito = attuale.clone();
    for n in da_aggiungere(attuale, letto, riprendi)? {
        if unito.nodo(&n.id).is_ok() {
            continue;
        }
        if unito.tolto(&n.id).is_some() {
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
