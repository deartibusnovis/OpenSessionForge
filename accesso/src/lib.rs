//! OpenSessionForge: esecuzione dei passi «attendi / invia» dopo il login (R10).
//!
//! [`Motore`] e' una macchina a stati senza rete ne' orologio: riceve l'output della shell, i tasti
//! dell'utente e il tempo trascorso, e risponde con le azioni da compiere. Chi lo usa:
//!
//! 1. passa ogni blocco di output a [`Motore::uscita`] e mostra, registra e inoltra agli agenti
//!    solo [`Reazione::visibile`], dove i segreti rimandati indietro dal server sono mascherati;
//! 2. richiama [`Motore::tempo`] quando arriva [`Motore::scadenza`];
//! 3. avvisa con [`Motore::tasto`] prima di inviare cio' che l'utente digita o incolla. Le risposte
//!    automatiche del terminale (posizione del cursore, tipo di terminale) non sono tasti;
//! 4. a [`Azione::ServeSegreto`] prende il valore dal vault e lo consegna a [`Motore::segreto`].
//!
//! Continua a passare l'output anche a sequenza finita: la maschera resta attiva ancora un po'.
//!
//! Un testo atteso vale solo sulla riga del cursore, con l'output fermo: un messaggio che lo cita
//! e va a capo non e' un prompt. Questo evita gli inneschi per errore, non un server ostile, che
//! puo' sempre imitare un prompt: per quello ci sono gli host approvati e la conferma.

mod maschera;
mod riga;

use std::time::Duration;

use osf_core::passi::{ErrorePassi, Fonte, Invio, ListaPassi, Passo};
use zeroize::Zeroizing;

use maschera::Maschera;
use riga::Riga;

/// Output fermo richiesto dopo il testo atteso: un prompt arriva e poi tace.
pub const QUIETE_PROMPT: Duration = Duration::from_millis(150);
/// Output fermo richiesto da un passo senza testo atteso.
pub const QUIETE_VUOTO: Duration = Duration::from_millis(500);

