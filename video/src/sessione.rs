//! Registrazione in corso: un thread proprio riceve l'ultima immagine e la codifica, cosi' una
//! codifica lenta salta fotogrammi invece di rallentare il desktop remoto.

use std::path::PathBuf;
use std::sync::{Arc, Condvar, Mutex, MutexGuard, mpsc};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use crate::{Codificatore, ErroreVideo};

/// Al massimo 10 fotogrammi al secondo.
const INTERVALLO: Duration = Duration::from_millis(100);

#[derive(Default)]
struct Coda {
    /// Solo l'ultima immagine: quelle arrivate mentre si codifica si sostituiscono.
    ultima: Option<(Vec<u8>, usize, usize, Instant)>,
    fine: Option<Instant>,
    /// Il thread e' terminato per un errore: inutile copiare altre immagini.
    guasta: bool,
}

#[derive(Default)]
struct Condivisa {
    coda: Mutex<Coda>,
    novita: Condvar,
}

impl Condivisa {
    fn coda(&self) -> MutexGuard<'_, Coda> {
        // Nessuna sezione critica puo' lasciare la coda a meta': un panic altrove non la invalida.
        self.coda.lock().unwrap_or_else(|e| e.into_inner())
    }
}

pub struct RegistrazioneVideo {
    condivisa: Arc<Condivisa>,
    filo: Option<JoinHandle<Result<(), ErroreVideo>>>,
}

impl RegistrazioneVideo {
    /// Crea il file e avvia il thread; gli errori di avvio tornano subito. `su_errore` si chiama al
    /// piu' una volta, dal thread, se la registrazione si interrompe da sola (disco pieno,
    /// risoluzione cambiata).
    pub fn avvia<C: Codificatore>(
        file: PathBuf,
        larghezza: usize,
        altezza: usize,
        su_errore: impl FnOnce(String) + Send + 'static,
    ) -> Result<Self, ErroreVideo> {
        let condivisa = Arc::new(Condivisa::default());
        let c = condivisa.clone();
        let (pronto, esito) = mpsc::channel();
        let filo = thread::Builder::new()
            .name("osf-video".into())
            .spawn(move || {
                // Il codificatore resta nel thread che lo crea.
                let codificatore = match C::avvia(&file, larghezza, altezza) {
                    Ok(v) => v,
                    Err(e) => {
                        let _ = pronto.send(Err(e.clone()));
                        return Err(e);
                    }
                };
                let _ = pronto.send(Ok(()));
                let fine = ciclo(codificatore, &c, (larghezza, altezza));
                if let Err(e) = &fine {
                    let chiesta = {
                        let mut coda = c.coda();
                        coda.guasta = true;
                        coda.fine.is_some()
                    };
                    // Se la chiusura e' stata chiesta, l'errore lo riporta `chiudi`.
                    if !chiesta {
                        su_errore(e.to_string());
                    }
                }
                fine
            })
            .map_err(|e| ErroreVideo::Sistema(e.to_string()))?;
        esito
            .recv()
            .unwrap_or_else(|_| Err(ErroreVideo::Sistema("codificatore terminato all'avvio".into())))?;
        Ok(Self {
            condivisa,
            filo: Some(filo),
        })
    }

    /// Il desktop e' cambiato. Copia l'immagine e torna subito.
    pub fn aggiungi(&self, rgba: &[u8], larghezza: usize, altezza: usize) {
        let mut coda = self.condivisa.coda();
        if !coda.guasta {
            coda.ultima = Some((rgba.to_vec(), larghezza, altezza, Instant::now()));
            self.condivisa.novita.notify_one();
        }
    }

    /// Scrive cio' che resta, completa il file e attende il thread.
    pub fn chiudi(mut self) -> Result<(), ErroreVideo> {
        self.ferma()
    }

    fn ferma(&mut self) -> Result<(), ErroreVideo> {
        let Some(filo) = self.filo.take() else { return Ok(()) };
        self.condivisa.coda().fine = Some(Instant::now());
        self.condivisa.novita.notify_one();
        filo.join()
            .unwrap_or_else(|_| Err(ErroreVideo::Sistema("thread del video terminato con panic".into())))
    }
}

impl Drop for RegistrazioneVideo {
    fn drop(&mut self) {
        let _ = self.ferma();
    }
}

