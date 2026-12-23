//! Passi dopo il login (R10) su una connessione aperta: collega il motore di `osf-accesso` alla
//! shell e ai segreti. Qui niente rete: chi lo usa scrive i byte e mostra lo stato restituiti.

use std::collections::HashMap;
use std::time::Duration;

use osf_accesso::{Azione, Motivo, Motore, Reazione};
use osf_core::passi::{ErrorePassi, Fonte, ListaPassi};
use osf_mcp::nascosti::Nascosti;
use osf_vault::Segreto;
use tokio::time::Instant;
use zeroize::Zeroizing;

use crate::api::terminale::{FasePassi, StatoPassi};

/// Legge un segreto dal vault: fonte e identificatore del passo. `None` se non si puo' usare.
pub type LeggiSegreto = Box<dyn Fn(Fonte, &str) -> Option<Segreto> + Send>;

/// Ultima riga di output tenuta per rieseguire la lista su un prompt gia' arrivato.
const RIGA_MASSIMA: usize = 4096;

/// Una lista da eseguire, con le risposte digitate per questa sola connessione.
pub struct Sequenza {
    pub lista: ListaPassi,
    pub risposte: HashMap<String, Segreto>,
    pub leggi: LeggiSegreto,
}

struct InCorso {
    motore: Motore,
    /// Copia per la striscia: il motore a sequenza ferma non dice piu' quali passi aveva.
    lista: ListaPassi,
    risposte: HashMap<String, Segreto>,
    leggi: LeggiSegreto,
}

/// Cosa fare dopo ogni evento, nell'ordine dei campi.
#[derive(Default)]
pub struct Effetti {
    /// Output da mostrare, con i segreti mascherati.
    pub visibile: Vec<u8>,
    /// Byte da scrivere nella shell. Possono contenere un segreto: non vanno registrati.
    pub da_scrivere: Vec<Zeroizing<Vec<u8>>>,
}

impl Effetti {
    /// Questi effetti seguiti da altri.
    pub fn poi(mut self, altri: Effetti) -> Effetti {
        self.visibile.extend(altri.visibile);
        self.da_scrivere.extend(altri.da_scrivere);
        self
    }
}

pub struct Esecuzione {
    /// I segreti inviati dai passi non devono arrivare a un agente AI (R17).
    nascosti: Nascosti,
    inizio: Instant,
    corso: Option<InCorso>,
    riga: Zeroizing<Vec<u8>>,
    trattenuto: Vec<u8>,
    /// Vero dal primo output della shell.
    arrivato: bool,
    stato: Option<StatoPassi>,
    /// Lo stato e' cambiato dall'ultima lettura con [`Esecuzione::novita`].
    cambiato: bool,
}

impl Esecuzione {
    pub fn nuova(nascosti: Nascosti) -> Self {
        Self {
            nascosti,
            inizio: Instant::now(),
            corso: None,
            riga: Zeroizing::new(Vec::with_capacity(RIGA_MASSIMA)),
            trattenuto: Vec::new(),
            arrivato: false,
            stato: None,
            cambiato: false,
        }
    }

    fn ora(&self) -> Duration {
        self.inizio.elapsed()
    }

    /// Fa partire la lista dal primo passo. Con una shell gia' ferma al prompt vale la riga attuale.
    pub fn avvia(&mut self, s: Sequenza) -> Result<(), ErrorePassi> {
        let ora = self.ora();
        let mut motore = Motore::nuovo(s.lista.clone(), ora)?;
        if let Some(c) = &mut self.corso {
            self.trattenuto.extend(c.motore.dimentica_segreti());
        }
        if self.arrivato {
            // Un ritorno a capo non mostra nulla ma dice al motore che la shell e' ferma.
            let riga: &[u8] = if self.riga.is_empty() {
                b"\r"
            } else {
                &self.riga
            };
            // Gia' mostrata: il motore deve solo conoscerla.
            let _ = motore.uscita(riga, ora);
        }
        self.corso = Some(InCorso {
            motore,
            lista: s.lista,
            risposte: s.risposte,
            leggi: s.leggi,
        });
        self.attesa();
        Ok(())
    }

    /// Output che la maschera della lista precedente teneva in sospeso: va mostrato per primo.
    pub fn trattenuto(&mut self) -> Vec<u8> {
        std::mem::take(&mut self.trattenuto)
    }

    pub fn in_corso(&self) -> bool {
        self.corso
            .as_ref()
            .is_some_and(|c| c.motore.passo().is_some())
    }

    pub fn uscita(&mut self, dati: &[u8]) -> Effetti {
        self.ricorda(dati);
        self.arrivato = true;
        let ora = self.ora();
        match &mut self.corso {
            None => Effetti {
                visibile: dati.to_vec(),
                ..Effetti::default()
            },
            Some(c) => {
                let r = c.motore.uscita(dati, ora);
                self.reagisci(r)
            }
        }
    }

