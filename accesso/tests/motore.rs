//! Il motore contro server finti: solo testo e tempi, nessuna rete.

use std::time::Duration;

use osf_accesso::{Azione, Motivo, Motore};
use osf_core::passi::{Fonte, Invio, ListaPassi, Passo};

const SEGRETO: &str = "SEGRETO-SINTETICO";

fn ms(n: u64) -> Duration {
    Duration::from_millis(n)
}

fn testo(attendi: &str, invia: &str) -> (String, Invio) {
    (attendi.into(), Invio::Testo(invia.into()))
}

fn segreto(attendi: &str, conferma: bool) -> (String, Invio) {
    let fonte = Fonte::Passo;
    (attendi.into(), Invio::Segreto { fonte, conferma })
}

fn motore(passi: Vec<(String, Invio)>) -> Motore {
    let passi = passi
        .into_iter()
        .enumerate()
        .map(|(i, (attendi, invia))| Passo {
            id: format!("p{i}"),
            attendi,
            invia,
            a_capo: true,
        })
        .collect();
    Motore::nuovo(ListaPassi { passi, timeout: 10 }, ms(0)).unwrap()
}

fn invia(t: &str) -> Azione {
    Azione::Invia(t.as_bytes().to_vec())
}

fn serve(passo: usize) -> Azione {
    Azione::ServeSegreto {
        passo,
        id: format!("p{passo}"),
        fonte: Fonte::Passo,
    }
}

fn fermata(passo: usize, motivo: Motivo) -> Azione {
    Azione::Fermata { passo, motivo }
}

/// Output senza azioni immediate, poi il tempo di quiete.
fn prompt(m: &mut Motore, dati: &str, a: u64) -> Vec<Azione> {
    assert_eq!(
        m.uscita(dati.as_bytes(), ms(a)).azioni,
        vec![],
        "un prompt aspetta la quiete"
    );
    m.tempo(ms(a + 150)).azioni
}

fn dai(m: &mut Motore, a: u64) -> Vec<Azione> {
    let (byte, azioni) = m.segreto(SEGRETO, ms(a)).expect("segreto atteso");
    assert_eq!(*byte, format!("{SEGRETO}\r").into_bytes());
    azioni
}

#[test]
fn sequenza_completa() {
    let mut m = motore(vec![
        testo("", "sudo -i"),
        segreto("password for lab-user:", false),
        testo("#", "cd /var/log"),
    ]);
    m.uscita(b"Benvenuto\r\nlab-user@host-a:~$ ", ms(100));
    assert_eq!(m.scadenza(), Some(ms(600)));
    assert_eq!(m.tempo(ms(599)).azioni, vec![]);
    assert_eq!(m.tempo(ms(600)).azioni, vec![invia("sudo -i\r")]);
    assert_eq!(m.passo().map(|(i, _, n)| (i, n)), Some((1, 3)));

    assert_eq!(
        prompt(&mut m, "sudo -i\r\n[sudo] password for lab-user: ", 700),
        vec![serve(1)]
    );
    assert_eq!(dai(&mut m, 900), vec![]);
    assert_eq!(
        prompt(&mut m, "\r\n\x1b[1mroot@host-a\x1b[0m:~# ", 1000),
        vec![invia("cd /var/log\r"), Azione::Finita]
    );
    assert_eq!(m.passo(), None);
}

#[test]
fn prompt_spezzato_e_colorato() {
    let mut m = motore(vec![segreto("Password:", false)]);
    m.uscita(b"\x1b[3", ms(0));
    m.uscita(b"1mPass", ms(100));
    assert_eq!(m.tempo(ms(400)).azioni, vec![]);
    assert_eq!(prompt(&mut m, "word\x1b[0m: ", 500), vec![serve(0)]);
}

#[test]
fn un_messaggio_che_cita_il_prompt_non_basta() {
    let mut m = motore(vec![segreto("Password:", false)]);
    assert_eq!(prompt(&mut m, "Password: non comunicarla a nessuno.\r\n$ ", 0), vec![]);
    // Il blocco si interrompe proprio li', ma la riga continua prima della quiete.
    m.uscita(b"\r\nPassword:", ms(1000));
    m.uscita(b" scade tra 3 giorni\r\n$ ", ms(1100));
    assert_eq!(m.tempo(ms(2000)).azioni, vec![]);
    assert_eq!(m.tempo(ms(10_000)).azioni, vec![fermata(0, Motivo::Timeout)]);
}

#[test]
fn un_segreto_parte_una_volta_sola() {
    let mut m = motore(vec![segreto("Password:", false), testo("#", "id")]);
    assert_eq!(prompt(&mut m, "Password: ", 0), vec![serve(0)]);
    dai(&mut m, 200);
    assert!(m.segreto(SEGRETO, ms(200)).is_none());
    assert_eq!(prompt(&mut m, "\r\nRiprova.\r\nPassword: ", 300), vec![]);
    assert_eq!(m.tempo(ms(10_200)).azioni, vec![fermata(1, Motivo::Timeout)]);
    assert_eq!(prompt(&mut m, "\r\nPassword: ", 11_000), vec![]);
}

