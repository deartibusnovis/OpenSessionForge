//! OpenSessionForge SSH: autenticazione a fattori in sequenza sopra russh (spike R03).
//!
//! Un profilo e' una sequenza ordinata di fattori. Ogni fattore viene provato
//! solo se il server lo chiede ancora: se il server accetta un fattore ma ne
//! pretende altri (partial success) e il profilo non ne ha, la connessione si
//! interrompe con [`ErroreSsh::FattoreMancante`] senza tentativi a vuoto.
//! La chiave dell'host va sempre confermata con un'impronta SHA256 attesa.

pub mod agente;
pub mod sftp;

use std::collections::VecDeque;
use std::fmt;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use russh::client::{self, Handle, KeyboardInteractiveAuthResponse};
use russh::keys::{
    HashAlg, PrivateKey, PrivateKeyWithHashAlg, PublicKeyOrCertificate, decode_secret_key, load_openssh_certificate,
    load_secret_key,
};
use russh::{ChannelMsg, ChannelReadHalf, ChannelWriteHalf, MethodKind, MethodSet};
use zeroize::Zeroizing;

/// Valore segreto risolto al momento dell'uso: azzerato alla distruzione, mai stampato.
#[derive(Clone)]
pub struct Segreto(Zeroizing<String>);

impl Segreto {
    pub fn new(valore: impl Into<String>) -> Self {
        Self(Zeroizing::new(valore.into()))
    }

    fn esponi(&self) -> &str {
        &self.0
    }

    /// Presta il valore a `f`, per esempio per riconoscerlo nell'output.
    pub fn con<T>(&self, f: impl FnOnce(&str) -> T) -> T {
        f(&self.0)
    }
}

impl fmt::Debug for Segreto {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Segreto(***)")
    }
}

/// Un fattore di autenticazione, nell'ordine in cui va presentato.
#[derive(Debug, Clone)]
pub enum Fattore {
    Password(Segreto),
    /// Le risposte arrivano dal [`Risponditore`] (richiesta interattiva, OTP...).
    TastieraInterattiva,
    Chiave {
        privata: PathBuf,
        passphrase: Option<Segreto>,
    },
    /// Chiave privata gia' in memoria, nello stesso formato di un file: non passa dal disco.
    ChiaveInMemoria {
        privata: Segreto,
        passphrase: Option<Segreto>,
    },
    /// Chiave custodita da un agente SSH, scelta con la sua impronta `SHA256:...`.
    Agente {
        impronta: String,
        agenti: agente::Agenti,
    },
    Certificato {
        privata: PathBuf,
        certificato: PathBuf,
        passphrase: Option<Segreto>,
    },
}

impl Fattore {
    fn metodo(&self) -> &'static str {
        match self {
            Self::Password(_) => "password",
            Self::TastieraInterattiva => "keyboard-interactive",
            Self::Chiave { .. } | Self::ChiaveInMemoria { .. } | Self::Agente { .. } | Self::Certificato { .. } => {
                "publickey"
            }
        }
    }

    fn kind(&self) -> MethodKind {
        match self {
            Self::Password(_) => MethodKind::Password,
            Self::TastieraInterattiva => MethodKind::KeyboardInteractive,
            Self::Chiave { .. } | Self::ChiaveInMemoria { .. } | Self::Agente { .. } | Self::Certificato { .. } => {
                MethodKind::PublicKey
            }
        }
    }
}

#[derive(Debug, Clone)]
pub struct Profilo {
    pub utente: String,
    pub fattori: Vec<Fattore>,
}

#[derive(Debug, Clone)]
pub struct Destinazione {
    pub host: String,
    pub porta: u16,
    /// Impronta attesa della chiave dell'host, formato `SHA256:...`.
    pub impronta_host: String,
    pub timeout: Duration,
}

/// Una domanda keyboard-interactive.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Domanda {
    pub testo: String,
    /// Falso per password e OTP: la risposta non va mostrata ne' registrata.
    pub eco: bool,
}

