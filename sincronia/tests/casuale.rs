//! Centinaia di storie casuali fra tre dispositivi: l'unione riesce sempre, i dati restano validi e, chiusi i
//! conflitti, tutti arrivano allo stesso contenuto.

mod comune;

use comune::*;
use osf_core::cestino::{Luogo, NuovaSessione};
use osf_core::comandi::{Comando, InviaA};
use osf_core::passi::{Invio, ListaPassi, Passo, id_casuale};
use osf_core::profili::Profilo;
use osf_core::{Impostazione, Modifica, Proprieta, Protocollo, Tipo, Valore};
use osf_sincronia::foto::Foto;
use osf_sincronia::unione::Scelta;

/// xorshift: la stessa storia per lo stesso seme.
struct Caso(u64);

impl Caso {
    fn fino_a(&mut self, n: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 >> 11) as usize % n
    }

    fn uno<T: Clone>(&mut self, v: &[T]) -> Option<T> {
        (!v.is_empty()).then(|| v[self.fino_a(v.len())].clone())
    }
}

/// Una modifica qualsiasi. Quelle che l'app rifiuterebbe non cambiano nulla.
fn modifica(c: &mut Caso, x: &mut Dispositivo, quando: i64) {
    let a = &mut x.dati.albero;
    let nodi: Vec<String> = a.nodi().map(|n| n.id.clone()).collect();
    let cartelle: Vec<String> = a
        .nodi()
        .filter(|n| n.tipo == Tipo::Cartella)
        .map(|n| n.id.clone())
        .collect();
    let fuori: Vec<(String, Luogo)> = a.fuori().map(|t| (t.con.clone(), t.luogo)).collect();
    let profili: Vec<String> = x.dati.profili.voci.keys().cloned().collect();
    let (Some(nodo), Some(cartella)) = (c.uno(&nodi), c.uno(&cartelle)) else {
        return;
    };
    let nome = ["uno", "due", "DUE", "tre"][c.fino_a(4)].to_owned();
    let imposta = |proprieta, v| Modifica::Imposta {
        nodo: nodo.clone(),
        proprieta,
        impostazione: v,
    };
    let _ = match c.fino_a(18) {
        0 | 1 => a
            .applica(&[imposta(
                Proprieta::Porta,
                Impostazione::Fissa(Valore::Intero(c.fino_a(3) as i64 + 22)),
            )])
            .is_ok(),
        2 => a.applica(&[imposta(Proprieta::Porta, Impostazione::Eredita)]).is_ok(),
        3 => {
            let p = c.uno(&profili).unwrap_or_else(|| "assente".into());
            a.applica(&[imposta(Proprieta::Profilo, Impostazione::Fissa(testo(&p)))])
                .is_ok()
        }
        4 => a.applica(&[Modifica::Rinomina { nodo, nome }]).is_ok(),
        5 | 6 => a
            .applica(&[Modifica::Sposta {
                nodo,
                destinazione: cartella,
            }])
            .is_ok(),
        7 => a.crea_cartella(Some(&cartella), &nome).is_ok(),
        8 | 9 => {
            let s = NuovaSessione {
                cartella: &cartella,
                nome: &nome,
                protocollo: Protocollo::Ssh,
                host: "h.example.invalid",
                utente: "",
                porta: 22,
            };
            a.crea_sessione(&s).is_ok()
        }
        10 | 11 => a.elimina(&nodo, quando).is_ok(),
        12 => a.archivia(&nodo, quando).is_ok(),
        13 => c
            .uno(&fuori)
            .is_some_and(|(con, luogo)| a.ripristina(&con, luogo).is_ok()),
        14 => {
            a.svuota_cestino();
            true
        }
        15 => {
            let protocollo = [Protocollo::Rdp, Protocollo::Ssh][c.fino_a(2)].clone();
            let passo = Passo {
                id: id_casuale().unwrap(),
                attendi: "$".into(),
                invia: Invio::Testo("id".into()),
                a_capo: true,
            };
            let lista = ListaPassi {
                passi: vec![passo],
                timeout: 5,
            };
            let m = if c.fino_a(2) == 0 {
                Modifica::CambiaProtocollo { nodo, protocollo }
            } else {
                Modifica::ImpostaPassi {
                    nodo,
                    impostazione: Impostazione::Fissa(lista),
                }
            };
            a.applica(&[m]).is_ok()
        }
        16 => {
            let usati = osf_core::profili::nomi_usati(a);
            match c.uno(&profili) {
                Some(p) if !usati.contains_key(&p) => x.dati.profili.voci.remove(&p).is_some(),
                _ => x.dati.profili.imposta(None, &nome, Profilo::default()).is_ok(),
            }
        }
        _ => {
            if c.fino_a(2) == 0 && !osf_core::comandi::usati(a).contains_key(&nome) {
                x.dati.insiemi.voci.remove(&nome).is_some()
            } else {
                let comando = Comando {
                    nome: "c".into(),
                    testo: format!("echo {}", c.fino_a(3)),
                    invia_a: InviaA::Attiva,
                    invio: true,
                    conferma: false,
                };
                x.dati.insiemi.voci.insert(nome.clone(), vec![comando]);
                a.applica(&[imposta(Proprieta::QuickCommands, Impostazione::Fissa(testo(&nome)))])
                    .is_ok()
            }
        }
    };
}

