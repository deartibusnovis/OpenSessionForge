//! Una sincronizzazione completa: scarica, unisce, salva qui, pubblica. Se un altro dispositivo scrive nel
//! frattempo, o l'utente modifica qualcosa, ricomincia.

use std::collections::BTreeMap;
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::ErroreSincronia;
use crate::cassa::{self, Visto};
use crate::chiave::Chiave;
use crate::deposito::{Deposito, ErroreDeposito};
use crate::foto::{Dati, Foto};
use crate::unione::{Avviso, Base, Conflitto, Esito, Scelta, unisci};

const TENTATIVI: usize = 4;

/// Cio' che il dispositivo ricorda. Non contiene segreti, ma ha gli stessi dati dell'archivio: va salvato accanto.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Memoria {
    pub base: Base,
    pub visto: Option<Visto>,
}

/// I dati di questo dispositivo, letti e scritti da chi usa il motore.
pub trait Locale {
    fn leggi(&mut self) -> Result<Dati, String>;

    /// Salva tutto o niente. `false`, senza scrivere, se i dati non sono piu' quelli di `prima`: l'utente li ha
    /// cambiati durante lo scaricamento. `profili`: identificativi sostituiti, da seguire anche nel vault.
    fn salva(
        &mut self,
        prima: &Dati,
        dopo: &Dati,
        profili: &BTreeMap<String, String>,
        memoria: &Memoria,
    ) -> Result<bool, String>;
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErroreGiro {
    Deposito(ErroreDeposito),
    Dati(ErroreSincronia),
    /// Lettura o scrittura dei file di questo dispositivo.
    Locale(String),
    /// Il file c'era e qualcuno l'ha tolto dal repo. Per ripartire si azzera la [`Memoria`].
    FileSparito,
    /// Ogni volta qualcosa e' cambiato: si riprova al prossimo giro.
    Conteso,
}

impl fmt::Display for ErroreGiro {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Deposito(e) => e.fmt(f),
            Self::Dati(e) => e.fmt(f),
            Self::Locale(e) => f.write_str(e),
            Self::FileSparito => f.write_str("il file della sincronizzazione non è più nel repo"),
            Self::Conteso => f.write_str("i dati stanno cambiando: nuovo tentativo al prossimo giro"),
        }
    }
}

impl std::error::Error for ErroreGiro {}

impl From<ErroreDeposito> for ErroreGiro {
    fn from(e: ErroreDeposito) -> Self {
        Self::Deposito(e)
    }
}

impl From<ErroreSincronia> for ErroreGiro {
    fn from(e: ErroreSincronia) -> Self {
        Self::Dati(e)
    }
}

/// Cosa succederebbe, o e' successo, alla prima unione con dati gia' pubblicati.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Conteggio {
    pub uguali: usize,
    /// Presenti solo nel deposito.
    pub in_arrivo: usize,
    /// Presenti solo qui.
    pub in_partenza: usize,
    pub diversi: usize,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Resoconto {
    pub conflitti: Vec<Conflitto>,
    pub avvisi: Vec<Avviso>,
    /// Vero se i dati di questo dispositivo sono cambiati: l'interfaccia li rilegge.
    pub ricevuto: bool,
    pub pubblicato: bool,
    /// Chi ha scritto l'ultima versione scaricata.
    pub da: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Passaggio {
    Fatto(Resoconto),
    /// Prima unione: niente e' stato scritto, serve la conferma dell'utente.
    DaConfermare(Conteggio),
}

pub struct Giro<'a> {
    pub deposito: &'a dyn Deposito,
    pub chiave: &'a Chiave,
    /// Nome di questo dispositivo, mostrato agli altri.
    pub dispositivo: &'a str,
    /// L'utente ha gia' visto il conteggio della prima unione.
    pub confermato: bool,
    /// Conflitti risolti. Se intanto un valore e' cambiato la scelta non vale piu', e la domanda torna.
    pub scelte: &'a [(Conflitto, Scelta)],
    /// Secondi dal 1970.
    pub adesso: i64,
}

fn conta(locale: &Foto, remoto: &Foto) -> Conteggio {
    let mut c = Conteggio::default();
    for (k, campi) in locale.elementi() {
        match remoto.elemento(k) {
            None => c.in_partenza += 1,
            Some(r) if r == campi => c.uguali += 1,
            Some(_) => c.diversi += 1,
        }
    }
    c.in_arrivo = remoto.elementi().filter(|(k, _)| locale.elemento(k).is_none()).count();
    c
}