/// Fornisce le risposte alle richieste interattive. `None` annulla la connessione.
pub trait Risponditore: Send {
    fn rispondi(&mut self, istruzioni: &str, domande: &[Domanda]) -> Option<Vec<Segreto>>;
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErroreSsh {
    Connessione(String),
    /// La chiave dell'host non corrisponde all'impronta attesa.
    HostNonAttendibile {
        ricevuta: String,
    },
    /// Il server ha rifiutato il fattore in posizione `indice`.
    FattoreRifiutato {
        indice: usize,
        metodo: &'static str,
    },
    /// Il server chiede altri fattori che il profilo non ha.
    FattoreMancante {
        richiesti: Vec<String>,
    },
    Annullato,
    Chiave(String),
    /// L'agente SSH non c'e', non ha la chiave o non ha firmato.
    Agente(String),
    Comando(String),
}

impl fmt::Display for ErroreSsh {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{self:?}")
    }
}

impl std::error::Error for ErroreSsh {}

struct Verifica {
    attesa: String,
    ricevuta: Arc<std::sync::Mutex<Option<String>>>,
}

impl client::Handler for Verifica {
    type Error = russh::Error;

    async fn check_server_key(&mut self, chiave: &PublicKeyOrCertificate) -> Result<bool, Self::Error> {
        let impronta = chiave.public_key().fingerprint(HashAlg::Sha256).to_string();
        let ok = impronta == self.attesa;
        *self.ricevuta.lock().expect("mutex") = Some(impronta);
        Ok(ok)
    }
}

/// Sessione autenticata.
pub struct Sessione {
    handle: Handle<Verifica>,
    /// Metodi effettivamente usati, in ordine.
    pub metodi_usati: Vec<&'static str>,
}

impl Sessione {
    /// Esegue un comando e restituisce lo standard output (per le prove di laboratorio).
    pub async fn esegui(&self, comando: &str) -> Result<String, ErroreSsh> {
        let mut canale = self
            .handle
            .channel_open_session()
            .await
            .map_err(|e| ErroreSsh::Comando(e.to_string()))?;
        canale
            .exec(true, comando)
            .await
            .map_err(|e| ErroreSsh::Comando(e.to_string()))?;
        let mut out = Vec::new();
        while let Some(msg) = canale.wait().await {
            match msg {
                ChannelMsg::Data { data } => out.extend_from_slice(&data),
                ChannelMsg::ExitStatus { exit_status } if exit_status != 0 => {
                    return Err(ErroreSsh::Comando(format!("uscita {exit_status}")));
                }
                _ => {}
            }
        }
        Ok(String::from_utf8_lossy(&out).into_owned())
    }

    /// Apre una shell interattiva con PTY. Lettura e scrittura sono separate per l'uso concorrente.
    pub async fn apri_shell(
        &self,
        terminale: &str,
        colonne: u32,
        righe: u32,
    ) -> Result<(LetturaShell, ScritturaShell), ErroreSsh> {
        let c = |e: russh::Error| ErroreSsh::Comando(e.to_string());
        let canale = self.handle.channel_open_session().await.map_err(c)?;
        canale
            .request_pty(true, terminale, colonne, righe, 0, 0, &[])
            .await
            .map_err(c)?;
        canale.request_shell(true).await.map_err(c)?;
        let (lettura, scrittura) = canale.split();
        Ok((
            LetturaShell {
                canale: lettura,
                arrivati: VecDeque::new(),
            },
            ScritturaShell(scrittura),
        ))
    }

