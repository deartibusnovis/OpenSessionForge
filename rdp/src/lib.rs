//! OpenSessionForge RDP: connessione con IronRDP e cattura dello schermo (spike R06, fase A).
//!
//! Il certificato TLS del server va sempre confermato con l'impronta SHA256 attesa
//! (come la chiave host SSH): niente "accetta qualsiasi certificato". Se l'impronta non
//! corrisponde la connessione si interrompe con [`ErroreRdp::CertificatoNonAttendibile`],
//! che riporta l'impronta ricevuta perche' l'interfaccia possa mostrarla.
//! Backend crittografico: rustls con ring, come osf-ssh.

mod appunti;

use std::collections::VecDeque;
use std::fmt;
use std::io::{self, Read, Write};
use std::net::{Shutdown, TcpStream, ToSocketAddrs};
use std::sync::{Arc, Mutex, mpsc};
use std::thread;
use std::time::{Duration, Instant};

use ironrdp::cliprdr::CliprdrClient;
use ironrdp::cliprdr::pdu::ClipboardFormatId;
use ironrdp::connector::connection_activation::{ConnectionActivationFactory, ConnectionActivationState};
use ironrdp::connector::{self, ConnectionResult, Credentials, Sequence as _};
use ironrdp::displaycontrol::client::DisplayControlClient;
use ironrdp::dvc::DrdynvcClient;
use ironrdp::input::{Database, MouseButton, MousePosition, Operation, Scancode, WheelRotations};
use ironrdp::pdu::gcc::{ConnectionType, KeyboardType};
use ironrdp::pdu::rdp::capability_sets::MajorPlatformType;
use ironrdp::session::image::DecodedImage;
use ironrdp::session::{ActiveStage, ActiveStageBuilder, ActiveStageOutput};
use ironrdp_pdu::Action;
use ironrdp_pdu::rdp::client_info::{PerformanceFlags, TimezoneInfo};
use ironrdp_pdu::rdp::headers::{ShareControlPdu, ShareDataPdu};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{DigitallySignedStruct, SignatureScheme};
use sha2::{Digest, Sha256};

pub use appunti::{Appunti, Testo};
use appunti::{Azione, Canale};
use zeroize::Zeroize;

#[derive(Debug, Clone)]
pub struct DestinazioneRdp {
    pub host: String,
    pub porta: u16,
    /// Impronta SHA256 attesa del certificato TLS del server (`SHA256:` + esadecimale).
    pub impronta_certificato: String,
    /// NLA (CredSSP). Va attivata verso Windows; xrdp non la supporta.
    pub nla: bool,
    pub timeout: Duration,
}

#[derive(Clone)]
pub struct CredenzialiRdp {
    pub utente: String,
    pub password: String,
    pub dominio: Option<String>,
}

impl Drop for CredenzialiRdp {
    /// IronRDP tiene una copia sua durante l'accesso, che non si puo' azzerare da qui.
    fn drop(&mut self) {
        self.password.zeroize();
    }
}

impl fmt::Debug for CredenzialiRdp {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CredenzialiRdp")
            .field("utente", &self.utente)
            .field("password", &"***")
            .finish()
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErroreRdp {
    Connessione(String),
    CertificatoNonAttendibile { ricevuto: String },
    Protocollo(String),
    NessunaGrafica,
}

impl fmt::Display for ErroreRdp {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{self:?}")
    }
}

impl std::error::Error for ErroreRdp {}

/// Immagine RGBA del desktop remoto.
#[derive(Clone)]
pub struct Schermata {
    pub larghezza: u16,
    pub altezza: u16,
    pub rgba: Vec<u8>,
}

/// Dimensioni del desktop remoto in pixel, gia' nei limiti del protocollo.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Dimensioni {
    larghezza: u16,
    altezza: u16,
    scala: u16,
}

impl Dimensioni {
    /// Riporta i valori nei limiti di MS-RDPEDISP: lati fra 200 e 8192, larghezza pari.
    /// `scala` e' l'ingrandimento di testi e icone in percentuale, fra 100 e 500.
    pub fn nuove(larghezza: u16, altezza: u16, scala: u16) -> Self {
        Self {
            larghezza: larghezza.clamp(200, 8192) & !1,
            altezza: altezza.clamp(200, 8192),
            scala: scala.clamp(100, 500),
        }
    }
}

/// Forma del puntatore remoto, da disegnare sul client al posto del cursore locale.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Puntatore {
    /// Freccia di sistema del client.
    Predefinito,
    Nascosto,
    /// Immagine RGBA (alpha non premoltiplicato) con il punto attivo in (`x`, `y`).
    Immagine {
        larghezza: u16,
        altezza: u16,
        x: u16,
        y: u16,
        rgba: Vec<u8>,
    },
}

/// Impronta nel formato usato da OpenSessionForge.
pub fn impronta(der: &[u8]) -> String {
    let h = Sha256::digest(der);
    let hex: String = h.iter().map(|b| format!("{b:02x}")).collect();
    format!("SHA256:{hex}")
}