fn ciclo<C: Codificatore>(mut codificatore: C, c: &Condivisa, iniziali: (usize, usize)) -> Result<(), ErroreVideo> {
    // Il video comincia con la prima immagine.
    let mut inizio = None;
    let mut prossimo = Instant::now();
    loop {
        let mut coda = c.coda();
        while coda.ultima.is_none() && coda.fine.is_none() {
            coda = c.novita.wait(coda).unwrap_or_else(|e| e.into_inner());
        }
        let resta = prossimo.saturating_duration_since(Instant::now());
        if coda.fine.is_none() && !resta.is_zero() {
            drop(c.novita.wait_timeout(coda, resta));
            continue;
        }
        let (immagine, fine) = (coda.ultima.take(), coda.fine);
        drop(coda);
        if let Some((rgba, larghezza, altezza, quando)) = immagine {
            if (larghezza, altezza) != iniziali {
                return Err(ErroreVideo::Dimensioni);
            }
            let zero = *inizio.get_or_insert(quando);
            codificatore.fotogramma(&rgba, quando - zero)?;
            prossimo = Instant::now() + INTERVALLO;
        }
        if let Some(fine) = fine {
            let zero = inizio.ok_or(ErroreVideo::Vuoto)?;
            return codificatore.chiudi(fine.saturating_duration_since(zero));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    /// Codificatore finto: annota nel "file" (una chiave) cio' che riceve.
    struct Finto {
        righe: Vec<(u8, Duration)>,
        file: PathBuf,
    }

    impl Codificatore for Finto {
        fn avvia(file: &Path, larghezza: usize, _: usize) -> Result<Self, ErroreVideo> {
            if larghezza == 0 {
                return Err(ErroreVideo::Dimensioni);
            }
            Ok(Self {
                righe: vec![],
                file: file.into(),
            })
        }
        fn fotogramma(&mut self, rgba: &[u8], quando: Duration) -> Result<(), ErroreVideo> {
            if rgba[0] == 255 {
                return Err(ErroreVideo::Sistema("disco pieno".into()));
            }
            self.righe.push((rgba[0], quando));
            Ok(())
        }
        fn chiudi(self, fine: Duration) -> Result<(), ErroreVideo> {
            let testo: String = self
                .righe
                .iter()
                .map(|(n, q)| format!("{n} {}\n", q.as_millis()))
                .collect();
            std::fs::write(&self.file, format!("{testo}fine {}\n", fine.as_millis()))
                .map_err(|e| ErroreVideo::Sistema(e.to_string()))
        }
    }

    fn file(nome: &str) -> PathBuf {
        std::env::temp_dir().join(format!("osf-video-{nome}-{}", std::process::id()))
    }

    #[test]
    fn salta_i_fotogrammi_di_troppo_e_tiene_l_ultimo() {
        let f = file("ritmo");
        let r = RegistrazioneVideo::avvia::<Finto>(f.clone(), 1, 1, |e| panic!("{e}")).unwrap();
        for n in 0..50u8 {
            r.aggiungi(&[n; 4], 1, 1);
            thread::sleep(Duration::from_millis(10));
        }
        r.chiudi().unwrap();
        let testo = std::fs::read_to_string(&f).unwrap();
        std::fs::remove_file(&f).unwrap();
        let righe: Vec<(&str, u64)> = testo
            .lines()
            .map(|r| r.split_once(' ').map(|(a, b)| (a, b.parse().unwrap())).unwrap())
            .collect();
        assert_eq!(righe[0].1, 0, "comincia con la prima immagine: {testo}");
        assert_eq!(righe[righe.len() - 2].0, "49", "l'ultima immagine c'e': {testo}");
        assert!((3..=12).contains(&righe.len()), "al massimo 10 al secondo: {testo}");
        assert!(righe.windows(2).all(|c| c[0].1 < c[1].1), "tempi crescenti: {testo}");
    }

    #[test]
    fn errori_all_avvio_durante_e_senza_immagini() {
        let avvio = RegistrazioneVideo::avvia::<Finto>(file("x"), 0, 1, |_| panic!("gia' riportato"));
        assert_eq!(avvio.err(), Some(ErroreVideo::Dimensioni));

        for (rgba, larghezza, atteso) in [([255; 4], 1, "disco pieno"), ([0; 4], 2, "risoluzione")] {
            let (invia, ricevi) = mpsc::channel();
            let r = RegistrazioneVideo::avvia::<Finto>(file("x"), 1, 1, move |e| invia.send(e).unwrap()).unwrap();
            r.aggiungi(&rgba, larghezza, 1);
            let e = ricevi.recv_timeout(Duration::from_secs(5)).unwrap();
            assert!(e.contains(atteso), "{e}");
            assert!(r.chiudi().is_err());
        }

        let vuota = RegistrazioneVideo::avvia::<Finto>(file("x"), 1, 1, |_| panic!("lo riporta chiudi")).unwrap();
        assert_eq!(vuota.chiudi(), Err(ErroreVideo::Vuoto));
    }
}
