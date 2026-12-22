//! Registrazione del desktop remoto in un file MP4 (R14, prova di fattibilita').
//!
//! Riceve le immagini RGBA gia' decodificate per la scheda RDP, quindi non riprende il resto dello
//! schermo. Su Windows usa il codificatore H.264 del sistema (Media Foundation), senza librerie
//! aggiuntive. Un fotogramma si scrive solo quando l'immagine cambia e dura fino al successivo.
//! Il registratore resta nel thread che lo ha creato: la codifica non deve rallentare la sessione.

use std::fmt;
#[cfg(windows)]
mod windows_mf;
#[cfg(windows)]
pub use windows_mf::{Registratore, esamina};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErroreVideo {
    /// Dimensioni dispari, nulle o diverse da quelle iniziali, o immagine incompleta.
    Dimensioni,
    /// Errore del sistema di codifica o del disco.
    Sistema(String),
}

impl fmt::Display for ErroreVideo {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Dimensioni => write!(f, "dimensioni dell'immagine non valide"),
            Self::Sistema(e) => write!(f, "{e}"),
        }
    }
}

impl std::error::Error for ErroreVideo {}

/// Dati di un video riletto, per le verifiche.
#[derive(Debug, Clone, PartialEq)]
pub struct Esame {
    pub larghezza: u32,
    pub altezza: u32,
    pub durata_ms: u64,
    pub fotogrammi: u32,
    /// Colore RGB al centro dell'ultimo fotogramma.
    pub centro_finale: [u8; 3],
}

/// Da RGBA (dall'alto in basso) a BGRX, l'ordine che vuole il codificatore. Le dimensioni si
/// riducono al pari: H.264 non accetta lati dispari.
pub fn converti(rgba: &[u8], larghezza: usize, altezza: usize) -> Result<Vec<u8>, ErroreVideo> {
    let (w, h) = (larghezza & !1, altezza & !1);
    if w == 0 || h == 0 || rgba.len() != larghezza * altezza * 4 {
        return Err(ErroreVideo::Dimensioni);
    }
    let mut out = Vec::with_capacity(w * h * 4);
    for riga in rgba.chunks_exact(larghezza * 4).take(h) {
        for p in riga[..w * 4].as_chunks::<4>().0 {
            out.extend_from_slice(&[p[2], p[1], p[0], 255]);
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn converte_e_riduce_al_pari() {
        // 3x3 con il colore uguale alla posizione: resta il quadrato 2x2 in alto a sinistra.
        let rgba: Vec<u8> = (0..9u8).flat_map(|i| [i, 100 + i, 200 + i, 0]).collect();
        let v = converti(&rgba, 3, 3).unwrap();
        let attesi: Vec<u8> = [0u8, 1, 3, 4]
            .iter()
            .flat_map(|i| [200 + i, 100 + i, *i, 255])
            .collect();
        assert_eq!(v, attesi);
        assert_eq!(converti(&rgba, 4, 3), Err(ErroreVideo::Dimensioni));
        assert_eq!(converti(&[0; 4], 1, 1), Err(ErroreVideo::Dimensioni));
    }
}