    /// Come [`Self::apri_shell`], per una shell in piu' su una connessione gia' in uso. Il server puo'
    /// rifiutarla (`MaxSessions`, apparati con un solo canale) o la connessione essere morta senza che
    /// si sappia ancora: si aspetta la conferma, al massimo per `attesa`.
    pub async fn apri_altra_shell(
        &self,
        terminale: &str,
        colonne: u32,
        righe: u32,
        attesa: Duration,
    ) -> Result<(LetturaShell, ScritturaShell), ErroreSsh> {
        let conferma = async {
            let (mut lettura, scrittura) = self.apri_shell(terminale, colonne, righe).await?;
            // Una risposta per il terminale e una per la shell; l'output puo' gia' seguirle.
            let mut confermate = 0;
            while confermate < 2 {
                match lettura.canale.wait().await {
                    Some(ChannelMsg::Success) => confermate += 1,
                    None | Some(ChannelMsg::Failure | ChannelMsg::Close) => {
                        let _ = scrittura.0.close().await;
                        return Err(ErroreSsh::Comando("il server rifiuta un'altra shell".into()));
                    }
                    Some(altro) => lettura.arrivati.push_back(altro),
                }
            }
            Ok((lettura, scrittura))
        };
        tokio::time::timeout(attesa, conferma)
            .await
            .unwrap_or_else(|_| Err(ErroreSsh::Connessione("timeout".into())))
    }

    /// Apre un canale SFTP su questa connessione, anche se ha gia' delle shell. Come per
    /// [`Self::apri_altra_shell`] il server puo' rifiutarlo: si aspetta la conferma, al massimo per `attesa`.
    pub async fn apri_sftp(&self, attesa: Duration) -> Result<sftp::Sftp, ErroreSsh> {
        let c = |e: russh::Error| ErroreSsh::Comando(e.to_string());
        let conferma = async {
            let mut canale = self.handle.channel_open_session().await.map_err(c)?;
            canale.request_subsystem(true, "sftp").await.map_err(c)?;
            loop {
                match canale.wait().await {
                    Some(ChannelMsg::Success) => break,
                    None | Some(ChannelMsg::Failure | ChannelMsg::Close) => {
                        let _ = canale.close().await;
                        return Err(ErroreSsh::Comando("il server non offre SFTP".into()));
                    }
                    Some(_) => {}
                }
            }
            sftp::Sftp::nuovo(canale.into_stream())
                .await
                .map_err(ErroreSsh::Comando)
        };
        tokio::time::timeout(attesa, conferma)
            .await
            .unwrap_or_else(|_| Err(ErroreSsh::Connessione("timeout".into())))
    }

    pub async fn chiudi(self) {
        let _ = self.handle.disconnect(russh::Disconnect::ByApplication, "", "it").await;
    }
}

/// Evento in arrivo da una shell remota.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EventoShell {
    Dati(Vec<u8>),
    Uscita(u32),
}

pub struct LetturaShell {
    canale: ChannelReadHalf,
    /// Messaggi letti mentre si aspettava la conferma del server.
    arrivati: VecDeque<ChannelMsg>,
}

impl LetturaShell {
    /// Prossimo evento; `None` quando il canale e' chiuso.
    pub async fn leggi(&mut self) -> Option<EventoShell> {
        loop {
            let messaggio = match self.arrivati.pop_front() {
                Some(m) => m,
                None => self.canale.wait().await?,
            };
            match messaggio {
                ChannelMsg::Data { data } => return Some(EventoShell::Dati(data.to_vec())),
                ChannelMsg::ExtendedData { data, .. } => return Some(EventoShell::Dati(data.to_vec())),
                ChannelMsg::ExitStatus { exit_status } => return Some(EventoShell::Uscita(exit_status)),
                // L'EOF puo' precedere lo stato di uscita: si chiude solo su Close.
                ChannelMsg::Close => return None,
                _ => {}
            }
        }
    }
}

pub struct ScritturaShell(ChannelWriteHalf<client::Msg>);

impl ScritturaShell {
    pub async fn scrivi(&self, dati: &[u8]) -> Result<(), ErroreSsh> {
        self.0
            .data_bytes(dati.to_vec())
            .await
            .map_err(|e| ErroreSsh::Comando(e.to_string()))
    }