    /// Quando richiamare [`Esecuzione::tempo`] se non succede altro.
    pub fn scadenza(&self) -> Option<Instant> {
        Some(self.inizio + self.corso.as_ref()?.motore.scadenza()?)
    }

    pub fn tempo(&mut self) -> Effetti {
        let ora = self.ora();
        match &mut self.corso {
            None => Effetti::default(),
            Some(c) => {
                let r = c.motore.tempo(ora);
                self.reagisci(r)
            }
        }
    }

    /// L'utente ha digitato o incollato: vero se i dati vanno inoltrati alla shell.
    pub fn tasto(&mut self, dati: &[u8]) -> (bool, Effetti) {
        let Some(c) = &mut self.corso else {
            return (true, Effetti::default());
        };
        let t = c.motore.tasto(dati == b"\r");
        (t.inoltra, self.compi(t.azioni))
    }

    /// Pulsante «Ferma».
    pub fn ferma(&mut self) -> Effetti {
        match &mut self.corso {
            None => Effetti::default(),
            Some(c) => {
                let azioni = c.motore.interrompi();
                self.compi(azioni)
            }
        }
    }

    pub fn chiusa(&mut self) -> Effetti {
        match self.corso.take() {
            None => Effetti::default(),
            Some(mut c) => {
                let r = c.motore.chiusa();
                self.corso = Some(c);
                let e = self.reagisci(r);
                // Con il motore se ne vanno anche le risposte digitate.
                self.corso = None;
                e
            }
        }
    }

    /// Stato da mostrare, se e' cambiato dall'ultima volta.
    pub fn novita(&mut self) -> Option<StatoPassi> {
        std::mem::take(&mut self.cambiato)
            .then(|| self.stato.clone())
            .flatten()
    }

    fn ricorda(&mut self, dati: &[u8]) {
        let nuovi = match dati.iter().rposition(|b| *b == b'\n') {
            Some(i) => {
                self.riga.clear();
                &dati[i + 1..]
            }
            None => dati,
        };
        // Una riga piu' lunga non e' un prompt: si riparte da qui, senza riallocare.
        if self.riga.len() + nuovi.len() > RIGA_MASSIMA {
            self.riga.clear();
        }
        self.riga
            .extend_from_slice(&nuovi[nuovi.len().saturating_sub(RIGA_MASSIMA)..]);
    }

    fn reagisci(&mut self, r: Reazione) -> Effetti {
        let mut e = self.compi(r.azioni);
        e.visibile = r.visibile;
        e
    }

    fn compi(&mut self, azioni: Vec<Azione>) -> Effetti {
        let mut e = Effetti::default();
        if azioni.is_empty() {
            return e;
        }
        let ora = self.ora();
        let mut coda: std::collections::VecDeque<_> = azioni.into();
        while let Some(a) = coda.pop_front() {
            let Some(c) = &mut self.corso else { break };
            match a {
                Azione::Invia(byte) => {
                    e.da_scrivere.push(Zeroizing::new(byte));
                    self.attesa();
                }
                Azione::ServeSegreto { id, fonte, .. } => {
                    // Quella digitata vale una volta sola, poi si azzera.
                    let valore = c.risposte.remove(&id).or_else(|| (c.leggi)(fonte, &id));
                    match valore {
                        Some(v) => {
                            self.nascosti.aggiungi(v.esponi());
                            if let Some((byte, altre)) = c.motore.segreto(v.esponi(), ora) {
                                if !byte.is_empty() {
                                    e.da_scrivere.push(byte);
                                }
                                coda.extend(altre);
                            }
                        }
                        None => coda.extend(c.motore.senza_segreto()),
                    }
                    self.attesa();
                }
                Azione::ChiediConferma { passo } => self.mostra(FasePassi::Conferma, passo),
                Azione::Finita => {
                    let ultimo = c.lista.passi.len() - 1;
                    self.mostra(FasePassi::Finita, ultimo);
                }
                Azione::Fermata { passo, motivo } => {
                    let fase = match motivo {
                        Motivo::Timeout => FasePassi::Timeout,
                        Motivo::Utente => FasePassi::FermatiDaUtente,
                        Motivo::SegretoNonDisponibile => FasePassi::SenzaRisposta,
                        Motivo::PromptCambiato => FasePassi::PromptCambiato,
                        Motivo::ConnessioneChiusa => FasePassi::ConnessioneChiusa,
                    };
                    self.mostra(fase, passo);
                }
            }
        }
        e
    }

    /// Mostra il passo in attesa, se la sequenza e' ancora in corso.
    fn attesa(&mut self) {
        let passo = self
            .corso
            .as_ref()
            .and_then(|c| c.motore.passo())
            .map(|p| p.0);
        if let Some(p) = passo {
            self.mostra(FasePassi::Attesa, p);
        }
    }

    fn mostra(&mut self, fase: FasePassi, passo: usize) {
        let Some(c) = &self.corso else { return };
        let p = &c.lista.passi[passo];
        self.stato = Some(StatoPassi {
            passo: passo as u32 + 1,
            totale: c.lista.passi.len() as u32,
            atteso: p.atteso().to_owned(),
            timeout: c.lista.timeout,
            fase,
        });
        self.cambiato = true;
    }
}

