//! La parte dentro l'app: abbinamenti, ascolto e controlli prima di ogni risposta.

use std::collections::BTreeMap;
use std::future::Future;
use std::io;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::sync::Semaphore;

use crate::canale::Ascolto;
use crate::{
    ATTESA_ABBINAMENTO, Domanda, Finestra, RICHIESTA_MASSIMA, Recapito, Richiesta, Risposta, Testo, VERSIONE, casuale,
    crea_privata, file_recapito, impronta, scrivi_privato,
};

/// Collegamenti serviti insieme: di piu' sarebbe un programma impazzito.
const INSIEME: usize = 16;
/// Dopo un rifiuto le nuove richieste di abbinamento si respingono da sole per un po'.
const PAUSA: Duration = Duration::from_secs(60);
const ATTESA_APP: Duration = Duration::from_secs(10);

pub type Futuro<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// Una finestra dell'app, collegata o no.
pub struct FinestraApp {
    pub chiave: String,
    pub nome: String,
    pub sessione: String,
    pub stato: String,
    /// L'utente ha dato il consenso alla lettura.
    pub leggibile: bool,
}

/// Cio' che serve dall'interfaccia. I consensi si chiedono a ogni richiesta: nulla resta in copia qui.
pub trait Interfaccia: Send + Sync + 'static {
    /// Mostra la richiesta di abbinamento e aspetta l'utente.
    fn abbina(&self, nome: String) -> Futuro<bool>;
    /// Le finestre SSH aperte.
    fn finestre(&self) -> Futuro<Vec<FinestraApp>>;
    /// Il testo gia' filtrato di una finestra; `None` se nel frattempo non si puo' piu' leggere.
    fn leggi(&self, chiave: String, domanda: Domanda) -> Futuro<Option<Testo>>;
    /// La finestra, o tutta l'app se `chiave` manca, e' bloccata con una password (R15).
    fn bloccata(&self, chiave: Option<&str>) -> bool;
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Abbinato {
    nome: String,
    /// Del token, che qui non c'e'.
    impronta: String,
    /// Secondi dal 1970.
    dal: i64,
}

#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Scelte {
    /// L'app ascolta.
    attivo: bool,
    /// Consenso globale: tutte le sessioni SSH, anche quelle aperte dopo.
    tutte: bool,
    abbinati: Vec<Abbinato>,
}

/// Un client abbinato, da mostrare.
pub struct Client {
    pub id: String,
    pub nome: String,
    pub dal: i64,
    /// Ultima lettura da quando l'app e' aperta.
    pub ultimo: Option<i64>,
}

#[derive(Default)]
struct Dentro {
    scelte: Scelte,
    ultimi: BTreeMap<String, i64>,
    ascolto: Option<tokio::task::JoinHandle<()>>,
    /// Impronta del token per cui e' aperta la finestra di abbinamento.
    in_attesa: Option<String>,
    rifiuto: Option<Instant>,
}

/// Il server di un'app aperta.
pub struct Server {
    file: PathBuf,
    cartella: PathBuf,
    /// Cambia a ogni avvio: l'id di una finestra di ieri non deve indicarne una di oggi.
    avvio: String,
    interfaccia: Box<dyn Interfaccia>,
    dentro: Mutex<Dentro>,
}

fn adesso() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64)
}

fn rifiuta(testo: &str) -> Risposta {
    Risposta::Errore(testo.into())
}

const NON_COLLEGATA: &str = "Finestra non trovata o non collegata: guarda list_sessions. Il consenso lo dà l'utente \
nell'app: tasto destro sulla scheda, «Collega agente AI (sola lettura)».";

impl Server {
    /// `file` conserva scelte e abbinamenti; `cartella` e' quella che legge anche il ponte.
    pub fn nuovo(file: PathBuf, cartella: PathBuf, interfaccia: Box<dyn Interfaccia>) -> io::Result<Arc<Self>> {
        // Un file illeggibile vale come nessun consenso.
        let scelte = std::fs::read(&file)
            .ok()
            .and_then(|d| serde_json::from_slice(&d).ok())
            .unwrap_or_default();
        Ok(Arc::new(Self {
            file,
            cartella,
            avvio: casuale()?[..6].to_owned(),
            interfaccia,
            dentro: Mutex::new(Dentro {
                scelte,
                ..Dentro::default()
            }),
        }))
    }

    fn dentro(&self) -> MutexGuard<'_, Dentro> {
        self.dentro.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn attivo(&self) -> bool {
        self.dentro().scelte.attivo
    }

    pub fn tutte(&self) -> bool {
        self.dentro().scelte.tutte
    }

    pub fn client(&self) -> Vec<Client> {
        let d = self.dentro();
        d.scelte
            .abbinati
            .iter()
            .map(|a| Client {
                id: a.impronta.clone(),
                nome: a.nome.clone(),
                dal: a.dal,
                ultimo: d.ultimi.get(&a.impronta).copied(),
            })
            .collect()
    }

