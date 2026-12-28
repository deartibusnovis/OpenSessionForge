//! Avviso di nuova versione e aggiornamento con un clic, verso Dart. La logica sta nel crate
//! `osf-aggiornamento`: qui si tengono solo la versione trovata e il canale verso `osf-aggiorna`.

use std::process::ChildStdin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, PoisonError};

use anyhow::{anyhow, bail, Context, Result};
use flutter_rust_bridge::frb;
use osf_aggiornamento::installa::Installazione;
use osf_aggiornamento::rpm::Rpm;
use osf_aggiornamento::{configurato, Avviso, Fonte, PIATTAFORMA};

use super::albero::percorso_archivio;
use crate::frb_generated::StreamSink;

static TROVATA: Mutex<Option<Avviso>> = Mutex::new(None);
static ANNULLATO: AtomicBool = AtomicBool::new(false);
/// Aperto finche' l'app e' viva: quando si chiude, `osf-aggiorna` procede.
static CANALE: Mutex<Option<ChildStdin>> = Mutex::new(None);

/// Novita' di una versione.
pub struct NovitaVersione {
    pub versione: String,
    /// `AAAA-MM-GG`.
    pub data: String,
    pub voci: Vec<String>,
}

pub struct VersioneTrovata {
    pub versione: String,
    pub novita: Vec<NovitaVersione>,
}

fn fonte() -> Result<Fonte> {
    Fonte::produzione().context("in questa versione gli aggiornamenti non sono attivi")
}

fn semplice(e: impl std::fmt::Display) -> anyhow::Error {
    anyhow!("{e}")
}

/// Falso se questa build non sa da dove aggiornarsi.
#[frb(sync)]
pub fn aggiornamenti_attivi() -> bool {
    // Su Linux solo l'app installata dal pacchetto: una copia estratta a mano non e' di dnf.
    configurato() && (cfg!(windows) || Rpm::corrente().is_some())
}

/// Cerca una versione piu' recente di `installata`; `None` se non c'e'.
pub fn cerca_versione(installata: String) -> Result<Option<VersioneTrovata>> {
    let installata = installata.parse().map_err(semplice)?;
    let avviso = fonte()?.cerca(installata, PIATTAFORMA).map_err(semplice)?;
    let trovata = avviso.as_ref().map(|a| VersioneTrovata {
        versione: a.versione.to_string(),
        novita: a
            .novita
            .iter()
            .map(|n| NovitaVersione {
                versione: n.versione.to_string(),
                data: n.data.clone(),
                voci: n.voci.clone(),
            })
            .collect(),
    });
    *TROVATA.lock().unwrap_or_else(PoisonError::into_inner) = avviso;
    Ok(trovata)
}

/// Scarica, verifica ed estrae la versione trovata; l'app in uso non viene toccata. Manda la
/// frazione scaricata, da 0 a 1; lo stream finisce quando e' tutto pronto.
pub fn scarica_versione(avanzamento: StreamSink<f64>) {
    if let Err(e) = scarica(&avanzamento) {
        let _ = avanzamento.add_error(e);
    }
}

fn scarica(avanzamento: &StreamSink<f64>) -> Result<()> {
    ANNULLATO.store(false, Ordering::Relaxed);
    let avviso = TROVATA
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clone();
    let avviso = avviso.context("nessuna versione da scaricare")?;
    let rpm = Rpm::corrente();
    let installazione = Installazione::corrente()?;
    if rpm.is_none() {
        installazione.controlla().map_err(semplice)?; // prima di scaricare per niente
    }
    let totale = avviso.pacchetto.dimensione as f64;
    let mut ultimo = 0;
    let fonte = fonte()?;
    let pacchetto = fonte
        .scarica_pacchetto(&avviso, &mut |byte| {
            let percento = (byte as f64 / totale * 100.0) as u32;
            if percento != ultimo {
                ultimo = percento;
                let _ = avanzamento.add(f64::from(percento) / 100.0);
            }
            !ANNULLATO.load(Ordering::Relaxed)
        })
        .map_err(semplice)?;
    match rpm {
        Some(rpm) => {
            let catalogo = fonte.scarica_catalogo(avviso.versione).map_err(semplice)?;
            rpm.prepara(&catalogo, &pacchetto).map_err(semplice)
        }
        None => installazione.prepara(&pacchetto).map_err(semplice),
    }
}

#[frb(sync)]
pub fn annulla_scaricamento() {
    ANNULLATO.store(true, Ordering::Relaxed);
}

/// Avvia `osf-aggiorna`, che sostituisce l'app appena questa si chiude: chi chiama deve uscire.
/// Su Fedora installa subito, chiedendo la password, e `osf-aggiorna` riapre soltanto: puo' durare
/// qualche minuto, e se fallisce l'app resta com'era.
pub fn installa_alla_chiusura(percorso_archivio_app: Option<String>) -> Result<()> {
    let mut canale = CANALE.lock().unwrap_or_else(PoisonError::into_inner);
    if canale.is_some() {
        bail!("l'aggiornamento è già in corso");
    }
    let versione = TROVATA
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .as_ref()
        .map(|a| a.versione.to_string());
    let archivio = percorso_archivio(percorso_archivio_app)?;
    let dati = archivio.parent().context("cartella dei dati non trovata")?;
    let versione = versione.context("nessuna versione da installare")?;
    let avviato = match Rpm::corrente() {
        Some(rpm) => rpm.installa(dati, &versione).and_then(|()| rpm.riapri()),
        None => Installazione::corrente()?.avvia(dati, &versione),
    };
    *canale = Some(avviato.map_err(semplice)?);
    Ok(())
}

/// Da chiamare quando la finestra si vede: conferma a `osf-aggiorna` che questa versione funziona.
/// Restituisce il motivo se l'ultimo aggiornamento e' stato annullato.
pub fn app_avviata() -> Option<String> {
    if let Some(rpm) = Rpm::corrente() {
        rpm.pulisci(); // uno scaricamento mai installato
        return None;
    }
    Installazione::corrente().ok()?.avviata()
}
