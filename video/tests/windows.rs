//! Prova sul codificatore vero di Windows, con immagini sintetiche. Con `--nocapture` stampa le
//! misure della prova di fattibilita': tempo per fotogramma e peso del file.
#![cfg(windows)]

use std::time::{Duration, Instant};

use osf_video::{Codificatore, Esame, Registratore, RegistrazioneVideo, esamina};

const W: usize = 1280;
const H: usize = 800;

/// Desktop finto: sfondo, "finestra" con righe di testo a blocchi che scorrono e un colore al centro.
fn desktop(passo: usize, centro: [u8; 3]) -> Vec<u8> {
    let mut v = vec![0u8; W * H * 4];
    for y in 0..H {
        for x in 0..W {
            let i = (y * W + x) * 4;
            let testo = (200..600).contains(&y)
                && (150..1100).contains(&x)
                && (y + passo * 16) % 16 < 10
                && ((x / 8) * 7919 + ((y + passo * 16) / 16) * 104_729) % 5 < 2
                && (x % 8) < 5;
            let vicino = x.abs_diff(W / 2) < 40 && y.abs_diff(H / 2) < 40;
            let c = if vicino {
                centro
            } else if testo {
                [220, 220, 220]
            } else {
                [20, 60, 110]
            };
            v[i..i + 3].copy_from_slice(&c);
            v[i + 3] = 255;
        }
    }
    v
}

/// Riassunto per il log, senza i pixel.
fn dati(e: &Esame) -> String {
    format!(
        "{}x{}, {} ms, {} fotogrammi",
        e.larghezza, e.altezza, e.durata_ms, e.fotogrammi
    )
}

/// Differenza media di luminosita' con l'originale nella zona del testo, su 255.
fn scarto(e: &Esame, rgba: &[u8]) -> f64 {
    let luce = |p: &[u8]| (f64::from(p[0]) * 0.21 + f64::from(p[1]) * 0.72 + f64::from(p[2]) * 0.07).round();
    let (mut somma, mut quanti) = (0.0, 0.0);
    for y in 200..600 {
        for i in (y * W + 150)..(y * W + 1100) {
            somma += (luce(&e.ultimo[i * 3..]) - luce(&rgba[i * 4..])).abs();
            quanti += 1.0;
        }
    }
    somma / quanti
}

fn file(nome: &str) -> std::path::PathBuf {
    std::env::temp_dir().join(format!("osf-video-{nome}-{}.mp4", std::process::id()))
}

/// Tempo di processore usato finora da tutti i thread, codificatore compreso.
fn cpu() -> Duration {
    use windows::Win32::Foundation::FILETIME;
    use windows::Win32::System::Threading::{GetCurrentProcess, GetProcessTimes};
    let mut t = [FILETIME::default(); 4];
    let [a, b, kernel, utente] = &mut t;
    // SAFETY: puntatori a variabili locali valide per tutta la chiamata.
    unsafe { GetProcessTimes(GetCurrentProcess(), a, b, kernel, utente).unwrap() };
    let ns = |f: &FILETIME| ((u64::from(f.dwHighDateTime) << 32) | u64::from(f.dwLowDateTime)) * 100;
    Duration::from_nanos(ns(kernel) + ns(utente))
}

#[test]
fn durata_e_colori_con_immagine_ferma() {
    // Tre immagini in un minuto: il video deve durare un minuto e finire con l'ultimo colore.
    let f = file("fermo");
    let (inizio, cpu0) = (Instant::now(), cpu());
    let mut r = Registratore::avvia(&f, W, H).unwrap();
    r.fotogramma(&desktop(0, [200, 30, 30]), Duration::ZERO).unwrap();
    r.fotogramma(&desktop(1, [30, 200, 30]), Duration::from_secs(2))
        .unwrap();
    r.fotogramma(&desktop(2, [30, 30, 200]), Duration::from_secs(45))
        .unwrap();
    r.chiudi(Duration::from_secs(60)).unwrap();
    let (tempo, uso) = (inizio.elapsed(), cpu() - cpu0);
    let e = esamina(&f).unwrap();
    println!(
        "fermo 60 s: {} ms, CPU {} ms, {} KB, {}",
        tempo.as_millis(),
        uso.as_millis(),
        std::fs::metadata(&f).unwrap().len() / 1024,
        dati(&e),
    );
    std::fs::remove_file(&f).unwrap();
    assert_eq!((e.larghezza, e.altezza), (W as u32, H as u32));
    assert!(e.durata_ms.abs_diff(60_000) < 500, "{}", dati(&e));
    let c = (H / 2 * W + W / 2) * 3;
    let [r, g, b] = [e.ultimo[c], e.ultimo[c + 1], e.ultimo[c + 2]];
    assert!(
        b > 150 && r < 80 && g < 80,
        "colori scambiati o ultimo fotogramma perso: {e:?}"
    );
}

