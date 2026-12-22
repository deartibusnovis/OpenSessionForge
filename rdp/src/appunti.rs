//! Appunti condivisi con il desktop remoto (canale CLIPRDR): solo testo.
//!
//! Il server vede gli appunti del PC solo se la sessione e' attiva: allora sa che c'e' del testo e
//! puo' chiederlo. Il contenuto non passa da qui finche' non lo chiede. Un server puo' chiederlo in
//! qualsiasi momento, anche senza un incolla: per questo una sessione non attiva risponde sempre no.
//! Nessun contenuto finisce nei log ne' nei messaggi di errore.

use std::time::{Duration, Instant};

use ironrdp::cliprdr::CliprdrClient;
use ironrdp::cliprdr::backend::CliprdrBackend;
use ironrdp::cliprdr::pdu::{
    ClipboardFormat, ClipboardFormatId, ClipboardGeneralCapabilityFlags, FileContentsRequest, FileContentsResponse,
    FormatDataRequest, FormatDataResponse, LockDataId, OwnedFormatDataResponse,
};
use ironrdp_core::impl_as_any;

/// Cosa si condivide. Senza condivisione il canale non si apre nemmeno.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Appunti {
    #[default]
    Spenti,
    /// Dal PC al server; cio' che si copia sul server resta li'.
    SoloVersoServer,
    DueVersi,
}

/// Testo piu' lungo di cosi' non si manda al server.
pub const MASSIMO_CARATTERI: usize = 8 * 1024 * 1024;

/// Messaggio piu' grande accettato dal server; oltre, la sessione si chiude.
const MASSIMO_MESSAGGIO: usize = 64 * 1024 * 1024;

/// Dopo che la sessione smette di essere attiva resta il tempo di finire una copia o un incolla
/// appena iniziati (Ctrl+C e subito Alt+Tab).
const CODA: Duration = Duration::from_secs(2);

/// Il server puo' rifiutare un annuncio, per esempio se in quel momento un suo programma usa gli
/// appunti: si ripete dopo una pausa, per una decina di secondi.
const PAUSA_ANNUNCIO: Duration = Duration::from_millis(500);
const ANNUNCI_RIPETUTI: u32 = 20;

/// Cosa deve fare il ciclo della sessione dopo aver elaborato un messaggio del server.
#[derive(Debug, PartialEq, Eq)]
pub(crate) enum Azione {
    /// Annunciare al server il testo del PC (`true`) o appunti vuoti.
    Annuncia(bool),
    /// Il server chiede il testo: lo si domanda all'app.
    ChiediAlPc,
    /// Rispondere al server che il contenuto non c'e'.
    Rifiuta,
    /// Chiedere al server il testo appena copiato.
    ChiediAlServer,
    Ricevuto(Testo),
}

/// Testo degli appunti; `Debug` non lo mostra.
#[derive(Clone, PartialEq, Eq)]
pub struct Testo(pub String);

impl std::fmt::Debug for Testo {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "Testo({} byte)", self.0.len())
    }
}

#[derive(Debug)]
pub(crate) struct Canale {
    modo: Appunti,
    attiva: bool,
    /// Quando ha smesso di essere attiva.
    lasciata: Option<Instant>,
    pronto: bool,
    /// Testo da annunciare appena il canale e' pronto.
    in_attesa: bool,
    /// Richiesta arrivata prima che il canale sia pronto: fino ad allora non si puo' rispondere.
    /// Capita con xrdp ricollegandosi a un desktop gia' aperto.
    anticipata: Option<FormatDataRequest>,
    /// L'ultimo annuncio, e quante volte il server l'ha rifiutato.
    annuncio: bool,
    rifiuti: u32,
    da_ripetere: Option<Instant>,
    azioni: Vec<Azione>,
}

impl_as_any!(Canale);

impl Canale {
    pub(crate) fn new(modo: Appunti) -> Self {
        Self {
            modo,
            attiva: false,
            lasciata: None,
            pronto: false,
            in_attesa: false,
            anticipata: None,
            annuncio: false,
            rifiuti: 0,
            da_ripetere: None,
            azioni: Vec::new(),
        }
    }

    pub(crate) fn azioni(&mut self) -> Vec<Azione> {
        if self.da_ripetere.is_some_and(|t| Instant::now() >= t) {
            self.da_ripetere = None;
            self.azioni.push(Azione::Annuncia(self.annuncio));
        }
        std::mem::take(&mut self.azioni)
    }

    pub(crate) fn attiva(&mut self, attiva: bool) {
        if self.attiva && !attiva {
            self.lasciata = Some(Instant::now());
        }
        self.attiva = attiva;
    }

    fn annuncia(&mut self, testo: bool) {
        self.annuncio = testo;
        self.rifiuti = 0;
        self.da_ripetere = None;
        self.azioni.push(Azione::Annuncia(testo));
    }

