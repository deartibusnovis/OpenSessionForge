//! API per il desktop remoto RDP: connessione, fotogrammi verso Dart, mouse e tastiera.
//! La password arriva da Dart se digitata, oppure dal vault senza passare da Dart.

use std::sync::{Arc, Mutex};

use anyhow::{anyhow, Result};
use flutter_rust_bridge::frb;
use osf_rdp::{
    CredenzialiRdp, DestinazioneRdp, EventoRdp, Ingresso, Puntatore, Schermata, SessioneRdp,
};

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
}

#[frb(ignore)]
impl Uscita {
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
        chiuso: false,
        errore: None,
        puntatore: None,
    }
}

fn puntatore(p: Puntatore) -> FotogrammaRdp {
    let vuoto = |nascosto, predefinito| PuntatoreRdp {
        nascosto,
        predefinito,
        larghezza: 0,
        altezza: 0,
        x: 0,
        y: 0,
        rgba: Vec::new(),
    };
    let forma = match p {
        Puntatore::Nascosto => vuoto(true, false),
        Puntatore::Predefinito => vuoto(false, true),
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
        larghezza: 0,
        altezza: 0,
        rgba: Vec::new(),
        chiuso: false,
        errore: None,
        puntatore: Some(forma),
    }
}

#[frb(opaque)]
pub struct DesktopRdp {
    sessione: Mutex<Option<SessioneRdp>>,
    uscita: Arc<Mutex<Uscita>>,
}

impl DesktopRdp {
    /// Connette (TLS con impronta fissata) e avvia la sessione.
    pub fn connetti(p: ParametriRdp, larghezza: u16, altezza: u16) -> Result<DesktopRdp> {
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
        let uscita = Arc::new(Mutex::new(Uscita::default()));
        let u = uscita.clone();
        let sessione = osf_rdp::avvia(&dest, &cred, larghezza, altezza, move |e| {
            let mut u = u.lock().expect("mutex");
            match e {
                EventoRdp::Fotogramma(s) => u.consegna(fotogramma(s)),
                EventoRdp::Puntatore(p) => u.consegna(puntatore(p)),
                EventoRdp::Fine(errore) => {
                    u.consegna(FotogrammaRdp {
                        larghezza: 0,
                        altezza: 0,
                        rgba: Vec::new(),
                        chiuso: true,
                        errore: errore.map(|e| e.to_string()),
                        puntatore: None,
                    });
                    false
                }
            }
        })
        .map_err(|e| anyhow!("{e}"))?;
        Ok(DesktopRdp {
            sessione: Mutex::new(Some(sessione)),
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

    fn invia(&self, i: Ingresso) {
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

    pub fn chiudi(&self) -> Result<()> {
        let sessione = self.sessione.lock().expect("mutex").take();
        match sessione {
            Some(s) => s.chiudi().map_err(|e| anyhow!("{e}")),
            None => Ok(()),
        }
    }
}
