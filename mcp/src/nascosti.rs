//! Segreti da togliere dal testo che va a un agente.
//!
//! Di ogni segreto si tengono solo lunghezza e impronta SipHash con una chiave casuale: per cercarlo
//! basta, e nella memoria dell'app non resta una password in piu'.

use std::collections::hash_map::RandomState;
use std::collections::{HashMap, HashSet};
use std::hash::BuildHasher;
use std::sync::{Arc, Mutex, MutexGuard};

/// Al posto di un segreto. La lunghezza non segue quella vera.
pub const SEGNAPOSTO: &str = "[nascosto]";

/// Sotto questa lunghezza un segreto coinciderebbe con troppo testo qualunque.
pub const MINIMO: usize = 4;
const MASSIMO: usize = 1024;

/// Una riga dello schermo.
#[derive(Debug, Clone)]
pub struct Riga {
    pub testo: String,
    /// Continua quella di prima, mandata a capo dal terminale.
    pub continua: bool,
    /// Scritta fino all'ultima colonna: un segreto puo' proseguire sulla riga dopo anche se e' stato un
    /// programma ad andare a capo.
    pub piena: bool,
}

#[derive(Default)]
struct Dentro {
    chiave: RandomState,
    certi: HashMap<usize, HashSet<u64>>,
    /// Digitati di cui non si e' ancora vista l'eco.
    incerti: HashMap<usize, HashSet<u64>>,
}

impl Dentro {
    fn impronta(&self, testo: &[char]) -> u64 {
        self.chiave.hash_one(testo)
    }

    fn contiene(&self, testo: &[char]) -> bool {
        let trova = |m: &HashMap<usize, HashSet<u64>>, h| m.get(&testo.len()).is_some_and(|s| s.contains(&h));
        let h = self.impronta(testo);
        trova(&self.certi, h) || trova(&self.incerti, h)
    }
}

/// I segreti di una finestra. Le copie condividono lo stesso elenco.
#[derive(Clone, Default)]
pub struct Nascosti(Arc<Mutex<Dentro>>);

impl Nascosti {
    fn dentro(&self) -> MutexGuard<'_, Dentro> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Password, passphrase, OTP, risposte dei passi e cio' che si e' digitato senza eco.
    pub fn aggiungi(&self, segreto: &str) {
        // Un segreto su piu' righe non si vedrebbe mai intero su una.
        for riga in segreto.split(['\r', '\n']) {
            let c: Vec<char> = riga.chars().collect();
            if (MINIMO..=MASSIMO).contains(&c.len()) {
                let mut d = self.dentro();
                let h = d.impronta(&c);
                d.certi.entry(c.len()).or_default().insert(h);
            }
        }
    }

    /// Digitato di cui non si sa ancora se il server lo mostra: intanto si nasconde.
    pub fn dubita(&self, testo: &str) {
        let c: Vec<char> = testo.chars().collect();
        if (MINIMO..=MASSIMO).contains(&c.len()) {
            let mut d = self.dentro();
            let h = d.impronta(&c);
            d.incerti.entry(c.len()).or_default().insert(h);
        }
    }

    /// L'eco e' arrivata: era un testo qualunque. Un segreto certo resta tale.
    pub fn visto(&self, testo: &str) {
        let c: Vec<char> = testo.chars().collect();
        let mut d = self.dentro();
        let h = d.impronta(&c);
        if let Some(s) = d.incerti.get_mut(&c.len()) {
            s.remove(&h);
        }
    }

    /// Aggiunge quelli di un'altra finestra: una scheda duplicata usa la stessa connessione. La chiave
    /// passa di qua, quindi vale solo se questo elenco e' ancora vuoto.
    pub fn eredita(&self, da: &Nascosti) {
        if Arc::ptr_eq(&self.0, &da.0) {
            return;
        }
        let (chiave, certi, incerti) = {
            let d = da.dentro();
            (d.chiave.clone(), d.certi.clone(), d.incerti.clone())
        };
        let mut d = self.dentro();
        if d.certi.is_empty() && d.incerti.is_empty() {
            *d = Dentro { chiave, certi, incerti };
        }
    }

    /// Righe logiche senza segreti: quelle mandate a capo dal terminale tornano intere.
    pub fn filtra(&self, righe: &[Riga]) -> Vec<String> {
        let d = self.dentro();
        let mut lunghezze: Vec<usize> = d
            .certi
            .iter()
            .chain(&d.incerti)
            .filter(|(_, s)| !s.is_empty())
            .map(|(n, _)| *n)
            .collect();
        // Prima i piu' lunghi: uno puo' contenerne un altro.
        lunghezze.sort_unstable_by(|a, b| b.cmp(a));
        lunghezze.dedup();
        let mut uscita = Vec::new();
        let mut i = 0;
        while i < righe.len() {
            // Una catena di righe in cui un segreto puo' passare da una all'altra.
            let mut fine = i + 1;
            while fine < righe.len() && (righe[fine].continua || righe[fine - 1].piena) {
                fine += 1;
            }
            uscita.extend(d.catena(&righe[i..fine], &lunghezze));
            i = fine;
        }
        uscita
    }
}

