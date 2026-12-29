//! La parte dentro l'app: abbinamenti, ascolto e controlli prima di ogni risposta.

use std::collections::{BTreeMap, HashMap, HashSet, VecDeque};
use std::future::Future;
use std::io;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::sync::{Semaphore, watch};

use crate::canale::Ascolto;
use crate::registro::{self, Evento};
use crate::{
    ATTESA_ABBINAMENTO, Azione, Domanda, Finestra, Invio, RICHIESTA_MASSIMA, Recapito, Richiesta, Risposta,
    SECONDI_APERTURA, SECONDI_MASSIMI, TEMPO_TOTALE, Testo, VERSIONE, casuale, crea_privata, file_recapito, impronta,
    rischio, scrivi_privato,
};

/// Collegamenti serviti insieme: di piu' sarebbe un programma impazzito.
const INSIEME: usize = 16;
/// Dopo un rifiuto le nuove richieste di abbinamento si respingono da sole per un po'.
const PAUSA: Duration = Duration::from_secs(60);
const ATTESA_APP: Duration = Duration::from_secs(10);
/// Dopo un no a un comando, per non trovarsi subito davanti la prossima richiesta.
const RESPIRO: Duration = Duration::from_secs(5);
/// Quanto si aspetta comunque l'output, anche se la conferma ha preso quasi tutto il tempo.
const SECONDI_MINIMI: u64 = 5;
/// Sessioni che gli agenti possono aprire in un minuto: nessuno conferma, e un agente che ci riprova
/// farebbe bloccare un utente sul server.
const APERTURE: usize = 5;
const MINUTO: Duration = Duration::from_secs(60);
/// Sessioni elencate in una risposta.
const ELENCATE: usize = 500;

pub type Futuro<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// Una finestra dell'app, collegata o no.
pub struct FinestraApp {
    pub chiave: String,
    pub nome: String,
    pub sessione: String,
    pub stato: String,
    /// L'utente ha dato il consenso alla lettura.
    pub leggibile: bool,
    /// Cosa puo' scriverci un agente. Conta solo se e' leggibile.
    pub invio: Invio,
    /// L'utente per ora non vuole conferme qui, salvo che per cio' che si chiede sempre.
    pub senza_conferma: bool,
    /// Controllo completo: non si chiede mai, nemmeno cio' che altrimenti si chiede sempre.
    pub completo: bool,
    /// Perche' adesso non ci si puo' scrivere, consenso a parte.
    pub impedimento: Option<String>,
    /// I tasti di un agente hanno lasciato qualcosa sulla riga: un comando vi si attaccherebbe.
    pub riga_a_meta: bool,
    pub schermo_intero: bool,
}

/// Un comando su cui decide l'utente.
pub struct DaConfermare {
    pub client: String,
    pub azione: String,
    /// Perche' sembra a rischio; manca se si conferma tutto.
    pub motivo: Option<String>,
    /// Si chiede ogni volta: sospendere le conferme non basterebbe.
    pub sempre: bool,
}

/// Cio' che serve dall'interfaccia. I consensi si chiedono a ogni richiesta: nulla resta in copia qui.
pub trait Interfaccia: Send + Sync + 'static {
    /// Mostra la richiesta di abbinamento e aspetta l'utente.
    fn abbina(&self, nome: String) -> Futuro<bool>;
    /// Le finestre SSH aperte.
    fn finestre(&self) -> Futuro<Vec<FinestraApp>>;
    /// Il testo gia' filtrato di una finestra; `None` se nel frattempo non si puo' piu' leggere.
    fn leggi(&self, chiave: String, domanda: Domanda) -> Futuro<Option<Testo>>;
    /// Mostra il comando e aspetta l'utente.
    fn conferma(&self, chiave: String, cosa: DaConfermare) -> Futuro<bool>;
    /// Toglie la richiesta di conferma aperta: chi la aspettava non c'e' piu'.
    fn chiudi_conferma(&self) -> Futuro<()>;
    /// Scrive e aspetta fino a `secondi` che torni il prompt. Ricontrolla da se' consenso e blocco
    /// subito prima di scrivere; l'errore e' per l'agente.
    fn invia(&self, chiave: String, azione: Azione, secondi: u32) -> Futuro<Result<Testo, String>>;
    /// Percorsi delle sessioni SSH che l'utente lascia aprire agli agenti.
    fn apribili(&self) -> Futuro<Vec<String>>;
    /// Apre una sessione e aspetta fino a `secondi` che si colleghi. Ricontrolla da se' permesso e
    /// blocco. Restituisce la chiave della finestra, anche se l'accesso non e' riuscito.
    fn apri(&self, sessione: String, secondi: u32) -> Futuro<Result<String, String>>;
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

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Scelte {
    /// L'app ascolta.
    attivo: bool,
    /// Consenso globale: tutte le sessioni SSH, anche quelle aperte dopo.
    tutte: bool,
    abbinati: Vec<Abbinato>,
    /// Cosa si puo' scrivere nelle finestre aperte da un agente. Si salva solo se non e' quello di serie.
    #[serde(default = "di_serie", skip_serializing_if = "e_di_serie")]
    aperte: Invio,
    /// Nelle finestre aperte da un agente non si chiede mai. Si salva solo se c'e'.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    aperte_completo: bool,
}