/// Si connette, attende la prima grafica e restituisce il desktop dopo `assestamento`.
pub fn cattura(
    dest: &DestinazioneRdp,
    cred: &CredenzialiRdp,
    larghezza: u16,
    altezza: u16,
    assestamento: Duration,
) -> Result<Schermata, ErroreRdp> {
    let (risultato, mut framed) = connetti(dest, cred, Dimensioni::nuove(larghezza, altezza, 100), Appunti::Spenti)?;
    let (mut attivo, mut immagine) = fase_attiva(risultato);

    let p = |e: &dyn fmt::Display| ErroreRdp::Protocollo(e.to_string());
    let mut grafica = false;
    let mut scadenza = Instant::now() + dest.timeout;
    framed.get_inner_mut().0.get_mut().attesa = Duration::from_millis(300);
    while Instant::now() < scadenza {
        let (azione, dati) = match framed.read_pdu() {
            Ok(x) => x,
            Err(e) if matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut) => continue,
            Err(e) => return Err(ErroreRdp::Connessione(e.to_string())),
        };
        let uscite = attivo
            .process(&mut immagine, azione, &dati, framed.last_read_at())
            .map_err(|e| p(&e))?;
        for u in uscite {
            match u {
                ActiveStageOutput::ResponseFrame(f) => framed.write_all(&f).map_err(|e| p(&e))?,
                ActiveStageOutput::GraphicsUpdate(_) if !grafica => {
                    grafica = true;
                    scadenza = Instant::now() + assestamento;
                }
                ActiveStageOutput::Terminate(_) => scadenza = Instant::now(),
                _ => {}
            }
        }
    }
    if !grafica {
        return Err(ErroreRdp::NessunaGrafica);
    }
    Ok(Schermata {
        larghezza: immagine.width(),
        altezza: immagine.height(),
        rgba: immagine.data().to_vec(),
    })
}

fn immagine_vuota(d: connector::DesktopSize) -> DecodedImage {
    DecodedImage::new(
        ironrdp_graphics::image_processing::PixelFormat::RgbA32,
        d.width,
        d.height,
    )
}

fn fase_attiva(risultato: ConnectionResult) -> (ActiveStage, DecodedImage) {
    let immagine = immagine_vuota(risultato.desktop_size);
    let attivo = ActiveStageBuilder {
        static_channels: risultato.static_channels,
        user_channel_id: risultato.user_channel_id,
        io_channel_id: risultato.io_channel_id,
        message_channel_id: risultato.message_channel_id,
        share_id: risultato.share_id,
        compression_type: risultato.compression_type,
        enable_server_pointer: risultato.enable_server_pointer,
        pointer_software_rendering: risultato.pointer_software_rendering,
    }
    .build();
    (attivo, immagine)
}

/// Input inviato al desktop remoto. Coordinate in pixel del desktop remoto.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Ingresso {
    Mouse {
        x: u16,
        y: u16,
    },
    Pulsante {
        destro: bool,
        premuto: bool,
    },
    Rotella {
        verticale: i16,
    },
    /// Testo digitato, inviato come tasti Unicode.
    Testo(String),
    /// Tasto per scancode (Invio, Backspace, frecce...), premuto e rilasciato.
    Tasto {
        codice: u8,
        esteso: bool,
    },
    /// Singolo evento di tastiera per scancode (set 1): pressione o rilascio, come mstsc.
    /// Il layout lo applica il server, quindi lettere, simboli e modificatori arrivano tutti.
    Scancode {
        codice: u8,
        esteso: bool,
        premuto: bool,
    },
}

enum Comando {
    Ingresso(Ingresso),
    Rilascia,
    Attiva(bool),
    OffriAppunti,
    RispondiAppunti(Option<Testo>),
    Fotogramma,
    Ridimensiona(Dimensioni),
    TieniRisoluzione(bool),
    Chiudi,
}

/// Sessione RDP attiva: un thread legge il server e consegna i fotogrammi alla callback.
pub struct SessioneRdp {
    comandi: mpsc::Sender<Comando>,
    filo: Option<thread::JoinHandle<Result<(), ErroreRdp>>>,
}

/// Pausa minima tra due fotogrammi consegnati (al massimo 15 al secondo). Parte a consegna finita:
/// se consegnare e' lento resta comunque il tempo di leggere il server, che a chi resta indietro
/// smette di offrire il cambio di risoluzione.
const INTERVALLO_FOTOGRAMMI: Duration = Duration::from_millis(66);

/// Attesa della risposta a una richiesta di risoluzione prima di mandarne un'altra.
const ATTESA_RISOLUZIONE: Duration = Duration::from_secs(3);

/// All'accesso Windows avvia gli appunti insieme al canale della risoluzione: se questa cambia in
/// quell'istante a volte non partono piu'. Il primo cambio li aspetta, al massimo per questo tempo.
const ATTESA_APPUNTI: Duration = Duration::from_secs(5);

/// Tempo concesso al server per riattivare la sessione dopo averla sospesa.
const ATTESA_RIATTIVAZIONE: Duration = Duration::from_secs(10);

/// Evento consegnato dalla sessione.
pub enum EventoRdp {
    /// Desktop intero, consegnato quando cambia (al massimo ~15 volte al secondo).
    Fotogramma(Schermata),
    /// Il server ha cambiato la forma del puntatore (freccia, ridimensiona, testo...).
    Puntatore(Puntatore),
    /// Il server chiede il testo degli appunti: va risposto con [`SessioneRdp::rispondi_appunti`].
    AppuntiRichiesti,
    /// Testo copiato sul desktop remoto.
    AppuntiRicevuti(Testo),
    /// Ultimo evento: sessione finita, con l'eventuale errore.
    Fine(Option<ErroreRdp>),
}

/// Si connette e avvia la sessione. Se `su_evento` restituisce `false` la sessione si chiude.
pub fn avvia(
    dest: &DestinazioneRdp,
    cred: &CredenzialiRdp,
    dimensioni: Dimensioni,
    appunti: Appunti,
    mut su_evento: impl FnMut(EventoRdp) -> bool + Send + 'static,
) -> Result<SessioneRdp, ErroreRdp> {
    let (risultato, mut framed) = connetti(dest, cred, dimensioni, appunti)?;
    framed.get_inner_mut().0.get_mut().attesa = Duration::from_millis(15);
    let (comandi, ricevi) = mpsc::channel();
    let filo = thread::Builder::new()
        .name("osf-rdp".into())
        .spawn(move || {
            let esito = ciclo(risultato, framed, dimensioni, ricevi, &mut su_evento);
            su_evento(EventoRdp::Fine(esito.clone().err()));
            esito
        })
        .map_err(|e| ErroreRdp::Connessione(e.to_string()))?;
    Ok(SessioneRdp {
        comandi,
        filo: Some(filo),
    })
}

