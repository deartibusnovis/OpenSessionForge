use std::sync::{Arc, Mutex, mpsc};
use std::time::{Duration, Instant};
use osf_rdp::*;

fn main() {
    let v = |k: &str| std::env::var(k).unwrap();
    let mut dest = DestinazioneRdp { host: "127.0.0.1".into(), porta: 3389, nla: true, timeout: Duration::from_secs(20),
        impronta_certificato: String::new() };
    let cred = CredenzialiRdp { utente: v("OSF_UTENTE"), password: v("OSF_PASSWORD"), dominio: None };
    match cattura(&dest, &cred, 800, 600, Duration::from_secs(1)) {
        Err(ErroreRdp::CertificatoNonAttendibile { ricevuto }) => dest.impronta_certificato = ricevuto,
        _ => panic!("impronta"),
    }
    let (tx, rx) = mpsc::channel();
    let misura = Arc::new(Mutex::new((0u16, 0u16)));
    let m = misura.clone();
    let s = avvia(&dest, &cred, Dimensioni::nuove(1000, 700, 100), Appunti::DueVersi, move |e| {
        match e {
            EventoRdp::Fotogramma(f) => { *m.lock().unwrap() = (f.larghezza, f.altezza); let _ = tx.send(()); }
            EventoRdp::Fine(e) => eprintln!("  fine {e:?}"),
            _ => {}
        }
        true
    }).unwrap();
    rx.recv_timeout(Duration::from_secs(60)).unwrap();
    let t = Instant::now();
    let prova = |l: u16, a: u16, secondi: u64| {
        s.ridimensiona(Dimensioni::nuove(l.into(), a.into(), 100));
        let f = Instant::now();
        while f.elapsed() < Duration::from_secs(secondi) {
            if *misura.lock().unwrap() == (l, a) { println!("ESITO {l}x{a} ok a {:.1} s", t.elapsed().as_secs_f32()); return true; }
            std::thread::sleep(Duration::from_millis(100));
        }
        println!("ESITO {l}x{a} FALLITO a {:.1} s", t.elapsed().as_secs_f32());
        false
    };
    if !prova(1280, 800, 80) {
        prova(1278, 800, 20);
        prova(1280, 800, 20);
    }
    prova(1100, 700, 40);
    prova(1280, 800, 40);
    let _ = s.chiudi();
}
