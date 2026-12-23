//! API per il terminale SSH: connessione, flusso di output verso Dart, input e resize.
//! Password e passphrase arrivano da Dart se digitate, oppure dal vault senza passare da Dart.

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

use anyhow::{anyhow, bail, Result};
use flutter_rust_bridge::{frb, DartFnFuture};
use osf_core::chiavi;
use osf_mcp::nascosti::Nascosti;
use osf_ssh::agente::Agenti;
use osf_ssh::{
    Destinazione, Domanda, EventoShell, Fattore, LetturaShell, Profilo, Risponditore,
    ScritturaShell, Segreto, Sessione,
};
use tokio::sync::{Mutex, Notify};

use crate::api::esterni::NotaDashlane;
use crate::api::mcp::SegretiNascosti;
use crate::api::passi::{sequenza, PassiConnessione};
use crate::api::sftp::Sftp;
use crate::api::vault::RiferimentoVault;
use crate::esecuzione::{Effetti, Esecuzione, Sequenza};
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
    /// Impronta `SHA256:...` della chiave da usare tra quelle dell'agente SSH.
    pub agente: Option<String>,
    /// Nota di Dashlane da cui leggere la chiave privata.
    pub nota: Option<NotaDashlane>,
    /// Aggiunge la richiesta interattiva (keyboard-interactive) dopo gli altri fattori:
    /// copre i server solo interattivi e la MFA dopo chiave o password.
    pub interattiva: bool,
    /// Prende dal vault la passphrase (se c'e' `chiave` o `nota`) o la password, invece che da qui sopra.
    pub vault: Option<RiferimentoVault>,
    /// Passi dopo il login (R10) da eseguire appena si apre la shell.
    pub passi: Option<PassiConnessione>,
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

/// Una chiave custodita da un agente SSH.
pub struct ChiaveAgenteSsh {
    /// `SHA256:...`, quella che ricorda il profilo.
    pub impronta: String,
    pub commento: String,
    /// Per esempio `ssh-ed25519`.
    pub tipo: String,
}

/// Le chiavi negli agenti SSH di questo PC. Errore se non ne risponde nessuno.
pub async fn chiavi_agente() -> Result<Vec<ChiaveAgenteSsh>> {
    let chiavi = Agenti::predefiniti().chiavi().await;
    Ok(chiavi
        .map_err(|e| anyhow!("{e}"))?
        .into_iter()
        .map(|c| ChiaveAgenteSsh {
            impronta: c.impronta,
            commento: c.commento,
            tipo: c.tipo,
        })
        .collect())
}

/// Evento del terminale verso Dart (struttura piatta: niente enum con dati lato Dart).
pub struct EventoTerminale {
    pub dati: Vec<u8>,
    /// Stato di uscita del comando remoto, quando arriva.
    pub uscita: Option<u32>,
    /// Vero sull'ultimo evento: il canale e' chiuso.
    pub chiuso: bool,
    /// Avanzamento dei passi dopo il login, quando cambia.
    pub passi: Option<StatoPassi>,
}

#[derive(Clone, Copy)]
pub enum FasePassi {
    /// Si attende il testo del passo.
    Attesa,
    /// Invio invia il segreto, un altro tasto ferma.
    Conferma,
    Finita,
    Timeout,
    FermatiDaUtente,
    /// Risposta mancante, vault bloccato o host non approvato.
    SenzaRisposta,
    /// Il prompt e' sparito prima dell'invio.
    PromptCambiato,
    ConnessioneChiusa,
}

/// Dove sono arrivati i passi dopo il login. Non contiene cio' che viene inviato.
#[derive(Clone)]
pub struct StatoPassi {
    pub fase: FasePassi,
    /// Da 1.
    pub passo: u32,
    pub totale: u32,
    /// Testo atteso dal passo, vuoto se basta l'output fermo.
    pub atteso: String,
    /// Secondi di attesa per passo.
    pub timeout: u32,
}

#[frb(ignore)]
struct NessunaRisposta;

/// Inoltra le domande a Dart e attende le risposte (il thread di connessione puo' attendere).
#[frb(ignore)]
struct RispostaDart<F> {
    chiedi: F,
    nascosti: Option<Nascosti>,
}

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
        let risposte = futures::executor::block_on((self.chiedi)(istruzioni.to_owned(), d))?;
        if let Some(n) = &self.nascosti {
            for (r, _) in risposte.iter().zip(domande).filter(|(_, d)| !d.eco) {
                n.aggiungi(r);
            }
        }
        Some(risposte.into_iter().map(Segreto::new).collect())
    }
}