#[cfg(test)]
mod test {
    use osf_core::passi::{Invio, Passo};

    use super::*;

    fn passo(id: &str, attendi: &str, invia: Invio) -> Passo {
        Passo {
            id: id.into(),
            attendi: attendi.into(),
            invia,
            a_capo: true,
        }
    }

    fn segreto(conferma: bool) -> Invio {
        Invio::Segreto {
            fonte: Fonte::Passo,
            conferma,
        }
    }

    fn sequenza(
        passi: Vec<Passo>,
        digitate: &[(&str, &str)],
        vault: Option<&'static str>,
    ) -> Sequenza {
        Sequenza {
            lista: ListaPassi { passi, timeout: 10 },
            risposte: digitate
                .iter()
                .map(|(k, v)| ((*k).to_owned(), Segreto::new(*v)))
                .collect(),
            leggi: Box::new(move |_, _| vault.map(Segreto::new)),
        }
    }

    fn scritti(e: &Effetti) -> Vec<&[u8]> {
        e.da_scrivere.iter().map(|b| b.as_slice()).collect()
    }

    async fn dopo(e: &mut Esecuzione, ms: u64) -> Effetti {
        tokio::time::advance(Duration::from_millis(ms)).await;
        e.tempo()
    }

    #[tokio::test(start_paused = true)]
    async fn la_risposta_digitata_vince_e_vale_una_volta() {
        let mut e = Esecuzione::nuova(Nascosti::default());
        let passi = vec![
            passo("a", "", Invio::Testo("sudo -i".into())),
            passo("b", "password:", segreto(false)),
        ];
        e.avvia(sequenza(passi, &[("b", "MARCATO")], None)).unwrap();
        assert_eq!(e.uscita(b"lab$ ").visibile, b"lab$ ");
        assert_eq!(scritti(&dopo(&mut e, 500).await), [b"sudo -i\r"]);
        assert_eq!(e.novita().unwrap().passo, 2);
        assert!(e.novita().is_none());
        e.uscita(b"sudo -i\r\npassword: ");
        assert_eq!(scritti(&dopo(&mut e, 150).await), [b"MARCATO\r"]);
        assert!(matches!(e.novita().unwrap().fase, FasePassi::Finita));
        assert!(e.corso.as_ref().unwrap().risposte.is_empty());
        // Se il server la rimanda indietro resta mascherata.
        assert_eq!(e.uscita(b"MARCATO\r\n").visibile, "•••\r\n".as_bytes());
    }

    #[tokio::test(start_paused = true)]
    async fn conferma_poi_vault() {
        let mut e = Esecuzione::nuova(Nascosti::default());
        e.avvia(sequenza(
            vec![passo("a", "password:", segreto(true))],
            &[],
            Some("DALVAULT"),
        ))
        .unwrap();
        e.uscita(b"password: ");
        assert!(dopo(&mut e, 150).await.da_scrivere.is_empty());
        assert!(matches!(e.novita().unwrap().fase, FasePassi::Conferma));
        let (inoltra, effetti) = e.tasto(b"\r");
        assert!(!inoltra);
        assert_eq!(scritti(&effetti), [b"DALVAULT\r"]);
        assert!(e.tasto(b"\r").0);
    }

    #[tokio::test(start_paused = true)]
    async fn senza_segreto_o_con_un_tasto_si_ferma() {
        let lista = || vec![passo("a", "password:", segreto(false))];
        let mut e = Esecuzione::nuova(Nascosti::default());
        e.avvia(sequenza(lista(), &[], None)).unwrap();
        e.uscita(b"password: ");
        assert!(dopo(&mut e, 150).await.da_scrivere.is_empty());
        assert!(matches!(e.novita().unwrap().fase, FasePassi::SenzaRisposta));
        assert!(!e.in_corso());

        let mut e = Esecuzione::nuova(Nascosti::default());
        e.avvia(sequenza(lista(), &[], Some("X"))).unwrap();
        e.uscita(b"password: ");
        assert!(e.tasto(b"\x03").0);
        assert!(dopo(&mut e, 5000).await.da_scrivere.is_empty());
        assert!(matches!(
            e.novita().unwrap().fase,
            FasePassi::FermatiDaUtente
        ));
    }

    #[tokio::test(start_paused = true)]
    async fn riesecuzione_sul_prompt_gia_arrivato() {
        for prompt in [&b"benvenuto\r\nlab$ "[..], b"solo righe\r\n"] {
            let mut e = Esecuzione::nuova(Nascosti::default());
            e.uscita(prompt);
            tokio::time::advance(Duration::from_secs(60)).await;
            e.avvia(sequenza(
                vec![passo("a", "", Invio::Testo("id".into()))],
                &[],
                None,
            ))
            .unwrap();
            assert_eq!(scritti(&dopo(&mut e, 500).await), [b"id\r"]);
        }
    }
}
