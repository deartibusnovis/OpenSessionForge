//! API esposta a Flutter: import del laboratorio, albero risolto e modifiche con anteprima.
//! Sottile per scelta: tutta la logica sta in `osf-core`.

use anyhow::{anyhow, bail, Context, Result};
use flutter_rust_bridge::frb;
use osf_core::albero::{host_completo, Variazione};
use osf_core::import::{importa_cartella, Esito};
use osf_core::{archivio, impronte};
use osf_core::{
    Albero, Impostazione, Modifica, Origine, Proprieta, Protocollo, Risolto, Tipo, Valore,
};

/// Una proprieta' risolta, pronta da mostrare.
pub struct ValoreRisolto {
    pub nome: String,
    /// `None` se disattivata o non applicabile.
    pub valore: Option<String>,
    /// Percorso del nodo da cui arriva, "predefinito" o "non applicabile".
    pub origine: String,
    /// Vero se fissata sul nodo stesso.
    pub locale: bool,
}

pub struct VoceAlbero {
    pub percorso: String,
    pub nome: String,
    pub livello: u32,
    pub cartella: bool,
    pub protocollo: String,
    pub proprieta: Vec<ValoreRisolto>,
}

/// Conteggi del rapporto di importazione (R01).
pub struct ConteggiImport {
    pub importate: u32,
    pub parziali: u32,
    pub escluse: u32,
}

/// Albero importato, tenuto lato Rust e manipolato da Flutter tramite handle opaco.
#[frb(opaque)]
pub struct Archivio {
    albero: Albero,
    rapporto: Vec<String>,
    conteggi: (u32, u32, u32),
    sorgente: String,
}

fn percorso_archivio(percorso: Option<String>) -> Result<std::path::PathBuf> {
    match percorso.filter(|p| !p.is_empty()) {
        Some(p) => Ok(p.into()),
        None => {
            archivio::percorso_predefinito().context("cartella dei dati dell'utente non trovata")
        }
    }
}

/// Percorso dell'archivio locale che verra' usato (`None` = predefinito).
#[frb(sync)]
pub fn percorso_archivio_locale(percorso: Option<String>) -> Result<String> {
    Ok(percorso_archivio(percorso)?.to_string_lossy().into_owned())
}

/// Dati per aprire una sessione dall'albero (valori ereditati compresi).
pub struct DatiConnessione {
    pub nome: String,
    /// "SSH", "RDP" o altro.
    pub protocollo: String,
    pub host: String,
    pub porta: u16,
    /// Utente della sessione Xshell; vuoto se arriva da un profilo di autenticazione.
    pub utente: String,
    /// Metodo suggerito: "password", "chiave" o "interattiva".
    pub metodo: String,
}

fn file_impronte(archivio: Option<String>) -> Result<std::path::PathBuf> {
    Ok(impronte::percorso_accanto(&percorso_archivio(archivio)?))
}

/// Impronta gia' confermata per `tipo` ("ssh" o "rdp"), host e porta.
#[frb(sync)]
pub fn impronta_nota(
    archivio: Option<String>,
    tipo: String,
    host: String,
    porta: u16,
) -> Result<Option<String>> {
    Ok(impronte::nota(
        &file_impronte(archivio)?,
        &tipo,
        &host,
        porta,
    )?)
}

/// Registra un'impronta confermata dall'utente.
#[frb(sync)]
pub fn ricorda_impronta(
    archivio: Option<String>,
    tipo: String,
    host: String,
    porta: u16,
    impronta: String,
) -> Result<()> {
    Ok(impronte::registra(
        &file_impronte(archivio)?,
        &tipo,
        &host,
        porta,
        &impronta,
    )?)
}

/// Cartella Sessions di Xshell 8 nei Documenti dell'utente, se esiste.
#[frb(sync)]
pub fn cartella_xshell_predefinita() -> Option<String> {
    let casa = std::env::var_os("USERPROFILE").or_else(|| std::env::var_os("HOME"))?;
    let c = ["Documents", "NetSarang Computer", "8", "Xshell", "Sessions"]
        .iter()
        .fold(std::path::PathBuf::from(&casa), |p, parte| p.join(parte));
    c.is_dir().then(|| c.to_string_lossy().into_owned())
}

impl Archivio {
    /// Importa in sola lettura una cartella `Sessions` di Xshell 8.
    #[frb(sync)]
    pub fn importa(percorso: String) -> Result<Archivio> {
        let imp = importa_cartella(std::path::Path::new(&percorso))
            .map_err(|e| anyhow!("{e:?}"))
            .with_context(|| format!("import di {percorso}"))?;
        let mut conteggi = (0, 0, 0);
        for r in &imp.rapporto {
            match r.esito {
                Esito::Importata => conteggi.0 += 1,
                Esito::Parziale(_) => conteggi.1 += 1,
                Esito::Esclusa(_) => conteggi.2 += 1,
            }
        }
        let rapporto = imp
            .rapporto
            .iter()
            .map(|r| match &r.esito {
                Esito::Importata => format!("importata: {}", r.file),
                Esito::Parziale(note) => format!("parziale: {} ({})", r.file, note.join("; ")),
                Esito::Esclusa(m) => format!("esclusa: {} ({m})", r.file),
            })
            .collect();
        Ok(Archivio {
            albero: imp.albero,
            rapporto,
            conteggi,
            sorgente: percorso,
        })
    }

