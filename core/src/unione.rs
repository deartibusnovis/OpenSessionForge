//! Reimport da Xshell su un archivio gia' in uso (R01, R12): si aggiunge cio' che manca, senza
//! toccare cio' che c'e'. Gli identificatori derivano dal percorso relativo, quindi una sessione
//! gia' importata si riconosce anche dopo modifiche fatte nell'app.

use crate::albero::{Albero, Errore, Impostazione, Modifica, Nodo, Proprieta, Tipo};

/// Cosa succede alle sessioni dell'archivio rispetto a una cartella letta di nuovo.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Confronto {
    /// Solo nella cartella letta: l'unione le aggiunge.
    pub nuove: Vec<String>,
    /// In entrambi: l'unione le lascia come sono.
    pub presenti: usize,
    /// Solo nell'archivio: l'unione le tiene, la sostituzione le toglie.
    pub assenti: Vec<String>,
}

pub fn confronta(attuale: &Albero, letto: &Albero) -> Result<Confronto, Errore> {
    let sessioni = |a: &'_ Albero, b: &'_ Albero| -> Result<Vec<String>, Errore> {
        let mut v = a
            .nodi()
            .filter(|n| n.tipo != Tipo::Cartella && b.nodo(&n.id).is_err())
            .map(|n| a.percorso(&n.id))
            .collect::<Result<Vec<_>, _>>()?;
        v.sort();
        Ok(v)
    };
    let nuove = sessioni(letto, attuale)?;
    Ok(Confronto {
        presenti: letto.nodi().filter(|n| n.tipo != Tipo::Cartella).count() - nuove.len(),
        nuove,
        assenti: sessioni(attuale, letto)?,
    })
}

/// L'archivio attuale con le cartelle e le sessioni che gli mancano. Un valore che la cartella di
/// destinazione cambierebbe si fissa sul nodo aggiunto: una sessione nuova si collega come in Xshell.
/// Cio' che Xshell non imposta (gateway, suffisso DNS, profilo assente) si eredita dall'archivio.
pub fn unisci(attuale: &Albero, letto: &Albero) -> Result<Albero, Errore> {
    let mut nuovi: Vec<(usize, &Nodo)> = Vec::new();
    for n in letto.nodi().filter(|n| attuale.nodo(&n.id).is_err()) {
        let mut livello = 0;
        let mut sopra = n.genitore.as_deref();
        while let Some(g) = sopra {
            livello += 1;
            sopra = letto.nodo(g)?.genitore.as_deref();
        }
        nuovi.push((livello, n));
    }
    // Prima le cartelle, dall'alto: ogni nodo trova gia' il suo genitore.
    nuovi.sort_by(|a, b| (a.0, &a.1.id).cmp(&(b.0, &b.1.id)));
    let mut unito = attuale.clone();
    for (_, n) in nuovi {
        unito.aggiungi(n.clone())?;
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