impl Giro<'_> {
    pub fn esegui(&self, locale: &mut dyn Locale, memoria: &mut Memoria) -> Result<Passaggio, ErroreGiro> {
        let mut resoconto = Resoconto::default();
        for _ in 0..TENTATIVI {
            let letto = self.deposito.leggi()?;
            let prima = locale.leggi().map_err(ErroreGiro::Locale)?;
            let mut dati = prima.clone();
            let Some(letto) = letto else {
                // Il file c'era e non c'e' piu': ripubblicare di nascosto annullerebbe una scelta dell'utente.
                if memoria.visto.is_some() {
                    return Err(ErroreGiro::FileSparito);
                }
                dati.identifica_profili(None)?;
                let foto = Foto::scatta(&dati)?;
                if !salva(locale, &prima, &dati, &BTreeMap::new(), memoria)? {
                    continue;
                }
                if self.pubblica(locale, &dati, foto, None, memoria)? {
                    resoconto.pubblicato = true;
                    return Ok(Passaggio::Fatto(resoconto));
                }
                continue;
            };
            let aperta = cassa::apri(self.chiave, &letto.file, memoria.visto.as_ref())?;
            let prima_volta = memoria.visto.is_none();
            let sostituiti = dati.identifica_profili(prima_volta.then_some(&aperta.foto))?;
            let foto = Foto::scatta(&dati)?;
            if prima_volta && !self.confermato {
                return Ok(Passaggio::DaConfermare(conta(&foto, &aperta.foto)));
            }
            let mut nuova = Memoria {
                base: memoria.base.clone(),
                visto: Some(aperta.visto),
            };
            let esito = unisci(&nuova.base, &foto, &aperta.foto)?;
            nuova.base = Base {
                foto: aperta.foto,
                aperti: esito.aperti.clone(),
            };
            let esito = self.applica_scelte(esito, &mut nuova.base)?;
            let dopo = esito.locale.sviluppa(&dati)?;
            if !salva(locale, &prima, &dopo, &sostituiti, &nuova)? {
                continue;
            }
            *memoria = nuova;
            resoconto.ricevuto |= dopo != prima;
            resoconto.da = Some(aperta.dispositivo);
            for a in esito.avvisi {
                if !resoconto.avvisi.contains(&a) {
                    resoconto.avvisi.push(a);
                }
            }
            resoconto.conflitti = esito.conflitti;
            if esito.remoto != memoria.base.foto {
                if !self.pubblica(locale, &dopo, esito.remoto, Some(&letto.versione), memoria)? {
                    continue;
                }
                resoconto.pubblicato = true;
            }
            return Ok(Passaggio::Fatto(resoconto));
        }
        Err(ErroreGiro::Conteso)
    }

    fn applica_scelte(&self, mut esito: Esito, base: &mut Base) -> Result<Esito, ErroreGiro> {
        for (visto, scelta) in self.scelte {
            if esito.conflitti.contains(visto)
                && let Some(mut nuovo) = esito.scegli(base, &visto.punto, *scelta, self.adesso)?
            {
                nuovo.avvisi.append(&mut esito.avvisi);
                base.aperti = nuovo.aperti.clone();
                esito = nuovo;
            }
        }
        Ok(esito)
    }

    /// `false` se un altro dispositivo ha scritto prima.
    fn pubblica(
        &self,
        locale: &mut dyn Locale,
        dati: &Dati,
        foto: Foto,
        sostituisce: Option<&str>,
        memoria: &mut Memoria,
    ) -> Result<bool, ErroreGiro> {
        let formati = foto.sviluppa(dati)?.formati();
        let (file, visto) = cassa::sigilla(self.chiave, &foto, formati, self.dispositivo, memoria.visto.as_ref())?;
        match self.deposito.scrivi(&file, sostituisce) {
            Ok(_) => {}
            Err(ErroreDeposito::Cambiato) => return Ok(false),
            Err(e) => return Err(e.into()),
        }
        memoria.base.foto = foto;
        memoria.visto = Some(visto);
        // Se intanto l'utente ha modificato qualcosa la memoria nuova si salva lo stesso, con i dati di adesso: le
        // sue modifiche si confrontano con cio' che e' appena stato pubblicato.
        for _ in 0..TENTATIVI {
            let adesso = locale.leggi().map_err(ErroreGiro::Locale)?;
            if salva(locale, &adesso, &adesso, &BTreeMap::new(), memoria)? {
                break;
            }
        }
        Ok(true)
    }
}

fn salva(
    locale: &mut dyn Locale,
    prima: &Dati,
    dopo: &Dati,
    profili: &BTreeMap<String, String>,
    memoria: &Memoria,
) -> Result<bool, ErroreGiro> {
    locale.salva(prima, dopo, profili, memoria).map_err(ErroreGiro::Locale)
}