    /// Carica l'archivio locale; `None` se non esiste ancora.
    #[frb(sync)]
    pub fn carica_locale(percorso: Option<String>) -> Result<Option<Archivio>> {
        let p = percorso_archivio(percorso)?;
        if !p.exists() {
            return Ok(None);
        }
        let a = archivio::carica(&p).map_err(|e| anyhow!("{e}"))?;
        Ok(Some(Archivio {
            albero: a.albero,
            rapporto: Vec::new(),
            conteggi: (0, 0, 0),
            sorgente: a.sorgente,
        }))
    }

    /// Salva l'albero nell'archivio locale, senza segreti; restituisce il percorso.
    #[frb(sync)]
    pub fn salva_locale(&self, percorso: Option<String>) -> Result<String> {
        let p = percorso_archivio(percorso)?;
        archivio::salva(&p, &self.albero, &self.sorgente).map_err(|e| anyhow!("{e}"))?;
        Ok(p.to_string_lossy().into_owned())
    }

    #[frb(sync)]
    pub fn sorgente(&self) -> String {
        self.sorgente.clone()
    }

    #[frb(sync)]
    pub fn conteggi(&self) -> ConteggiImport {
        ConteggiImport {
            importate: self.conteggi.0,
            parziali: self.conteggi.1,
            escluse: self.conteggi.2,
        }
    }

    /// Host, porta risolta, utente e metodo di una sessione.
    #[frb(sync)]
    pub fn connessione(&self, percorso: String) -> Result<DatiConnessione> {
        let n = self
            .albero
            .trova(&percorso)
            .with_context(|| format!("sessione {percorso} inesistente"))?;
        let protocollo = match &n.tipo {
            Tipo::Cartella => bail!("{percorso} e' una cartella"),
            Tipo::Sessione(Protocollo::Ssh) => "SSH".to_owned(),
            Tipo::Sessione(Protocollo::Rdp) => "RDP".to_owned(),
            Tipo::Sessione(Protocollo::Altro(a)) => a.clone(),
        };
        let valore = |sezione: &str, chiave: &str| {
            n.originale
                .iter()
                .filter(|s| s.nome == sezione)
                .flat_map(|s| &s.chiavi)
                .find(|(k, _)| k == chiave)
                .map(|(_, v)| v.trim().to_owned())
                .unwrap_or_default()
        };
        let porta = match self.albero.risolvi(&n.id, Proprieta::Porta)?.valore {
            Some(Valore::Intero(p)) => u16::try_from(p).context("porta fuori intervallo")?,
            _ => {
                if protocollo == "RDP" {
                    3389
                } else {
                    22
                }
            }
        };
        let metodo = match valore("CONNECTION:AUTHENTICATION", "Method").as_str() {
            "1" => "chiave",
            "2" => "interattiva",
            _ => "password",
        };
        let suffisso = match self.albero.risolvi(&n.id, Proprieta::SuffissoDns)?.valore {
            Some(Valore::Testo(s)) => Some(s),
            _ => None,
        };
        Ok(DatiConnessione {
            nome: n.nome.clone(),
            host: host_completo(&valore("CONNECTION", "Host"), suffisso.as_deref()),
            porta,
            utente: valore("CONNECTION:AUTHENTICATION", "UserName"),
            metodo: metodo.to_owned(),
            protocollo,
        })
    }

    /// Numero di sessioni (non cartelle) nell'albero.
    #[frb(sync)]
    pub fn sessioni(&self) -> u32 {
        self.albero
            .nodi()
            .filter(|n| n.tipo != Tipo::Cartella)
            .count() as u32
    }

    #[frb(sync)]
    pub fn rapporto(&self) -> Vec<String> {
        self.rapporto.clone()
    }

    /// Nodi in ordine di percorso, con le proprieta' risolte.
    #[frb(sync)]
    pub fn voci(&self) -> Result<Vec<VoceAlbero>> {
        let mut out = Vec::new();
        for n in self.albero.nodi() {
            let percorso = self.albero.percorso(&n.id)?;
            let mut proprieta = Vec::new();
            for p in Proprieta::TUTTE {
                let r = self.albero.risolvi(&n.id, p)?;
                proprieta.push(ValoreRisolto {
                    nome: nome_proprieta(p).into(),
                    valore: r.valore.as_ref().map(testo),
                    origine: self.origine(&r)?,
                    locale: r.origine == Origine::Nodo(n.id.clone()),
                });
            }
            out.push(VoceAlbero {
                livello: percorso.matches('/').count() as u32,
                percorso,
                nome: n.nome.clone(),
                cartella: n.tipo == Tipo::Cartella,
                protocollo: match &n.tipo {
                    Tipo::Cartella => String::new(),
                    Tipo::Sessione(Protocollo::Ssh) => "SSH".into(),
                    Tipo::Sessione(Protocollo::Rdp) => "RDP".into(),
                    Tipo::Sessione(Protocollo::Altro(a)) => a.clone(),
                },
                proprieta,
            });
        }
        out.sort_by(|a, b| a.percorso.cmp(&b.percorso));
        Ok(out)
    }