impl Risponditore for NessunaRisposta {
    fn rispondi(&mut self, _: &str, _: &[Domanda]) -> Option<Vec<Segreto>> {
        None
    }
}

/// Connette e autentica, senza aprire nulla. Restituisce anche host e porta. I segreti usati finiscono
/// in `nascosti`, per non mostrarli a un agente AI.
pub(crate) async fn autentica(
    p: ParametriSsh,
    nascosti: Option<Nascosti>,
    rispondi: impl Fn(String, Vec<DomandaSsh>) -> DartFnFuture<Option<Vec<String>>>
        + Send
        + Sync
        + 'static,
) -> Result<(Sessione, (String, u16))> {
    let mut password = p.password.filter(|s| !s.is_empty()).map(Segreto::new);
    let mut passphrase = p.passphrase.filter(|s| !s.is_empty()).map(Segreto::new);
    if let Some(v) = p.vault {
        if p.nota.is_some() || p.chiave.as_ref().is_some_and(|c| !c.is_empty()) {
            passphrase = Some(Segreto::new(v.passphrase()?.esponi()));
        } else {
            let (host, porta) = (p.host.clone(), p.porta);
            // Un vault esterno risponde in qualche secondo: non deve fermare le altre schede.
            let letta =
                tokio::task::spawn_blocking(move || v.password("SSH", &host, porta)).await??;
            password = Some(Segreto::new(letta.esponi()));
        }
    }
    if let Some(n) = &nascosti {
        for s in [&password, &passphrase].into_iter().flatten() {
            s.con(|s| n.aggiungi(s));
        }
    }
    let mut fattori = Vec::new();
    if let Some(nota) = p.nota {
        let letta = tokio::task::spawn_blocking(move || nota.chiave()).await??;
        if passphrase.is_none() && chiavi::testo_cifrato(letta.esponi()) {
            bail!("Dashlane: la chiave ha una passphrase");
        }
        fattori.push(Fattore::ChiaveInMemoria {
            privata: Segreto::new(letta.esponi()),
            passphrase: passphrase.clone(),
        });
    }
    if let Some(impronta) = p.agente.filter(|c| !c.is_empty()) {
        fattori.push(Fattore::Agente {
            impronta,
            agenti: Agenti::predefiniti(),
        });
    }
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
    let destinazione = (p.host.clone(), p.porta);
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
    let sessione = osf_ssh::connetti(
        &dest,
        &profilo,
        &mut RispostaDart {
            chiedi: rispondi,
            nascosti,
        },
    )
    .await
    .map_err(|e| anyhow!("{e}"))?;
    Ok((sessione, destinazione))
}

#[frb(opaque)]
pub struct Terminale {
    /// La connessione autenticata; le schede duplicate ne usano una sola.
    sessione: Arc<Mutex<Option<Arc<Sessione>>>>,
    lettura: Mutex<Option<LetturaShell>>,
    scrittura: Arc<ScritturaShell>,
    passi: Arc<Passi>,
    /// Scheda bloccata (R15): l'input dell'utente si scarta.
    bloccato: Arc<AtomicBool>,
    /// Host e porta a cui si e' connessi, per gli host approvati nel vault.
    destinazione: (String, u16),
    /// I segreti di questa scheda, da togliere da cio' che legge un agente AI.
    nascosti: Nascosti,
    /// Sveglia la lettura quando si chiude dall'app: con altre schede la connessione resta aperta.
    fine: Arc<Notify>,
}

/// Lascia la connessione: la chiude davvero solo l'ultima scheda che la usa.
pub(crate) async fn lascia(sessione: Arc<Sessione>) {
    if let Some(s) = Arc::into_inner(sessione) {
        s.chiudi().await;
    }
}

/// I passi dopo il login, condivisi tra la lettura della shell e i tasti dell'utente. Il blocco si
/// tiene anche mentre si scrive cio' che decide il motore: cosi' nessun suo invio segue un tasto.
#[frb(ignore)]
struct Passi {
    esecuzione: Mutex<Esecuzione>,
    /// Sveglia la lettura quando i tasti o i pulsanti cambiano lo stato.
    novita: Notify,
}

/// Scrive nella shell cio' che ha deciso il motore e restituisce l'output da mostrare.
async fn compi(scrittura: &ScritturaShell, e: Effetti) -> Vec<u8> {
    for byte in &e.da_scrivere {
        // Se il canale e' chiuso lo dira' la lettura.
        let _ = scrittura.scrivi(byte).await;
    }
    e.visibile
}