#[test]
fn prompt_assente() {
    let mut m = motore(vec![testo("$", "uptime")]);
    assert_eq!(m.scadenza(), Some(ms(10_000)));
    // Anche un output che non si ferma mai finisce nel timeout.
    for t in 1..100 {
        assert_eq!(m.uscita(b"$ ", ms(t * 100)).azioni, vec![]);
    }
    assert_eq!(m.uscita(b"$ ", ms(10_000)).azioni, vec![fermata(0, Motivo::Timeout)]);
    // La sessione resta utilizzabile: l'output passa e i tasti pure.
    assert_eq!(m.uscita(b"ok", ms(11_000)).visibile, b"ok");
    assert!(m.tasto(true).inoltra);
    assert_eq!(m.scadenza(), None);
}

#[test]
fn leco_del_comando_non_e_un_prompt() {
    let mut m = motore(vec![testo("", "echo '#'"), testo("#", "id")]);
    m.uscita(b"$ ", ms(0));
    m.tempo(ms(500));
    assert_eq!(prompt(&mut m, "echo '#'", 600), vec![]);
    assert_eq!(prompt(&mut m, "\r\n#\r\n# ", 1000), vec![invia("id\r"), Azione::Finita]);
}

#[test]
fn un_tasto_ferma_la_sequenza() {
    let mut m = motore(vec![segreto("Password:", false)]);
    m.uscita(b"Password: ", ms(0));
    let t = m.tasto(false);
    assert!(t.inoltra);
    assert_eq!(t.azioni, vec![fermata(0, Motivo::Utente)]);
    assert_eq!(m.tempo(ms(1000)).azioni, vec![]);
    assert_eq!(m.interrompi(), vec![], "una sequenza si ferma una volta sola");
}

#[test]
fn conferma() {
    let nuovo = || {
        let mut m = motore(vec![segreto("Password:", true)]);
        assert_eq!(
            prompt(&mut m, "Password: ", 0),
            vec![Azione::ChiediConferma { passo: 0 }]
        );
        m
    };
    // Il timeout e' sospeso e l'Invio di conferma non arriva al server.
    let mut m = nuovo();
    assert_eq!(m.scadenza(), None);
    assert_eq!(m.tempo(ms(60_000)).azioni, vec![]);
    let t = m.tasto(true);
    assert!(!t.inoltra);
    assert_eq!(t.azioni, vec![serve(0)]);
    assert_eq!(dai(&mut m, 60_100), vec![Azione::Finita]);

    // Un altro tasto ferma e passa alla shell.
    let mut m = nuovo();
    let t = m.tasto(false);
    assert!(t.inoltra);
    assert_eq!(t.azioni, vec![fermata(0, Motivo::Utente)]);
    assert!(m.segreto(SEGRETO, ms(1000)).is_none());

    // Il prompt scade mentre l'utente decide: il segreto finirebbe nella shell.
    let mut m = nuovo();
    let r = m.uscita(b"\r\nsudo: timed out\r\n$ ", ms(5000));
    assert_eq!(r.azioni, vec![fermata(0, Motivo::PromptCambiato)]);
    assert!(m.tasto(true).inoltra);
}

#[test]
fn segreto_non_disponibile_e_connessione_chiusa() {
    let mut m = motore(vec![segreto("Password:", false)]);
    prompt(&mut m, "Password: ", 0);
    assert_eq!(m.senza_segreto(), vec![fermata(0, Motivo::SegretoNonDisponibile)]);

    let mut m = motore(vec![segreto("Password:", false)]);
    prompt(&mut m, "Password: ", 0);
    let (byte, azioni) = m.segreto("", ms(200)).unwrap();
    assert!(byte.is_empty(), "un segreto vuoto non invia nemmeno Invio");
    assert_eq!(azioni, vec![fermata(0, Motivo::SegretoNonDisponibile)]);

    let mut m = motore(vec![testo("$", "id")]);
    assert_eq!(m.chiusa().azioni, vec![fermata(0, Motivo::ConnessioneChiusa)]);
}

/// Motore che ha appena inviato il segreto, con la sequenza finita.
fn inviato() -> Motore {
    let mut m = motore(vec![segreto("Password:", false)]);
    prompt(&mut m, "Password: ", 0);
    dai(&mut m, 200);
    m
}

#[test]
fn il_segreto_rimandato_indietro_viene_mascherato() {
    let mut m = inviato();
    let mut visto = Vec::new();
    // Eco carattere per carattere, poi l'errore della shell che lo ripete.
    for (i, b) in SEGRETO.bytes().enumerate() {
        visto.extend(m.uscita(&[b], ms(210 + i as u64)).visibile);
    }
    let errore = format!("\r\nbash: {SEGRETO}: command not found\r\n$ ");
    visto.extend(m.uscita(errore.as_bytes(), ms(300)).visibile);
    visto.extend(m.chiusa().visibile);
    let visto = String::from_utf8(visto).unwrap();
    assert_eq!(visto, "•••\r\nbash: •••: command not found\r\n$ ");
}

#[test]
fn la_maschera_non_blocca_loutput() {
    let mut m = inviato();
    // «S» puo' essere l'inizio del segreto: si trattiene poco e poi si mostra.
    assert_eq!(m.uscita(b"$ S", ms(300)).visibile, b"$ ");
    assert_eq!(m.scadenza(), Some(ms(450)));
    assert_eq!(m.tempo(ms(450)).visibile, b"S");
    // Dopo dieci secondi il segreto e' dimenticato.
    m.tempo(ms(10_200));
    assert_eq!(m.scadenza(), None);
    assert_eq!(m.uscita(SEGRETO.as_bytes(), ms(10_300)).visibile, SEGRETO.as_bytes());
}