    /// Variazioni che produrrebbe l'impostazione, senza applicarla.
    /// `valore`: `None` = eredita, `Some("")` = disattiva, altrimenti il valore.
    #[frb(sync)]
    pub fn anteprima(
        &self,
        percorso: String,
        proprieta: String,
        valore: Option<String>,
    ) -> Result<Vec<String>> {
        let m = self.modifica(&percorso, &proprieta, valore)?;
        self.descrivi(&self.albero.anteprima(&[m])?)
    }

    /// Applica l'impostazione in un'unica transazione.
    #[frb(sync)]
    pub fn applica(
        &mut self,
        percorso: String,
        proprieta: String,
        valore: Option<String>,
    ) -> Result<Vec<String>> {
        let m = self.modifica(&percorso, &proprieta, valore)?;
        let prima = self.albero.clone();
        let v = self.albero.applica(&[m])?;
        // Le descrizioni usano i percorsi di prima, come l'anteprima.
        let corrente = std::mem::replace(&mut self.albero, prima);
        let testo = self.descrivi(&v);
        self.albero = corrente;
        testo
    }

    fn modifica(
        &self,
        percorso: &str,
        proprieta: &str,
        valore: Option<String>,
    ) -> Result<Modifica> {
        let nodo = self
            .albero
            .trova(percorso)
            .with_context(|| format!("nodo {percorso} inesistente"))?;
        let p = match proprieta {
            "porta" => Proprieta::Porta,
            "profilo" => Proprieta::Profilo,
            "timeout" => Proprieta::Timeout,
            "gateway" => Proprieta::Gateway,
            "suffisso DNS" => Proprieta::SuffissoDns,
            altro => bail!("proprieta' sconosciuta: {altro}"),
        };
        let impostazione = match valore {
            None => Impostazione::Eredita,
            Some(v) if v.is_empty() => Impostazione::Disattiva,
            Some(v) => match p {
                Proprieta::Porta | Proprieta::Timeout => Impostazione::Fissa(Valore::Intero(
                    v.trim()
                        .parse()
                        .with_context(|| format!("{v} non e' un numero"))?,
                )),
                _ => Impostazione::Fissa(Valore::Testo(v)),
            },
        };
        Ok(Modifica::Imposta {
            nodo: nodo.id.clone(),
            proprieta: p,
            impostazione,
        })
    }

    fn origine(&self, r: &Risolto) -> Result<String> {
        Ok(match &r.origine {
            Origine::Nodo(id) => self.albero.percorso(id)?,
            Origine::Predefinito => "predefinito".into(),
            Origine::NonApplicabile => "non applicabile".into(),
        })
    }

    fn descrivi(&self, variazioni: &[Variazione]) -> Result<Vec<String>> {
        let mostra = |v: &Option<Valore>| v.as_ref().map_or("—".to_string(), testo);
        variazioni
            .iter()
            .map(|v| {
                Ok(match v {
                    Variazione::Identita { prima, dopo, .. } => format!("{prima} → {dopo}"),
                    Variazione::Destinazione { nodo, dopo, .. } => {
                        format!(
                            "{} spostato in {}",
                            self.albero.percorso(nodo)?,
                            self.albero.percorso(dopo)?
                        )
                    }
                    Variazione::Valore {
                        nodo,
                        proprieta,
                        prima,
                        dopo,
                    } => format!(
                        "{}: {} {} → {} (da {})",
                        self.albero.percorso(nodo)?,
                        nome_proprieta(*proprieta),
                        mostra(&prima.valore),
                        mostra(&dopo.valore),
                        self.origine(dopo)?,
                    ),
                })
            })
            .collect()
    }
}

fn nome_proprieta(p: Proprieta) -> &'static str {
    match p {
        Proprieta::Porta => "porta",
        Proprieta::Profilo => "profilo",
        Proprieta::Timeout => "timeout",
        Proprieta::Gateway => "gateway",
        Proprieta::SuffissoDns => "suffisso DNS",
    }
}

fn testo(v: &Valore) -> String {
    match v {
        Valore::Intero(n) => n.to_string(),
        Valore::Testo(t) => t.clone(),
    }
}

/// Inizializzazione chiamata da `RustLib.init()`: log e gestione dei panic.
#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}