/// A scheda bloccata ferma i passi in corso.
fn ferma_se(bloccato: &AtomicBool, e: &mut Esecuzione) -> Effetti {
    if bloccato.load(Ordering::SeqCst) && e.in_corso() {
        e.ferma()
    } else {
        Effetti::default()
    }
}

impl Terminale {
    /// Connette, autentica e apre una shell `xterm-256color`.
    pub async fn connetti(
        mut p: ParametriSsh,
        colonne: u32,
        righe: u32,
        segreti: &SegretiNascosti,
        rispondi: impl Fn(String, Vec<DomandaSsh>) -> DartFnFuture<Option<Vec<String>>>
            + Send
            + Sync
            + 'static,
    ) -> Result<Terminale> {
        // Prima della connessione: una lista non valida non deve lasciare una shell a meta'.
        let passi = match p.passi.take() {
            Some(c) => sequenza(c, &p.host, p.porta)?,
            None => None,
        };
        let (sessione, destinazione) = autentica(p, Some(segreti.0.clone()), rispondi).await?;
        let (lettura, scrittura) = sessione
            .apri_shell("xterm-256color", colonne, righe)
            .await
            .map_err(|e| anyhow!("{e}"))?;
        Self::nuovo(
            Arc::new(sessione),
            lettura,
            scrittura,
            passi,
            destinazione,
            segreti.0.clone(),
        )
    }

    /// Apre un'altra shell sulla stessa connessione, senza un nuovo accesso. Errore se la scheda e'
    /// bloccata, se la connessione e' caduta o se il server non accetta piu' shell.
    pub async fn duplica(
        &self,
        colonne: u32,
        righe: u32,
        passi: Option<PassiConnessione>,
        segreti: &SegretiNascosti,
    ) -> Result<Terminale> {
        let passi = match passi {
            Some(c) => sequenza(c, &self.destinazione.0, self.destinazione.1)?,
            None => None,
        };
        if self.bloccato() {
            return Err(anyhow!("la sessione e' bloccata"));
        }
        segreti.0.eredita(&self.nascosti);
        let sessione = self
            .sessione
            .lock()
            .await
            .clone()
            .ok_or_else(|| anyhow!("connessione chiusa"))?;
        let shell = sessione
            .apri_altra_shell("xterm-256color", colonne, righe, Duration::from_secs(10))
            .await;
        match shell {
            // Bloccata mentre il server rispondeva: la nuova shell non deve restare aperta.
            Ok((_, scrittura)) if self.bloccato() => {
                let _ = scrittura.chiudi().await;
                lascia(sessione).await;
                Err(anyhow!("la sessione e' bloccata"))
            }
            Ok((lettura, scrittura)) => Self::nuovo(
                sessione,
                lettura,
                scrittura,
                passi,
                self.destinazione.clone(),
                segreti.0.clone(),
            ),
            Err(e) => {
                lascia(sessione).await;
                Err(anyhow!("{e}"))
            }
        }
    }

    /// Apre i file (SFTP) sulla stessa connessione, senza un nuovo accesso. Errori come [`Self::duplica`].
    pub async fn apri_sftp(&self) -> Result<Sftp> {
        if self.bloccato() {
            return Err(anyhow!("la sessione e' bloccata"));
        }
        let sessione = self.sessione.lock().await.clone();
        Sftp::su(sessione.ok_or_else(|| anyhow!("connessione chiusa"))?).await
    }

