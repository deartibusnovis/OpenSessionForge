//! Quick Commands (R07): insiemi di comandi accanto all'archivio. La logica sta in `osf-core`.

use anyhow::{anyhow, Context, Result};
use flutter_rust_bridge::frb;
use osf_core::comandi::{self, Comando, InsiemeModificato, Insiemi, InviaA};
use osf_core::import_comandi::{self, Proposta};
use osf_core::{Modifica, Proprieta};

use super::albero::{percorso_archivio, Archivio};

#[derive(Clone)]
pub struct ComandoRapido {
    pub nome: String,
    /// Anche su piu' righe, separate da `\n`.
    pub testo: String,
    /// "attiva", "gruppo", "colore" o "area".
    pub invia_a: String,
    /// Preme Invio dopo l'ultima riga.
    pub invio: bool,
    /// Chiede conferma ogni volta.
    pub conferma: bool,
}

pub struct InsiemeComandi {
    pub nome: String,
    pub comandi: Vec<ComandoRapido>,
    /// Percorsi delle cartelle e sessioni su cui e' impostato.
    pub impostato_su: Vec<String>,
    /// Sessioni che lo usano, anche ereditandolo.
    pub sessioni: u32,
}

/// Un insieme da salvare; `vecchio` e' il nome che aveva, `None` se e' nuovo.
pub struct InsiemeDaSalvare {
    pub vecchio: Option<String>,
    pub nome: String,
    pub comandi: Vec<ComandoRapido>,
}

/// Un insieme di Xshell da importare, senza i testi dei comandi.
pub struct InsiemeXshell {
    pub nome: String,
    pub comandi: Vec<String>,
    /// C'e' gia' uguale nell'app.
    pub presente: bool,
}

pub struct AnteprimaComandi {
    pub insiemi: Vec<InsiemeXshell>,
    /// Cartelle e sessioni a cui dare l'insieme, come «percorso → insieme».
    pub assegnazioni: Vec<String>,
    pub note: Vec<String>,
}

struct Import {
    prima: Insiemi,
    proposte: Vec<Proposta>,
    modifiche: Vec<Modifica>,
    note: Vec<String>,
}

fn file(archivio: Option<String>) -> Result<std::path::PathBuf> {
    Ok(comandi::percorso_accanto(&percorso_archivio(archivio)?))
}

fn leggi(c: ComandoRapido) -> Result<Comando> {
    Ok(Comando {
        nome: c.nome.trim().to_owned(),
        testo: c.testo.replace("\r\n", "\n"),
        invia_a: InviaA::da_nome(&c.invia_a)
            .with_context(|| format!("destinazione {} sconosciuta", c.invia_a))?,
        invio: c.invio,
        conferma: c.conferma,
    })
}

impl Archivio {
    /// Gli insiemi in ordine di nome, con chi li usa.
    #[frb(sync)]
    pub fn insiemi_comandi(&self, archivio: Option<String>) -> Result<Vec<InsiemeComandi>> {
        let insiemi = Insiemi::carica(&file(archivio)?).map_err(|e| anyhow!("{e}"))?;
        let mut usati = comandi::usati(&self.albero);
        let sessioni = comandi::sessioni(&self.albero);
        Ok(insiemi
            .voci
            .into_iter()
            .map(|(nome, comandi)| InsiemeComandi {
                impostato_su: usati.remove(&nome).unwrap_or_default(),
                sessioni: sessioni.get(&nome).copied().unwrap_or(0),
                comandi: comandi
                    .into_iter()
                    .map(|c| ComandoRapido {
                        nome: c.nome,
                        testo: c.testo,
                        invia_a: c.invia_a.nome().to_owned(),
                        invio: c.invio,
                        conferma: c.conferma,
                    })
                    .collect(),
                nome,
            })
            .collect())
    }