fn di_serie() -> Invio {
    Invio::Rischio
}

fn e_di_serie(i: &Invio) -> bool {
    *i == di_serie()
}

impl Default for Scelte {
    fn default() -> Self {
        Self {
            attivo: false,
            tutte: false,
            abbinati: Vec::new(),
            aperte: di_serie(),
            aperte_completo: false,
        }
    }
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
    /// Invii da annullare, per impronta del client e numero.
    invii: HashMap<(String, String), watch::Sender<bool>>,
    /// Finestre in cui un agente sta scrivendo.
    occupate: HashSet<String>,
    /// C'e' una conferma sullo schermo.
    conferma: bool,
    negato: Option<Instant>,
    /// Ultime aperture chieste dagli agenti.
    aperture: VecDeque<Instant>,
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

/// Esegue alla fine, comunque vada.
struct AllaFine<F: FnMut()>(F);
impl<F: FnMut()> Drop for AllaFine<F> {
    fn drop(&mut self) {
        (self.0)();
    }
}

fn rifiuta(testo: &str) -> Risposta {
    Risposta::Errore(testo.into())
}

const NON_COLLEGATA: &str = "Finestra non trovata o non collegata: guarda list_sessions. Il consenso lo dà l'utente \
nell'app: tasto destro sulla scheda, «Collega agente AI (sola lettura)».";

const NON_APRIBILE: &str = "Sessione non trovata o non apribile da un agente: guarda list_openable_sessions. Lo decide \
l'utente nell'app, sulla cartella o sulla sessione: Proprietà › accesso AI › «Può aprirle».";

const BLOCCATA: &str = "La finestra è bloccata con una password: finché lo è non si legge e non ci si scrive.";

const SOLA_LETTURA: &str = "Questa finestra è in sola lettura. A scriverci può autorizzarti solo l'utente, nell'app: \
tasto destro sulla scheda, «Lascia scrivere l'agente AI...».";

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

    /// Cosa si puo' scrivere nelle finestre aperte da un agente.
    pub fn aperte(&self) -> Invio {
        self.dentro().scelte.aperte
    }

    pub fn scegli_aperte(&self, invio: Invio) -> io::Result<()> {
        let toglie = self.aperte_completo() || (invio as u8) < (self.aperte() as u8);
        self.cambia(toglie, |s| {
            s.aperte = invio;
            s.aperte_completo = false;
        })
    }

    /// Controllo completo nelle finestre che un agente aprira'.
    pub fn aperte_completo(&self) -> bool {
        self.dentro().scelte.aperte_completo
    }

