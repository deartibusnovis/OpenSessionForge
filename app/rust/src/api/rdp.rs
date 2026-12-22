//! API per il desktop remoto RDP: connessione, fotogrammi verso Dart, mouse e tastiera.
//! La password arriva da Dart se digitata, oppure dal vault senza passare da Dart.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use anyhow::{anyhow, Result};
use flutter_rust_bridge::frb;
use osf_core::albero::{APPUNTI_DUE_VERSI, APPUNTI_VERSO_SERVER};
use osf_rdp::{
    Appunti, CredenzialiRdp, DestinazioneRdp, Dimensioni, EventoRdp, Ingresso, Puntatore,
    Schermata, SessioneRdp,
};
#[cfg(any(windows, test))]
use osf_video::Codificatore;
use osf_video::RegistrazioneVideo;

use crate::api::vault::RiferimentoVault;
use crate::frb_generated::StreamSink;

/// Parametri di connessione inseriti nella schermata di prova.
pub struct ParametriRdp {
    pub host: String,
    pub porta: u16,
    /// Impronta attesa del certificato TLS del server, `SHA256:...`.
    pub impronta_certificato: String,
    pub utente: String,
    pub password: String,
    pub dominio: Option<String>,
    /// NLA (CredSSP): attiva verso Windows, spenta verso xrdp.
    pub nla: bool,
    /// Prende la password dal vault invece che da `password`.
    pub vault: Option<RiferimentoVault>,
    /// "due versi" o "solo dal PC al server"; ogni altro valore non condivide nulla.
    pub appunti: String,
}

/// Fotogramma verso Dart (struttura piatta). Con `chiuso` vero e' l'ultimo evento.
pub struct FotogrammaRdp {
    pub larghezza: u16,
    pub altezza: u16,
    /// Pixel RGBA, riga per riga.
    pub rgba: Vec<u8>,
    pub chiuso: bool,
    pub errore: Option<String>,
    /// Se presente, l'evento cambia solo la forma del puntatore (`rgba` del desktop vuoto).
    pub puntatore: Option<PuntatoreRdp>,
    /// La registrazione video si e' fermata da sola: il motivo. Da solo non porta immagini.
    pub video_interrotto: Option<String>,
    /// Il server chiede il testo degli appunti: si risponde con `DesktopRdp::rispondi_appunti`.
    pub appunti_richiesti: bool,
    /// Testo copiato sul desktop remoto, da mettere negli appunti del PC.
    pub appunti: Option<String>,
}

/// Forma del puntatore remoto: `nascosto`, freccia locale (`predefinito`) o immagine RGBA
/// non premoltiplicata con il punto attivo in (`x`, `y`).
pub struct PuntatoreRdp {
    pub nascosto: bool,
    pub predefinito: bool,
    pub larghezza: u16,
    pub altezza: u16,
    pub x: u16,
    pub y: u16,
    pub rgba: Vec<u8>,
}

/// Ricava l'impronta del certificato TLS senza inviare credenziali, per la conferma al primo uso.
/// `nla` deve coincidere con la connessione vera: un server che richiede NLA rifiuta il solo TLS.
pub fn sonda_impronta_rdp(host: String, porta: u16, nla: bool) -> Result<String> {
    let dest = DestinazioneRdp {
        host,
        porta,
        impronta_certificato: "SHA256:sonda".into(),
        nla,
        timeout: std::time::Duration::from_secs(15),
    };
    let cred = CredenzialiRdp {
        utente: String::new(),
        password: String::new(),
        dominio: None,
    };
    match osf_rdp::cattura(&dest, &cred, 800, 600, std::time::Duration::ZERO) {
        Err(osf_rdp::ErroreRdp::CertificatoNonAttendibile { ricevuto }) => Ok(ricevuto),
        Err(e) => Err(anyhow!("{e}")),
        Ok(_) => Err(anyhow!("il server non ha presentato un certificato")),
    }
}

#[frb(ignore)]
#[derive(Default)]
struct Uscita {
    sink: Option<StreamSink<FotogrammaRdp>>,
    /// Eventi arrivati prima che Dart apra il flusso (ultimo fotogramma e ultimo puntatore).
    in_attesa: Vec<FotogrammaRdp>,
    video: Option<RegistrazioneVideo>,
    /// Dimensioni dell'ultimo fotogramma: il video nasce con quelle.
    dimensioni: Option<(usize, usize)>,
    /// Risoluzione chiesta durante un video, che ne ha una sola: vale appena il video finisce.
    rinviata: Option<Dimensioni>,
    finita: bool,
}