impl SessioneRdp {
    pub fn invia(&self, ingresso: Ingresso) {
        let _ = self.comandi.send(Comando::Ingresso(ingresso));
    }

    /// Rilascia tasti e pulsanti ancora premuti: chi smette di ascoltare l'utente non ne vedra' il rilascio.
    pub fn rilascia_tutto(&self) {
        let _ = self.comandi.send(Comando::Rilascia);
    }

    /// Dice se questa e' la sessione attiva: solo lei condivide gli appunti.
    pub fn attiva(&self, attiva: bool) {
        let _ = self.comandi.send(Comando::Attiva(attiva));
    }

    /// Dice al server che sul PC c'e' del testo da incollare, senza mandarlo.
    pub fn offri_appunti(&self) {
        let _ = self.comandi.send(Comando::OffriAppunti);
    }

    /// Risponde a [`EventoRdp::AppuntiRichiesti`]; `None` se il testo non c'e' piu'.
    pub fn rispondi_appunti(&self, testo: Option<String>) {
        let _ = self.comandi.send(Comando::RispondiAppunti(testo.map(Testo)));
    }

    /// Chiede di riconsegnare il desktop intero anche se non cambia (inizio di una registrazione).
    pub fn richiedi_fotogramma(&self) {
        let _ = self.comandi.send(Comando::Fotogramma);
    }

    /// Chiede al server un'altra risoluzione, senza riconnettersi. Vale l'ultima richiesta; un server
    /// che non la supporta la ignora, e i fotogrammi continuano con le dimensioni di prima.
    pub fn ridimensiona(&self, dimensioni: Dimensioni) {
        let _ = self.comandi.send(Comando::Ridimensiona(dimensioni));
    }

    /// Con `si` la risoluzione non cambia: le richieste aspettano. Serve ai video, che ne hanno una sola.
    pub fn tieni_risoluzione(&self, si: bool) {
        let _ = self.comandi.send(Comando::TieniRisoluzione(si));
    }

    /// Chiude la sessione e attende la fine del thread; restituisce l'eventuale errore di sessione.
    pub fn chiudi(mut self) -> Result<(), ErroreRdp> {
        self.ferma()
    }

    fn ferma(&mut self) -> Result<(), ErroreRdp> {
        let _ = self.comandi.send(Comando::Chiudi);
        match self.filo.take() {
            Some(f) => f
                .join()
                .unwrap_or_else(|_| Err(ErroreRdp::Protocollo("thread RDP terminato con panic".into()))),
            None => Ok(()),
        }
    }
}

impl Drop for SessioneRdp {
    fn drop(&mut self) {
        let _ = self.ferma();
    }
}

fn operazioni(ingresso: Ingresso) -> Vec<Operation> {
    match ingresso {
        Ingresso::Mouse { x, y } => vec![Operation::MouseMove(MousePosition { x, y })],
        Ingresso::Pulsante { destro, premuto } => {
            let b = if destro { MouseButton::Right } else { MouseButton::Left };
            vec![if premuto {
                Operation::MouseButtonPressed(b)
            } else {
                Operation::MouseButtonReleased(b)
            }]
        }
        Ingresso::Rotella { verticale } => {
            vec![Operation::WheelRotations(WheelRotations {
                is_vertical: true,
                rotation_units: verticale,
            })]
        }
        Ingresso::Testo(t) => t
            .chars()
            .flat_map(|c| [Operation::UnicodeKeyPressed(c), Operation::UnicodeKeyReleased(c)])
            .collect(),
        Ingresso::Tasto { codice, esteso } => {
            let s = Scancode::from_u8(esteso, codice);
            vec![Operation::KeyPressed(s), Operation::KeyReleased(s)]
        }
        Ingresso::Scancode {
            codice,
            esteso,
            premuto,
        } => {
            let s = Scancode::from_u8(esteso, codice);
            vec![if premuto {
                Operation::KeyPressed(s)
            } else {
                Operation::KeyReleased(s)
            }]
        }
    }
}

fn diag(t: &str) {
    use std::io::Write as _;
    if let Ok(p) = std::env::var("OSF_DIAG")
        && let Ok(mut f) = std::fs::OpenOptions::new().append(true).create(true).open(p)
    {
        let ora = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_millis());
        let _ = writeln!(f, "{}.{:03} {t}", ora / 1000 % 86400, ora % 1000);
    }
}

