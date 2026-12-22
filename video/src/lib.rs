//! Registrazione del desktop remoto in un file MP4 (R14).
//!
//! Riceve le immagini RGBA gia' decodificate per la scheda RDP, quindi non riprende il resto dello
//! schermo. Su Windows usa il codificatore H.264 del sistema (Media Foundation), senza librerie
//! aggiuntive. Un fotogramma si scrive solo quando l'immagine cambia e dura fino al successivo.
//! Il registratore resta nel thread che lo ha creato: la codifica non deve rallentare la sessione.

use std::fmt;
use std::path::Path;
use std::time::Duration;

mod sessione;
pub use sessione::RegistrazioneVideo;
#[cfg(windows)]
mod windows_mf;
#[cfg(windows)]
pub use windows_mf::{Registratore, esamina};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErroreVideo {
    /// Dimensioni dispari, nulle o diverse da quelle iniziali, o immagine incompleta.
    Dimensioni,
    /// Chiusa prima di ricevere un'immagine.
    Vuoto,
    /// Errore del sistema di codifica o del disco.
    Sistema(String),
}

impl fmt::Display for ErroreVideo {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Dimensioni => write!(f, "risoluzione non valida o cambiata durante la registrazione"),
            Self::Vuoto => write!(f, "nessuna immagine da registrare"),
            Self::Sistema(e) => write!(f, "{e}"),
        }
    }
}

impl std::error::Error for ErroreVideo {}

/// Scrive un video fotogramma per fotogramma. I tempi partono dalla prima immagine.
pub trait Codificatore: Sized {
    fn avvia(file: &Path, larghezza: usize, altezza: usize) -> Result<Self, ErroreVideo>;
    /// Immagine RGBA cambiata all'istante `quando`.
    fn fotogramma(&mut self, rgba: &[u8], quando: Duration) -> Result<(), ErroreVideo>;
    /// Tiene l'ultima immagine fino a `fine` e completa il file.
    fn chiudi(self, fine: Duration) -> Result<(), ErroreVideo>;
}

/// Dati di un video riletto, per le verifiche.
#[derive(Debug, Clone, PartialEq)]
pub struct Esame {
    pub larghezza: u32,
    pub altezza: u32,
    pub durata_ms: u64,
    pub fotogrammi: u32,
    /// Ultimo fotogramma, RGB dall'alto in basso.
    pub ultimo: Vec<u8>,
}

/// Da RGBA a NV12 (BT.709, 16-235), il formato nativo del codificatore: un piano di luminosita' e
/// uno di colore a meta' risoluzione. Farlo qui evita il convertitore di Windows, che porta il video
/// a fotogrammi fissi e codifica anche lo schermo fermo. I lati si riducono al pari, come vuole H.264.
pub fn converti(rgba: &[u8], larghezza: usize, altezza: usize) -> Result<Vec<u8>, ErroreVideo> {
    let (w, h) = (larghezza & !1, altezza & !1);
    if w == 0 || h == 0 || rgba.len() != larghezza * altezza * 4 {
        return Err(ErroreVideo::Dimensioni);
    }
    let mut out = vec![0u8; w * h * 3 / 2];
    let (luci, colori) = out.split_at_mut(w * h);
    let coppie = rgba.chunks_exact(larghezza * 8);
    for ((righe, y), uv) in coppie.zip(luci.chunks_exact_mut(w * 2)).zip(colori.chunks_exact_mut(w)) {
        let (sopra, sotto) = righe.split_at(larghezza * 4);
        let (y0, y1) = y.split_at_mut(w);
        let quadrati = sopra.as_chunks::<8>().0.iter().zip(sotto.as_chunks::<8>().0);
        let uscite = y0.as_chunks_mut::<2>().0.iter_mut().zip(y1.as_chunks_mut::<2>().0);
        for (((a, b), (ya, yb)), c) in quadrati.zip(uscite).zip(uv.as_chunks_mut::<2>().0) {
            *ya = [luce(a[0], a[1], a[2]), luce(a[4], a[5], a[6])];
            *yb = [luce(b[0], b[1], b[2]), luce(b[4], b[5], b[6])];
            let somma = |i: usize| i32::from(a[i]) + i32::from(a[i + 4]) + i32::from(b[i]) + i32::from(b[i + 4]);
            let (r, g, bl) = (somma(0), somma(1), somma(2));
            // Coefficienti per 65536, divisi per i quattro pixel sommati.
            c[0] = (((-6_596 * r - 22_189 * g + 28_785 * bl + (1 << 17)) >> 18) + 128) as u8;
            c[1] = (((28_785 * r - 26_145 * g - 2_640 * bl + (1 << 17)) >> 18) + 128) as u8;
        }
    }
    Ok(out)
}

fn luce(r: u8, g: u8, b: u8) -> u8 {
    let (r, g, b) = (i32::from(r), i32::from(g), i32::from(b));
    (((11_966 * r + 40_254 * g + 4_064 * b + (1 << 15)) >> 16) + 16) as u8
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn converte_i_colori_e_riduce_al_pari() {
        let pieno = |c: [u8; 3]| converti(&[c[0], c[1], c[2], 0].repeat(15), 5, 3).unwrap();
        // Valori di riferimento BT.709 a intervallo limitato; 5x3 diventa 4x2.
        for (rgb, y, u, v) in [
            ([0, 0, 0], 16, 128, 128),
            ([255, 255, 255], 235, 128, 128),
            ([255, 0, 0], 63, 102, 240),
            ([0, 255, 0], 173, 42, 26),
            ([0, 0, 255], 32, 240, 118),
        ] {
            let attesi = [vec![y; 8], vec![u, v, u, v]].concat();
            assert_eq!(pieno(rgb), attesi, "{rgb:?}");
        }
        assert_eq!(converti(&[0; 60], 4, 3), Err(ErroreVideo::Dimensioni));
        assert_eq!(converti(&[0; 4], 1, 1), Err(ErroreVideo::Dimensioni));
    }
}