#[frb(ignore)]
impl Uscita {
    /// Gli appunti valgono solo adesso: prima che Dart ascolti si perdono, non si accodano.
    fn appunti(&mut self, f: FotogrammaRdp) -> bool {
        self.sink.as_ref().is_none_or(|s| s.add(f).is_ok())
    }

    fn consegna(&mut self, f: FotogrammaRdp) -> bool {
        match &self.sink {
            Some(s) => s.add(f).is_ok(),
            None => {
                let puntatore = f.puntatore.is_some();
                self.in_attesa
                    .retain(|g| g.puntatore.is_some() != puntatore);
                self.in_attesa.push(f);
                true
            }
        }
    }
}

fn fotogramma(s: Schermata) -> FotogrammaRdp {
    FotogrammaRdp {
        larghezza: s.larghezza,
        altezza: s.altezza,
        rgba: s.rgba,
        ..vuoto()
    }
}

fn puntatore(p: Puntatore) -> FotogrammaRdp {
    let senza_forma = |nascosto, predefinito| PuntatoreRdp {
        nascosto,
        predefinito,
        larghezza: 0,
        altezza: 0,
        x: 0,
        y: 0,
        rgba: Vec::new(),
    };
    let forma = match p {
        Puntatore::Nascosto => senza_forma(true, false),
        Puntatore::Predefinito => senza_forma(false, true),
        Puntatore::Immagine {
            larghezza,
            altezza,
            x,
            y,
            rgba,
        } => PuntatoreRdp {
            nascosto: false,
            predefinito: false,
            larghezza,
            altezza,
            x,
            y,
            rgba,
        },
    };
    FotogrammaRdp {
        puntatore: Some(forma),
        ..vuoto()
    }
}

/// Evento della sessione: al video in corso, se c'e', e a Dart.
fn evento(uscita: &Mutex<Uscita>, e: EventoRdp) -> bool {
    match e {
        EventoRdp::Fotogramma(s) => {
            let mut u = uscita.lock().expect("mutex");
            let (l, a) = (usize::from(s.larghezza), usize::from(s.altezza));
            u.dimensioni = Some((l, a));
            if let Some(v) = &u.video {
                v.aggiungi(&s.rgba, l, a);
            }
            u.consegna(fotogramma(s))
        }
        EventoRdp::Puntatore(p) => uscita.lock().expect("mutex").consegna(puntatore(p)),
        EventoRdp::AppuntiRichiesti => uscita.lock().expect("mutex").appunti(FotogrammaRdp {
            appunti_richiesti: true,
            ..vuoto()
        }),
        EventoRdp::AppuntiRicevuti(t) => uscita.lock().expect("mutex").appunti(FotogrammaRdp {
            appunti: Some(t.0),
            ..vuoto()
        }),
        EventoRdp::Fine(errore) => {
            // Il file si completa prima di dire a Dart che la sessione e' finita.
            uscita.lock().expect("mutex").finita = true;
            let video = ferma(uscita);
            uscita.lock().expect("mutex").consegna(FotogrammaRdp {
                chiuso: true,
                errore: errore.map(|e| e.to_string()),
                video_interrotto: video.err().map(|e| e.to_string()),
                ..vuoto()
            });
            false
        }
    }
}

fn vuoto() -> FotogrammaRdp {
    FotogrammaRdp {
        larghezza: 0,
        altezza: 0,
        rgba: Vec::new(),
        chiuso: false,
        errore: None,
        puntatore: None,
        video_interrotto: None,
        appunti_richiesti: false,
        appunti: None,
    }
}

/// Completa il file del video in corso, se c'e'. Il registratore esce dal mutex prima di attendere
/// il suo thread, che per segnalare un errore ha bisogno dello stesso mutex.
fn ferma(uscita: &Mutex<Uscita>) -> Result<()> {
    let video = uscita.lock().expect("mutex").video.take();
    match video {
        Some(v) => v.chiudi().map_err(|e| anyhow!("{e}")),
        None => Ok(()),
    }
}

/// La risoluzione da chiedere adesso; con un video in corso la mette da parte.
fn da_applicare(uscita: &Mutex<Uscita>, d: Dimensioni) -> Option<Dimensioni> {
    let mut u = uscita.lock().expect("mutex");
    if u.video.is_some() {
        u.rinviata = Some(d);
        return None;
    }
    Some(d)
}