fn ciclo(
    risultato: ConnectionResult,
    mut framed: Incorniciato,
    iniziali: Dimensioni,
    comandi: mpsc::Receiver<Comando>,
    su_evento: &mut impl FnMut(EventoRdp) -> bool,
) -> Result<(), ErroreRdp> {
    let p = |e: &dyn fmt::Display| ErroreRdp::Protocollo(e.to_string());
    let riattivazione = risultato.activation_factory.clone();
    let (mut attivo, mut immagine) = fase_attiva(risultato);
    let mut risoluzione = Risoluzione::nuova(iniziali);
    let mut canale_risoluzione: Option<Instant> = None;
    let attesa = std::env::var("OSF_ATTESA").ok().and_then(|v| v.parse().ok()).map_or(ATTESA_APPUNTI, Duration::from_secs);
    let mut era_pronto = false;
    let mut pronto_da: Option<Instant> = None;
    let ritardo = std::env::var("OSF_RITARDO").ok().and_then(|v| v.parse().ok()).map_or(Duration::ZERO, Duration::from_secs);
    diag(&format!("ciclo avviato, attesa {attesa:?}"));
    let mut stato_input = Database::new();
    let mut cambiato = false;
    let mut ultimo = Instant::now() - INTERVALLO_FOTOGRAMMI;
    loop {
        let mut uscite = VecDeque::new();
        match framed.read_pdu() {
            Ok((azione, dati)) => uscite.extend(
                attivo
                    .process(&mut immagine, azione, &dati, framed.last_read_at())
                    .map_err(|e| p(&e))?,
            ),
            Err(e) if matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut) => {}
            Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(()),
            Err(e) => return Err(ErroreRdp::Connessione(e.to_string())),
        }
        loop {
            match comandi.try_recv() {
                Ok(c @ (Comando::Ingresso(_) | Comando::Rilascia)) => {
                    let eventi = match c {
                        Comando::Ingresso(i) => stato_input.apply(operazioni(i)),
                        _ => stato_input.release_all(),
                    };
                    uscite.extend(
                        attivo
                            .process_fastpath_input(&mut immagine, &eventi)
                            .map_err(|e| p(&e))?,
                    );
                }
                Ok(Comando::Attiva(si)) => {
                    if let Some(c) = appunti(&mut attivo) {
                        c.attiva(si);
                    }
                }
                Ok(Comando::OffriAppunti) => {
                    if let Some(c) = appunti(&mut attivo) {
                        c.offri();
                    }
                }
                Ok(Comando::RispondiAppunti(testo)) => {
                    if let Some(c) = attivo.get_svc_processor_mut::<CliprdrClient>() {
                        // Un errore qui dice solo che il canale non e' pronto: la sessione continua.
                        if let Ok(m) = c.submit_format_data(appunti::risposta(testo)) {
                            uscite.push_back(ActiveStageOutput::ResponseFrame(
                                attivo.process_svc_processor_messages(m).map_err(|e| p(&e))?,
                            ));
                        }
                    }
                }
                Ok(Comando::Fotogramma) => cambiato = true,
                Ok(Comando::Ridimensiona(d)) => risoluzione.voluta = Some(d),
                Ok(Comando::TieniRisoluzione(si)) => risoluzione.ferma = si,
                Ok(Comando::Chiudi) | Err(mpsc::TryRecvError::Disconnected) => {
                    for u in attivo.graceful_shutdown().map_err(|e| p(&e))? {
                        if let ActiveStageOutput::ResponseFrame(f) = u {
                            let _ = framed.write_all(&f);
                        }
                    }
                    return Ok(());
                }
                Err(mpsc::TryRecvError::Empty) => break,
            }
        }
        if !era_pronto && appunti(&mut attivo).is_some_and(|c| c.pronto()) {
            era_pronto = true;
            pronto_da = Some(Instant::now());
            diag("appunti pronti");
        }
        for a in appunti(&mut attivo).map(Canale::azioni).unwrap_or_default() {
            diag(&format!("azione {a:?}"));
            let c = attivo
                .get_svc_processor_mut::<CliprdrClient>()
                .expect("canale presente");
            let m = match a {
                Azione::Annuncia(testo) => c.initiate_copy(&appunti::formati(testo)),
                Azione::Rifiuta => c.submit_format_data(appunti::risposta(None)),
                Azione::ChiediAlServer => c.initiate_paste(ClipboardFormatId::CF_UNICODETEXT),
                Azione::ChiediAlPc => {
                    if !su_evento(EventoRdp::AppuntiRichiesti) {
                        return Ok(());
                    }
                    continue;
                }
                Azione::Ricevuto(t) => {
                    if !su_evento(EventoRdp::AppuntiRicevuti(t)) {
                        return Ok(());
                    }
                    continue;
                }
            };
            // Come sopra: un problema degli appunti non chiude la sessione.
            let Ok(m) = m else { continue };
            uscite.push_back(ActiveStageOutput::ResponseFrame(
                attivo.process_svc_processor_messages(m).map_err(|e| p(&e))?,
            ));
        }
        if canale_risoluzione.is_none() && attivo.display_control_capabilities().is_some() {
            canale_risoluzione = Some(Instant::now());
            diag("canale risoluzione");
        }
        // Finche' il server non apre il canale la richiesta resta in attesa.
        if canale_risoluzione
            .is_some_and(|t| t.elapsed() >= attesa || appunti(&mut attivo).is_none_or(|c| c.pronto()))
            && pronto_da.is_none_or(|t| t.elapsed() >= ritardo)
            && let Some(d) = risoluzione.da_inviare(Instant::now())
            && let Some(f) = attivo.encode_resize(d.larghezza.into(), d.altezza.into(), Some(d.scala.into()), None)
        {
            uscite.push_back(ActiveStageOutput::ResponseFrame(f.map_err(|e| p(&e))?));
            diag(&format!("risoluzione inviata {}x{}", d.larghezza, d.altezza));
            risoluzione.inviata(d, Instant::now());
        }
        while let Some(u) = uscite.pop_front() {
            match u {
                ActiveStageOutput::ResponseFrame(f) => framed.write_all(&f).map_err(|e| p(&e))?,
                ActiveStageOutput::GraphicsUpdate(_) => cambiato = true,
                ActiveStageOutput::DeactivateAll => {
                    diag("DeactivateAll");
                    let (nuova, altre) = riattiva(&riattivazione, &mut attivo, &mut framed)?;
                    immagine = nuova;
                    uscite.extend(altre);
                    cambiato = false;
                    risoluzione.in_corso = None;
                }
                ActiveStageOutput::Terminate(_) => return Ok(()),
                ActiveStageOutput::PointerDefault => {
                    if !su_evento(EventoRdp::Puntatore(Puntatore::Predefinito)) {
                        return Ok(());
                    }
                }
                ActiveStageOutput::PointerHidden => {
                    if !su_evento(EventoRdp::Puntatore(Puntatore::Nascosto)) {
                        return Ok(());
                    }
                }
                ActiveStageOutput::PointerBitmap(b) => {
                    let forma = Puntatore::Immagine {
                        larghezza: b.width,
                        altezza: b.height,
                        x: b.hotspot_x,
                        y: b.hotspot_y,
                        rgba: b.bitmap_data.clone(),
                    };
                    if !su_evento(EventoRdp::Puntatore(forma)) {
                        return Ok(());
                    }
                }
                _ => {}
            }
        }
        if cambiato && ultimo.elapsed() >= INTERVALLO_FOTOGRAMMI {
            cambiato = false;
            let s = Schermata {
                larghezza: immagine.width(),
                altezza: immagine.height(),
                rgba: immagine.data().to_vec(),
            };
            if !su_evento(EventoRdp::Fotogramma(s)) {
                return Ok(());
            }
            ultimo = Instant::now();
        }
    }
}