impl Dentro {
    fn catena(&self, righe: &[Riga], lunghezze: &[usize]) -> Vec<String> {
        let mut testo: Vec<char> = Vec::new();
        // Dove comincia una riga nuova e non la continuazione di un'altra.
        let mut inizi = HashSet::new();
        for (n, r) in righe.iter().enumerate() {
            if n > 0 && !r.continua {
                inizi.insert(testo.len());
            }
            testo.extend(r.testo.chars());
        }
        // Tutto cio' che cade in un segreto, anche dove due si sovrappongono.
        let mut coperto = vec![false; testo.len()];
        for n in lunghezze {
            for (da, pezzo) in testo.windows(*n).enumerate() {
                if self.contiene(pezzo) {
                    coperto[da..da + n].fill(true);
                }
            }
        }
        let mut uscita = vec![String::new()];
        for (i, c) in testo.iter().enumerate() {
            if inizi.contains(&i) {
                uscita.push(String::new());
            }
            let riga = uscita.last_mut().expect("ce n'e' sempre una");
            if !coperto[i] {
                riga.push(*c);
            } else if i == 0 || !coperto[i - 1] {
                riga.push_str(SEGNAPOSTO);
            }
        }
        if inizi.contains(&testo.len()) {
            uscita.push(String::new());
        }
        for r in &mut uscita {
            r.truncate(r.trim_end().len());
        }
        uscita
    }
}

#[cfg(test)]
mod prove {
    use super::*;

    fn riga(testo: &str) -> Riga {
        Riga {
            testo: testo.into(),
            continua: false,
            piena: false,
        }
    }

    #[test]
    fn toglie_i_segreti_e_lascia_il_resto() {
        let n = Nascosti::default();
        n.aggiungi("MARCATO-1");
        n.aggiungi("abc"); // troppo corto
        let righe = [riga("eco MARCATO-1 e MARCATO-1!  "), riga("abc"), riga("")];
        assert_eq!(n.filtra(&righe), ["eco [nascosto] e [nascosto]!", "abc", ""]);
    }

    #[test]
    fn anche_spezzato_tra_due_righe() {
        let n = Nascosti::default();
        n.aggiungi("MARCATO");
        let spezzate = |continua, piena| {
            [
                Riga {
                    piena,
                    ..riga("xxxMARC")
                },
                Riga {
                    continua,
                    ..riga("ATO fine")
                },
            ]
        };
        assert_eq!(n.filtra(&spezzate(true, true)), ["xxx[nascosto] fine"]);
        assert_eq!(n.filtra(&spezzate(false, true)), ["xxx[nascosto]", " fine"]);
        assert_eq!(n.filtra(&spezzate(false, false)), ["xxxMARC", "ATO fine"]);
    }

    #[test]
    fn segreti_sovrapposti() {
        let n = Nascosti::default();
        n.aggiungi("abcdef");
        n.aggiungi("defghi");
        n.aggiungi("cdef");
        assert_eq!(n.filtra(&[riga("-abcdefghi-cdef-")]), ["-[nascosto]-[nascosto]-"]);
    }

    #[test]
    fn il_dubbio_si_scioglie_ma_un_segreto_no() {
        let n = Nascosti::default();
        n.dubita("ls -la");
        assert_eq!(n.filtra(&[riga("$ ls -la")]), ["$ [nascosto]"]);
        n.visto("ls -la");
        assert_eq!(n.filtra(&[riga("$ ls -la")]), ["$ ls -la"]);
        n.aggiungi("MARCATO");
        n.visto("MARCATO");
        assert_eq!(n.filtra(&[riga("MARCATO")]), ["[nascosto]"]);
    }

    #[test]
    fn piu_righe_accenti_e_copia_della_scheda() {
        let n = Nascosti::default();
        n.aggiungi("prima-parte\r\nseconda-è");
        let copia = Nascosti::default();
        copia.eredita(&n);
        n.eredita(&n);
        for x in [n, copia] {
            assert_eq!(
                x.filtra(&[riga("a prima-parte"), riga("b seconda-è")]),
                ["a [nascosto]", "b [nascosto]"]
            );
        }
    }
}