#[cfg(any(windows, test))]
fn avvia_video<C: Codificatore>(uscita: &Arc<Mutex<Uscita>>, file: String) -> Result<()> {
    // Resti di una registrazione interrotta da sola: il motivo e' gia' stato mostrato.
    let _ = ferma(uscita);
    let (larghezza, altezza) = uscita
        .lock()
        .expect("mutex")
        .dimensioni
        .ok_or_else(|| anyhow!("il desktop remoto non ha ancora mostrato nulla"))?;
    let debole = Arc::downgrade(uscita);
    let video = RegistrazioneVideo::avvia::<C>(file.into(), larghezza, altezza, move |e| {
        if let Some(u) = debole.upgrade() {
            u.lock().expect("mutex").consegna(FotogrammaRdp {
                video_interrotto: Some(e),
                ..vuoto()
            });
        }
    })
    .map_err(|e| anyhow!("{e}"))?;
    let mut u = uscita.lock().expect("mutex");
    if u.finita {
        drop(u);
        let _ = video.chiudi();
        return Err(anyhow!("la sessione e' terminata"));
    }
    u.video = Some(video);
    Ok(())
}

/// Vero se su questo sistema il desktop remoto si puo' registrare in video.
#[frb(sync)]
pub fn video_disponibile() -> bool {
    cfg!(windows)
}

#[frb(opaque)]
pub struct DesktopRdp {
    sessione: Mutex<Option<SessioneRdp>>,
    /// Scheda bloccata (R15): l'input dell'utente si scarta.
    bloccato: AtomicBool,
    uscita: Arc<Mutex<Uscita>>,
}

impl DesktopRdp {
    /// Connette (TLS con impronta fissata) e avvia la sessione. Misure in pixel fisici, `scala` in
    /// percentuale: l'ingrandimento di testi e icone dello schermo locale.
    pub fn connetti(
        p: ParametriRdp,
        larghezza: u16,
        altezza: u16,
        scala: u16,
    ) -> Result<DesktopRdp> {
        let password = match p.vault {
            Some(v) => v.password("RDP", &p.host, p.porta)?.esponi().to_owned(),
            None => p.password,
        };
        let dest = DestinazioneRdp {
            host: p.host,
            porta: p.porta,
            impronta_certificato: p.impronta_certificato,
            nla: p.nla,
            timeout: std::time::Duration::from_secs(20),
        };
        let cred = CredenzialiRdp {
            utente: p.utente,
            password,
            dominio: p.dominio.filter(|d| !d.is_empty()),
        };
        let appunti = match p.appunti.as_str() {
            APPUNTI_DUE_VERSI => Appunti::DueVersi,
            APPUNTI_VERSO_SERVER => Appunti::SoloVersoServer,
            _ => Appunti::Spenti,
        };
        let uscita = Arc::new(Mutex::new(Uscita::default()));
        let u = uscita.clone();
        let dimensioni = Dimensioni::nuove(larghezza, altezza, scala);
        let sessione = osf_rdp::avvia(&dest, &cred, dimensioni, appunti, move |e| evento(&u, e))
            .map_err(|e| anyhow!("{e}"))?;
        Ok(DesktopRdp {
            sessione: Mutex::new(Some(sessione)),
            bloccato: AtomicBool::new(false),
            uscita,
        })
    }

    /// Flusso dei fotogrammi; va chiamato una sola volta.
    pub fn fotogrammi(&self, sink: StreamSink<FotogrammaRdp>) -> Result<()> {
        let mut u = self.uscita.lock().expect("mutex");
        if u.sink.is_some() {
            return Err(anyhow!("flusso gia' aperto"));
        }
        for f in std::mem::take(&mut u.in_attesa) {
            let _ = sink.add(f);
        }
        u.sink = Some(sink);
        Ok(())
    }

    /// Chiede al server un'altra risoluzione senza riconnettersi; se non la supporta non cambia nulla.
    /// Durante un video la richiesta aspetta che finisca.
    #[frb(sync)]
    pub fn ridimensiona(&self, larghezza: u16, altezza: u16, scala: u16) {
        let d = Dimensioni::nuove(larghezza, altezza, scala);
        if let Some(d) = da_applicare(&self.uscita, d) {
            self.applica(d);
        }
    }

    fn applica(&self, d: Dimensioni) {
        if let Some(s) = self.sessione.lock().expect("mutex").as_ref() {
            s.ridimensiona(d);
        }
    }