    pub async fn ridimensiona(&self, colonne: u32, righe: u32) -> Result<(), ErroreSsh> {
        self.0
            .window_change(colonne, righe, 0, 0)
            .await
            .map_err(|e| ErroreSsh::Comando(e.to_string()))
    }

    /// Chiude il canale: sul server la shell termina, le altre della stessa connessione restano.
    pub async fn chiudi(&self) -> Result<(), ErroreSsh> {
        let c = |e: russh::Error| ErroreSsh::Comando(e.to_string());
        self.0.eof().await.map_err(c)?;
        self.0.close().await.map_err(c)
    }
}

/// Connette e autentica presentando i fattori del profilo in ordine.
pub async fn connetti(
    dest: &Destinazione,
    profilo: &Profilo,
    risponditore: &mut dyn Risponditore,
) -> Result<Sessione, ErroreSsh> {
    let config = Arc::new(client::Config {
        // `timeout` vale solo per stabilire la connessione: una shell inattiva deve restare aperta.
        // I keepalive tengono vivi NAT e firewall e chiudono le connessioni davvero morte.
        inactivity_timeout: None,
        keepalive_interval: Some(Duration::from_secs(30)),
        keepalive_max: 3,
        nodelay: true,
        ..Default::default()
    });
    let ricevuta = Arc::new(std::sync::Mutex::new(None));
    let verifica = Verifica {
        attesa: dest.impronta_host.clone(),
        ricevuta: ricevuta.clone(),
    };
    let connessione = client::connect(config, (dest.host.as_str(), dest.porta), verifica);
    let mut handle = match tokio::time::timeout(dest.timeout, connessione).await {
        Err(_) => return Err(ErroreSsh::Connessione("timeout".into())),
        Ok(Ok(h)) => h,
        Ok(Err(e)) => {
            if let Some(r) = ricevuta.lock().expect("mutex").clone()
                && r != dest.impronta_host
            {
                return Err(ErroreSsh::HostNonAttendibile { ricevuta: r });
            }
            return Err(ErroreSsh::Connessione(e.to_string()));
        }
    };

    let mut usati = Vec::new();
    let mut richiesti: Option<MethodSet> = None;
    for (indice, fattore) in profilo.fattori.iter().enumerate() {
        // Dopo un successo parziale si prova solo cio' che il server chiede ancora.
        if let Some(r) = &richiesti
            && !r.contains(&fattore.kind())
        {
            continue;
        }
        let esito = autentica(&mut handle, &profilo.utente, fattore, risponditore).await?;
        match esito {
            Esito::Successo => {
                usati.push(fattore.metodo());
                return Ok(Sessione {
                    handle,
                    metodi_usati: usati,
                });
            }
            Esito::Parziale(rimanenti) => {
                usati.push(fattore.metodo());
                richiesti = Some(rimanenti);
            }
            Esito::Rifiutato => {
                return Err(ErroreSsh::FattoreRifiutato {
                    indice,
                    metodo: fattore.metodo(),
                });
            }
        }
    }
    let richiesti = richiesti
        .map(|r| r.iter().map(|m| String::from(<&str>::from(m))).collect())
        .unwrap_or_default();
    Err(ErroreSsh::FattoreMancante { richiesti })
}

enum Esito {
    Successo,
    Parziale(MethodSet),
    Rifiutato,
}

fn esito_auth(r: russh::client::AuthResult) -> Esito {
    match r {
        russh::client::AuthResult::Success => Esito::Successo,
        russh::client::AuthResult::Failure {
            remaining_methods,
            partial_success: true,
        } => Esito::Parziale(remaining_methods),
        russh::client::AuthResult::Failure { .. } => Esito::Rifiutato,
    }
}