#[test]
fn storie_casuali() {
    // `OSF_STORIE=5000 cargo test --test casuale` per una prova piu' lunga.
    let quante = std::env::var("OSF_STORIE").map_or(400, |n| n.parse().unwrap());
    let parti = std::thread::available_parallelism().map_or(1, |n| n.get() as u64);
    std::thread::scope(|s| {
        for parte in 0..parti {
            s.spawn(move || storie((1..=quante).filter(|seme: &u64| seme % parti == parte)));
        }
    });
}

fn storie(semi: impl Iterator<Item = u64>) {
    for seme in semi {
        let mut c = Caso(seme.wrapping_mul(0x9e37_79b9_7f4a_7c15));
        let mut d = Deposito::nuovo();
        let mut tutti: Vec<Dispositivo> = ["windows", "fedora", "terzo"]
            .into_iter()
            .map(|n| Dispositivo::nuovo(n, laboratorio()))
            .collect();
        for giro in 0..12 {
            let i = c.fino_a(3);
            for n in 0..c.fino_a(5) {
                modifica(&mut c, &mut tutti[i], giro * 10 + n as i64);
                tutti[i].dati.identifica_profili(None).unwrap();
            }
            let rete = d.file.is_none() || c.fino_a(4) > 0;
            let Some(mut e) = tutti[i].sincronizza_se(&mut d, rete) else {
                continue;
            };
            // Senza altre modifiche si ferma. Con un conflitto aperto le due versioni possono ricevere correzioni
            // diverse (un nome, una cartella riportata), che si allineano al giro dopo.
            let mut giri = if rete { 0 } else { 4 };
            while giri < 4 {
                let (dati, scritture) = (tutti[i].dati.clone(), d.scritture);
                e = tutti[i].sincronizza(&mut d).unwrap();
                if tutti[i].dati == dati && d.scritture == scritture {
                    break;
                }
                giri += 1;
                assert_ne!(giri, 4, "seme {seme}: non si ferma");
            }
            if let Some(x) = c.uno(&e.conflitti).filter(|_| c.fino_a(2) == 0) {
                let s = [Scelta::Locale, Scelta::Remoto][c.fino_a(2)];
                tutti[i].scegli(&mut d, e, &x.punto, s);
            }
        }
        // Alla fine ognuno chiude i suoi conflitti.
        for _ in 0..3 {
            for x in &mut tutti {
                let mut giri = 0;
                while let Some(e) = x.sincronizza(&mut d)
                    && let Some(k) = e.conflitti.first().map(|k| k.punto.clone())
                {
                    let s = [Scelta::Locale, Scelta::Remoto][c.fino_a(2)];
                    x.scegli(&mut d, e, &k, s);
                    giri += 1;
                    assert!(giri < 500, "seme {seme}: conflitti senza fine");
                }
            }
        }
        let finale: Foto = d.foto();
        for x in &tutti {
            assert_eq!(x.foto(), finale, "seme {seme}, {}", x.nome);
        }
    }
}