    /// Con `si` tastiera, mouse e appunti non arrivano piu' al desktop remoto; immagini e video continuano.
    #[frb(sync)]
    pub fn blocca(&self, si: bool) {
        let prima = self.bloccato.swap(si, Ordering::SeqCst);
        if si && !prima {
            if let Some(s) = self.sessione.lock().expect("mutex").as_ref() {
                s.rilascia_tutto();
                s.attiva(false);
            }
        }
    }

    fn invia(&self, i: Ingresso) {
        if self.bloccato.load(Ordering::SeqCst) {
            return;
        }
        if let Some(s) = self.sessione.lock().expect("mutex").as_ref() {
            s.invia(i);
        }
    }

    #[frb(sync)]
    pub fn mouse(&self, x: u16, y: u16) {
        self.invia(Ingresso::Mouse { x, y });
    }

    #[frb(sync)]
    pub fn pulsante(&self, destro: bool, premuto: bool) {
        self.invia(Ingresso::Pulsante { destro, premuto });
    }

    #[frb(sync)]
    pub fn rotella(&self, verticale: i16) {
        self.invia(Ingresso::Rotella { verticale });
    }

    #[frb(sync)]
    pub fn testo(&self, testo: String) {
        self.invia(Ingresso::Testo(testo));
    }

    /// Tasto per scancode PC/AT (set 1), ad esempio 0x1c Invio, 0x0e Backspace.
    #[frb(sync)]
    pub fn tasto(&self, codice: u8, esteso: bool) {
        self.invia(Ingresso::Tasto { codice, esteso });
    }

    /// Pressione o rilascio di un tasto per scancode PC/AT (set 1).
    #[frb(sync)]
    pub fn scancode(&self, codice: u8, esteso: bool, premuto: bool) {
        self.invia(Ingresso::Scancode {
            codice,
            esteso,
            premuto,
        });
    }

    /// Numero che cambia ogni volta che cambiano gli appunti di Windows; 0 dove non c'e'.
    #[frb(sync)]
    pub fn sequenza_appunti() -> u32 {
        #[cfg(windows)]
        {
            #[link(name = "user32")]
            unsafe extern "system" {
                safe fn GetClipboardSequenceNumber() -> u32;
            }
            GetClipboardSequenceNumber()
        }
        #[cfg(not(windows))]
        0
    }

    /// Dice se la scheda e' quella attiva: solo lei condivide gli appunti.
    #[frb(sync)]
    pub fn attiva(&self, attiva: bool) {
        if let Some(s) = self.sessione.lock().expect("mutex").as_ref() {
            s.attiva(attiva && !self.bloccato.load(Ordering::SeqCst));
        }
    }

    /// Dice al server che sul PC c'e' del testo da incollare, senza mandarlo.
    #[frb(sync)]
    pub fn offri_appunti(&self) {
        if self.bloccato.load(Ordering::SeqCst) {
            return;
        }
        if let Some(s) = self.sessione.lock().expect("mutex").as_ref() {
            s.offri_appunti();
        }
    }

    /// Risposta a `appunti_richiesti`; `None` se il testo non c'e' piu'. A scheda bloccata e' un rifiuto:
    /// la richiesta puo' essere partita un attimo prima.
    #[frb(sync)]
    pub fn rispondi_appunti(&self, testo: Option<String>) {
        if let Some(s) = self.sessione.lock().expect("mutex").as_ref() {
            s.rispondi_appunti(testo.filter(|_| !self.bloccato.load(Ordering::SeqCst)));
        }
    }

    /// Registra il desktop remoto in un file MP4, dall'immagine attuale in poi.
    pub fn avvia_video(&self, file: String) -> Result<()> {
        #[cfg(windows)]
        {
            avvia_video::<osf_video::Registratore>(&self.uscita, file)?;
            if let Some(s) = self.sessione.lock().expect("mutex").as_ref() {
                s.richiedi_fotogramma();
            }
            Ok(())
        }
        #[cfg(not(windows))]
        {
            let _ = file;
            Err(anyhow!("registrazione video disponibile solo su Windows"))
        }
    }

    /// Completa il file. Sincrona, perche' serve anche mentre l'app si chiude.
    #[frb(sync)]
    pub fn ferma_video(&self) -> Result<()> {
        let esito = ferma(&self.uscita);
        let rinviata = self.uscita.lock().expect("mutex").rinviata.take();
        if let Some(d) = rinviata {
            self.applica(d);
        }
        esito
    }

