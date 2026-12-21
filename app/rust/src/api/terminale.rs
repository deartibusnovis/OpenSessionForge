//! API per il terminale SSH: connessione, flusso di output verso Dart, input e resize.
//! Spike: solo profilo a password o chiave; la richiesta interattiva arrivera' con il vault.

use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use anyhow::{Result, anyhow};
use flutter_rust_bridge::frb;
use osf_ssh::{Destinazione, Domanda, EventoShell, Fattore, LetturaShell, Profilo, Risponditore, ScritturaShell, Segreto, Sessione};
use tokio::sync::Mutex;

use crate::frb_generated::StreamSink;

/// Parametri di connessione inseriti nella schermata di prova.
pub struct ParametriSsh {
    pub host: String,
    pub porta: u16,
    /// Impronta attesa della chiave host, `SHA256:...`.
    pub impronta_host: String,
    pub utente: String,
    pub password: Option<String>,
    pub chiave: Option<String>,
    pub passphrase: Option<String>,
}

/// Evento del terminale verso Dart (struttura piatta: niente enum con dati lato Dart).
pub struct EventoTerminale {
    pub dati: Vec<u8>,
    /// Stato di uscita del comando remoto, quando arriva.
    pub uscita: Option<u32>,
    /// Vero sull'ultimo evento: il canale e' chiuso.
    pub chiuso: bool,
}

#[frb(ignore)]
struct NessunaRisposta;

impl Risponditore for NessunaRisposta {
    fn rispondi(&mut self, _: &str, _: &[Domanda]) -> Option<Vec<Segreto>> {
        None
    }
}

#[frb(opaque)]
pub struct Terminale {
    sessione: Arc<Mutex<Option<Sessione>>>,
    lettura: Mutex<Option<LetturaShell>>,
    scrittura: ScritturaShell,
}

impl Terminale {
    /// Connette, autentica e apre una shell `xterm-256color`.
    pub async fn connetti(p: ParametriSsh, colonne: u32, righe: u32) -> Result<Terminale> {
        let mut fattori = Vec::new();
        if let Some(c) = p.chiave.filter(|c| !c.is_empty()) {
            fattori.push(Fattore::Chiave {
                privata: PathBuf::from(c),
                passphrase: p.passphrase.filter(|s| !s.is_empty()).map(Segreto::new),
            });
        }
        if let Some(pw) = p.password.filter(|s| !s.is_empty()) {
            fattori.push(Fattore::Password(Segreto::new(pw)));
        }
        let dest = Destinazione {
            host: p.host,
            porta: p.porta,
            impronta_host: p.impronta_host,
            timeout: Duration::from_secs(15),
        };
        let profilo = Profilo { utente: p.utente, fattori };
        let sessione = osf_ssh::connetti(&dest, &profilo, &mut NessunaRisposta).await.map_err(|e| anyhow!("{e}"))?;
        let (lettura, scrittura) =
            sessione.apri_shell("xterm-256color", colonne, righe).await.map_err(|e| anyhow!("{e}"))?;
        Ok(Terminale {
            sessione: Arc::new(Mutex::new(Some(sessione))),
            lettura: Mutex::new(Some(lettura)),
            scrittura,
        })
    }

    /// Flusso dell'output remoto; va chiamato una sola volta.
    pub async fn uscita(&self, sink: StreamSink<EventoTerminale>) -> Result<()> {
        let mut lettura = self.lettura.lock().await.take().ok_or_else(|| anyhow!("flusso gia' aperto"))?;
        let sessione = self.sessione.clone();
        tokio::spawn(async move {
            while let Some(ev) = lettura.leggi().await {
                let e = match ev {
                    EventoShell::Dati(dati) => EventoTerminale { dati, uscita: None, chiuso: false },
                    EventoShell::Uscita(c) => EventoTerminale { dati: Vec::new(), uscita: Some(c), chiuso: false },
                };
                if sink.add(e).is_err() {
                    break;
                }
            }
            let _ = sink.add(EventoTerminale { dati: Vec::new(), uscita: None, chiuso: true });
            if let Some(s) = sessione.lock().await.take() {
                s.chiudi().await;
            }
        });
        Ok(())
    }

    pub async fn scrivi(&self, dati: Vec<u8>) -> Result<()> {
        self.scrittura.scrivi(&dati).await.map_err(|e| anyhow!("{e}"))
    }

    pub async fn ridimensiona(&self, colonne: u32, righe: u32) -> Result<()> {
        self.scrittura.ridimensiona(colonne, righe).await.map_err(|e| anyhow!("{e}"))
    }

    pub async fn chiudi(&self) -> Result<()> {
        let _ = self.scrittura.chiudi().await;
        if let Some(s) = self.sessione.lock().await.take() {
            s.chiudi().await;
        }
        Ok(())
    }
}

