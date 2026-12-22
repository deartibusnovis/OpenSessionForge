//! API per il terminale SSH: connessione, flusso di output verso Dart, input e resize.
//! Password e passphrase arrivano da Dart se digitate, oppure dal vault senza passare da Dart.

use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use anyhow::{anyhow, Result};
use flutter_rust_bridge::{frb, DartFnFuture};
use osf_ssh::{
    Destinazione, Domanda, EventoShell, Fattore, LetturaShell, Profilo, Risponditore,
    ScritturaShell, Segreto, Sessione,
};
use tokio::sync::Mutex;

use crate::api::vault::RiferimentoVault;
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
    /// Aggiunge la richiesta interattiva (keyboard-interactive) dopo gli altri fattori:
    /// copre i server solo interattivi e la MFA dopo chiave o password.
    pub interattiva: bool,
    /// Prende dal vault la passphrase (se c'e' `chiave`) o la password, invece che da qui sopra.
    pub vault: Option<RiferimentoVault>,
}

/// Domanda della richiesta interattiva, verso Dart.
pub struct DomandaSsh {
    pub testo: String,
    /// Falso per le risposte da nascondere (password, OTP).
    pub eco: bool,
}

/// Ricava l'impronta della chiave host senza autenticarsi, per la conferma al primo uso.
pub async fn sonda_impronta_ssh(host: String, porta: u16) -> Result<String> {
    let dest = Destinazione {
        host,
        porta,
        impronta_host: String::new(),
        timeout: Duration::from_secs(15),
    };
    let profilo = Profilo {
        utente: String::new(),
        fattori: Vec::new(),
    };
    match osf_ssh::connetti(&dest, &profilo, &mut NessunaRisposta).await {
        Err(osf_ssh::ErroreSsh::HostNonAttendibile { ricevuta }) => Ok(ricevuta),
        Err(e) => Err(anyhow!("{e}")),
        Ok(_) => Err(anyhow!("il server non ha presentato una chiave host")),
    }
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

/// Inoltra le domande a Dart e attende le risposte (il thread di connessione puo' attendere).
#[frb(ignore)]
struct RispostaDart<F>(F);

impl<F> Risponditore for RispostaDart<F>
where
    F: Fn(String, Vec<DomandaSsh>) -> DartFnFuture<Option<Vec<String>>> + Send,
{
    fn rispondi(&mut self, istruzioni: &str, domande: &[Domanda]) -> Option<Vec<Segreto>> {
        let d = domande
            .iter()
            .map(|d| DomandaSsh {
                testo: d.testo.clone(),
                eco: d.eco,
            })
            .collect();
        let risposte = futures::executor::block_on((self.0)(istruzioni.to_owned(), d))?;
        Some(risposte.into_iter().map(Segreto::new).collect())
    }
}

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
    pub async fn connetti(
        p: ParametriSsh,
        colonne: u32,
        righe: u32,
        rispondi: impl Fn(String, Vec<DomandaSsh>) -> DartFnFuture<Option<Vec<String>>>
            + Send
            + Sync
            + 'static,
    ) -> Result<Terminale> {
        let mut password = p.password.filter(|s| !s.is_empty()).map(Segreto::new);
        let mut passphrase = p.passphrase.filter(|s| !s.is_empty()).map(Segreto::new);
        if let Some(v) = p.vault {
            if p.chiave.as_ref().is_some_and(|c| !c.is_empty()) {
                passphrase = Some(Segreto::new(v.passphrase()?.esponi()));
            } else {
                password = Some(Segreto::new(v.password("SSH", &p.host, p.porta)?.esponi()));
            }
        }
        let mut fattori = Vec::new();
        if let Some(c) = p.chiave.filter(|c| !c.is_empty()) {
            fattori.push(Fattore::Chiave {
                privata: PathBuf::from(c),
                passphrase,
            });
        }
        if let Some(pw) = password {
            fattori.push(Fattore::Password(pw));
        }
        if p.interattiva {
            fattori.push(Fattore::TastieraInterattiva);
        }
        let dest = Destinazione {
            host: p.host,
            porta: p.porta,
            impronta_host: p.impronta_host,
            timeout: Duration::from_secs(15),
        };
        let profilo = Profilo {
            utente: p.utente,
            fattori,
        };
        let sessione = osf_ssh::connetti(&dest, &profilo, &mut RispostaDart(rispondi))
            .await
            .map_err(|e| anyhow!("{e}"))?;
        let (lettura, scrittura) = sessione
            .apri_shell("xterm-256color", colonne, righe)
            .await
            .map_err(|e| anyhow!("{e}"))?;
        Ok(Terminale {
            sessione: Arc::new(Mutex::new(Some(sessione))),
            lettura: Mutex::new(Some(lettura)),
            scrittura,
        })
    }

    /// Flusso dell'output remoto; va chiamato una sola volta.
    pub async fn uscita(&self, sink: StreamSink<EventoTerminale>) -> Result<()> {
        let mut lettura = self
            .lettura
            .lock()
            .await
            .take()
            .ok_or_else(|| anyhow!("flusso gia' aperto"))?;
        let sessione = self.sessione.clone();
        tokio::spawn(async move {
            while let Some(ev) = lettura.leggi().await {
                let e = match ev {
                    EventoShell::Dati(dati) => EventoTerminale {
                        dati,
                        uscita: None,
                        chiuso: false,
                    },
                    EventoShell::Uscita(c) => EventoTerminale {
                        dati: Vec::new(),
                        uscita: Some(c),
                        chiuso: false,
                    },
                };
                if sink.add(e).is_err() {
                    break;
                }
            }
            let _ = sink.add(EventoTerminale {
                dati: Vec::new(),
                uscita: None,
                chiuso: true,
            });
            if let Some(s) = sessione.lock().await.take() {
                s.chiudi().await;
            }
        });
        Ok(())
    }

    pub async fn scrivi(&self, dati: Vec<u8>) -> Result<()> {
        self.scrittura
            .scrivi(&dati)
            .await
            .map_err(|e| anyhow!("{e}"))
    }

    pub async fn ridimensiona(&self, colonne: u32, righe: u32) -> Result<()> {
        self.scrittura
            .ridimensiona(colonne, righe)
            .await
            .map_err(|e| anyhow!("{e}"))
    }

    pub async fn chiudi(&self) -> Result<()> {
        let _ = self.scrittura.chiudi().await;
        if let Some(s) = self.sessione.lock().await.take() {
            s.chiudi().await;
        }
        Ok(())
    }
}
