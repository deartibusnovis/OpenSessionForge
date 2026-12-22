//! Chiavi custodite da un agente SSH: qui si chiedono solo elenco e firme, la chiave privata non passa mai.
//!
//! Su Windows si parla con l'agente di OpenSSH (o chi ne usa la stessa pipe) e con Pageant, altrove con
//! il socket indicato da `SSH_AUTH_SOCK`. L'agente non si inoltra mai ai server.

use std::path::PathBuf;
use std::time::Duration;

use russh::client::{AuthResult, Handle, Handler};
use russh::keys::agent::AgentIdentity;
use russh::keys::agent::client::{AgentClient, AgentStream};
use russh::keys::{HashAlg, PublicKey};

use crate::ErroreSsh;

/// Attesa per collegarsi ed elencare: un agente puo' chiedere prima di sbloccarsi.
const ATTESA_ELENCO: Duration = Duration::from_secs(15);
/// Attesa per la firma: l'agente puo' chiedere conferma, un PIN o un tocco.
const ATTESA_FIRMA: Duration = Duration::from_secs(60);

type Cliente = AgentClient<Box<dyn AgentStream + Send + Unpin>>;

/// Dove cercare gli agenti.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Fonte {
    /// Socket Unix, o named pipe su Windows.
    Percorso(PathBuf),
    #[cfg(windows)]
    Pageant,
}

impl Fonte {
    /// L'errore vuol dire che qui non c'e' nessun agente.
    fn assente(&self, errore: std::io::ErrorKind) -> bool {
        match self {
            Self::Percorso(_) => errore == std::io::ErrorKind::NotFound,
            // La finestra di Pageant si cerca solo alla prima richiesta: se manca, il flusso si chiude.
            #[cfg(windows)]
            Self::Pageant => matches!(errore, std::io::ErrorKind::NotFound | std::io::ErrorKind::UnexpectedEof),
        }
    }
}

/// Gli agenti da interrogare, nell'ordine.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Agenti(Vec<Fonte>);

