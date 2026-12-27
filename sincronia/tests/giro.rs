//! Sincronizzazioni complete, con dati che cambiano nel mezzo.

mod comune;

use std::cell::RefCell;
use std::collections::BTreeMap;

use comune::{A, B, laboratorio, testo};
use osf_core::{Impostazione, Modifica, Proprieta, Valore};
use osf_sincronia::ErroreSincronia;
use osf_sincronia::chiave::Chiave;
use osf_sincronia::deposito::{Deposito, ErroreDeposito, Letto};
use osf_sincronia::foto::Dati;
use osf_sincronia::giro::{ErroreGiro, Giro, Locale, Memoria, Passaggio, Resoconto};
use osf_sincronia::unione::{Conflitto, Scelta};

type Imprevisto = Box<dyn FnOnce()>;

#[derive(Default)]
struct Cloud {
    file: RefCell<Option<Letto>>,
    scritture: RefCell<usize>,
    /// Eseguiti uno per volta, subito prima di una scrittura.
    imprevisti: RefCell<Vec<Imprevisto>>,
    /// La prossima scrittura riesce, ma la risposta non arriva.
    risposta_persa: RefCell<bool>,
}

impl Deposito for Cloud {
    fn leggi(&self) -> Result<Option<Letto>, ErroreDeposito> {
        Ok(self.file.borrow().clone())
    }

    fn scrivi(&self, file: &[u8], prima: Option<&str>) -> Result<String, ErroreDeposito> {
        let imprevisto = self.imprevisti.borrow_mut().pop();
        if let Some(i) = imprevisto {
            i();
        }
        if self.file.borrow().as_ref().map(|l| l.versione.as_str()) != prima {
            return Err(ErroreDeposito::Cambiato);
        }
        *self.scritture.borrow_mut() += 1;
        let versione = self.scritture.borrow().to_string();
        *self.file.borrow_mut() = Some(Letto {
            file: file.to_vec(),
            versione: versione.clone(),
        });
        if self.risposta_persa.replace(false) {
            return Err(ErroreDeposito::Irraggiungibile("prova".into()));
        }
        Ok(versione)
    }
}

struct Pc {
    nome: &'static str,
    dati: Dati,
    memoria: Memoria,
    su_disco: Memoria,
    sostituiti: BTreeMap<String, String>,
    /// Modifiche dell'utente che arrivano fra lettura e salvataggio.
    in_mezzo: Vec<(String, Proprieta, Valore)>,
}

struct Disco<'a>(&'a mut Pc);

impl Locale for Disco<'_> {
    fn leggi(&mut self) -> Result<Dati, String> {
        Ok(self.0.dati.clone())
    }

    fn salva(
        &mut self,
        prima: &Dati,
        dopo: &Dati,
        profili: &BTreeMap<String, String>,
        memoria: &Memoria,
    ) -> Result<bool, String> {
        if let Some((percorso, p, v)) = self.0.in_mezzo.pop() {
            self.0.imposta(&percorso, p, v);
        }
        if self.0.dati != *prima {
            return Ok(false);
        }
        self.0.dati = dopo.clone();
        self.0.sostituiti.extend(profili.clone());
        // Come se passasse dal disco.
        self.0.su_disco = serde_json::from_str(&serde_json::to_string(memoria).unwrap()).unwrap();
        assert_eq!(self.0.su_disco, *memoria);
        Ok(true)
    }
}

impl Pc {
    fn nuovo(nome: &'static str) -> Self {
        Self {
            nome,
            dati: laboratorio(),
            memoria: Memoria::default(),
            su_disco: Memoria::default(),
            sostituiti: BTreeMap::new(),
            in_mezzo: Vec::new(),
        }
    }

    fn giro(
        &mut self,
        c: &Cloud,
        k: &Chiave,
        confermato: bool,
        scelte: &[(Conflitto, Scelta)],
    ) -> Result<Passaggio, ErroreGiro> {
        let g = Giro {
            deposito: c,
            chiave: k,
            dispositivo: self.nome,
            confermato,
            scelte,
            adesso: 500,
        };
        let mut memoria = self.memoria.clone();
        let r = g.esegui(&mut Disco(self), &mut memoria);
        self.memoria = memoria;
        r
    }

    fn sincronizza(&mut self, c: &Cloud, k: &Chiave) -> Resoconto {
        match self.giro(c, k, true, &[]).unwrap() {
            Passaggio::Fatto(r) => {
                assert_eq!(self.su_disco, self.memoria, "su disco resta l'ultima memoria");
                r
            }
            p => panic!("{p:?}"),
        }
    }

