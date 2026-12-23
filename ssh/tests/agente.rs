//! Un agente SSH vero contro un server SSH nel processo: gira anche su Windows, senza `sshd`.
//!
//! `OSF_AGENTE_LAB` dice quale agente c'e' gia': `openssh`, `pageant` o `spento` (nessuno). Senza, si salta.
//! La chiave si genera a ogni esecuzione, si carica nell'agente e alla fine si toglie.

use std::hash::{BuildHasher, RandomState};
use std::sync::Arc;
use std::time::Duration;

use osf_ssh::agente::Agenti;
use osf_ssh::{Destinazione, Domanda, ErroreSsh, Fattore, Profilo, Risponditore, Segreto, connetti};
use russh::keys::agent::client::{AgentClient, AgentStream};
use russh::keys::ssh_key::private::Ed25519Keypair;
use russh::keys::{HashAlg, PrivateKey};
use russh::server::{self, Auth, ChannelOpenHandle, Msg, Session, VerifiedPublicKey};
use russh::{Channel, ChannelId};

type Cliente = AgentClient<Box<dyn AgentStream + Send + Unpin>>;

fn chiave() -> PrivateKey {
    let mut seme = [0u8; 32];
    for (i, pezzo) in seme.chunks_mut(8).enumerate() {
        pezzo.copy_from_slice(&RandomState::new().hash_one(i).to_le_bytes());
    }
    PrivateKey::from(Ed25519Keypair::from_seed(&seme))
}

fn impronta(k: &PrivateKey) -> String {
    k.public_key().fingerprint(HashAlg::Sha256).to_string()
}

/// Accetta solo `lab-user` con la chiave attesa, e risponde a ogni comando.
struct Server {
    attesa: String,
}

impl server::Handler for Server {
    type Error = russh::Error;

    async fn auth_publickey(&mut self, utente: &str, k: VerifiedPublicKey<'_>) -> Result<Auth, Self::Error> {
        let nota = k.public_key.fingerprint(HashAlg::Sha256).to_string() == self.attesa;
        Ok(if utente == "lab-user" && nota {
            Auth::Accept
        } else {
            Auth::reject()
        })
    }

    async fn channel_open_session(
        &mut self,
        _: Channel<Msg>,
        risposta: ChannelOpenHandle,
        _: &mut Session,
    ) -> Result<(), Self::Error> {
        risposta.accept().await;
        Ok(())
    }

    async fn exec_request(&mut self, id: ChannelId, _: &[u8], s: &mut Session) -> Result<(), Self::Error> {
        s.channel_success(id)?;
        s.data(id, &b"agente-ok\n"[..])?;
        s.exit_status_request(id, 0)?;
        s.eof(id)?;
        s.close(id)
    }
}

/// Un server che accetta la chiave `attesa`.
async fn server(attesa: String) -> Destinazione {
    let host = chiave();
    let impronta_host = impronta(&host);
    let config = Arc::new(server::Config {
        keys: vec![host],
        auth_rejection_time: Duration::from_millis(100),
        ..Default::default()
    });
    let ascolto = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let porta = ascolto.local_addr().unwrap().port();
    tokio::spawn(async move {
        while let Ok((flusso, _)) = ascolto.accept().await {
            let gestore = Server { attesa: attesa.clone() };
            let config = config.clone();
            tokio::spawn(async move {
                if let Ok(s) = server::run_stream(config, flusso, gestore).await {
                    let _ = s.await;
                }
            });
        }
    });
    Destinazione {
        host: "127.0.0.1".into(),
        porta,
        impronta_host,
        timeout: Duration::from_secs(10),
    }
}

struct Nessuna;

impl Risponditore for Nessuna {
    fn rispondi(&mut self, _: &str, _: &[Domanda]) -> Option<Vec<Segreto>> {
        None
    }
}

fn profilo(impronta: &str) -> Profilo {
    Profilo {
        utente: "lab-user".into(),
        fattori: vec![Fattore::Agente {
            impronta: impronta.into(),
            agenti: Agenti::predefiniti(),
        }],
    }
}

#[cfg(unix)]
async fn agente(_: &str) -> Cliente {
    AgentClient::connect_env().await.unwrap().dynamic()
}

#[cfg(windows)]
async fn agente(quale: &str) -> Cliente {
    if quale == "pageant" {
        return AgentClient::connect_pageant().await.unwrap().dynamic();
    }
    let pipe = r"\\.\pipe\openssh-ssh-agent";
    AgentClient::connect_named_pipe(pipe).await.unwrap().dynamic()
}

#[tokio::test]
async fn chiave_dell_agente_di_sistema() {
    let Ok(quale) = std::env::var("OSF_AGENTE_LAB") else {
        return;
    };
    let k = chiave();
    let cercata = impronta(&k);
    let dest = server(cercata.clone()).await;
    let agenti = Agenti::predefiniti();

    if quale == "spento" {
        let atteso = ErroreSsh::Agente("nessun agente SSH attivo".into());
        assert_eq!(agenti.chiavi().await.unwrap_err(), atteso);
        return;
    }

    // Prima di caricarla la chiave manca, e lo si dice.
    let e = connetti(&dest, &profilo(&cercata), &mut Nessuna).await.err();
    assert!(
        matches!(&e, Some(ErroreSsh::Agente(m)) if m.contains("non è nell'agente")),
        "{e:?}"
    );

    let mut cliente = agente(&quale).await;
    cliente.add_identity(&k, &[]).await.unwrap();
    let elenco = agenti.chiavi().await;
    let esito = match connetti(&dest, &profilo(&cercata), &mut Nessuna).await {
        Ok(s) => s.esegui("prova").await,
        Err(e) => Err(e),
    };
    cliente.remove_identity(k.public_key()).await.unwrap();

    let elenco = elenco.unwrap();
    let voce = elenco.iter().find(|c| c.impronta == cercata).expect("chiave in elenco");
    assert_eq!(voce.tipo, "ssh-ed25519");
    assert_eq!(esito.unwrap(), "agente-ok\n");
}