async fn con_chiave(handle: &mut Handle<Verifica>, utente: &str, chiave: PrivateKey) -> Result<Esito, ErroreSsh> {
    let rete = |e: russh::Error| ErroreSsh::Connessione(e.to_string());
    let hash = handle.best_supported_rsa_hash().await.map_err(rete)?.flatten();
    let k = PrivateKeyWithHashAlg::new(Arc::new(chiave), hash);
    Ok(esito_auth(
        handle.authenticate_publickey(utente, k).await.map_err(rete)?,
    ))
}

async fn autentica(
    handle: &mut Handle<Verifica>,
    utente: &str,
    fattore: &Fattore,
    risponditore: &mut dyn Risponditore,
) -> Result<Esito, ErroreSsh> {
    let rete = |e: russh::Error| ErroreSsh::Connessione(e.to_string());
    match fattore {
        Fattore::Password(p) => Ok(esito_auth(
            handle.authenticate_password(utente, p.esponi()).await.map_err(rete)?,
        )),
        Fattore::Chiave { privata, passphrase } => {
            let chiave = load_secret_key(privata, passphrase.as_ref().map(Segreto::esponi))
                .map_err(|e| ErroreSsh::Chiave(e.to_string()))?;
            con_chiave(handle, utente, chiave).await
        }
        Fattore::ChiaveInMemoria { privata, passphrase } => {
            let chiave = decode_secret_key(privata.esponi(), passphrase.as_ref().map(Segreto::esponi))
                .map_err(|e| ErroreSsh::Chiave(e.to_string()))?;
            con_chiave(handle, utente, chiave).await
        }
        Fattore::Agente { impronta, agenti } => Ok(esito_auth(agenti.autentica(handle, utente, impronta).await?)),
        Fattore::Certificato {
            privata,
            certificato,
            passphrase,
        } => {
            let chiave = load_secret_key(privata, passphrase.as_ref().map(Segreto::esponi))
                .map_err(|e| ErroreSsh::Chiave(e.to_string()))?;
            let cert = load_openssh_certificate(certificato).map_err(|e| ErroreSsh::Chiave(e.to_string()))?;
            let k = PrivateKeyWithHashAlg::new(Arc::new(chiave), None);
            Ok(esito_auth(
                handle.authenticate_openssh_cert(utente, k, cert).await.map_err(rete)?,
            ))
        }
        Fattore::TastieraInterattiva => {
            let mut r = handle
                .authenticate_keyboard_interactive_start(utente, None)
                .await
                .map_err(rete)?;
            loop {
                match r {
                    KeyboardInteractiveAuthResponse::Success => return Ok(Esito::Successo),
                    KeyboardInteractiveAuthResponse::Failure {
                        remaining_methods,
                        partial_success: true,
                    } => {
                        return Ok(Esito::Parziale(remaining_methods));
                    }
                    KeyboardInteractiveAuthResponse::Failure { .. } => return Ok(Esito::Rifiutato),
                    KeyboardInteractiveAuthResponse::InfoRequest {
                        instructions, prompts, ..
                    } => {
                        let domande: Vec<Domanda> = prompts
                            .into_iter()
                            .map(|p| Domanda {
                                testo: p.prompt,
                                eco: p.echo,
                            })
                            .collect();
                        let risposte = if domande.is_empty() {
                            Vec::new()
                        } else {
                            risponditore
                                .rispondi(&instructions, &domande)
                                .ok_or(ErroreSsh::Annullato)?
                        };
                        let risposte = risposte.iter().map(|s| s.esponi().to_string()).collect();
                        r = handle
                            .authenticate_keyboard_interactive_respond(risposte)
                            .await
                            .map_err(rete)?;
                    }
                }
            }
        }
    }
}

#[cfg(test)]
mod test {
    use super::*;

    #[test]
    fn il_segreto_non_si_stampa() {
        let s = Segreto::new("valore-sintetico");
        assert_eq!(format!("{s:?}"), "Segreto(***)");
        let f = Fattore::Password(s);
        assert!(!format!("{f:?}").contains("valore-sintetico"));
    }
}
