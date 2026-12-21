//! Prova contro un server RDP di laboratorio (xrdp in Docker o nel container).
//! Si attiva con OSF_RDP_HOST, OSF_RDP_PORTA, OSF_RDP_UTENTE, OSF_RDP_PASSWORD e
//! OSF_RDP_IMPRONTA; senza queste variabili il test non fa nulla.
//! OSF_RDP_PPM, se presente, e' il file dove salvare la schermata (formato PPM).

use std::time::Duration;

use osf_rdp::{CredenzialiRdp, DestinazioneRdp, ErroreRdp, cattura};

fn ambiente() -> Option<(DestinazioneRdp, CredenzialiRdp)> {
    let v = |k: &str| std::env::var(k).ok().filter(|s| !s.is_empty());
    let dest = DestinazioneRdp {
        host: v("OSF_RDP_HOST")?,
        porta: v("OSF_RDP_PORTA").and_then(|p| p.parse().ok()).unwrap_or(3389),
        impronta_certificato: v("OSF_RDP_IMPRONTA")?,
        nla: v("OSF_RDP_NLA").is_some_and(|s| s == "1"),
        timeout: Duration::from_secs(20),
    };
    let cred = CredenzialiRdp {
        utente: v("OSF_RDP_UTENTE")?,
        password: v("OSF_RDP_PASSWORD")?,
        dominio: None,
    };
    Some((dest, cred))
}

#[test]
fn cattura_desktop() {
    let Some((dest, cred)) = ambiente() else {
        eprintln!("OSF_RDP_* non impostate: test saltato");
        return;
    };
    let s = cattura(&dest, &cred, 1024, 768, Duration::from_secs(3)).expect("cattura");
    assert_eq!((s.larghezza, s.altezza), (1024, 768));
    assert_eq!(s.rgba.len(), 1024 * 768 * 4);
    if let Ok(percorso) = std::env::var("OSF_RDP_PPM") {
        salva_ppm(&percorso, s.larghezza, s.altezza, &s.rgba);
    }
    let colori: std::collections::HashSet<&[u8]> = s.rgba.as_chunks::<4>().0.iter().map(|p| &p[..3]).collect();
    assert!(colori.len() > 2, "schermata uniforme: nessun contenuto disegnato");
}

#[test]
fn impronta_sbagliata_rifiutata() {
    let Some((mut dest, cred)) = ambiente() else { return };
    let vera = dest.impronta_certificato.clone();
    dest.impronta_certificato = format!("SHA256:{}", "0".repeat(64));
    match cattura(&dest, &cred, 800, 600, Duration::from_secs(1)) {
        Err(ErroreRdp::CertificatoNonAttendibile { ricevuto }) => assert_eq!(ricevuto, vera),
        Err(e) => panic!("errore inatteso: {e}"),
        Ok(_) => panic!("connessione accettata con impronta sbagliata"),
    }
}

#[test]
fn sessione_con_input() {
    use osf_rdp::{EventoRdp, Ingresso, avvia};
    use std::sync::mpsc;
    let Some((dest, cred)) = ambiente() else { return };
    let (tx, rx) = mpsc::channel();
    let sessione = avvia(&dest, &cred, 1024, 768, move |e| match e {
        EventoRdp::Fotogramma(s) => tx.send(s.rgba).is_ok(),
        EventoRdp::Puntatore(_) => true,
        EventoRdp::Fine(_) => false,
    })
    .expect("avvio");
    let attesa = Duration::from_secs(15);
    rx.recv_timeout(attesa).expect("primo fotogramma");
    // Lascia assestare il desktop, poi prende l'ultimo fotogramma come riferimento.
    std::thread::sleep(Duration::from_secs(2));
    let prima = rx
        .try_iter()
        .last()
        .unwrap_or_else(|| rx.recv_timeout(attesa).expect("fotogramma"));
    // Puntatore sopra la finestra di prova (xterm in alto a sinistra), poi testo e Invio.
    sessione.invia(Ingresso::Mouse { x: 200, y: 150 });
    sessione.invia(Ingresso::Testo("echo osf-rdp-ok".into()));
    sessione.invia(Ingresso::Tasto {
        codice: 0x1c,
        esteso: false,
    });
    let mut dopo = None;
    let fine = std::time::Instant::now() + attesa;
    while std::time::Instant::now() < fine {
        if let Ok(f) = rx.recv_timeout(Duration::from_millis(500))
            && f != prima
        {
            dopo = Some(f);
        }
        if dopo.is_some() && rx.try_iter().count() == 0 {
            break;
        }
    }
    let dopo = dopo.expect("nessun cambiamento sullo schermo dopo l'input");
    if let Ok(percorso) = std::env::var("OSF_RDP_PPM") {
        salva_ppm(&format!("{percorso}.input.ppm"), 1024, 768, &dopo);
    }
    sessione.chiudi().expect("chiusura pulita");
}

fn salva_ppm(percorso: &str, larghezza: u16, altezza: u16, rgba: &[u8]) {
    let mut ppm = format!("P6 {larghezza} {altezza} 255\n").into_bytes();
    for p in rgba.as_chunks::<4>().0 {
        ppm.extend_from_slice(&p[..3]);
    }
    std::fs::write(percorso, ppm).expect("scrittura ppm");
}