/// La risoluzione da chiedere al server: una richiesta alla volta, poi vale l'ultima voluta.
struct Risoluzione {
    voluta: Option<Dimensioni>,
    /// L'ultima mandata, o quella della connessione.
    ultima: Dimensioni,
    /// Quando e' partita la richiesta a cui il server non ha ancora risposto.
    in_corso: Option<Instant>,
    ferma: bool,
}

impl Risoluzione {
    fn nuova(iniziali: Dimensioni) -> Self {
        Self {
            voluta: None,
            ultima: iniziali,
            in_corso: None,
            ferma: false,
        }
    }

    fn da_inviare(&mut self, ora: Instant) -> Option<Dimensioni> {
        let d = self.voluta.filter(|_| !self.ferma)?;
        if d == self.ultima {
            self.voluta = None;
            return None;
        }
        self.in_corso.is_none_or(|q| ora - q >= ATTESA_RISOLUZIONE).then_some(d)
    }

    fn inviata(&mut self, d: Dimensioni, ora: Instant) {
        self.ultima = d;
        self.voluta = None;
        self.in_corso = Some(ora);
    }
}

/// Il server ha sospeso la sessione, di solito per cambiare risoluzione: rinegozia le capacita'
/// (MS-RDPBCGR 1.3.1.3). Restituisce l'immagine vuota con le nuove dimensioni e cio' che resta da
/// inviare: le risposte ai canali arrivati nel frattempo e la richiesta di ridisegnare tutto.
fn riattiva(
    sequenze: &ConnectionActivationFactory,
    attivo: &mut ActiveStage,
    framed: &mut Incorniciato,
) -> Result<(DecodedImage, Vec<ActiveStageOutput>), ErroreRdp> {
    let p = |e: &dyn fmt::Display| ErroreRdp::Protocollo(e.to_string());
    let mut sequenza = sequenze.create();
    let mut uscite = Vec::new();
    // I canali non disegnano: l'immagine serve solo alla firma di `process`.
    let mut nessuna = immagine_vuota(connector::DesktopSize { width: 1, height: 1 });
    let mut risposta = ironrdp_core::WriteBuf::new();
    let scadenza = Instant::now() + ATTESA_RIATTIVAZIONE;
    loop {
        if let ConnectionActivationState::Finalized {
            desktop_size,
            share_id,
            static_channel_chunk_size,
            enable_server_pointer,
            pointer_software_rendering,
            refresh_rect_support,
            suppress_output_support,
            ..
        } = sequenza.connection_activation_state()
        {
            if !attivo.reactivate(
                sequenza.io_channel_id(),
                sequenza.user_channel_id(),
                share_id,
                enable_server_pointer,
                pointer_software_rendering,
                static_channel_chunk_size,
            ) {
                return Err(ErroreRdp::Protocollo("riattivazione con canali non validi".into()));
            }
            // La grafica arrivata durante la sequenza e' andata persa.
            let (l, a) = (desktop_size.width, desktop_size.height);
            uscite.extend(
                attivo
                    .request_full_redraw(l, a, refresh_rect_support, suppress_output_support)
                    .map_err(|e| p(&e))?
                    .into_iter()
                    .map(ActiveStageOutput::ResponseFrame),
            );
            return Ok((immagine_vuota(desktop_size), uscite));
        }
        risposta.clear();
        let scritto = match sequenza.next_pdu_hint() {
            Some(attesa) => match framed.read_by_hint(attesa) {
                Ok(dati) => match durante_la_riattivazione(&dati, sequenza.io_channel_id()) {
                    Arrivo::Sequenza => sequenza.step(&dati, framed.last_read_at(), &mut risposta),
                    Arrivo::Canale => {
                        uscite.extend(
                            attivo
                                .process(&mut nessuna, Action::X224, &dati, framed.last_read_at())
                                .map_err(|e| p(&e))?,
                        );
                        continue;
                    }
                    Arrivo::DaCapo => {
                        sequenza = sequenze.create();
                        continue;
                    }
                    Arrivo::Superato => continue,
                },
                Err(e)
                    if matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut)
                        && Instant::now() < scadenza =>
                {
                    continue;
                }
                Err(e) => return Err(ErroreRdp::Connessione(e.to_string())),
            },
            None => sequenza.step_no_input(&mut risposta),
        }
        .map_err(|e| ErroreRdp::Protocollo(catena(&e)))?;
        if let Some(n) = scritto.size() {
            framed
                .write_all(&risposta[..n])
                .map_err(|e| ErroreRdp::Connessione(e.to_string()))?;
        }
    }
}

