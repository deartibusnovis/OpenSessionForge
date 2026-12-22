//! Sostituisce nell'output i segreti appena inviati, se il server li rimanda indietro.
//!
//! Succede quando il prompt non era una vera richiesta di password: l'eco e' attiva, oppure la
//! shell ripete il testo in un errore. Si cerca il segreto identico: se il server lo spezza o lo
//! trasforma non viene riconosciuto.

use std::time::Duration;

use zeroize::Zeroizing;

const SEGNAPOSTO: &[u8] = "\u{2022}\u{2022}\u{2022}".as_bytes();
/// Per quanto tempo dopo l'invio si cerca il segreto.
pub const DURATA: Duration = Duration::from_secs(10);
/// Per quanto si trattiene un possibile inizio del segreto in fondo a un blocco.
pub const TRATTIENE: Duration = Duration::from_millis(150);

struct Voce {
    segreto: Zeroizing<Vec<u8>>,
    fino: Duration,
}

#[derive(Default)]
pub struct Maschera {
    voci: Vec<Voce>,
    /// Fine dell'ultimo blocco, che potrebbe essere l'inizio di un segreto.
    coda: Zeroizing<Vec<u8>>,
    coda_fino: Duration,
}

impl Maschera {
    pub fn aggiungi(&mut self, segreto: &str, ora: Duration) {
        self.voci.push(Voce {
            segreto: Zeroizing::new(segreto.as_bytes().to_vec()),
            fino: ora + DURATA,
        });
        // Il piu' lungo per primo: uno puo' essere l'inizio dell'altro.
        self.voci.sort_by_key(|v| std::cmp::Reverse(v.segreto.len()));
    }

    pub fn filtra(&mut self, dati: &[u8], ora: Duration) -> Vec<u8> {
        if self.voci.is_empty() {
            return dati.to_vec();
        }
        let mut tutto = Zeroizing::new(Vec::with_capacity(self.coda.len() + dati.len()));
        tutto.extend_from_slice(&self.coda);
        tutto.extend_from_slice(dati);
        let mut out = Vec::with_capacity(tutto.len());
        let mut i = 0;
        while i < tutto.len() {
            let resto = &tutto[i..];
            if self
                .voci
                .iter()
                .any(|v| v.segreto.len() > resto.len() && v.segreto.starts_with(resto))
            {
                break;
            }
            match self.voci.iter().find(|v| resto.starts_with(&v.segreto)) {
                Some(v) => {
                    out.extend_from_slice(SEGNAPOSTO);
                    i += v.segreto.len();
                }
                None => {
                    out.push(tutto[i]);
                    i += 1;
                }
            }
        }
        self.coda = Zeroizing::new(tutto[i..].to_vec());
        self.coda_fino = ora + TRATTIENE;
        out
    }

    pub fn scadenza(&self) -> Option<Duration> {
        let coda = (!self.coda.is_empty()).then_some(self.coda_fino);
        self.voci.iter().map(|v| v.fino).chain(coda).min()
    }

    /// Lascia andare la coda ferma da un po' e dimentica i segreti scaduti.
    pub fn scade(&mut self, ora: Duration) -> Vec<u8> {
        self.voci.retain(|v| v.fino > ora);
        if self.coda_fino <= ora || self.voci.is_empty() {
            return self.libera_coda();
        }
        Vec::new()
    }

    pub fn svuota(&mut self) -> Vec<u8> {
        let coda = self.libera_coda();
        self.voci.clear();
        coda
    }

    /// Una coda che e' essa stessa un segreto intero (inizio di uno piu' lungo) va mascherata.
    fn libera_coda(&mut self) -> Vec<u8> {
        let coda = std::mem::take(&mut self.coda);
        if self.voci.iter().any(|v| v.segreto == coda) {
            return SEGNAPOSTO.to_vec();
        }
        coda.to_vec()
    }
}