    pub fn chiudi(&self) -> Result<()> {
        let sessione = self.sessione.lock().expect("mutex").take();
        match sessione {
            Some(s) => s.chiudi().map_err(|e| anyhow!("{e}")),
            None => Ok(()),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use osf_video::ErroreVideo;
    use std::path::{Path, PathBuf};
    use std::time::Duration;

    /// Codificatore finto: scrive nel file quanti fotogrammi ha ricevuto; il colore 9 lo rompe.
    struct Finto(u32, PathBuf);

    impl Codificatore for Finto {
        fn avvia(file: &Path, _: usize, _: usize) -> Result<Self, ErroreVideo> {
            Ok(Self(0, file.into()))
        }
        fn fotogramma(&mut self, rgba: &[u8], _: Duration) -> Result<(), ErroreVideo> {
            if rgba[0] == 9 {
                return Err(ErroreVideo::Sistema("disco pieno".into()));
            }
            self.0 += 1;
            Ok(())
        }
        fn chiudi(self, _: Duration) -> Result<(), ErroreVideo> {
            std::fs::write(&self.1, self.0.to_string())
                .map_err(|e| ErroreVideo::Sistema(e.to_string()))
        }
    }

    fn immagine(c: u8) -> EventoRdp {
        EventoRdp::Fotogramma(Schermata {
            larghezza: 2,
            altezza: 2,
            rgba: vec![c; 16],
        })
    }

    #[test]
    fn il_video_segue_la_sessione_e_si_completa_alla_fine() {
        let file = std::env::temp_dir().join(format!("osf-bridge-video-{}", std::process::id()));
        let nome = || file.to_string_lossy().into_owned();
        let u = Arc::new(Mutex::new(Uscita::default()));
        let e = avvia_video::<Finto>(&u, nome()).unwrap_err();
        assert!(e.to_string().contains("non ha ancora mostrato"));

        evento(&u, immagine(1));
        avvia_video::<Finto>(&u, nome()).unwrap();
        evento(&u, immagine(2));
        evento(&u, EventoRdp::Fine(None));
        assert_eq!(std::fs::read_to_string(&file).unwrap(), "1");
        std::fs::remove_file(&file).unwrap();
        let ultimo = u.lock().unwrap().in_attesa.pop().unwrap();
        assert!(ultimo.chiuso && ultimo.video_interrotto.is_none());
        assert!(avvia_video::<Finto>(&u, nome()).is_err(), "sessione finita");
    }

    #[test]
    fn la_risoluzione_non_cambia_durante_un_video() {
        let file = std::env::temp_dir().join(format!("osf-bridge-misura-{}", std::process::id()));
        let u = Arc::new(Mutex::new(Uscita::default()));
        let d = |l| Dimensioni::nuove(l, 600, 100);
        assert_eq!(da_applicare(&u, d(800)), Some(d(800)));
        evento(&u, immagine(1));
        avvia_video::<Finto>(&u, file.to_string_lossy().into_owned()).unwrap();
        evento(&u, immagine(2));
        assert_eq!(da_applicare(&u, d(900)), None);
        assert_eq!(da_applicare(&u, d(1000)), None);
        ferma(&u).unwrap();
        std::fs::remove_file(&file).unwrap();
        assert_eq!(u.lock().unwrap().rinviata.take(), Some(d(1000)), "l'ultima");
    }

    #[test]
    fn gli_appunti_non_si_accodano_prima_che_dart_ascolti() {
        let u = Arc::new(Mutex::new(Uscita::default()));
        evento(&u, immagine(1));
        let testo = osf_rdp::Testo("sintetico".into());
        assert!(evento(&u, EventoRdp::AppuntiRicevuti(testo)));
        assert!(evento(&u, EventoRdp::AppuntiRichiesti));
        let u = u.lock().unwrap();
        assert_eq!(u.in_attesa.len(), 1, "resta solo il fotogramma");
        assert!(u.in_attesa[0].appunti.is_none());
    }

    #[test]
    fn un_errore_del_video_arriva_a_dart_e_la_sessione_continua() {
        let u = Arc::new(Mutex::new(Uscita::default()));
        evento(&u, immagine(1));
        avvia_video::<Finto>(&u, "x".into()).unwrap();
        evento(&u, immagine(9));
        let scade = std::time::Instant::now() + Duration::from_secs(5);
        let motivo = loop {
            let m = u
                .lock()
                .unwrap()
                .in_attesa
                .iter()
                .find_map(|f| f.video_interrotto.clone());
            if m.is_some() || std::time::Instant::now() > scade {
                break m;
            }
            std::thread::sleep(Duration::from_millis(5));
        };
        assert_eq!(motivo.as_deref(), Some("disco pieno"));
        assert!(evento(&u, immagine(3)), "la sessione continua");
    }
}