/// Cosa fare di un messaggio del server arrivato durante la riattivazione.
enum Arrivo {
    /// Fa parte della sequenza (o e' un errore, che la sequenza sa spiegare).
    Sequenza,
    /// Dati di un canale, ad esempio gli appunti.
    Canale,
    /// Il server ha sospeso di nuovo la sessione.
    DaCapo,
    /// Grafica o puntatore della risoluzione precedente: xrdp li manda anche a sequenza in corso.
    Superato,
}

fn durante_la_riattivazione(dati: &[u8], canale_io: u16) -> Arrivo {
    let Ok(ctx) = ironrdp_pdu::mcs::decode_send_data_indication(dati) else {
        return Arrivo::Sequenza;
    };
    if ctx.channel_id != canale_io {
        return Arrivo::Canale;
    }
    match ironrdp_pdu::rdp::headers::decode_share_control(ctx).map(|c| c.pdu) {
        Ok(ShareControlPdu::ServerDeactivateAll(_)) => Arrivo::DaCapo,
        Ok(ShareControlPdu::Data(d)) => match d.share_data_pdu {
            ShareDataPdu::Synchronize(_)
            | ShareDataPdu::Control(_)
            | ShareDataPdu::FontMap(_)
            | ShareDataPdu::MonitorLayout(_)
            | ShareDataPdu::StatusInfoPdu(_)
            | ShareDataPdu::ServerSetErrorInfo(_) => Arrivo::Sequenza,
            _ => Arrivo::Superato,
        },
        _ => Arrivo::Sequenza,
    }
}

/// Stato degli appunti, se la sessione li condivide.
fn appunti(attivo: &mut ActiveStage) -> Option<&mut Canale> {
    attivo
        .get_svc_processor_mut::<CliprdrClient>()?
        .downcast_backend_mut::<Canale>()
}

type Flusso = rustls::StreamOwned<rustls::ClientConnection, Rete>;
type Incorniciato = ironrdp_blocking::Framed<Flusso>;

/// Il socket, letto da un thread a parte: chi legge puo' smettere di aspettare in ogni momento. Con i
/// timeout di lettura del socket Windows non garantisce i dati arrivati proprio allo scadere, e a
/// volte segnala un errore che non c'e'.
struct Rete {
    tcp: TcpStream,
    arrivi: mpsc::Receiver<io::Result<Vec<u8>>>,
    pezzo: io::Cursor<Vec<u8>>,
    attesa: Duration,
}

/// Pezzi letti in anticipo; oltre, il server aspetta.
const PEZZI_IN_ARRIVO: usize = 32;

impl Rete {
    fn nuova(tcp: TcpStream, attesa: Duration) -> io::Result<Self> {
        tcp.set_read_timeout(None)?;
        let mut lettore = tcp.try_clone()?;
        let (consegna, arrivi) = mpsc::sync_channel(PEZZI_IN_ARRIVO);
        thread::Builder::new().name("osf-rdp-rete".into()).spawn(move || {
            let mut dati = vec![0; 64 * 1024];
            loop {
                let pezzo = match lettore.read(&mut dati) {
                    Ok(0) => return,
                    Ok(n) => Ok(dati[..n].to_vec()),
                    Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
                    Err(e) => Err(e),
                };
                let fine = pezzo.is_err();
                if consegna.send(pezzo).is_err() || fine {
                    return;
                }
            }
        })?;
        Ok(Self {
            tcp,
            arrivi,
            pezzo: io::Cursor::default(),
            attesa,
        })
    }
}

impl Read for Rete {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if self.pezzo.position() == self.pezzo.get_ref().len() as u64 {
            self.pezzo = match self.arrivi.recv_timeout(self.attesa) {
                Ok(pezzo) => io::Cursor::new(pezzo?),
                Err(mpsc::RecvTimeoutError::Timeout) => return Err(io::ErrorKind::TimedOut.into()),
                Err(mpsc::RecvTimeoutError::Disconnected) => return Ok(0),
            };
        }
        self.pezzo.read(buf)
    }
}

impl Write for Rete {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        self.tcp.write(buf)
    }
    fn flush(&mut self) -> io::Result<()> {
        self.tcp.flush()
    }
}

impl Drop for Rete {
    /// Sveglia il thread che legge, che cosi' finisce.
    fn drop(&mut self) {
        let _ = self.tcp.shutdown(Shutdown::Both);
    }
}