    /// Cambia le scelte e le salva. Se il salvataggio fallisce, cio' che toglie un permesso vale lo
    /// stesso finche' l'app e' aperta; cio' che lo da' no.
    fn cambia(&self, toglie: bool, f: impl FnOnce(&mut Scelte)) -> io::Result<()> {
        let mut d = self.dentro();
        let mut nuove = d.scelte.clone();
        f(&mut nuove);
        let salvate = serde_json::to_vec_pretty(&nuove)
            .map_err(io::Error::from)
            .and_then(|j| {
                if let Some(c) = self.file.parent() {
                    std::fs::create_dir_all(c)?;
                }
                scrivi_privato(&self.file, &j)
            });
        if toglie || salvate.is_ok() {
            d.scelte = nuove;
        }
        salvate
    }

    pub fn consenti_tutte(&self, si: bool) -> io::Result<()> {
        self.cambia(!si, |s| s.tutte = si)
    }

    pub fn revoca(&self, id: &str) -> io::Result<()> {
        self.cambia(true, |s| s.abbinati.retain(|a| a.impronta != id))
    }

    /// Smette di ascoltare e toglie il consenso globale. Gli abbinamenti restano, ma non servono a nulla.
    pub fn scollega_tutto(&self) -> io::Result<()> {
        self.ferma();
        self.cambia(true, |s| {
            s.attivo = false;
            s.tutte = false;
        })
    }

    /// Da chiamare dentro un runtime tokio.
    pub fn attiva(self: &Arc<Self>, si: bool) -> io::Result<()> {
        if !si {
            self.ferma();
            return self.cambia(true, |s| s.attivo = false);
        }
        self.ascolta()?;
        // Chi riaccende vuole collegare qualcuno: non deve aspettare la pausa dell'ultimo rifiuto.
        self.dentro().rifiuto = None;
        self.cambia(false, |s| s.attivo = true).inspect_err(|_| self.ferma())
    }

    /// All'avvio dell'app: ascolta se era acceso.
    pub fn riprendi(self: &Arc<Self>) -> io::Result<()> {
        if self.attivo() { self.ascolta() } else { Ok(()) }
    }

    fn ascolta(self: &Arc<Self>) -> io::Result<()> {
        self.ferma();
        crea_privata(&self.cartella)?;
        let mut ascolto = Ascolto::nuovo(&self.cartella, &casuale()?)?;
        let recapito = Recapito {
            canale: ascolto.nome().to_owned(),
        };
        scrivi_privato(&file_recapito(&self.cartella), &serde_json::to_vec(&recapito)?)?;
        // Il lavoro non tiene in vita il server.
        let server = Arc::downgrade(self);
        let posti = Arc::new(Semaphore::new(INSIEME));
        let lavoro = tokio::spawn(async move {
            loop {
                let Ok(posto) = posti.clone().acquire_owned().await else {
                    return;
                };
                let Ok(collegamento) = ascolto.accetta().await else {
                    tokio::time::sleep(Duration::from_millis(200)).await;
                    continue;
                };
                let Some(server) = server.upgrade() else { return };
                tokio::spawn(async move {
                    let _ = server.servi(collegamento).await;
                    drop(posto);
                });
            }
        });
        self.dentro().ascolto = Some(lavoro);
        Ok(())
    }

    /// Chiude l'ascolto. Le richieste in corso ricontrollano prima di rispondere.
    pub fn ferma(&self) {
        if let Some(l) = self.dentro().ascolto.take() {
            l.abort();
            // Il recapito e' comunque inutile; un'altra copia dell'app puo' averlo gia' sostituito.
        }
    }

    async fn servi(&self, collegamento: impl tokio::io::AsyncRead + tokio::io::AsyncWrite + Unpin) -> io::Result<()> {
        let mut c = BufReader::new(collegamento);
        let mut riga = Vec::new();
        let mut limitata = (&mut c).take(RICHIESTA_MASSIMA);
        tokio::time::timeout(ATTESA_APP, limitata.read_until(b'\n', &mut riga)).await??;
        let risposta = match serde_json::from_slice::<Richiesta>(&riga) {
            Ok(r) if r.versione == VERSIONE => self.rispondi(r).await,
            _ => rifiuta("Il ponte osf-mcp è di un'altra versione: riavvia il client MCP."),
        };
        let mut j = serde_json::to_vec(&risposta)?;
        j.push(b'\n');
        c.write_all(&j).await?;
        c.flush().await?;
        // Su Windows chiudere subito la pipe butta cio' che il ponte non ha ancora letto.
        let mut resto = [0; 1];
        let _ = tokio::time::timeout(ATTESA_APP, c.read(&mut resto)).await;
        Ok(())
    }

    /// Vero se il token e' abbinato e il server e' acceso.
    fn ammesso(&self, chi: &str) -> bool {
        let d = self.dentro();
        d.scelte.attivo && d.scelte.abbinati.iter().any(|a| a.impronta == chi)
    }

    /// Cio' che impedisce una risposta in questo momento.
    fn ostacolo(&self, chi: &str) -> Option<Risposta> {
        if self.interfaccia.bloccata(None) {
            Some(rifiuta("OpenSessionForge è bloccata: l'utente deve sbloccarla."))
        } else if !self.ammesso(chi) {
            Some(rifiuta("Collegamento revocato nell'app."))
        } else {
            None
        }
    }