impl Agenti {
    /// Quelli del sistema.
    pub fn predefiniti() -> Self {
        let ambiente = std::env::var_os("SSH_AUTH_SOCK")
            .filter(|v| !v.is_empty())
            .map(PathBuf::from);
        #[cfg(windows)]
        {
            let pipe = PathBuf::from(r"\\.\pipe\openssh-ssh-agent");
            // Git Bash e simili impostano un socket Unix, che qui non si puo' aprire.
            let altra = ambiente.filter(|p| p.to_string_lossy().starts_with(r"\\.\pipe\") && *p != pipe);
            let percorsi = altra.into_iter().chain([pipe]).map(Fonte::Percorso);
            Self(percorsi.chain([Fonte::Pageant]).collect())
        }
        #[cfg(not(windows))]
        Self(ambiente.into_iter().map(Fonte::Percorso).collect())
    }

    /// Solo l'agente a questo socket (o named pipe).
    pub fn percorso(percorso: impl Into<PathBuf>) -> Self {
        Self(vec![Fonte::Percorso(percorso.into())])
    }

    /// Le chiavi di tutti gli agenti che rispondono. Errore solo se non risponde nessuno.
    pub async fn chiavi(&self) -> Result<Vec<ChiaveAgente>, ErroreSsh> {
        let mut chiavi: Vec<ChiaveAgente> = Vec::new();
        for (_, trovate) in self.interroga().await? {
            for (chiave, commento) in trovate {
                let impronta = impronta(&chiave);
                if !chiavi.iter().any(|c| c.impronta == impronta) {
                    chiavi.push(ChiaveAgente {
                        impronta,
                        commento,
                        tipo: chiave.algorithm().as_str().to_owned(),
                    });
                }
            }
        }
        Ok(chiavi)
    }

    /// Ogni agente che risponde, con le sue chiavi. I certificati si saltano.
    async fn interroga(&self) -> Result<Vec<(Cliente, Vec<(PublicKey, String)>)>, ErroreSsh> {
        let mut risposte = Vec::new();
        let mut errore = None;
        for fonte in &self.0 {
            let domanda = async {
                let mut c = collega(fonte).await?;
                let identita = c.request_identities().await?;
                Ok::<_, russh::keys::Error>((c, identita))
            };
            match tokio::time::timeout(ATTESA_ELENCO, domanda).await {
                Ok(Ok((c, identita))) => {
                    let chiavi = identita.into_iter().filter_map(|i| match i {
                        AgentIdentity::PublicKey { key, comment } => Some((key, comment)),
                        AgentIdentity::Certificate { .. } => None,
                    });
                    risposte.push((c, chiavi.collect()));
                }
                // Un agente che manca e' normale: conta solo se c'e' ma non risponde bene.
                Ok(Err(russh::keys::Error::IO(e))) if fonte.assente(e.kind()) => {}
                Ok(Err(e)) => errore = Some(e.to_string()),
                Err(_) => errore = Some("nessuna risposta".to_owned()),
            }
        }
        if !risposte.is_empty() {
            return Ok(risposte);
        }
        Err(ErroreSsh::Agente(match errore {
            Some(e) => format!("l'agente SSH non risponde ({e})"),
            None => "nessun agente SSH attivo".into(),
        }))
    }

    /// Autentica con la chiave che ha questa impronta. Ne prova una sola: un server puo' chiudere dopo
    /// pochi tentativi.
    pub(crate) async fn autentica<H: Handler>(
        &self,
        handle: &mut Handle<H>,
        utente: &str,
        cercata: &str,
    ) -> Result<AuthResult, ErroreSsh> {
        let trovata = self.interroga().await?.into_iter().find_map(|(cliente, chiavi)| {
            let (chiave, _) = chiavi.into_iter().find(|(k, _)| impronta(k) == cercata)?;
            Some((cliente, chiave))
        });
        let Some((mut cliente, chiave)) = trovata else {
            return Err(ErroreSsh::Agente(format!("la chiave {cercata} non è nell'agente SSH")));
        };
        let hash = handle
            .best_supported_rsa_hash()
            .await
            .map_err(|e| ErroreSsh::Connessione(e.to_string()))?
            .flatten()
            .filter(|_| chiave.algorithm().is_rsa());
        let firma = handle.authenticate_publickey_with(utente, chiave, hash, &mut cliente);
        match tokio::time::timeout(ATTESA_FIRMA, firma).await {
            Ok(Ok(esito)) => Ok(esito),
            Ok(Err(russh::AgentAuthError::Key(russh::keys::Error::AgentFailure))) => {
                Err(ErroreSsh::Agente("l'agente SSH ha rifiutato la firma".into()))
            }
            Ok(Err(russh::AgentAuthError::Key(e))) => {
                Err(ErroreSsh::Agente(format!("l'agente SSH non ha firmato ({e})")))
            }
            Ok(Err(e)) => Err(ErroreSsh::Connessione(e.to_string())),
            Err(_) => Err(ErroreSsh::Agente("l'agente SSH non ha firmato in tempo".into())),
        }
    }
}

/// Una chiave offerta da un agente.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChiaveAgente {
    /// `SHA256:...`, come la mostra `ssh-add -l`.
    pub impronta: String,
    pub commento: String,
    /// Per esempio `ssh-ed25519`.
    pub tipo: String,
}

fn impronta(chiave: &PublicKey) -> String {
    chiave.fingerprint(HashAlg::Sha256).to_string()
}

async fn collega(fonte: &Fonte) -> Result<Cliente, russh::keys::Error> {
    match fonte {
        #[cfg(unix)]
        Fonte::Percorso(p) => Ok(AgentClient::connect_uds(p).await?.dynamic()),
        #[cfg(windows)]
        Fonte::Percorso(p) => Ok(AgentClient::connect_named_pipe(p).await?.dynamic()),
        #[cfg(windows)]
        Fonte::Pageant => match AgentClient::connect_pageant().await {
            Ok(c) => Ok(c.dynamic()),
            // Di solito non e' avviato; gli altri suoi errori non si distinguono in modo affidabile.
            Err(russh::keys::Error::Pageant(_)) => Err(std::io::Error::from(std::io::ErrorKind::NotFound).into()),
            Err(e) => Err(e),
        },
    }
}