fn connetti(
    dest: &DestinazioneRdp,
    cred: &CredenzialiRdp,
    dimensioni: Dimensioni,
    appunti: Appunti,
) -> Result<(ConnectionResult, Incorniciato), ErroreRdp> {
    let c = |e: &dyn fmt::Display| ErroreRdp::Connessione(e.to_string());
    let p = |e: &dyn fmt::Display| ErroreRdp::Protocollo(e.to_string());
    let indirizzo = (dest.host.as_str(), dest.porta)
        .to_socket_addrs()
        .map_err(|e| c(&e))?
        .next()
        .ok_or_else(|| ErroreRdp::Connessione("indirizzo non risolto".into()))?;
    let tcp = TcpStream::connect_timeout(&indirizzo, dest.timeout).map_err(|e| c(&e))?;
    tcp.set_read_timeout(Some(dest.timeout)).map_err(|e| c(&e))?;
    let locale = tcp.local_addr().map_err(|e| c(&e))?;

    let mut framed = ironrdp_blocking::Framed::new(tcp);
    let mut connettore = connector::ClientConnector::new(configurazione(dest, cred, dimensioni), locale);
    // Canale con cui si cambia risoluzione a sessione aperta (MS-RDPEDISP).
    connettore.attach_static_channel(
        DrdynvcClient::new().with_dynamic_channel(DisplayControlClient::new(|_| Ok(Vec::new()))),
    );
    if appunti != Appunti::Spenti {
        connettore.attach_static_channel(appunti::canale(appunti));
    }
    let da_aggiornare =
        ironrdp_blocking::connect_begin(&mut framed, &mut connettore).map_err(|e| ErroreRdp::Protocollo(catena(&e)))?;
    let tcp = framed.into_inner_no_leftover();

    // TLS con impronta del certificato fissata.
    let ricevuta = Arc::new(Mutex::new(None));
    let verificatore = Arc::new(Impronta {
        attesa: dest.impronta_certificato.clone(),
        ricevuta: ricevuta.clone(),
    });
    let config = rustls::ClientConfig::builder_with_provider(Arc::new(fornitore()))
        .with_safe_default_protocol_versions()
        .map_err(|e| p(&e))?
        .dangerous()
        .with_custom_certificate_verifier(verificatore)
        .with_no_client_auth();
    let nome = ServerName::try_from(dest.host.clone()).map_err(|e| c(&e))?;
    let client = rustls::ClientConnection::new(Arc::new(config), nome).map_err(|e| p(&e))?;
    let mut tls = rustls::StreamOwned::new(client, Rete::nuova(tcp, dest.timeout).map_err(|e| c(&e))?);
    if let Err(e) = tls.flush() {
        if let Some(r) = ricevuta.lock().expect("mutex").clone()
            && r != dest.impronta_certificato
        {
            return Err(ErroreRdp::CertificatoNonAttendibile { ricevuto: r });
        }
        return Err(c(&e));
    }
    let certificato = tls
        .conn
        .peer_certificates()
        .and_then(|v| v.first())
        .ok_or_else(|| ErroreRdp::Protocollo("certificato del server assente".into()))?
        .to_vec();
    let chiave_pubblica = chiave_pubblica(&certificato)?;

    let aggiornato = ironrdp_blocking::mark_as_upgraded(da_aggiornare, &mut connettore);
    let mut framed = ironrdp_blocking::Framed::new(tls);
    let mut risultato = ironrdp_blocking::connect_finalize(
        aggiornato,
        connettore,
        &mut framed,
        &mut SenzaRete,
        dest.host.clone().into(),
        chiave_pubblica,
        None,
    )
    .and_then(connector::ConnectionOutcome::into_connected)
    .map_err(|e| ErroreRdp::Protocollo(catena(&e)))?;
    // Le sequenze di riattivazione tengono la configurazione per tutta la sessione, ma la password
    // serve solo all'accesso.
    let senza_password = CredenzialiRdp {
        utente: cred.utente.clone(),
        password: String::new(),
        dominio: cred.dominio.clone(),
    };
    risultato.activation_factory = ConnectionActivationFactory::new(
        configurazione(dest, &senza_password, dimensioni),
        risultato.activation_factory.io_channel_id(),
        risultato.activation_factory.user_channel_id(),
    );
    Ok((risultato, framed))
}

/// Messaggio di errore con tutte le cause annidate.
fn catena(e: &dyn std::error::Error) -> String {
    let mut testo = e.to_string();
    let mut causa = e.source();
    while let Some(c) = causa {
        testo.push_str(": ");
        testo.push_str(&c.to_string());
        causa = c.source();
    }
    testo
}

fn chiave_pubblica(der: &[u8]) -> Result<Vec<u8>, ErroreRdp> {
    use x509_cert::der::Decode as _;
    let cert = x509_cert::Certificate::from_der(der).map_err(|e| ErroreRdp::Protocollo(e.to_string()))?;
    cert.tbs_certificate()
        .subject_public_key_info()
        .subject_public_key
        .as_bytes()
        .map(<[u8]>::to_vec)
        .ok_or_else(|| ErroreRdp::Protocollo("chiave pubblica non allineata".into()))
}

/// rustls con ring. Deprecato dalla 0.23.48 solo perche' ring non offre lo scambio
/// chiavi post-quantistico: i server RDP (Windows, xrdp) oggi non lo negoziano comunque.
#[expect(deprecated, reason = "ring scelto per il profilo CVE, vedi docs/spike")]
fn fornitore() -> rustls::crypto::CryptoProvider {
    rustls::crypto::ring::default_provider()
}

/// Nessun accesso di rete per CredSSP (niente KDC Kerberos): basta NTLM.
struct SenzaRete;

impl sspi::network_client::NetworkClient for SenzaRete {
    fn send(&self, _: &sspi::generator::NetworkRequest) -> sspi::Result<Vec<u8>> {
        Err(sspi::Error::new(
            sspi::ErrorKind::NoAuthenticatingAuthority,
            "KDC non configurato",
        ))
    }
}

#[derive(Debug)]
struct Impronta {
    attesa: String,
    ricevuta: Arc<Mutex<Option<String>>>,
}

