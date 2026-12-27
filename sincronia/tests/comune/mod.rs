//! Due dispositivi e un deposito in memoria, con i passaggi nell'ordine indicato da `unione::unisci`.
#![allow(dead_code)]

use std::path::Path;

use osf_core::import::importa_cartella;
use osf_core::profili::{Metodo, Profilo};
use osf_core::{Impostazione, Modifica, Proprieta, Valore};
use osf_sincronia::cassa::{self, Visto};
use osf_sincronia::chiave::Chiave;
use osf_sincronia::foto::{Dati, Foto};
use osf_sincronia::unione::{Base, Esito, Punto, Scelta, unisci};

pub const A: &str = "Azienda/Linux/Produzione/host-a";
pub const B: &str = "Azienda/Linux/Produzione/host-b";
pub const PRODUZIONE: &str = "Azienda/Linux/Produzione";

pub struct Deposito {
    pub chiave: Chiave,
    pub file: Option<Vec<u8>>,
    pub scritture: usize,
}

impl Deposito {
    pub fn nuovo() -> Self {
        Self {
            chiave: Chiave::casuale().unwrap(),
            file: None,
            scritture: 0,
        }
    }

    pub fn foto(&self) -> Foto {
        cassa::apri(&self.chiave, self.file.as_ref().unwrap(), None)
            .unwrap()
            .foto
    }
}

#[derive(Clone)]
pub struct Dispositivo {
    pub nome: &'static str,
    pub dati: Dati,
    pub base: Base,
    pub visto: Option<Visto>,
}

impl Dispositivo {
    pub fn nuovo(nome: &'static str, dati: Dati) -> Self {
        Self {
            nome,
            dati,
            base: Base::default(),
            visto: None,
        }
    }

    fn pubblica(&mut self, d: &mut Deposito, foto: Foto) {
        let formati = foto.sviluppa(&self.dati).unwrap().formati();
        let (file, visto) = cassa::sigilla(&d.chiave, &foto, formati, self.nome, self.visto.as_ref()).unwrap();
        d.file = Some(file);
        d.scritture += 1;
        self.visto = Some(visto);
        self.base.foto = foto;
    }

    /// `None` se il deposito era vuoto.
    pub fn sincronizza(&mut self, d: &mut Deposito) -> Option<Esito> {
        self.sincronizza_se(d, true)
    }

    /// Con `rete` falso la connessione cade dopo aver scaricato e salvato, prima di pubblicare.
    pub fn sincronizza_se(&mut self, d: &mut Deposito, rete: bool) -> Option<Esito> {
        let Some(file) = &d.file else {
            self.dati.identifica_profili(None).unwrap();
            let foto = Foto::scatta(&self.dati).unwrap();
            self.pubblica(d, foto);
            return None;
        };
        let aperta = cassa::apri(&d.chiave, file, self.visto.as_ref()).unwrap();
        let prima_volta = self.base.foto.is_empty().then_some(&aperta.foto);
        self.dati.identifica_profili(prima_volta).unwrap();
        let locale = Foto::scatta(&self.dati).unwrap();
        let esito = unisci(&self.base, &locale, &aperta.foto).unwrap();
        self.dati = esito.locale.sviluppa(&self.dati).unwrap();
        self.base = Base {
            foto: aperta.foto,
            aperti: esito.aperti.clone(),
        };
        // Come se l'app si chiudesse e riaprisse.
        self.base = serde_json::from_str(&serde_json::to_string(&self.base).unwrap()).unwrap();
        self.visto = Some(aperta.visto);
        if rete && esito.remoto != self.base.foto {
            self.pubblica(d, esito.remoto.clone());
        }
        Some(esito)
    }

    /// Sceglie sul conflitto e sincronizza di nuovo.
    pub fn scegli(&mut self, d: &mut Deposito, esito: Esito, p: &Punto, s: Scelta) -> Esito {
        let esito = esito.scegli(&self.base, p, s, 500).unwrap();
        let esito = esito.unwrap_or_else(|| panic!("{p:?} non è in attesa"));
        self.base.aperti = esito.aperti.clone();
        self.dati = esito.locale.sviluppa(&self.dati).unwrap();
        self.sincronizza(d).unwrap()
    }

    pub fn id(&self, percorso: &str) -> String {
        let trovato = self.dati.albero.trova(percorso);
        trovato.unwrap_or_else(|| panic!("manca {percorso}")).id.clone()
    }

    pub fn applica(&mut self, m: Modifica) {
        self.dati.albero.applica(&[m]).unwrap();
    }

    pub fn imposta(&mut self, percorso: &str, proprieta: Proprieta, v: Valore) {
        self.applica(Modifica::Imposta {
            nodo: self.id(percorso),
            proprieta,
            impostazione: Impostazione::Fissa(v),
        });
    }

    pub fn valore(&self, percorso: &str, p: Proprieta) -> Option<Valore> {
        self.dati.albero.risolvi(&self.id(percorso), p).unwrap().valore
    }

    pub fn foto(&self) -> Foto {
        Foto::scatta(&self.dati).unwrap()
    }
}

pub fn testo(t: &str) -> Valore {
    Valore::Testo(t.into())
}

/// Il laboratorio sintetico con un profilo per metodo.
pub fn laboratorio() -> Dati {
    let radice = Path::new(env!("CARGO_MANIFEST_DIR")).join("../lab/xshell8-sintetico/Sessions");
    let mut d = Dati {
        albero: importa_cartella(&radice).unwrap().albero,
        ..Dati::default()
    };
    d.profili.completa_da_albero(&d.albero);
    for (nome, metodo, chiave) in [
        ("con-chiave", Metodo::Chiave, r"C:\chiavi\lab"),
        ("con-agente", Metodo::Agente, "SHA256:sintetica"),
    ] {
        let p = Profilo {
            utente: "lab-user".into(),
            metodo,
            chiave: chiave.into(),
            ..Profilo::default()
        };
        d.profili.imposta(None, nome, p).unwrap();
    }
    d.impronte
        .insert("ssh:host-a.example.invalid:22".into(), "SHA256:uno".into());
    d
}

/// Due copie della stessa base, gia' sincronizzate.
pub fn coppia() -> (Dispositivo, Dispositivo, Deposito) {
    let mut d = Deposito::nuovo();
    let mut windows = Dispositivo::nuovo("windows", laboratorio());
    let mut fedora = Dispositivo::nuovo("fedora", laboratorio());
    windows.sincronizza(&mut d);
    let e = fedora.sincronizza(&mut d).unwrap();
    assert!(e.conflitti.is_empty() && e.avvisi.is_empty(), "{e:?}");
    assert_eq!(windows.foto(), fedora.foto());
    assert_eq!(d.scritture, 1, "due copie uguali: niente da pubblicare");
    (windows, fedora, d)
}