    fn nuovo(
        sessione: Arc<Sessione>,
        lettura: LetturaShell,
        scrittura: ScritturaShell,
        passi: Option<Sequenza>,
        destinazione: (String, u16),
        nascosti: Nascosti,
    ) -> Result<Terminale> {
        let mut esecuzione = Esecuzione::nuova(nascosti.clone());
        if let Some(s) = passi {
            esecuzione.avvia(s)?;
        }
        Ok(Terminale {
            sessione: Arc::new(Mutex::new(Some(sessione))),
            lettura: Mutex::new(Some(lettura)),
            scrittura: Arc::new(scrittura),
            passi: Arc::new(Passi {
                esecuzione: Mutex::new(esecuzione),
                novita: Notify::new(),
            }),
            bloccato: Arc::new(AtomicBool::new(false)),
            destinazione,
            nascosti,
            fine: Arc::new(Notify::new()),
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
        let (scrittura, passi) = (self.scrittura.clone(), self.passi.clone());
        let bloccato = self.bloccato.clone();
        let fine = self.fine.clone();
        tokio::spawn(async move {
            loop {
                let scadenza = passi.esecuzione.lock().await.scadenza();
                let mut uscita = None;
                let (effetti, mut e) = tokio::select! {
                    ev = lettura.leggi() => {
                        let mut e = passi.esecuzione.lock().await;
                        let fermati = ferma_se(&bloccato, &mut e);
                        let effetti = match ev {
                            Some(EventoShell::Dati(dati)) => fermati.poi(e.uscita(&dati)),
                            Some(EventoShell::Uscita(c)) => {
                                uscita = Some(c);
                                fermati
                            }
                            None => break,
                        };
                        (effetti, e)
                    }
                    _ = tokio::time::sleep_until(scadenza.unwrap_or_else(tokio::time::Instant::now)), if scadenza.is_some() => {
                        let mut e = passi.esecuzione.lock().await;
                        let fermati = ferma_se(&bloccato, &mut e);
                        (fermati.poi(e.tempo()), e)
                    }
                    _ = fine.notified() => break,
                    _ = passi.novita.notified() => {
                        let mut e = passi.esecuzione.lock().await;
                        (ferma_se(&bloccato, &mut e), e)
                    }
                };
                let mut dati = e.trattenuto();
                dati.extend(compi(&scrittura, effetti).await);
                let stato = e.novita();
                drop(e);
                if dati.is_empty() && uscita.is_none() && stato.is_none() {
                    continue;
                }
                let evento = EventoTerminale {
                    dati,
                    uscita,
                    chiuso: false,
                    passi: stato,
                };
                if sink.add(evento).is_err() {
                    break;
                }
            }
            let mut e = passi.esecuzione.lock().await;
            let dati = e.chiusa().visibile;
            let _ = sink.add(EventoTerminale {
                dati,
                uscita: None,
                chiuso: true,
                passi: e.novita(),
            });
            drop(e);
            if let Some(s) = sessione.lock().await.take() {
                lascia(s).await;
            }
        });
        Ok(())
    }

    /// `utente`: vero se l'ha digitato o incollato l'utente, falso per le risposte automatiche del
    /// terminale, che non fermano i passi dopo il login.
    pub async fn scrivi(&self, dati: Vec<u8>, utente: bool) -> Result<()> {
        if utente {
            let mut e = self.passi.esecuzione.lock().await;
            // Dopo l'attesa: nel frattempo la scheda puo' essersi bloccata.
            if self.bloccato() {
                return Ok(());
            }
            let (inoltra, effetti) = e.tasto(&dati);
            // Dopo un tasto il motore non ha output da mostrare.
            compi(&self.scrittura, effetti).await;
            drop(e);
            self.passi.novita.notify_one();
            if !inoltra {
                return Ok(());
            }
        }
        self.scrittura
            .scrivi(&dati)
            .await
            .map_err(|e| anyhow!("{e}"))
    }

    fn bloccato(&self) -> bool {
        self.bloccato.load(Ordering::SeqCst)
    }

    /// Con `si` cio' che l'utente digita o incolla non arriva piu' al server. L'output continua, e
    /// con lui le risposte automatiche del terminale, che servono ai programmi in corso.
    /// I passi dopo il login in corso si fermano prima del prossimo invio.
    #[frb(sync)]
    pub fn blocca(&self, si: bool) {
        self.bloccato.store(si, Ordering::SeqCst);
        self.passi.novita.notify_one();
    }

    /// Ferma i passi dopo il login; la sessione resta aperta.
    pub async fn ferma_passi(&self) {
        let mut e = self.passi.esecuzione.lock().await;
        let effetti = e.ferma();
        compi(&self.scrittura, effetti).await;
        drop(e);
        self.passi.novita.notify_one();
    }

    /// Riesegue dal primo passo la lista attuale della sessione. Errore se una e' in corso.
    pub async fn esegui_passi(&self, passi: PassiConnessione) -> Result<()> {
        let (host, porta) = &self.destinazione;
        let s =
            sequenza(passi, host, *porta)?.ok_or_else(|| anyhow!("la sessione non ha passi"))?;
        let mut e = self.passi.esecuzione.lock().await;
        if self.bloccato() {
            return Err(anyhow!("la sessione e' bloccata"));
        }
        if e.in_corso() {
            return Err(anyhow!("i passi sono gia' in esecuzione"));
        }
        e.avvia(s)?;
        drop(e);
        self.passi.novita.notify_one();
        Ok(())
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
            lascia(s).await;
        }
        self.fine.notify_one();
        Ok(())
    }
}