    /// Sul PC c'e' del testo nuovo.
    pub(crate) fn offri(&mut self) {
        if self.pronto {
            self.annuncia(true);
        } else {
            self.in_attesa = true;
        }
    }

    fn consentito(&self) -> bool {
        self.attiva || self.lasciata.is_some_and(|t| t.elapsed() < CODA)
    }
}

pub(crate) fn formati(testo: bool) -> Vec<ClipboardFormat> {
    if testo {
        vec![ClipboardFormat::new(ClipboardFormatId::CF_UNICODETEXT)]
    } else {
        Vec::new()
    }
}

/// Risposta con il testo, o rifiuto se manca o e' troppo lungo. Windows vuole gli a capo CR LF.
pub(crate) fn risposta(testo: Option<Testo>) -> OwnedFormatDataResponse {
    match testo {
        Some(Testo(t)) if t.len() <= MASSIMO_CARATTERI => {
            FormatDataResponse::new_unicode_string(&t.replace("\r\n", "\n").replace('\n', "\r\n"))
        }
        _ => FormatDataResponse::new_error(),
    }
}

/// UTF-16 fino al primo zero. Il contenuto arriva da programmi qualsiasi: i caratteri non validi si
/// sostituiscono, non interrompono la sessione.
fn testo_ricevuto(dati: &[u8]) -> String {
    let unita: Vec<u16> = dati
        .as_chunks::<2>()
        .0
        .iter()
        .map(|c| u16::from_le_bytes(*c))
        .take_while(|u| *u != 0)
        .collect();
    String::from_utf16_lossy(&unita)
}

pub(crate) fn canale(modo: Appunti) -> CliprdrClient {
    CliprdrClient::new(Box::new(Canale::new(modo)))
}

impl CliprdrBackend for Canale {
    fn max_message_size(&self) -> Option<usize> {
        Some(MASSIMO_MESSAGGIO)
    }

    fn temporary_directory(&self) -> &str {
        // Serve solo per i file, che non si condividono.
        ""
    }

    fn client_capabilities(&self) -> ClipboardGeneralCapabilityFlags {
        ClipboardGeneralCapabilityFlags::empty()
    }

    fn on_ready(&mut self) {
        self.pronto = true;
        if std::mem::take(&mut self.in_attesa) {
            self.annuncia(true);
        }
        if let Some(r) = self.anticipata.take() {
            self.on_format_data_request(r);
        }
    }

    fn on_request_format_list(&mut self) {
        // Il primo annuncio completa l'avvio del canale e non dice nulla del PC.
        self.annuncia(false);
    }

    fn on_format_list_response(&mut self, accettato: bool) {
        {
            use std::io::Write as _;
            if let Ok(mut f) = std::fs::OpenOptions::new().append(true).create(true).open("C:\\osf-diag\\log.txt") {
                let _ = writeln!(f, "  risposta all'annuncio: {accettato}");
            }
        }
        if accettato {
            self.rifiuti = 0;
            self.da_ripetere = None;
        } else if self.rifiuti < ANNUNCI_RIPETUTI {
            self.rifiuti += 1;
            self.da_ripetere = Some(Instant::now() + PAUSA_ANNUNCIO);
        }
    }

    fn on_process_negotiated_capabilities(&mut self, _: ClipboardGeneralCapabilityFlags) {}

    fn on_remote_copy(&mut self, formati: &[ClipboardFormat]) {
        let testo = formati.iter().any(|f| f.id == ClipboardFormatId::CF_UNICODETEXT);
        if testo && self.modo == Appunti::DueVersi && self.consentito() {
            self.azioni.push(Azione::ChiediAlServer);
        }
    }

    fn on_format_data_request(&mut self, r: FormatDataRequest) {
        if !self.pronto {
            self.anticipata = Some(r);
            return;
        }
        let testo = r.format == ClipboardFormatId::CF_UNICODETEXT;
        self.azioni.push(if testo && self.consentito() {
            Azione::ChiediAlPc
        } else {
            Azione::Rifiuta
        });
    }

    fn on_format_data_response(&mut self, r: FormatDataResponse<'_>) {
        if !r.is_error() && self.modo == Appunti::DueVersi {
            self.azioni.push(Azione::Ricevuto(Testo(testo_ricevuto(r.data()))));
        }
    }

    // Niente file: non se ne annunciano, quindi non se ne possono chiedere.
    fn on_file_contents_request(&mut self, _: FileContentsRequest) {}
    fn on_file_contents_response(&mut self, _: FileContentsResponse<'_>) {}
    fn on_lock(&mut self, _: LockDataId) {}
    fn on_unlock(&mut self, _: LockDataId) {}
}

#[cfg(test)]
mod test {
    use super::*;