/// Cosa deve fare chi usa il motore. I passi si contano da 0.
#[derive(Debug, PartialEq, Eq)]
pub enum Azione {
    /// Byte da scrivere nella shell. Non contengono mai un segreto.
    Invia(Vec<u8>),
    /// Il prompt c'e': servono il segreto e poi [`Motore::segreto`], o [`Motore::senza_segreto`].
    ServeSegreto {
        passo: usize,
        id: String,
        fonte: Fonte,
    },
    /// Mostrare la richiesta: Invio conferma, qualsiasi altro tasto ferma la sequenza.
    ChiediConferma {
        passo: usize,
    },
    /// Tutti i passi sono stati eseguiti.
    Finita,
    Fermata {
        passo: usize,
        motivo: Motivo,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Motivo {
    /// Il prompt non e' arrivato entro il timeout.
    Timeout,
    /// L'utente ha digitato, incollato o premuto «Ferma».
    Utente,
    /// Vault bloccato, segreto mancante oppure host non approvato.
    SegretoNonDisponibile,
    /// Il prompt e' sparito prima che il segreto partisse.
    PromptCambiato,
    ConnessioneChiusa,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Reazione {
    /// Output da mostrare, con i segreti mascherati.
    pub visibile: Vec<u8>,
    pub azioni: Vec<Azione>,
}

/// Esito di un tasto premuto dall'utente.
#[derive(Debug, PartialEq, Eq)]
pub struct Tasto {
    /// Falso se il tasto e' servito a confermare: non va inviato alla shell.
    pub inoltra: bool,
    pub azioni: Vec<Azione>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Stato {
    Attende,
    AttendeConferma,
    AttendeSegreto,
    Ferma,
}

/// Esecuzione di una lista su una connessione. I tempi sono contati dall'apertura della shell.
pub struct Motore {
    lista: ListaPassi,
    corrente: usize,
    stato: Stato,
    /// Inizio dell'attesa del passo corrente, per il timeout.
    inizio: Duration,
    /// Ultimo output arrivato dopo l'ultimo invio.
    ultimo: Option<Duration>,
    riga: Riga,
    /// Testo appena inviato: finche' la riga e' solo la sua eco non e' un prompt.
    eco: String,
    maschera: Maschera,
}

impl Motore {
    pub fn nuovo(lista: ListaPassi, ora: Duration) -> Result<Self, ErrorePassi> {
        lista.controlla()?;
        Ok(Self {
            lista,
            corrente: 0,
            stato: Stato::Attende,
            inizio: ora,
            ultimo: None,
            riga: Riga::default(),
            eco: String::new(),
            maschera: Maschera::default(),
        })
    }

    /// Passo in corso e passi totali, per la striscia di stato. `None` a sequenza ferma o finita.
    pub fn passo(&self) -> Option<(usize, &Passo, usize)> {
        (self.stato != Stato::Ferma).then(|| (self.corrente, &self.lista.passi[self.corrente], self.lista.passi.len()))
    }

    /// Output arrivato dalla shell.
    pub fn uscita(&mut self, dati: &[u8], ora: Duration) -> Reazione {
        // Prima cio' che era gia' scaduto: un blocco in ritardo non riapre un'attesa conclusa.
        let mut r = self.tempo(ora);
        if dati.is_empty() {
            return r;
        }
        r.visibile.extend(self.maschera.filtra(dati, ora));
        if self.stato == Stato::Ferma {
            return r;
        }
        self.riga.aggiungi(dati);
        self.ultimo = Some(ora);
        if matches!(self.stato, Stato::AttendeConferma | Stato::AttendeSegreto) && !self.prompt_presente() {
            self.ferma(Motivo::PromptCambiato, &mut r.azioni);
        }
        r
    }

    /// Prossimo istante in cui chiamare [`Motore::tempo`], se non arriva altro prima.
    pub fn scadenza(&self) -> Option<Duration> {
        let passo = (self.stato == Stato::Attende).then(|| {
            let limite = self.limite();
            self.pronto_da().map_or(limite, |p| p.min(limite))
        });
        [passo, self.maschera.scadenza()].into_iter().flatten().min()
    }

    /// Fa avanzare la sequenza con il passare del tempo.
    pub fn tempo(&mut self, ora: Duration) -> Reazione {
        let mut r = Reazione {
            visibile: self.maschera.scade(ora),
            azioni: Vec::new(),
        };
        if self.stato != Stato::Attende {
            return r;
        }
        let limite = self.limite();
        match self.pronto_da() {
            // Un prompt pronto entro il limite vale anche se il timer arriva in ritardo.
            Some(p) if p <= ora && p <= limite => self.esegui(ora, &mut r.azioni),
            _ if limite <= ora => self.ferma(Motivo::Timeout, &mut r.azioni),
            _ => {}
        }
        r
    }

    /// L'utente ha digitato o incollato qualcosa. `invio` e' vero solo per il tasto Invio da solo.
    pub fn tasto(&mut self, invio: bool) -> Tasto {
        let mut azioni = Vec::new();
        let conferma = invio && self.stato == Stato::AttendeConferma;
        if conferma {
            self.chiedi_segreto(&mut azioni);
        } else {
            self.ferma(Motivo::Utente, &mut azioni);
        }
        Tasto {
            inoltra: !conferma,
            azioni,
        }
    }

    /// Risposta ad [`Azione::ServeSegreto`]. Restituisce i byte da scrivere subito nella shell, da
    /// non registrare, oppure `None` se nel frattempo la sequenza si e' fermata.
    #[must_use = "i byte vanno scritti nella shell"]
    pub fn segreto(&mut self, valore: &str, ora: Duration) -> Option<(Zeroizing<Vec<u8>>, Vec<Azione>)> {
        if self.stato != Stato::AttendeSegreto {
            return None;
        }
        if valore.is_empty() {
            return Some((Zeroizing::new(Vec::new()), self.senza_segreto()));
        }
        let a_capo = self.lista.passi[self.corrente].a_capo;
        // Capacita' esatta: una riallocazione lascerebbe in memoria una copia non azzerata.
        let mut byte = Zeroizing::new(Vec::with_capacity(valore.len() + 1));
        byte.extend_from_slice(valore.as_bytes());
        if a_capo {
            byte.push(b'\r');
        }
        self.maschera.aggiungi(valore, ora);
        let mut azioni = Vec::new();
        self.avanza(String::new(), ora, &mut azioni);
        Some((byte, azioni))
    }

    /// Risposta ad [`Azione::ServeSegreto`] quando il segreto non si puo' usare.
    pub fn senza_segreto(&mut self) -> Vec<Azione> {
        let mut azioni = Vec::new();
        if self.stato == Stato::AttendeSegreto {
            self.ferma(Motivo::SegretoNonDisponibile, &mut azioni);
        }
        azioni
    }

    /// Pulsante «Ferma».
    pub fn interrompi(&mut self) -> Vec<Azione> {
        let mut azioni = Vec::new();
        self.ferma(Motivo::Utente, &mut azioni);
        azioni
    }

    /// La shell si e' chiusa: consegna l'output trattenuto dalla maschera e azzera i segreti.
    pub fn chiusa(&mut self) -> Reazione {
        let mut azioni = Vec::new();
        self.ferma(Motivo::ConnessioneChiusa, &mut azioni);
        Reazione {
            visibile: self.maschera.svuota(),
            azioni,
        }
    }

    /// Azzera subito i segreti tenuti per la maschera, per esempio al blocco del vault. Restituisce
    /// l'output trattenuto.
    pub fn dimentica_segreti(&mut self) -> Vec<u8> {
        self.maschera.svuota()
    }

    fn limite(&self) -> Duration {
        self.inizio + Duration::from_secs(self.lista.timeout.into())
    }

    /// Istante in cui il passo corrente puo' partire, se l'output resta fermo.
    fn pronto_da(&self) -> Option<Duration> {
        let quiete = if self.lista.passi[self.corrente].atteso().is_empty() {
            QUIETE_VUOTO
        } else {
            QUIETE_PROMPT
        };
        self.ultimo.filter(|_| self.prompt_presente()).map(|u| u + quiete)
    }

    fn prompt_presente(&self) -> bool {
        let atteso = self.lista.passi[self.corrente].atteso();
        if atteso.is_empty() {
            return true;
        }
        let riga = self.riga.testo();
        let solo_eco = !self.eco.is_empty() && self.eco.starts_with(riga.trim_end());
        !solo_eco && riga.contains(atteso)
    }

    fn esegui(&mut self, ora: Duration, azioni: &mut Vec<Azione>) {
        let passo = &self.lista.passi[self.corrente];
        match &passo.invia {
            Invio::Testo(t) => {
                let testo = t.replace("\r\n", "\r").replace('\n', "\r");
                let eco = testo.rsplit('\r').next().unwrap_or_default().to_owned();
                let mut byte = testo.into_bytes();
                if passo.a_capo {
                    byte.push(b'\r');
                }
                azioni.push(Azione::Invia(byte));
                self.avanza(eco, ora, azioni);
            }
            Invio::Segreto { conferma: true, .. } => {
                self.stato = Stato::AttendeConferma;
                azioni.push(Azione::ChiediConferma { passo: self.corrente });
            }
            Invio::Segreto { .. } => self.chiedi_segreto(azioni),
        }
    }

    fn chiedi_segreto(&mut self, azioni: &mut Vec<Azione>) {
        let passo = &self.lista.passi[self.corrente];
        if let Invio::Segreto { fonte, .. } = passo.invia {
            azioni.push(Azione::ServeSegreto {
                passo: self.corrente,
                id: passo.id.clone(),
                fonte,
            });
            self.stato = Stato::AttendeSegreto;
        }
    }

    /// Passo inviato: il successivo guarda solo l'output che arriva da qui in poi.
    fn avanza(&mut self, eco: String, ora: Duration, azioni: &mut Vec<Azione>) {
        self.riga.svuota();
        self.eco = eco;
        self.ultimo = None;
        self.inizio = ora;
        if self.corrente + 1 == self.lista.passi.len() {
            self.stato = Stato::Ferma;
            azioni.push(Azione::Finita);
        } else {
            self.corrente += 1;
            self.stato = Stato::Attende;
        }
    }

    fn ferma(&mut self, motivo: Motivo, azioni: &mut Vec<Azione>) {
        if self.stato != Stato::Ferma {
            self.stato = Stato::Ferma;
            azioni.push(Azione::Fermata {
                passo: self.corrente,
                motivo,
            });
        }
    }
}