    /// Salva tutti gli insiemi: chi manca da `insiemi` si elimina, un nome cambiato si riporta nell'albero,
    /// che in quel caso si salva. Se qualcosa non va non cambia nulla.
    #[frb(sync)]
    pub fn salva_insiemi_comandi(
        &mut self,
        archivio: Option<String>,
        insiemi: Vec<InsiemeDaSalvare>,
    ) -> Result<()> {
        let file = file(archivio.clone())?;
        let prima = Insiemi::carica(&file).map_err(|e| anyhow!("{e}"))?;
        let nuovi = insiemi
            .into_iter()
            .map(|i| {
                Ok(InsiemeModificato {
                    vecchio: i.vecchio,
                    nome: i.nome,
                    comandi: i.comandi.into_iter().map(leggi).collect::<Result<_>>()?,
                })
            })
            .collect::<Result<Vec<_>>>()?;
        let (dopo, rinominati) = prima
            .modifica(nuovi, &self.albero)
            .map_err(|e| anyhow!("{e}"))?;
        dopo.salva(&file).map_err(|e| anyhow!("{e}"))?;
        let albero = self.albero.clone();
        if self
            .albero
            .sostituisci_testi(Proprieta::QuickCommands, &rinominati)
            > 0
        {
            if let Err(e) = self.salva_locale(archivio) {
                self.albero = albero;
                // Il file degli insiemi torna com'era: i nomi devono restare quelli dell'albero.
                prima.salva(&file).map_err(|e| anyhow!("{e}"))?;
                return Err(e);
            }
            // Annullare riporterebbe nell'albero il nome vecchio.
            self.annullabile = None;
        }
        Ok(())
    }

    /// Cosa porterebbe l'import da Xshell. `cartella`: quella delle sessioni; gli insiemi le stanno accanto.
    #[frb(sync)]
    pub fn anteprima_comandi_xshell(
        &self,
        archivio: Option<String>,
        cartella: String,
    ) -> Result<AnteprimaComandi> {
        let i = self.leggi_xshell(archivio, &cartella)?;
        let mut assegnazioni = i
            .modifiche
            .iter()
            .map(|m| match m {
                Modifica::Imposta {
                    nodo,
                    impostazione: osf_core::Impostazione::Fissa(osf_core::Valore::Testo(nome)),
                    ..
                } => Ok(format!(
                    "{} → {nome}",
                    self.albero.percorso(nodo).map_err(|e| anyhow!("{e}"))?
                )),
                _ => Err(anyhow!("assegnazione inattesa")),
            })
            .collect::<Result<Vec<_>>>()?;
        assegnazioni.sort();
        Ok(AnteprimaComandi {
            insiemi: i
                .proposte
                .into_iter()
                .map(|p| InsiemeXshell {
                    nome: p.nome,
                    comandi: p.comandi.into_iter().map(|c| c.nome).collect(),
                    presente: p.presente,
                })
                .collect(),
            assegnazioni,
            note: i.note,
        })
    }

    /// Copia gli insiemi e, con `assegna`, li imposta dove li usa Xshell. Se qualcosa non va non cambia nulla.
    #[frb(sync)]
    pub fn importa_comandi_xshell(
        &mut self,
        archivio: Option<String>,
        cartella: String,
        assegna: bool,
    ) -> Result<()> {
        let i = self.leggi_xshell(archivio.clone(), &cartella)?;
        let file = file(archivio.clone())?;
        let mut dopo = i.prima.clone();
        dopo.voci
            .extend(i.proposte.into_iter().map(|p| (p.nome, p.comandi)));
        dopo.salva(&file).map_err(|e| anyhow!("{e}"))?;
        if !assegna || i.modifiche.is_empty() {
            return Ok(());
        }
        let albero = self.albero.clone();
        let fatto = self
            .applica_modifiche("import dei Quick Commands".to_owned(), &i.modifiche)
            .and_then(|()| self.salva_locale(archivio));
        if let Err(e) = fatto {
            self.albero = albero;
            self.annullabile = None;
            i.prima.salva(&file).map_err(|e| anyhow!("{e}"))?;
            return Err(e);
        }
        Ok(())
    }

    fn leggi_xshell(&self, archivio: Option<String>, cartella: &str) -> Result<Import> {
        let radice = import_comandi::cartella_insiemi(std::path::Path::new(cartella))
            .with_context(|| {
                format!("Nessuna cartella «QuickButton Files» accanto a {cartella}")
            })?;
        let letti = import_comandi::leggi_cartella(&radice)?;
        let prima = Insiemi::carica(&file(archivio)?).map_err(|e| anyhow!("{e}"))?;
        let proposte = import_comandi::proponi(&prima, &letti.insiemi);
        let (modifiche, mancanti) = import_comandi::assegna(&self.albero, &proposte);
        let mut note = letti.note;
        if mancanti > 0 {
            note.push(format!(
                "{mancanti} {} a un insieme che non c'è tra quelli importati",
                if mancanti == 1 {
                    "sessione rimanda"
                } else {
                    "sessioni rimandano"
                }
            ));
        }
        Ok(Import {
            prima,
            proposte,
            modifiche,
            note,
        })
    }
}