    fn richiesta(f: ClipboardFormatId) -> FormatDataRequest {
        FormatDataRequest { format: f }
    }

    #[test]
    fn il_server_riceve_il_testo_solo_dalla_sessione_attiva() {
        let mut c = Canale::new(Appunti::DueVersi);
        c.on_format_data_request(richiesta(ClipboardFormatId::CF_UNICODETEXT));
        assert_eq!(c.azioni(), [], "canale non ancora pronto");
        c.on_ready();
        assert_eq!(c.azioni(), [Azione::Rifiuta], "mai stata attiva");
        c.attiva(true);
        c.on_format_data_request(richiesta(ClipboardFormatId::CF_UNICODETEXT));
        c.on_format_data_request(richiesta(ClipboardFormatId::CF_DIB));
        assert_eq!(c.azioni(), [Azione::ChiediAlPc, Azione::Rifiuta]);
        c.attiva(false);
        c.on_format_data_request(richiesta(ClipboardFormatId::CF_UNICODETEXT));
        assert_eq!(
            c.azioni(),
            [Azione::ChiediAlPc],
            "un incolla appena iniziato si completa"
        );
        c.lasciata = Instant::now().checked_sub(CODA);
        c.on_format_data_request(richiesta(ClipboardFormatId::CF_UNICODETEXT));
        assert_eq!(c.azioni(), [Azione::Rifiuta]);
    }

    #[test]
    fn dal_server_al_pc_solo_con_due_versi_e_sessione_attiva() {
        let testo = [ClipboardFormat::new(ClipboardFormatId::CF_UNICODETEXT)];
        let mut c = Canale::new(Appunti::DueVersi);
        c.on_remote_copy(&testo);
        assert_eq!(
            c.azioni(),
            [],
            "una sessione sullo sfondo non cambia gli appunti del PC"
        );
        c.attiva(true);
        c.on_remote_copy(&testo);
        c.on_remote_copy(&[ClipboardFormat::new(ClipboardFormatId::CF_DIB)]);
        assert_eq!(c.azioni(), [Azione::ChiediAlServer]);
        let mut c = Canale::new(Appunti::SoloVersoServer);
        c.attiva(true);
        c.on_remote_copy(&testo);
        c.on_format_data_response(FormatDataResponse::new_unicode_string("x"));
        assert_eq!(c.azioni(), []);
    }

    #[test]
    fn un_annuncio_rifiutato_si_ripete_finche_il_server_lo_accetta() {
        let mut c = Canale::new(Appunti::DueVersi);
        c.on_ready();
        c.offri();
        assert_eq!(c.azioni(), [Azione::Annuncia(true)]);
        c.on_format_list_response(false);
        assert_eq!(c.azioni(), [], "non subito");
        c.da_ripetere = Some(Instant::now());
        assert_eq!(c.azioni(), [Azione::Annuncia(true)]);
        c.on_format_list_response(true);
        assert_eq!(c.da_ripetere, None);

        for _ in 0..ANNUNCI_RIPETUTI {
            c.on_format_list_response(false);
            assert!(c.da_ripetere.take().is_some());
        }
        c.on_format_list_response(false);
        assert_eq!(c.da_ripetere, None, "non all'infinito");
        c.offri();
        c.on_format_list_response(false);
        assert!(c.da_ripetere.is_some(), "un testo nuovo ricomincia");
    }

    #[test]
    fn il_testo_copiato_prima_che_il_canale_sia_pronto_si_annuncia_dopo() {
        let mut c = Canale::new(Appunti::DueVersi);
        c.on_request_format_list();
        c.offri();
        assert_eq!(c.azioni(), [Azione::Annuncia(false)]);
        c.on_ready();
        c.offri();
        assert_eq!(c.azioni(), [Azione::Annuncia(true), Azione::Annuncia(true)]);
    }

    #[test]
    fn testo_nei_due_versi() {
        let r = risposta(Some(Testo("però\nù 😀\r\nfine".into())));
        assert_eq!(testo_ricevuto(r.data()), "però\r\nù 😀\r\nfine");
        assert!(risposta(None).is_error());
        assert!(risposta(Some(Testo("x".repeat(MASSIMO_CARATTERI + 1)))).is_error());
        assert_eq!(
            testo_ricevuto(&[0x41, 0, 0x00, 0xd8, 0x42, 0, 0, 0, 0x43, 0]),
            "A\u{fffd}B"
        );
        assert_eq!(testo_ricevuto(&[0x41, 0, 0x42]), "A");
    }

    #[test]
    fn il_contenuto_non_compare_nel_debug() {
        let a = Azione::Ricevuto(Testo("password-sintetica".into()));
        assert_eq!(format!("{a:?}"), "Ricevuto(Testo(18 byte))");
    }
}