    fn imposta(&mut self, percorso: &str, proprieta: Proprieta, v: Valore) {
        let nodo = self.dati.albero.trova(percorso).unwrap().id.clone();
        let impostazione = Impostazione::Fissa(v);
        let m = Modifica::Imposta {
            nodo,
            proprieta,
            impostazione,
        };
        self.dati.albero.applica(&[m]).unwrap();
    }

    fn valore(&self, percorso: &str, p: Proprieta) -> Option<Valore> {
        let id = &self.dati.albero.trova(percorso).unwrap().id;
        self.dati.albero.risolvi(id, p).unwrap().valore
    }
}

fn coppia() -> (Pc, Pc, Cloud, Chiave) {
    let (c, k) = (Cloud::default(), Chiave::casuale().unwrap());
    let (mut w, mut f) = (Pc::nuovo("windows"), Pc::nuovo("fedora"));
    assert!(w.sincronizza(&c, &k).pubblicato);
    f.sincronizza(&c, &k);
    (w, f, c, k)
}

#[test]
fn la_prima_unione_chiede_conferma() {
    let (c, k) = (Cloud::default(), Chiave::casuale().unwrap());
    let (mut w, mut f) = (Pc::nuovo("windows"), Pc::nuovo("fedora"));
    // Il deposito e' vuoto: niente da confermare.
    assert!(matches!(w.giro(&c, &k, false, &[]), Ok(Passaggio::Fatto(_))));
    f.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    f.dati
        .impronte
        .insert("ssh:altro.example.invalid:22".into(), "SHA256:due".into());
    // Una password salvata nel vault aveva gia' dato un identificativo a questo profilo.
    let profilo = f.dati.profili.voci.get_mut("con-chiave").unwrap();
    profilo.id = "solo-fedora".into();
    let prima = f.dati.clone();
    let Ok(Passaggio::DaConfermare(n)) = f.giro(&c, &k, false, &[]) else {
        panic!()
    };
    assert_eq!((n.in_arrivo, n.in_partenza, n.diversi), (0, 1, 1), "{n:?}");
    assert!(n.uguali > 5);
    assert_eq!((&f.dati, &f.memoria), (&prima, &Memoria::default()));
    assert_eq!(*c.scritture.borrow(), 1);

    // I profili senza identificativo prendono quello gia' pubblicato, e il vault lo viene a sapere.
    let r = f.sincronizza(&c, &k);
    assert_eq!(r.da.as_deref(), Some("windows"));
    let ids = |p: &Pc| {
        p.dati
            .profili
            .voci
            .iter()
            .map(|(n, x)| (n.clone(), x.id.clone()))
            .collect::<Vec<_>>()
    };
    assert_eq!(ids(&f), ids(&w));
    let comune = &w.dati.profili.voci["con-chiave"].id;
    assert_eq!(f.sostituiti.get("solo-fedora"), Some(comune));
    assert!(matches!(f.giro(&c, &k, false, &[]), Ok(Passaggio::Fatto(_))));
}

#[test]
fn senza_modifiche_non_scrive() {
    let (mut w, mut f, c, k) = coppia();
    let n = *c.scritture.borrow();
    for p in [&mut w, &mut f] {
        let r = p.sincronizza(&c, &k);
        assert!(!r.ricevuto && !r.pubblicato, "{r:?}");
    }
    assert_eq!(*c.scritture.borrow(), n);
    w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    let r = w.sincronizza(&c, &k);
    assert!(!r.ricevuto && r.pubblicato);
    let r = f.sincronizza(&c, &k);
    assert!(r.ricevuto && !r.pubblicato);
    assert_eq!(f.valore(A, Proprieta::Porta), Some(Valore::Intero(2222)));
}

#[test]
fn un_altro_scrive_nel_mezzo() {
    let (mut w, mut f, c, k) = coppia();
    let c = std::rc::Rc::new(c);
    w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    f.imposta(B, Proprieta::Porta, Valore::Intero(2022));
    let codice = k.codice();
    let c2 = c.clone();
    let k2 = Chiave::da_codice(&codice).unwrap();
    let f = std::rc::Rc::new(RefCell::new(f));
    let f2 = f.clone();
    c.imprevisti.borrow_mut().push(Box::new(move || {
        f2.borrow_mut().sincronizza(&c2, &k2);
    }));
    let r = w.sincronizza(&c, &k);
    assert!(r.ricevuto && r.pubblicato && r.conflitti.is_empty(), "{r:?}");
    f.borrow_mut().sincronizza(&c, &k);
    for p in [&w, &*f.borrow()] {
        assert_eq!(p.valore(A, Proprieta::Porta), Some(Valore::Intero(2222)));
        assert_eq!(p.valore(B, Proprieta::Porta), Some(Valore::Intero(2022)));
    }
}

