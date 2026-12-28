//! Il ritorno ai dati di una versione precedente. Il risultato si salva come una modifica dell'utente: il giro
//! successivo la porta agli altri dispositivi, e la versione di prima resta fra quelle del repo.

use std::collections::BTreeSet;

use crate::ErroreSincronia;
use crate::foto::{CANCELLATO, Dati, FUORI, Foto, e_collegamento, vivo};

/// Cosa cambia per l'utente, con le chiavi degli elementi. Archivio e cestino valgono come assente.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Differenza {
    pub tornano: Vec<String>,
    pub spariscono: Vec<String>,
    pub cambiano: Vec<String>,
    pub uguali: usize,
}

impl Differenza {
    pub fn is_empty(&self) -> bool {
        self.tornano.is_empty() && self.spariscono.is_empty() && self.cambiano.is_empty()
    }
}

/// I dati di `vecchia` da salvare al posto di `adesso`, e cosa cambia.
///
/// Restano quelle di adesso le impronte dei server, perche' una vecchia farebbe accettare una chiave che non vale piu',
/// e i collegamenti a Dashlane quando la versione e' di un'app che non li sincronizzava. Con il vault chiuso i
/// collegamenti non cambiano: chi chiama lo fa aprire prima.
pub fn prepara(vecchia: &Foto, adesso: &Dati) -> Result<(Dati, Differenza), ErroreSincronia> {
    let mut adesso = adesso.clone();
    adesso.identifica_profili(None)?;
    let oggi = Foto::scatta(&adesso)?;
    let senza_collegamenti = !vecchia.0.keys().any(|k| e_collegamento(k));
    let mut foto = vecchia.con(&oggi, |k| {
        k.starts_with("impronta:") || senza_collegamenti && e_collegamento(k) || adesso.ignora(k)
    });
    // Di cio' che e' stato cancellato per sempre resta il ricordo, se allora non c'era ancora.
    for (k, c) in oggi.0.iter().filter(|(_, c)| !vivo(c)) {
        foto.0.entry(k.clone()).or_insert_with(|| c.clone());
    }
    let dati = foto.sviluppa(&adesso)?;

    let mut d = Differenza::default();
    let presente = |f: &Foto, k: &str| {
        let c = f.0.get(k);
        c.is_some_and(|c| !c.contains_key(CANCELLATO) && !c.contains_key(FUORI))
    };
    let chiavi: BTreeSet<&String> = oggi.0.keys().chain(foto.0.keys()).collect();
    for k in chiavi {
        let elenco = match (presente(&oggi, k), presente(&foto, k)) {
            (false, false) => continue,
            (false, true) => &mut d.tornano,
            (true, false) => &mut d.spariscono,
            (true, true) if oggi.0.get(k) != foto.0.get(k) => &mut d.cambiano,
            (true, true) => {
                d.uguali += 1;
                continue;
            }
        };
        elenco.push(k.clone());
    }
    Ok((dati, d))
}