#[test]
fn misure_con_schermo_in_movimento() {
    let f = file("mosso");
    let quanti = 150u32;
    let immagini: Vec<_> = (0..10).map(|p| desktop(p, [200, 30, 30])).collect();
    let mut r = Registratore::avvia(&f, W, H).unwrap();
    let mut peggiore = Duration::ZERO;
    let (inizio, cpu0) = (Instant::now(), cpu());
    for i in 0..quanti {
        let t = Instant::now();
        // 10 fotogrammi al secondo, tutti diversi dal precedente.
        r.fotogramma(&immagini[i as usize % 10], Duration::from_millis(u64::from(i) * 100))
            .unwrap();
        peggiore = peggiore.max(t.elapsed());
    }
    r.chiudi(Duration::from_millis(u64::from(quanti) * 100)).unwrap();
    let (totale, uso) = (inizio.elapsed(), cpu() - cpu0);
    let e = esamina(&f).unwrap();
    println!(
        "mosso {} s a 10 fps: {:.1} ms a fotogramma, CPU {:.1} ms, peggiore {} ms, {} KB, {}",
        quanti / 10,
        totale.as_secs_f64() * 1000.0 / f64::from(quanti),
        uso.as_secs_f64() * 1000.0 / f64::from(quanti),
        peggiore.as_millis(),
        std::fs::metadata(&f).unwrap().len() / 1024,
        dati(&e),
    );
    std::fs::remove_file(&f).unwrap();
    assert!(e.durata_ms.abs_diff(15_000) < 500, "{}", dati(&e));
}

#[test]
fn errori_chiari() {
    assert!(Registratore::avvia(&file("x"), 1, 1).is_err());
    assert!(Registratore::avvia(std::path::Path::new("Z:\\non\\esiste\\x.mp4"), W, H).is_err());
}

#[test]
fn registrazione_con_thread() {
    // Come nell'app: immagini in tempo reale, testo leggibile sull'ultima.
    let f = file("thread");
    let r = RegistrazioneVideo::avvia::<Registratore>(f.clone(), W, H, |e| panic!("{e}")).unwrap();
    let mut lenta = Duration::ZERO;
    for p in 0..30 {
        let d = desktop(p, [200, 30, 30]);
        let t = Instant::now();
        r.aggiungi(&d, W, H);
        lenta = lenta.max(t.elapsed());
        std::thread::sleep(Duration::from_millis(66));
    }
    std::thread::sleep(Duration::from_secs(1));
    let t = Instant::now();
    r.chiudi().unwrap();
    let chiusura = t.elapsed();
    let e = esamina(&f).unwrap();
    std::fs::remove_file(&f).unwrap();
    let s = scarto(&e, &desktop(29, [200, 30, 30]));
    println!(
        "thread: {}, consegna peggiore {} ms, chiusura {} ms, scarto del testo {s:.1}/255",
        dati(&e),
        lenta.as_millis(),
        chiusura.as_millis()
    );
    assert!((5..=40).contains(&e.fotogrammi), "{}", dati(&e));
    assert!(s < 12.0, "testo poco nitido: {s}");
}

/// Rilegge il file in OSF_VIDEO_FILE, registrato dall'app (app/tool/prova_video_rdp.ps1).
#[test]
fn file_indicato() {
    let Ok(f) = std::env::var("OSF_VIDEO_FILE") else {
        return;
    };
    let e = esamina(f.as_ref()).unwrap();
    println!("{}", dati(&e));
    assert_eq!((e.larghezza, e.altezza), (1280, 800));
    assert!(e.fotogrammi >= 1 && e.durata_ms >= 1000, "{}", dati(&e));
    assert!(e.ultimo.iter().any(|p| *p > 60), "l'ultimo fotogramma non e' nero");
}