#[test]
fn l_utente_modifica_nel_mezzo() {
    let (mut w, mut f, c, k) = coppia();
    f.imposta(B, Proprieta::Porta, Valore::Intero(2022));
    f.sincronizza(&c, &k);
    // Tolte dal fondo: la prima arriva durante lo scaricamento, la seconda durante la pubblicazione.
    w.in_mezzo = vec![
        (A.into(), Proprieta::Colore, testo("verde")),
        (A.into(), Proprieta::Colore, testo("rosso")),
    ];
    let r = w.sincronizza(&c, &k);
    assert!(r.ricevuto && r.conflitti.is_empty());
    assert_eq!(w.valore(A, Proprieta::Colore), Some(testo("verde")));
    w.sincronizza(&c, &k);
    f.sincronizza(&c, &k);
    assert_eq!(f.valore(A, Proprieta::Colore), Some(testo("verde")));

    // Se cambia sempre si smette, senza aver scritto nulla.
    w.in_mezzo = (0..9)
        .map(|i| (A.into(), Proprieta::Porta, Valore::Intero(3000 + i)))
        .collect();
    assert_eq!(w.giro(&c, &k, true, &[]), Err(ErroreGiro::Conteso));
}

#[test]
fn risposta_persa_dopo_la_scrittura() {
    let (mut w, mut f, c, k) = coppia();
    w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    c.risposta_persa.replace(true);
    assert!(matches!(w.giro(&c, &k, true, &[]), Err(ErroreGiro::Deposito(_))));
    // Chiusa e riaperta: riparte da cio' che era sul disco.
    w.memoria = w.su_disco.clone();
    let r = w.sincronizza(&c, &k);
    assert!(r.conflitti.is_empty() && !r.ricevuto && !r.pubblicato, "{r:?}");
    f.sincronizza(&c, &k);
    assert_eq!(f.valore(A, Proprieta::Porta), Some(Valore::Intero(2222)));
}

#[test]
fn scelta_su_un_conflitto() {
    let (mut w, mut f, c, k) = coppia();
    w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    f.imposta(A, Proprieta::Porta, Valore::Intero(2022));
    w.sincronizza(&c, &k);
    let visto = f.sincronizza(&c, &k).conflitti;
    assert_eq!(visto.len(), 1);

    // Intanto l'altro valore cambia: la scelta fatta su quello vecchio non vale.
    w.imposta(A, Proprieta::Porta, Valore::Intero(2223));
    w.sincronizza(&c, &k);
    let scelte = [(visto[0].clone(), Scelta::Locale)];
    let Ok(Passaggio::Fatto(r)) = f.giro(&c, &k, true, &scelte) else {
        panic!()
    };
    assert_eq!(r.conflitti.len(), 1);
    assert_ne!(r.conflitti[0], visto[0]);

    let scelte = [(r.conflitti[0].clone(), Scelta::Locale)];
    let Ok(Passaggio::Fatto(r)) = f.giro(&c, &k, true, &scelte) else {
        panic!()
    };
    assert!(r.conflitti.is_empty() && r.pubblicato);
    assert!(w.sincronizza(&c, &k).conflitti.is_empty());
    assert_eq!(w.valore(A, Proprieta::Porta), Some(Valore::Intero(2022)));
}

#[test]
fn file_tolto_o_riportato_indietro() {
    let (mut w, mut f, c, k) = coppia();
    let vecchio = c.file.borrow().clone();
    w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    w.sincronizza(&c, &k);
    f.sincronizza(&c, &k);
    let prima = (f.dati.clone(), f.memoria.clone());
    let nuovo = c.file.replace(vecchio);
    let e = f.giro(&c, &k, true, &[]);
    assert!(
        matches!(e, Err(ErroreGiro::Dati(ErroreSincronia::Superato { .. }))),
        "{e:?}"
    );
    c.file.replace(None);
    assert_eq!(f.giro(&c, &k, true, &[]), Err(ErroreGiro::FileSparito));
    assert_eq!((&f.dati, &f.memoria), (&prima.0, &prima.1));

    c.file.replace(nuovo);
    let altra = Chiave::casuale().unwrap();
    let e = f.giro(&c, &altra, true, &[]);
    assert_eq!(e, Err(ErroreGiro::Dati(ErroreSincronia::NonApribile)));
}