    pub async fn rispondi(&self, r: Richiesta) -> Risposta {
        if self.interfaccia.bloccata(None) {
            return rifiuta("OpenSessionForge è bloccata: l'utente deve sbloccarla.");
        }
        let chi = impronta(&r.token);
        if !self.ammesso(&chi)
            && let Err(e) = self.abbinamento(&chi, &r.nome).await
        {
            return rifiuta(e);
        }
        let risposta = tokio::time::timeout(ATTESA_APP, self.esegui(&chi, r.chiedi))
            .await
            .unwrap_or_else(|_| rifiuta("OpenSessionForge non ha risposto in tempo: riprova."));
        // Blocco e revoca valgono anche per cio' che e' gia' stato letto.
        if let Some(o) = self.ostacolo(&chi) {
            return o;
        }
        self.dentro().ultimi.insert(chi, adesso());
        risposta
    }

    async fn abbinamento(&self, chi: &str, nome: &str) -> Result<(), &'static str> {
        const ASPETTA: &str = "In attesa che l'utente confermi il collegamento in OpenSessionForge: poi riprova.";
        const RIFIUTATO: &str = "L'utente non ha accettato il collegamento in OpenSessionForge.";
        {
            let mut d = self.dentro();
            if !d.scelte.attivo {
                return Err("L'accesso degli agenti AI è spento in OpenSessionForge.");
            }
            if d.rifiuto.is_some_and(|q| q.elapsed() < PAUSA) {
                return Err(RIFIUTATO);
            }
            // Una finestra alla volta.
            if d.in_attesa.is_some() {
                return Err(ASPETTA);
            }
            d.in_attesa = Some(chi.to_owned());
        }
        struct Libera<'a>(&'a Server);
        impl Drop for Libera<'_> {
            fn drop(&mut self) {
                self.0.dentro().in_attesa = None;
            }
        }
        let _libera = Libera(self);
        let nome: String = nome.chars().filter(|c| !c.is_control()).take(60).collect();
        let attesa = Duration::from_secs(ATTESA_ABBINAMENTO);
        // Scaduto il tempo l'interfaccia chiude la finestra da se': una conferma tardiva non deve
        // abbinare chi nel frattempo se n'e' andato.
        match tokio::time::timeout(attesa, self.interfaccia.abbina(nome.clone())).await {
            Err(_) => Err("Nessuna conferma in OpenSessionForge entro il tempo: chiedi all'utente e riprova."),
            Ok(false) => {
                self.dentro().rifiuto = Some(Instant::now());
                Err(RIFIUTATO)
            }
            Ok(true) => {
                if self.interfaccia.bloccata(None) || !self.attivo() {
                    return Err(RIFIUTATO);
                }
                let nuovo = Abbinato {
                    nome,
                    impronta: chi.to_owned(),
                    dal: adesso(),
                };
                self.cambia(false, |s| s.abbinati.push(nuovo))
                    .map_err(|_| "L'abbinamento non si salva: controlla lo spazio su disco.")
            }
        }
    }

    fn id(&self, chiave: &str) -> String {
        format!("{}-{chiave}", self.avvio)
    }

    async fn esegui(&self, chi: &str, domanda: Domanda) -> Risposta {
        let finestre = self.interfaccia.finestre().await;
        if let Some(o) = self.ostacolo(chi) {
            return o;
        }
        let chiesta = match &domanda {
            Domanda::Elenco => {
                let altre = finestre.iter().filter(|f| !f.leggibile).count() as u32;
                let finestre = finestre
                    .into_iter()
                    .filter(|f| f.leggibile)
                    .map(|f| Finestra {
                        id: self.id(&f.chiave),
                        stato: if self.interfaccia.bloccata(Some(&f.chiave)) {
                            "bloccata: non si legge".into()
                        } else {
                            f.stato
                        },
                        nome: f.nome,
                        sessione: f.sessione,
                    })
                    .collect();
                return Risposta::Elenco { finestre, altre };
            }
            Domanda::Schermo { finestra } | Domanda::Righe { finestra, .. } => finestra,
        };
        // Una finestra non collegata e una che non esiste danno la stessa risposta.
        let Some(f) = finestre
            .into_iter()
            .find(|f| f.leggibile && self.id(&f.chiave) == *chiesta)
        else {
            return rifiuta(NON_COLLEGATA);
        };
        const BLOCCATA: &str = "La finestra è bloccata con una password: finché lo è non si legge.";
        if self.interfaccia.bloccata(Some(&f.chiave)) {
            return rifiuta(BLOCCATA);
        }
        let testo = self.interfaccia.leggi(f.chiave.clone(), domanda).await;
        if self.interfaccia.bloccata(Some(&f.chiave)) {
            return rifiuta(BLOCCATA);
        }
        testo.map_or_else(|| rifiuta(NON_COLLEGATA), Risposta::Testo)
    }

    pub fn cartella(&self) -> &Path {
        &self.cartella
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        self.ferma();
    }
}
