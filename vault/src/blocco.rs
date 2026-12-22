//! Blocco di una sessione o dell'app (R15): password temporanea e attesa dopo i tentativi errati.
//!
//! Della password temporanea resta in memoria solo l'impronta Argon2id con un sale casuale, azzerata
//! alla distruzione. Qui niente si puo' serializzare: su disco e nei log non ci arriva.

use std::fmt;
use std::time::Duration;

use crate::cifra::{Chiave, Kdf};
use crate::{ErroreVault, Segreto};

/// Lunghezza minima, in caratteri, di una password temporanea. Vale fino allo sblocco e i tentativi
/// sono rallentati, quindi puo' essere molto piu' corta di quella principale.
pub const TEMPORANEA_MINIMA: usize = 4;

/// Impronta di una password temporanea.
pub struct Temporanea {
    kdf: Kdf,
    impronta: Chiave,
}

impl fmt::Debug for Temporanea {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Temporanea(***)")
    }
}

impl Temporanea {
    /// Impiega qualche decimo di secondo, come [`Temporanea::verifica`]: fuori dal thread dell'interfaccia.
    pub fn nuova(password: &Segreto) -> Result<Self, ErroreVault> {
        if password.esponi().chars().count() < TEMPORANEA_MINIMA {
            return Err(ErroreVault::TemporaneaCorta);
        }
        let kdf = Kdf::nuovo()?;
        let impronta = kdf.deriva(password)?;
        Ok(Self { kdf, impronta })
    }

    pub fn verifica(&self, password: &Segreto) -> Result<bool, ErroreVault> {
        let prova = self.kdf.deriva(password)?;
        // Confronto a tempo costante: non si esce al primo byte diverso.
        let diversi = prova
            .byte()
            .iter()
            .zip(self.impronta.byte())
            .fold(0, |d, (a, b)| d | (a ^ b));
        Ok(diversi == 0)
    }
}

/// Tentativi senza attesa.
const LIBERI: u32 = 3;
const ATTESA_MASSIMA: Duration = Duration::from_secs(60);

/// Attesa crescente dopo i tentativi errati: tre liberi, poi 2, 4, 8... fino a 60 secondi.
/// I tempi arrivano da fuori, da un orologio che non torna indietro.
#[derive(Debug, Clone)]
pub struct Tentativi {
    errati: u32,
    fino_a: Duration,
}

impl Tentativi {
    pub const NUOVI: Self = Self {
        errati: 0,
        fino_a: Duration::ZERO,
    };

    /// Quanto manca al prossimo tentativo ammesso; zero se si puo' provare subito.
    pub fn attesa(&self, ora: Duration) -> Duration {
        self.fino_a.saturating_sub(ora)
    }

    pub fn errato(&mut self, ora: Duration) {
        self.errati = self.errati.saturating_add(1);
        if self.errati >= LIBERI {
            let secondi = 2u64 << (self.errati - LIBERI).min(10);
            self.fino_a = ora + Duration::from_secs(secondi).min(ATTESA_MASSIMA);
        }
    }

    pub fn riuscito(&mut self) {
        *self = Self::NUOVI;
    }
}

#[cfg(test)]
mod test {
    use super::*;

    #[test]
    fn password_temporanea() {
        let t = Temporanea::nuova(&Segreto::new("perché")).unwrap();
        assert!(t.verifica(&Segreto::new("perché")).unwrap());
        // La stessa lettera scritta come e + accento.
        assert!(t.verifica(&Segreto::new("perche\u{301}")).unwrap());
        for errata in ["perche", "Perché", "perché ", ""] {
            assert!(!t.verifica(&Segreto::new(errata)).unwrap(), "{errata}");
        }
        assert!(!format!("{t:?}").contains("perch"));
        assert!(matches!(
            Temporanea::nuova(&Segreto::new("abc")),
            Err(ErroreVault::TemporaneaCorta)
        ));
    }

    #[test]
    fn attesa_crescente() {
        let s = Duration::from_secs;
        let mut t = Tentativi::NUOVI;
        let mut ora = s(100);
        let mut attese = Vec::new();
        for _ in 0..10 {
            t.errato(ora);
            attese.push(t.attesa(ora).as_secs());
            ora += t.attesa(ora);
            assert_eq!(t.attesa(ora), Duration::ZERO);
        }
        assert_eq!(attese, [0, 0, 2, 4, 8, 16, 32, 60, 60, 60]);
        t.riuscito();
        t.errato(ora);
        assert_eq!(t.attesa(ora), Duration::ZERO);
        // Un numero enorme di errori non manda in overflow.
        t.errati = u32::MAX;
        t.errato(ora);
        assert_eq!(t.attesa(ora), s(60));
    }
}
