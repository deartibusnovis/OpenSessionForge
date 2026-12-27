//! Chiave casuale da 256 bit e codice di recupero, che la contiene per intero.

use std::fmt;

use blake2::{Blake2s256, Digest};
use zeroize::Zeroizing;

use crate::ErroreSincronia;

pub(crate) const BYTE: usize = 32;
const CONTROLLO: usize = 3;
/// Base32 di Crockford: senza I, L, O e U, che si confondono leggendo o ricopiando.
const ALFABETO: &[u8; 32] = b"0123456789ABCDEFGHJKMNPQRSTVWXYZ";
/// 35 byte in gruppi da 5 bit.
const CARATTERI: usize = (BYTE + CONTROLLO) * 8 / 5;

/// Sullo heap: spostandola non restano copie da azzerare.
#[derive(Clone)]
pub struct Chiave(Box<Zeroizing<[u8; BYTE]>>);

impl fmt::Debug for Chiave {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Chiave(***)")
    }
}

fn controllo(chiave: &[u8]) -> [u8; CONTROLLO] {
    let h = Blake2s256::new()
        .chain_update(b"osf-sincronia codice 1")
        .chain_update(chiave)
        .finalize();
    [h[0], h[1], h[2]]
}

impl Chiave {
    pub fn casuale() -> Result<Self, ErroreSincronia> {
        let mut c = Box::new(Zeroizing::new([0; BYTE]));
        getrandom::fill(&mut **c).map_err(|_| ErroreSincronia::Crittografia)?;
        Ok(Self(c))
    }

    pub(crate) fn byte(&self) -> &[u8; BYTE] {
        &self.0
    }

    /// Chiave e controllo in 14 gruppi da 4 caratteri. Vale quanto la chiave: va trattato come un segreto.
    pub fn codice(&self) -> Zeroizing<String> {
        let mut dati = Zeroizing::new([0u8; BYTE + CONTROLLO]);
        dati[..BYTE].copy_from_slice(self.byte());
        dati[BYTE..].copy_from_slice(&controllo(self.byte()));
        let mut codice = Zeroizing::new(String::with_capacity(CARATTERI + CARATTERI / 4));
        for i in 0..CARATTERI {
            if i > 0 && i % 4 == 0 {
                codice.push('-');
            }
            let valore = (0..5).fold(0, |v, b| {
                let bit = i * 5 + b;
                v << 1 | (dati[bit / 8] >> (7 - bit % 8) & 1)
            });
            codice.push(char::from(ALFABETO[usize::from(valore)]));
        }
        codice
    }

    /// Accetta minuscole, spazi, trattini e gli scambi piu' comuni (O per 0, I o L per 1).
    pub fn da_codice(codice: &str) -> Result<Self, ErroreSincronia> {
        let mut dati = Zeroizing::new([0u8; BYTE + CONTROLLO]);
        let mut n = 0;
        for c in codice.chars().filter(|c| !c.is_whitespace() && *c != '-') {
            let c = match c.to_ascii_uppercase() {
                'O' => '0',
                'I' | 'L' => '1',
                c => c,
            };
            let valore = ALFABETO.iter().position(|a| char::from(*a) == c);
            let valore = valore
                .filter(|_| n < CARATTERI)
                .ok_or(ErroreSincronia::CodiceNonValido)?;
            for b in 0..5 {
                let bit = n * 5 + b;
                dati[bit / 8] |= ((valore >> (4 - b) & 1) as u8) << (7 - bit % 8);
            }
            n += 1;
        }
        if n != CARATTERI || controllo(&dati[..BYTE]) != dati[BYTE..] {
            return Err(ErroreSincronia::CodiceNonValido);
        }
        let mut c = Box::new(Zeroizing::new([0; BYTE]));
        c.copy_from_slice(&dati[..BYTE]);
        Ok(Self(c))
    }
}

#[cfg(test)]
mod test {
    use super::*;

    #[test]
    fn codice_andata_e_ritorno() {
        let c = Chiave::casuale().unwrap();
        let codice = c.codice();
        assert_eq!(codice.split('-').count(), 14);
        assert_eq!(Chiave::da_codice(&codice).unwrap().byte(), c.byte());
        let trascritto = codice
            .to_lowercase()
            .replace('-', " ")
            .replace('0', "o")
            .replace('1', "l");
        assert_eq!(Chiave::da_codice(&trascritto).unwrap().byte(), c.byte());
        assert_eq!(format!("{c:?}"), "Chiave(***)");
    }

    #[test]
    fn codice_sbagliato() {
        let codice = Chiave::casuale().unwrap().codice().to_string();
        let mut altro: Vec<char> = codice.chars().collect();
        altro[0] = if altro[0] == 'A' { 'B' } else { 'A' };
        let altro: String = altro.into_iter().collect();
        for c in [
            altro.as_str(),
            "",
            &codice[..codice.len() - 1],
            &format!("{codice}0"),
            "U",
        ] {
            assert_eq!(Chiave::da_codice(c).unwrap_err(), ErroreSincronia::CodiceNonValido);
        }
    }
}
