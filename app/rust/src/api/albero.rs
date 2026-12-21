//! API esposta a Flutter: import del laboratorio, albero risolto e modifiche con anteprima.
//! Sottile per scelta: tutta la logica sta in `osf-core`.

use anyhow::{Context, Result, anyhow, bail};
use flutter_rust_bridge::frb;
use osf_core::albero::Variazione;
use osf_core::import::{Esito, importa_cartella};
use osf_core::{Albero, Impostazione, Modifica, Origine, Proprieta, Protocollo, Risolto, Tipo, Valore};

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

/// Albero importato, tenuto lato Rust e manipolato da Flutter tramite handle opaco.
#[frb(opaque)]
pub struct Archivio {
    albero: Albero,
    rapporto: Vec<String>,
}

impl Archivio {
    /// Importa in sola lettura una cartella `Sessions` di Xshell 8.
    #[frb(sync)]
    pub fn importa(percorso: String) -> Result<Archivio> {
        let imp = importa_cartella(std::path::Path::new(&percorso))
            .map_err(|e| anyhow!("{e:?}"))
            .with_context(|| format!("import di {percorso}"))?;
        let rapporto = imp
            .rapporto
            .iter()
            .map(|r| match &r.esito {
                Esito::Importata => format!("importata: {}", r.file),
                Esito::Parziale(note) => format!("parziale: {} ({})", r.file, note.join("; ")),
                Esito::Esclusa(m) => format!("esclusa: {} ({m})", r.file),
            })
            .collect();
        Ok(Archivio { albero: imp.albero, rapporto })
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
    pub fn anteprima(&self, percorso: String, proprieta: String, valore: Option<String>) -> Result<Vec<String>> {
        let m = self.modifica(&percorso, &proprieta, valore)?;
        self.descrivi(&self.albero.anteprima(&[m])?)
    }

    /// Applica l'impostazione in un'unica transazione.
    #[frb(sync)]
    pub fn applica(&mut self, percorso: String, proprieta: String, valore: Option<String>) -> Result<Vec<String>> {
        let m = self.modifica(&percorso, &proprieta, valore)?;
        let prima = self.albero.clone();
        let v = self.albero.applica(&[m])?;
        // Le descrizioni usano i percorsi di prima, come l'anteprima.
        let corrente = std::mem::replace(&mut self.albero, prima);
        let testo = self.descrivi(&v);
        self.albero = corrente;
        testo
    }

    fn modifica(&self, percorso: &str, proprieta: &str, valore: Option<String>) -> Result<Modifica> {
        let nodo = self.albero.trova(percorso).with_context(|| format!("nodo {percorso} inesistente"))?;
        let p = match proprieta {
            "porta" => Proprieta::Porta,
            "profilo" => Proprieta::Profilo,
            "timeout" => Proprieta::Timeout,
            "gateway" => Proprieta::Gateway,
            altro => bail!("proprieta' sconosciuta: {altro}"),
        };
        let impostazione = match valore {
            None => Impostazione::Eredita,
            Some(v) if v.is_empty() => Impostazione::Disattiva,
            Some(v) => match p {
                Proprieta::Porta | Proprieta::Timeout => {
                    Impostazione::Fissa(Valore::Intero(v.trim().parse().with_context(|| format!("{v} non e' un numero"))?))
                }
                _ => Impostazione::Fissa(Valore::Testo(v)),
            },
        };
        Ok(Modifica::Imposta { nodo: nodo.id.clone(), proprieta: p, impostazione })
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
                        format!("{} spostato in {}", self.albero.percorso(nodo)?, self.albero.percorso(dopo)?)
                    }
                    Variazione::Valore { nodo, proprieta, prima, dopo } => format!(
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