    pub fn scegli_aperte_completo(&self) -> io::Result<()> {
        self.cambia(false, |s| {
            s.aperte = Invio::Rischio;
            s.aperte_completo = true;
        })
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
            s.aperte_completo = false;
        })
    }

    /// Da chiamare dentro un runtime tokio.
    pub fn attiva(self: &Arc<Self>, si: bool) -> io::Result<()> {
        if !si {
            self.ferma();
            // Chi riaccende non deve ritrovarsi un agente che non chiede mai.
            return self.cambia(true, |s| {
                s.attivo = false;
                s.aperte_completo = false;
            });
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
            Ok(r) if r.versione == VERSIONE => {
                let (annulla, annullata) = watch::channel(false);
                let lavoro = self.rispondi(r, &annulla, annullata);
                tokio::pin!(lavoro);
                let mut uno = [0; 1];
                tokio::select! {
                    r = &mut lavoro => r,
                    // Il ponte non manda altro: se si legge qualcosa e' la sua fine.
                    _ = c.read(&mut uno) => {
                        annulla.send_replace(true);
                        lavoro.await
                    }
                }
            }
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

    async fn rispondi(
        &self,
        r: Richiesta,
        annulla: &watch::Sender<bool>,
        annullata: watch::Receiver<bool>,
    ) -> Risposta {
        if self.interfaccia.bloccata(None) {
            return rifiuta("OpenSessionForge è bloccata: l'utente deve sbloccarla.");
        }
        let chi = impronta(&r.token);
        if !self.ammesso(&chi)
            && let Err(e) = self.abbinamento(&chi, &r.nome).await
        {
            return rifiuta(e);
        }
        let risposta = match r.chiedi {
            Domanda::Annulla { numero } => {
                if let Some(a) = self.dentro().invii.get(&(chi, numero)) {
                    a.send_replace(true);
                }
                return rifiuta("annullato");
            }
            Domanda::Invia {
                finestra,
                azione,
                secondi,
                numero,
            } => {
                let chiave = (chi.clone(), numero);
                self.dentro().invii.insert(chiave.clone(), annulla.clone());
                let _togli = AllaFine(|| {
                    self.dentro().invii.remove(&chiave);
                });
                self.invia(&chi, &finestra, azione, secondi, annullata).await
            }
            Domanda::Apri { sessione } => self.apri(&chi, sessione).await,
            altra => {
                let attesa = match &altra {
                    Domanda::Attendi { secondi, .. } => Duration::from_secs((*secondi).min(SECONDI_MASSIMI).into()),
                    _ => Duration::ZERO,
                };
                tokio::time::timeout(attesa + ATTESA_APP, self.esegui(&chi, altra))
                    .await
                    .unwrap_or_else(|_| rifiuta("OpenSessionForge non ha risposto in tempo: riprova."))
            }
        };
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

    /// Il nome di un client abbinato.
    fn nome_di(&self, chi: &str) -> String {
        let d = self.dentro();
        let a = d.scelte.abbinati.iter().find(|a| a.impronta == chi);
        a.map(|a| a.nome.clone()).unwrap_or_default()
    }

    /// Le sessioni il cui percorso contiene tutte le parole cercate.
    async fn sessioni(&self, chi: &str, cerca: Option<String>) -> Risposta {
        let mut nomi = self.interfaccia.apribili().await;
        if let Some(o) = self.ostacolo(chi) {
            return o;
        }
        let cerca = cerca.unwrap_or_default().to_lowercase();
        nomi.retain(|n| {
            let n = n.to_lowercase();
            cerca.split_whitespace().all(|p| n.contains(p))
        });
        let restano = nomi.len().saturating_sub(ELENCATE) as u32;
        nomi.truncate(ELENCATE);
        Risposta::Sessioni { nomi, restano }
    }

    async fn apri(&self, chi: &str, sessione: String) -> Risposta {
        const TARDI: &str = "OpenSessionForge non ha risposto in tempo: guarda list_sessions prima di riprovare.";
        let Ok(apribili) = tokio::time::timeout(ATTESA_APP, self.interfaccia.apribili()).await else {
            return rifiuta(TARDI);
        };
        if let Some(o) = self.ostacolo(chi) {
            return o;
        }
        // Una sessione vietata e una che non esiste danno la stessa risposta.
        if !apribili.contains(&sessione) {
            return rifiuta(NON_APRIBILE);
        }
        {
            let mut d = self.dentro();
            d.aperture.retain(|a| a.elapsed() < MINUTO);
            if d.aperture.len() >= APERTURE {
                return rifiuta(
                    "Troppe sessioni aperte nell'ultimo minuto: usa quelle in list_sessions, o riprova più tardi.",
                );
            }
            d.aperture.push_back(Instant::now());
        }
        let client = self.nome_di(chi);
        let segna = |esito: &str| {
            let e = Evento {
                quando: adesso(),
                client: client.clone(),
                finestra: sessione.rsplit('/').next().unwrap_or_default().into(),
                sessione: sessione.clone(),
                azione: "[apre la sessione]".into(),
                esito: esito.into(),
            };
            registro::aggiungi(&self.registro(), &e)
        };
        if segna("inviato").is_err() {
            return rifiuta("Non aperta: il registro degli agenti non si può scrivere. Avvisa l'utente.");
        }
        let apertura = self.interfaccia.apri(sessione.clone(), SECONDI_APERTURA);
        let attesa = Duration::from_secs(SECONDI_APERTURA.into()) + ATTESA_APP;
        let chiave = match tokio::time::timeout(attesa, apertura).await {
            Ok(Ok(c)) => c,
            Ok(Err(e)) => {
                let _ = segna(&format!("non riuscito: {e}"));
                return rifiuta(&e);
            }
            Err(_) => return rifiuta(TARDI),
        };
        let Ok(Risposta::Elenco { finestre, .. }) =
            tokio::time::timeout(ATTESA_APP, self.esegui(chi, Domanda::Elenco)).await
        else {
            return rifiuta(TARDI);
        };
        let id = self.id(&chiave);
        let aperta = finestre.into_iter().find(|f| f.id == id);
        aperta.map_or_else(|| rifiuta(NON_COLLEGATA), Risposta::Aperta)
    }

    async fn esegui(&self, chi: &str, domanda: Domanda) -> Risposta {
        if let Domanda::Sessioni { cerca } = domanda {
            return self.sessioni(chi, cerca).await;
        }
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
                        invio: f.invio,
                        completo: f.completo,
                    })
                    .collect();
                return Risposta::Elenco { finestre, altre };
            }
            Domanda::Schermo { finestra } | Domanda::Righe { finestra, .. } | Domanda::Attendi { finestra, .. } => {
                finestra
            }
            _ => return rifiuta("richiesta non valida"),
        };
        // Una finestra non collegata e una che non esiste danno la stessa risposta.
        let Some(f) = finestre
            .into_iter()
            .find(|f| f.leggibile && self.id(&f.chiave) == *chiesta)
        else {
            return rifiuta(NON_COLLEGATA);
        };
        if self.interfaccia.bloccata(Some(&f.chiave)) {
            return rifiuta(BLOCCATA);
        }
        let testo = self.interfaccia.leggi(f.chiave.clone(), domanda).await;
        if self.interfaccia.bloccata(Some(&f.chiave)) {
            return rifiuta(BLOCCATA);
        }
        testo.map_or_else(|| rifiuta(NON_COLLEGATA), Risposta::Testo)
    }

    /// La finestra, se adesso ci si puo' scrivere.
    async fn scrivibile(&self, chi: &str, id: &str) -> Result<FinestraApp, Risposta> {
        let finestre = tokio::time::timeout(ATTESA_APP, self.interfaccia.finestre())
            .await
            .map_err(|_| rifiuta("OpenSessionForge non ha risposto in tempo: riprova."))?;
        if let Some(o) = self.ostacolo(chi) {
            return Err(o);
        }
        let f = finestre
            .into_iter()
            .find(|f| f.leggibile && self.id(&f.chiave) == id)
            .ok_or_else(|| rifiuta(NON_COLLEGATA))?;
        if self.interfaccia.bloccata(Some(&f.chiave)) {
            return Err(rifiuta(BLOCCATA));
        }
        if f.invio == Invio::No {
            return Err(rifiuta(SOLA_LETTURA));
        }
        match &f.impedimento {
            Some(i) => Err(rifiuta(i)),
            None => Ok(f),
        }
    }

    async fn invia(
        &self,
        chi: &str,
        id: &str,
        azione: Azione,
        secondi: u32,
        mut annullata: watch::Receiver<bool>,
    ) -> Risposta {
        const ANNULLATO: &str = "Annullato: non è stato inviato nulla.";
        let inizio = Instant::now();
        if let Some(d) = azione.difetto() {
            return rifiuta(d);
        }
        let f = match self.scrivibile(chi, id).await {
            Ok(f) => f,
            Err(r) => return r,
        };
        if f.riga_a_meta && !f.schermo_intero && matches!(azione, Azione::Comando(_)) {
            return rifiuta(
                "Sulla riga c'è già qualcosa lasciato dai tasti premuti prima: usa send_keys, ctrl_c per toglierlo o enter per eseguirlo.",
            );
        }
        if !self.dentro().occupate.insert(f.chiave.clone()) {
            return rifiuta("In questa finestra c'è già un invio in corso: aspetta che finisca.");
        }
        let _libera = AllaFine(|| {
            self.dentro().occupate.remove(&f.chiave);
        });
        let client = self.nome_di(chi);
        let evento = |esito: &str| Evento {
            quando: adesso(),
            client: client.clone(),
            finestra: f.nome.clone(),
            sessione: f.sessione.clone(),
            azione: azione.descrizione(),
            esito: esito.into(),
        };
        let segna = |esito: &str| registro::aggiungi(&self.registro(), &evento(esito));

        let giudizio = rischio::giudizio(&azione, f.schermo_intero);
        let sempre = giudizio.is_some_and(|g| g.sempre);
        let delicata = f.invio == Invio::Conferma || giudizio.is_some();
        let da_confermare = !f.completo && delicata && (sempre || !f.senza_conferma);
        if da_confermare {
            let cosa = DaConfermare {
                client: client.clone(),
                azione: azione.descrizione(),
                motivo: giudizio.map(|g| g.motivo.to_owned()),
                sempre,
            };
            if let Err((esito, testo)) = self.decide(&f.chiave, cosa, &mut annullata).await {
                if !esito.is_empty() {
                    let _ = segna(esito);
                }
                return rifiuta(testo);
            }
            // Mentre l'utente decideva puo' essere cambiato tutto.
            match self.scrivibile(chi, id).await {
                Ok(ora) if ora.schermo_intero == f.schermo_intero => {}
                Ok(_) => {
                    let _ = segna("non inviato: la finestra è cambiata");
                    return rifiuta(
                        "Non inviato: mentre l'utente confermava la finestra è cambiata. Rileggi lo schermo.",
                    );
                }
                Err(r) => {
                    let _ = segna("non inviato: la finestra non lo permetteva più");
                    return r;
                }
            }
        }
        if *annullata.borrow() {
            let _ = segna("annullato dal client");
            return rifiuta(ANNULLATO);
        }
        // Prima si scrive nel registro: senza una traccia non parte nulla.
        if segna(if f.completo {
            "controllo completo: inviato senza conferma"
        } else if da_confermare {
            "confermato e inviato"
        } else if delicata {
            "consentito senza conferma e inviato"
        } else {
            "inviato"
        })
        .is_err()
        {
            return rifiuta("Non inviato: il registro degli agenti non si può scrivere. Avvisa l'utente.");
        }
        let restano = TEMPO_TOTALE
            .saturating_sub(inizio.elapsed().as_secs())
            .max(SECONDI_MINIMI);
        let secondi = u64::from(secondi.clamp(1, SECONDI_MASSIMI)).min(restano);
        let invio = self.interfaccia.invia(f.chiave.clone(), azione.clone(), secondi as u32);
        match tokio::time::timeout(Duration::from_secs(secondi) + ATTESA_APP, invio).await {
            Ok(Ok(_)) if self.interfaccia.bloccata(Some(&f.chiave)) => rifiuta(BLOCCATA),
            Ok(Ok(t)) => Risposta::Testo(t),
            Ok(Err(e)) => {
                let _ = segna(&format!("non riuscito: {e}"));
                rifiuta(&e)
            }
            Err(_) => {
                rifiuta("OpenSessionForge non ha risposto in tempo. Il comando può essere partito: leggi lo schermo.")
            }
        }
    }

    /// Il si' dell'utente. L'errore e' l'esito per il registro, vuoto se non c'e' stata una domanda, e
    /// il testo per l'agente.
    async fn decide(
        &self,
        chiave: &str,
        cosa: DaConfermare,
        annullata: &mut watch::Receiver<bool>,
    ) -> Result<(), (&'static str, &'static str)> {
        {
            let mut d = self.dentro();
            if d.negato.is_some_and(|q| q.elapsed() < RESPIRO) {
                return Err(("", "L'utente ha appena rifiutato un comando: chiedigli come procedere."));
            }
            if d.conferma {
                return Err(("", "L'utente sta già decidendo su un altro comando: riprova dopo."));
            }
            d.conferma = true;
        }
        let _libera = AllaFine(|| self.dentro().conferma = false);
        let attesa = Duration::from_secs(ATTESA_ABBINAMENTO);
        let risposta = tokio::select! {
            r = tokio::time::timeout(attesa, self.interfaccia.conferma(chiave.to_owned(), cosa)) => Some(r.ok()),
            () = async { let _ = annullata.wait_for(|a| *a).await; } => None,
        };
        let Some(risposta) = risposta else {
            self.interfaccia.chiudi_conferma().await;
            return Err(("annullato dal client", "Annullato: non è stato inviato nulla."));
        };
        match risposta {
            Some(true) => Ok(()),
            Some(false) => {
                self.dentro().negato = Some(Instant::now());
                Err((
                    "non confermato",
                    "L'utente non ha confermato: non è stato inviato nulla. Non riprovare per altre vie, chiedi a lui.",
                ))
            }
            None => {
                self.interfaccia.chiudi_conferma().await;
                Err((
                    "senza risposta",
                    "Nessuna conferma entro il tempo: non è stato inviato nulla. Avvisa l'utente.",
                ))
            }
        }
    }

    fn registro(&self) -> PathBuf {
        self.file.with_file_name("registro-agenti.jsonl")
    }

    /// Cio' che gli agenti hanno scritto, dal piu' recente.
    pub fn eventi(&self, massimo: usize) -> io::Result<Vec<Evento>> {
        registro::ultimi(&self.registro(), massimo)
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