impl ServerCertVerifier for Impronta {
    fn verify_server_cert(
        &self,
        cert: &CertificateDer<'_>,
        _: &[CertificateDer<'_>],
        _: &ServerName<'_>,
        _: &[u8],
        _: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        let i = impronta(cert.as_ref());
        let ok = i == self.attesa;
        *self.ricevuta.lock().expect("mutex") = Some(i);
        if ok {
            Ok(ServerCertVerified::assertion())
        } else {
            Err(rustls::Error::General(
                "impronta del certificato diversa da quella attesa".into(),
            ))
        }
    }

    fn verify_tls12_signature(
        &self,
        msg: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        let alg = fornitore().signature_verification_algorithms;
        rustls::crypto::verify_tls12_signature(msg, cert, dss, &alg)
    }

    fn verify_tls13_signature(
        &self,
        msg: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        let alg = fornitore().signature_verification_algorithms;
        rustls::crypto::verify_tls13_signature(msg, cert, dss, &alg)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        fornitore().signature_verification_algorithms.supported_schemes()
    }
}

#[expect(deprecated, reason = "un letterale di Config deve nominare anche il campo deprecato")]
fn configurazione(dest: &DestinazioneRdp, cred: &CredenzialiRdp, dimensioni: Dimensioni) -> connector::Config {
    connector::Config {
        credentials: Credentials::UsernamePassword {
            username: cred.utente.clone(),
            password: cred.password.clone(),
        },
        domain: cred.dominio.clone(),
        enable_tls: true,
        enable_credssp: dest.nla,
        enable_standard_rdp_security: false,
        keyboard_type: KeyboardType::IBM_ENHANCED,
        keyboard_subtype: 0,
        keyboard_layout: 0,
        keyboard_functional_keys_count: 12,
        connection_type: ConnectionType::Lan,
        ime_file_name: String::new(),
        dig_product_id: String::new(),
        desktop_size: connector::DesktopSize {
            width: dimensioni.larghezza,
            height: dimensioni.altezza,
        },
        monitor_layout: None,
        bitmap: None,
        // Con una build fino alla 419 xrdp non cambia risoluzione a sessione aperta.
        client_build: 19041,
        client_name: "opensessionforge".to_owned(),
        client_dir: "C:\\Windows\\System32\\mstscax.dll".to_owned(),
        #[cfg(windows)]
        platform: MajorPlatformType::WINDOWS,
        #[cfg(any(target_os = "macos", target_os = "ios"))]
        platform: MajorPlatformType::MACINTOSH,
        #[cfg(target_os = "android")]
        platform: MajorPlatformType::ANDROID,
        #[cfg(not(any(windows, target_os = "macos", target_os = "ios", target_os = "android")))]
        platform: MajorPlatformType::UNIX,
        // Forma del puntatore dal server (ridimensiona, testo...), disegnata dal client
        // sopra il desktop: niente rendering software dentro l'immagine.
        enable_server_pointer: true,
        request_data: None,
        autologon: true,
        enable_audio_playback: false,
        enable_audio_capture: false,
        redirect_multiple_audio_devices: false,
        audio_playback_mode: None,
        compression_type: None,
        pointer_software_rendering: false,
        multitransport_flags: None,
        support_dyn_vc_gfx_protocol: false,
        rdp_version: ironrdp::pdu::gcc::RdpVersion::V5_PLUS,
        performance_flags: PerformanceFlags::default(),
        desktop_scale_factor: dimensioni.scala.into(),
        desktop_physical_size: None,
        desktop_orientation: None,
        device_scale_factor: None,
        monitor_extended_layout: None,
        relative_mouse_input: false,
        hardware_id: None,
        license_cache: None,
        timezone_info: TimezoneInfo::default(),
        dynamic_time_zone: None,
        alternate_shell: String::new(),
        work_dir: String::new(),
        remote_application_mode: false,
        rail_support_level: ironrdp_pdu::rdp::capability_sets::RailSupportLevel::empty(),
    }
}

#[cfg(test)]
mod test {
    use super::*;

    #[test]
    fn impronta_sha256_esadecimale() {
        assert_eq!(
            impronta(b"abc"),
            "SHA256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
    }

    #[test]
    fn dimensioni_nei_limiti_del_protocollo() {
        assert_eq!(
            Dimensioni::nuove(1367, 769, 125),
            Dimensioni {
                larghezza: 1366,
                altezza: 769,
                scala: 125
            }
        );
        assert_eq!(
            Dimensioni::nuove(0, 0, 0),
            Dimensioni {
                larghezza: 200,
                altezza: 200,
                scala: 100
            }
        );
        assert_eq!(
            Dimensioni::nuove(9999, 9999, 999),
            Dimensioni {
                larghezza: 8192,
                altezza: 8192,
                scala: 500
            }
        );
    }

    #[test]
    fn una_risoluzione_alla_volta_poi_vale_l_ultima() {
        let d = |l| Dimensioni::nuove(l, 600, 100);
        let zero = Instant::now();
        let s = |n| zero + Duration::from_secs(n);
        let mut r = Risoluzione::nuova(d(800));
        assert_eq!(r.da_inviare(zero), None);
        r.voluta = Some(d(800));
        assert_eq!(r.da_inviare(zero), None, "gia' quella");

        r.voluta = Some(d(1000));
        assert_eq!(r.da_inviare(zero), Some(d(1000)));
        r.inviata(d(1000), zero);
        assert_eq!(r.da_inviare(s(60)), None, "gia' chiesta");

        // Una misura nuova aspetta la risposta alla precedente, poi parte subito.
        r.inviata(d(1000), s(60));
        r.voluta = Some(d(900));
        assert_eq!(r.da_inviare(s(61)), None);
        r.in_corso = None;
        assert_eq!(r.da_inviare(s(61)), Some(d(900)));
        // Se la risposta non arriva, dopo un po' parte lo stesso.
        r.in_corso = Some(s(60));
        assert_eq!(r.da_inviare(s(63)), Some(d(900)));
        r.inviata(d(900), s(63));

        // Durante un video si aspetta; poi vale l'ultima.
        r.ferma = true;
        r.voluta = Some(d(1100));
        assert_eq!(r.da_inviare(s(70)), None);
        r.voluta = Some(d(1200));
        r.ferma = false;
        assert_eq!(r.da_inviare(s(70)), Some(d(1200)));
    }

    #[test]
    fn password_non_nel_debug() {
        let c = CredenzialiRdp {
            utente: "lab-user".into(),
            password: "segreta".into(),
            dominio: None,
        };
        assert!(!format!("{c:?}").contains("segreta"));
    }
}
