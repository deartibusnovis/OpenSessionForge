//! Sincronizzazioni complete, con dati che cambiano nel mezzo.

mod comune;

use std::cell::RefCell;
use std::collections::BTreeMap;

use comune::{A, B, laboratorio, testo};
use osf_core::{Impostazione, Modifica, Proprieta, Valore};
use osf_sincronia::ErroreSincronia;
use osf_sincronia::cassa;
use osf_sincronia::chiave::Chiave;
use osf_sincronia::deposito::{Deposito, ErroreDeposito, Letto};
use osf_sincronia::foto::{Collegamenti, Collegamento, Dati, Foto};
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
    /// I collegamenti che ci sono anche a vault chiuso.
    vault: Collegamenti,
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
        if let Some(c) = &dopo.collegamenti {
            self.0.vault = c.clone();
        }
        self.0.sostituiti.extend(profili.clone());
        // Come se passasse dal disco.
        let k = Chiave::casuale().unwrap();
        self.0.su_disco = cassa::apri_memoria(&k, &cassa::sigilla_memoria(&k, memoria).unwrap()).unwrap();
        assert_eq!(self.0.su_disco, *memoria);
        Ok(true)
    }
}

impl Pc {
    fn nuovo(nome: &'static str) -> Self {
        Self {
            nome,
            dati: laboratorio(),
            vault: Collegamenti::default(),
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

    fn apri(&mut self) {
        self.dati.collegamenti = Some(self.vault.clone());
    }

    fn chiudi(&mut self) {
        self.dati.collegamenti = None;
    }

    /// Con `None` toglie il collegamento. A vault aperto.
    fn collega(&mut self, di: &str, voce: Option<&str>) {
        self.vault.occupati.remove(di);
        match voce {
            Some(v) => self.vault.voci.insert(di.into(), collegamento(v, "Server lab")),
            None => self.vault.voci.remove(di),
        };
        self.apri();
    }

    fn password(&mut self, di: &str) {
        self.vault.voci.remove(di);
        self.vault.occupati.insert(di.into());
        self.apri();
    }

    fn voce(&self, di: &str) -> Option<&str> {
        self.vault.voci.get(di).map(|c| c.voce.as_str())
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

fn collegamento(voce: &str, titolo: &str) -> Collegamento {
    Collegamento {
        fornitore: "dashlane".into(),
        voce: voce.into(),
        titolo: titolo.into(),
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

const S: &str = "sessione:s1";
const P: &str = "profilo:p1";

#[test]
fn collegamenti_a_vault_aperto() {
    let (mut w, mut f, c, k) = coppia();
    w.collega(S, Some("v1"));
    f.apri();
    assert!(w.sincronizza(&c, &k).pubblicato);
    assert!(f.sincronizza(&c, &k).ricevuto);
    assert_eq!(f.voce(S), Some("v1"));
    f.collega(S, Some("v2"));
    f.sincronizza(&c, &k);
    w.sincronizza(&c, &k);
    assert_eq!(w.voce(S), Some("v2"));
    w.collega(S, None);
    w.sincronizza(&c, &k);
    f.sincronizza(&c, &k);
    assert_eq!(f.voce(S), None);
}

#[test]
fn collegamenti_a_vault_chiuso() {
    let (mut w, mut f, c, k) = coppia();
    w.collega(S, Some("v1"));
    w.collega(P, Some("p"));
    w.sincronizza(&c, &k);
    // Chiuso: non riceve, non toglie, e non impedisce al resto di passare.
    f.imposta(B, Proprieta::Porta, Valore::Intero(2022));
    let r = f.sincronizza(&c, &k);
    assert!(r.pubblicato && r.conflitti.is_empty());
    assert!(!f.sincronizza(&c, &k).pubblicato, "niente di nuovo");
    assert_eq!(f.voce(S), None);
    w.sincronizza(&c, &k);
    assert_eq!((w.voce(S), w.voce(P)), (Some("v1"), Some("p")));
    // Aperto: arrivano.
    f.apri();
    let r = f.sincronizza(&c, &k);
    assert!(r.ricevuto && !r.pubblicato && r.conflitti.is_empty());
    assert_eq!((f.voce(S), f.voce(P)), (Some("v1"), Some("p")));
    // Tolto da qui, e intanto l'altro chiude il vault e sincronizza due volte.
    f.collega(S, None);
    f.sincronizza(&c, &k);
    w.chiudi();
    w.sincronizza(&c, &k);
    w.sincronizza(&c, &k);
    assert_eq!(w.voce(S), Some("v1"));
    w.apri();
    assert!(!w.sincronizza(&c, &k).pubblicato);
    assert_eq!((w.voce(S), w.voce(P)), (None, Some("p")));
}

#[test]
fn una_password_salvata_qui_non_si_tocca() {
    let (mut w, mut f, c, k) = coppia();
    w.collega(S, Some("v1"));
    f.password(S);
    w.sincronizza(&c, &k);
    f.sincronizza(&c, &k);
    assert_eq!(f.voce(S), None);
    assert!(f.vault.occupati.contains(S));
    // Chi sostituisce il collegamento con una password non lo toglie all'altro.
    f.collega(S, None);
    f.sincronizza(&c, &k);
    assert_eq!(f.voce(S), Some("v1"));
    f.password(S);
    assert!(!f.sincronizza(&c, &k).pubblicato);
    w.sincronizza(&c, &k);
    assert_eq!(w.voce(S), Some("v1"));
}

#[test]
fn collegamenti_diversi() {
    let (mut w, mut f, c, k) = coppia();
    w.collega(S, Some("v1"));
    w.collega(P, Some("p"));
    f.collega(S, Some("v2"));
    // Stessa voce, titolo letto in un altro momento: non e' un conflitto.
    f.vault.voci.insert(P.into(), collegamento("p", ""));
    f.apri();
    w.sincronizza(&c, &k);
    let r = f.sincronizza(&c, &k);
    assert_eq!(r.conflitti.len(), 1, "{r:?}");
    assert_eq!(f.vault.voci[P].titolo, "Server lab");
    // Il conflitto resta aperto anche se nel frattempo il vault si chiude.
    f.chiudi();
    f.sincronizza(&c, &k);
    f.apri();
    assert_eq!(f.sincronizza(&c, &k).conflitti, r.conflitti);
    let scelte = [(r.conflitti[0].clone(), Scelta::Locale)];
    f.giro(&c, &k, true, &scelte).unwrap();
    w.sincronizza(&c, &k);
    assert_eq!((w.voce(S), f.voce(S)), (Some("v2"), Some("v2")));
}

#[test]
fn collegamenti_e_app_vecchie() {
    let (mut w, _, c, k) = coppia();
    let formati = |c: &Cloud| {
        cassa::apri(&k, &c.file.borrow().as_ref().unwrap().file, None)
            .unwrap()
            .formati
    };
    let prima = formati(&c);
    assert_eq!(prima.collegamenti, 0);
    w.collega(S, Some("v1"));
    w.sincronizza(&c, &k);
    // Per loro il formato dell'archivio e' troppo recente.
    assert_eq!(formati(&c).archivio, prima.archivio + 1000);
    w.collega(S, None);
    w.sincronizza(&c, &k);
    assert_eq!(formati(&c), prima);
}

/// Vault che si aprono e chiudono a caso: alla fine, con tutti aperti, i dispositivi hanno gli stessi collegamenti.
#[test]
fn collegamenti_a_caso() {
    let mut seme = 7u64;
    let mut caso = |n: u64| {
        seme = seme.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seme >> 33) % n
    };
    let (mut w, mut f, c, k) = coppia();
    for giro in 0..60 {
        for _ in 0..6 {
            let pc = if caso(2) == 0 { &mut w } else { &mut f };
            let di = [S, P, "sessione:s2"][caso(3) as usize];
            match caso(5) {
                0 => pc.chiudi(),
                1 => pc.apri(),
                2 => pc.collega(di, None),
                3 => pc.collega(di, Some(["v1", "v2", "v3"][caso(3) as usize])),
                _ => {
                    pc.sincronizza(&c, &k);
                }
            }
        }
        for _ in 0..2 {
            for pc in [&mut w, &mut f] {
                pc.apri();
                let r = pc.sincronizza(&c, &k);
                let scelte: Vec<_> = r.conflitti.into_iter().map(|c| (c, Scelta::Remoto)).collect();
                pc.giro(&c, &k, true, &scelte).unwrap();
            }
        }
        assert_eq!(w.vault, f.vault, "giro {giro}");
        assert_eq!(Foto::scatta(&w.dati).unwrap(), w.memoria.base.foto);
    }
}

#[test]
fn chiave_nuova() {
    let (mut w, mut f, c, k) = coppia();
    let nuova = Chiave::casuale().unwrap();
    f.imposta(B, Proprieta::Porta, Valore::Intero(2022));
    f.sincronizza(&c, &k);
    w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    fn giro<'a>(c: &'a Cloud, k: &'a Chiave) -> Giro<'a> {
        Giro {
            deposito: c,
            chiave: k,
            dispositivo: "windows",
            confermato: true,
            scelte: &[],
            adesso: 500,
        }
    }
    // La risposta si perde: rifarlo con la stessa chiave va a buon fine senza riscrivere.
    c.risposta_persa.replace(true);
    assert!(giro(&c, &k).cambia_chiave(&nuova, &mut w.memoria).is_err());
    let n = *c.scritture.borrow();
    giro(&c, &k).cambia_chiave(&nuova, &mut w.memoria).unwrap();
    assert_eq!(*c.scritture.borrow(), n);
    // Una terza chiave non apre niente.
    let e = giro(&c, &k).cambia_chiave(&Chiave::casuale().unwrap(), &mut w.memoria);
    assert_eq!(e, Err(ErroreGiro::Dati(ErroreSincronia::NonApribile)));

    let r = w.sincronizza(&c, &nuova);
    assert!(r.ricevuto && r.pubblicato && r.conflitti.is_empty(), "{r:?}");
    let e = f.giro(&c, &k, true, &[]);
    assert_eq!(e, Err(ErroreGiro::Dati(ErroreSincronia::NonApribile)));
    assert!(f.sincronizza(&c, &nuova).conflitti.is_empty());
    for p in [&w, &f] {
        assert_eq!(p.valore(A, Proprieta::Porta), Some(Valore::Intero(2222)));
        assert_eq!(p.valore(B, Proprieta::Porta), Some(Valore::Intero(2022)));
    }
}

#[test]
fn ripartire_da_qui() {
    let (mut w, mut f, c, k) = coppia();
    let vecchio = c.file.borrow().clone();
    w.collega(S, Some("v1"));
    w.imposta(A, Proprieta::Porta, Valore::Intero(2222));
    w.sincronizza(&c, &k);
    f.apri();
    f.sincronizza(&c, &k);
    let riparti = |p: &mut Pc| {
        let mut m = p.memoria.clone();
        let g = Giro {
            deposito: &c,
            chiave: &k,
            dispositivo: p.nome,
            confermato: true,
            scelte: &[],
            adesso: 500,
        };
        let r = g.riparti(&mut Disco(p), &mut m);
        p.memoria = m;
        r
    };
    // Il file va bene: non scrive.
    let n = *c.scritture.borrow();
    riparti(&mut w).unwrap();
    assert_eq!(*c.scritture.borrow(), n);
    for indietro in [None, vecchio] {
        c.file.replace(indietro);
        assert!(w.giro(&c, &k, true, &[]).is_err());
        // Con il vault chiuso i collegamenti gia' pubblicati restano.
        w.chiudi();
        riparti(&mut w).unwrap();
        for p in [&mut w, &mut f] {
            p.apri();
            let r = p.sincronizza(&c, &k);
            assert!(!r.pubblicato && !r.ricevuto && r.conflitti.is_empty(), "{r:?}");
            assert_eq!(p.voce(S), Some("v1"));
            assert_eq!(p.valore(A, Proprieta::Porta), Some(Valore::Intero(2222)));
        }
    }
}
