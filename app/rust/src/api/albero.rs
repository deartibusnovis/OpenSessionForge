//! API esposta a Flutter: import del laboratorio, albero risolto e modifiche con anteprima.
//! Sottile per scelta: tutta la logica sta in `osf-core`.

use anyhow::{anyhow, bail, Context, Result};
use flutter_rust_bridge::frb;
use osf_core::albero::{host_completo, Portata, Variazione};
use osf_core::import::{importa_cartella, Esito};
use osf_core::profili::{self, Metodo, Profili, Profilo};
use osf_core::{archivio, chiavi, impronte, unione};
use osf_core::{
    Albero, Impostazione, Modifica, Nodo, Origine, Proprieta, Protocollo, Risolto, Tipo, Valore,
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

/// Sessioni nella cartella letta rispetto a quelle dell'archivio.
pub struct ConfrontoImport {
    pub nuove: Vec<String>,
    pub presenti: u32,
    pub assenti: Vec<String>,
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
    pub(super) albero: Albero,
    rapporto: Vec<String>,
    conteggi: (u32, u32, u32),
    sorgente: String,
    /// Ultima modifica annullabile: descrizione e modifiche inverse. Solo in memoria.
    pub(super) annullabile: Option<(String, Vec<Modifica>)>,
}

/// Elementi sotto una cartella con un valore proprio, per ogni portata della propagazione.
pub struct ConteggiPropagazione {
    pub sottocartelle: u32,
    pub sessioni: u32,
    pub ramo: u32,
}

pub(crate) fn percorso_archivio(percorso: Option<String>) -> Result<std::path::PathBuf> {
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
    /// Utente: dal profilo di autenticazione se definito, altrimenti dalla sessione Xshell.
    pub utente: String,
    /// Metodo suggerito: "password", "chiave" o "interattiva".
    pub metodo: String,
    /// File della chiave privata suggerito dal profilo (vuoto se nessuno).
    pub chiave: String,
    /// Nome del profilo di autenticazione risolto (vuoto se nessuno).
    pub profilo: String,
    /// Cosa manca al profilo per questa sessione (vuoto se completo o assente).
    pub profilo_manca: String,
    /// Sessioni che usano il profilo.
    pub profilo_sessioni: u32,
    /// Identificativo stabile della sessione, per il vault.
    pub sessione: String,
}

/// Protocollo, host e porta di una sessione, con le proprieta' ereditate.
pub(crate) fn destinazione(albero: &Albero, n: &Nodo) -> Result<(String, String, u16)> {
    let protocollo = match &n.tipo {
        Tipo::Cartella => bail!("{} e' una cartella", n.nome),
        Tipo::Sessione(Protocollo::Ssh) => "SSH".to_owned(),
        Tipo::Sessione(Protocollo::Rdp) => "RDP".to_owned(),
        Tipo::Sessione(Protocollo::Altro(a)) => a.clone(),
    };
    let porta = match albero.risolvi(&n.id, Proprieta::Porta)?.valore {
        Some(Valore::Intero(p)) => u16::try_from(p).context("porta fuori intervallo")?,
        _ if protocollo == "RDP" => 3389,
        _ => 22,
    };
    let suffisso = match albero.risolvi(&n.id, Proprieta::SuffissoDns)?.valore {
        Some(Valore::Testo(s)) => Some(s),
        _ => None,
    };
    let host = host_completo(&originale(n, "CONNECTION", "Host"), suffisso.as_deref());
    Ok((protocollo, host, porta))
}

/// Valore di una chiave del file Xshell da cui arriva il nodo (vuoto se manca).
fn originale(n: &Nodo, sezione: &str, chiave: &str) -> String {
    n.originale
        .iter()
        .filter(|s| s.nome == sezione)
        .flat_map(|s| &s.chiavi)
        .find(|(k, _)| k == chiave)
        .map(|(_, v)| v.trim().to_owned())
        .unwrap_or_default()
}

/// Un profilo di autenticazione, senza segreti, con il numero di sessioni che lo usano.
pub struct ProfiloAuth {
    pub nome: String,
    pub utente: String,
    /// "password", "chiave" o "interattiva".
    pub metodo: String,
    pub chiave: String,
    pub sessioni: u32,
    /// Cosa resta da compilare (vuoto se completo).
    pub manca: String,
}

/// Una chiave privata da proporre: solo il percorso e da dove viene.
pub struct ChiaveNota {
    pub percorso: String,
    pub origine: String,
}

pub(crate) fn file_profili(archivio: Option<String>) -> Result<std::path::PathBuf> {
    Ok(profili::percorso_accanto(&percorso_archivio(archivio)?))
}

fn carica_profili(archivio: Option<String>) -> Result<Profili> {
    Profili::carica(&file_profili(archivio)?).map_err(|e| anyhow!("{e}"))
}

fn file_impronte(archivio: Option<String>) -> Result<std::path::PathBuf> {
    Ok(impronte::percorso_accanto(&percorso_archivio(archivio)?))
}

/// Avviso sul file della chiave privata; `None` se esiste ed e' in un formato leggibile.
#[frb(sync)]
pub fn avviso_chiave(percorso: String) -> Option<String> {
    chiavi::esamina(std::path::Path::new(percorso.trim()))
        .avviso()
        .map(str::to_owned)
}

/// Vero se la chiave privata e' protetta da passphrase.
#[frb(sync)]
pub fn chiave_cifrata(percorso: String) -> bool {
    chiavi::cifrata(std::path::Path::new(percorso.trim()))
}

/// Chiavi da proporre: quelle dei profili, le usate di recente e quelle nella cartella `.ssh`
/// dell'utente (o in `cartella`, per le prove). Quelle che non esistono piu' si saltano.
#[frb(sync)]
pub fn chiavi_note(archivio: Option<String>, cartella: Option<String>) -> Result<Vec<ChiaveNota>> {
    let mut note: Vec<ChiaveNota> = Vec::new();
    let mut aggiungi = |percorso: String, origine: String| {
        if !percorso.is_empty()
            && !note.iter().any(|n| n.percorso == percorso)
            && chiavi::esamina(std::path::Path::new(&percorso)) == chiavi::Stato::Privata
        {
            note.push(ChiaveNota { percorso, origine });
        }
    };
    for (nome, p) in carica_profili(archivio.clone())?.voci {
        aggiungi(p.chiave, format!("profilo {nome}"));
    }
    for c in chiavi::recenti(&chiavi::percorso_accanto(&percorso_archivio(archivio)?)) {
        aggiungi(c, "usata di recente".into());
    }
    let ssh = cartella.map(std::path::PathBuf::from).or_else(|| {
        let casa = std::env::var_os("USERPROFILE").or_else(|| std::env::var_os("HOME"))?;
        Some(std::path::PathBuf::from(casa).join(".ssh"))
    });
    for c in ssh.map(|c| chiavi::in_cartella(&c)).unwrap_or_default() {
        aggiungi(c.to_string_lossy().into_owned(), "cartella .ssh".into());
    }
    Ok(note)
}

/// Ricorda il percorso di una chiave con cui la connessione e' riuscita.
#[frb(sync)]
pub fn ricorda_chiave(archivio: Option<String>, percorso: String) -> Result<()> {
    Ok(chiavi::ricorda(
        &chiavi::percorso_accanto(&percorso_archivio(archivio)?),
        &percorso,
    )?)
}

/// Compila un profilo con i dati di una connessione riuscita: utente, metodo e percorso della
/// chiave. Non riceve segreti.
#[frb(sync)]
pub fn compila_profilo(
    archivio: Option<String>,
    nome: String,
    utente: String,
    metodo: String,
    chiave: String,
) -> Result<()> {
    let file = file_profili(archivio)?;
    let mut p = Profili::carica(&file).map_err(|e| anyhow!("{e}"))?;
    let metodo =
        Metodo::da_nome(&metodo).with_context(|| format!("metodo {metodo} sconosciuto"))?;
    let voce = p.voci.entry(nome).or_default();
    voce.utente = utente.trim().to_owned();
    voce.metodo = metodo;
    voce.chiave = chiave.trim().to_owned();
    p.salva(&file).map_err(|e| anyhow!("{e}"))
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
    documenti()
        .into_iter()
        .map(|d| sessioni_xshell(&d))
        .find(|c| c.is_dir())
        .map(|c| c.to_string_lossy().into_owned())
}

/// Dove possono stare i Documenti: prima la cartella che indica Windows, che OneDrive o i criteri
/// aziendali possono aver spostato, poi quella sotto la home.
fn documenti() -> Vec<std::path::PathBuf> {
    let mut trovate = Vec::new();
    #[cfg(windows)]
    trovate.extend(known_folders::get_known_folder_path(
        known_folders::KnownFolder::Documents,
    ));
    let casa = std::env::var_os("USERPROFILE").or_else(|| std::env::var_os("HOME"));
    trovate.extend(casa.map(|c| std::path::PathBuf::from(c).join("Documents")));
    trovate
}

fn sessioni_xshell(documenti: &std::path::Path) -> std::path::PathBuf {
    ["NetSarang Computer", "8", "Xshell", "Sessions"]
        .iter()
        .fold(documenti.to_path_buf(), |p, parte| p.join(parte))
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
            annullabile: None,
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
            annullabile: None,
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

    /// Descrizione della sessione scritta in Xshell (vuota se manca).
    #[frb(sync)]
    pub fn descrizione(&self, percorso: String) -> String {
        let Some(n) = self.albero.trova(&percorso) else {
            return String::new();
        };
        ["SessionInfo", "CONNECTION"]
            .iter()
            .map(|s| originale(n, s, "Description"))
            .find(|d| !d.is_empty())
            .unwrap_or_default()
    }

    /// Cosa cambierebbe nell'archivio importando `letto`.
    #[frb(sync)]
    pub fn confronta(&self, letto: &Archivio) -> Result<ConfrontoImport> {
        let c = unione::confronta(&self.albero, &letto.albero)?;
        Ok(ConfrontoImport {
            nuove: c.nuove,
            presenti: c.presenti as u32,
            assenti: c.assenti,
        })
    }

    /// Archivio nuovo con cio' che c'e' in questo piu' quello che gli manca di `letto`, di cui
    /// prende rapporto e cartella. Non salva.
    #[frb(sync)]
    pub fn unisci(&self, letto: &Archivio) -> Result<Archivio> {
        Ok(Archivio {
            albero: unione::unisci(&self.albero, &letto.albero)?,
            rapporto: letto.rapporto.clone(),
            conteggi: letto.conteggi,
            sorgente: letto.sorgente.clone(),
            annullabile: None,
        })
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
    /// `archivio`: file dell'archivio (`None` = predefinito), accanto al quale stanno i profili.
    pub fn connessione(
        &self,
        percorso: String,
        archivio: Option<String>,
    ) -> Result<DatiConnessione> {
        let n = self
            .albero
            .trova(&percorso)
            .with_context(|| format!("sessione {percorso} inesistente"))?;
        let (protocollo, host, porta) = destinazione(&self.albero, n)?;
        let metodo = match originale(n, "CONNECTION:AUTHENTICATION", "Method").as_str() {
            "1" => "chiave",
            "2" => "interattiva",
            _ => "password",
        };
        let mut dati = DatiConnessione {
            nome: n.nome.clone(),
            host,
            porta,
            utente: originale(n, "CONNECTION:AUTHENTICATION", "UserName"),
            metodo: metodo.to_owned(),
            chiave: String::new(),
            profilo: String::new(),
            profilo_manca: String::new(),
            profilo_sessioni: 0,
            sessione: n.id.clone(),
            protocollo,
        };
        if let Some(Valore::Testo(nome)) = self.albero.risolvi(&n.id, Proprieta::Profilo)?.valore {
            // Metodo e chiave del profilo arrivano sempre precompilati, anche se manca l'utente
            // (che allora resta quello della sessione). Un profilo di cui si conosce solo il nome
            // non dice nulla: vale tutto cio' che dice la sessione.
            let p = carica_profili(archivio)?
                .voci
                .remove(&nome)
                .unwrap_or_default();
            if !p.vuoto() {
                dati.metodo = p.metodo.nome().to_owned();
                dati.chiave = p.chiave.clone();
                if !p.utente.is_empty() {
                    dati.utente = p.utente.clone();
                }
            }
            dati.profilo_manca = p.manca(dati.protocollo == "SSH").to_owned();
            dati.profilo_sessioni = profili::nomi_usati(&self.albero)
                .get(&nome)
                .copied()
                .unwrap_or(0);
            dati.profilo = nome;
        }
        // Protezione: un USERNAME cifrato di Xshell non deve mai arrivare al campo utente.
        if profili::utente_cifrato(&dati.utente) {
            dati.utente = String::new();
        }
        Ok(dati)
    }

    /// Profili definiti piu' quelli usati nell'albero e non ancora definiti (aggiunti vuoti e
    /// salvati), ordinati per nome, con il numero di sessioni che li usano.
    #[frb(sync)]
    pub fn profili(&self, archivio: Option<String>) -> Result<Vec<ProfiloAuth>> {
        let file = file_profili(archivio)?;
        let mut p = Profili::carica(&file).map_err(|e| anyhow!("{e}"))?;
        if !p.completa_da_albero(&self.albero).is_empty() {
            p.salva(&file).map_err(|e| anyhow!("{e}"))?;
        }
        let uso = profili::nomi_usati(&self.albero);
        Ok(p.voci
            .into_iter()
            .map(|(nome, v)| ProfiloAuth {
                sessioni: uso.get(&nome).copied().unwrap_or(0),
                nome,
                manca: v.manca(true).to_owned(),
                utente: v.utente,
                metodo: v.metodo.nome().to_owned(),
                chiave: v.chiave,
            })
            .collect())
    }

    /// Crea o aggiorna un profilo; con `vecchio` diverso da `nome` lo rinomina anche
    /// nell'albero e salva l'archivio.
    #[frb(sync)]
    pub fn salva_profilo(
        &mut self,
        archivio: Option<String>,
        vecchio: Option<String>,
        nome: String,
        utente: String,
        metodo: String,
        chiave: String,
    ) -> Result<()> {
        let file = file_profili(archivio.clone())?;
        let mut p = Profili::carica(&file).map_err(|e| anyhow!("{e}"))?;
        let metodo =
            Metodo::da_nome(&metodo).with_context(|| format!("metodo {metodo} sconosciuto"))?;
        let nome = nome.trim().to_owned();
        let profilo = Profilo {
            utente: utente.trim().to_owned(),
            metodo,
            chiave: chiave.trim().to_owned(),
            ..Profilo::default()
        };
        p.imposta(vecchio.as_deref(), &nome, profilo)
            .map_err(|e| anyhow!("{e}"))?;
        if let Some(v) = vecchio.filter(|v| *v != nome) {
            if profili::rinomina_nell_albero(&mut self.albero, &v, &nome) > 0 {
                // Annullare riporterebbe nell'albero il nome vecchio del profilo.
                self.annullabile = None;
                self.salva_locale(archivio)?;
            }
        }
        p.salva(&file).map_err(|e| anyhow!("{e}"))
    }

    /// Importa i profili di autenticazione di Xshell (`Common/Credential`, cercata risalendo da
    /// `cartella` o dalla cartella importata) senza segreti. Non tocca i profili gia' compilati
    /// nell'app. Restituisce le righe di rapporto; con `anteprima` non scrive nulla.
    #[frb(sync)]
    pub fn importa_profili_xshell(
        &mut self,
        archivio: Option<String>,
        cartella: Option<String>,
        anteprima: bool,
    ) -> Result<Vec<String>> {
        let da = cartella.unwrap_or_else(|| self.sorgente.clone());
        let cartella = profili::cartella_credenziali(std::path::Path::new(&da))
            .with_context(|| format!("nessun profilo di Xshell trovato a partire da {da}"))?;
        let imp = profili::importa_xshell(&cartella)
            .with_context(|| format!("lettura di {}", cartella.display()))?;
        let file = file_profili(archivio)?;
        let mut p = Profili::carica(&file).map_err(|e| anyhow!("{e}"))?;
        let puliti = p.pulisci_utenti_cifrati();
        let cambiati = p.unisci(&imp.profili);
        if !anteprima {
            p.completa_da_albero(&self.albero);
            p.salva(&file).map_err(|e| anyhow!("{e}"))?;
        }
        let mut righe = vec![format!(
            "profili Xshell: {} letti, {} aggiunti o completati",
            imp.profili.len(),
            cambiati.len()
        )];
        if !puliti.is_empty() {
            righe.push(format!(
                "nome utente cifrato rimosso da {} profili importati prima della correzione: {}",
                puliti.len(),
                puliti.join(", ")
            ));
        }
        let mancanti: Vec<String> = profili::nomi_usati(&self.albero)
            .into_iter()
            .filter(|(n, _)| !imp.profili.contains_key(n))
            .map(|(n, uso)| {
                format!("profilo {n}: usato da {uso} sessioni ma assente in Xshell, da compilare")
            })
            .collect();
        righe.extend(imp.note);
        righe.extend(mancanti);
        if !anteprima {
            self.rapporto.extend(righe.iter().cloned());
        }
        Ok(righe)
    }

    /// Elimina un profilo non usato da nessuna sessione.
    #[frb(sync)]
    pub fn elimina_profilo(&self, archivio: Option<String>, nome: String) -> Result<()> {
        if let Some(n) = profili::nomi_usati(&self.albero).get(&nome) {
            bail!("il profilo {nome} e' usato da {n} sessioni: assegnane un altro prima di eliminarlo");
        }
        let file = file_profili(archivio)?;
        let mut p = Profili::carica(&file).map_err(|e| anyhow!("{e}"))?;
        let Some(tolto) = p.voci.remove(&nome) else {
            bail!("profilo {nome} inesistente");
        };
        p.salva(&file).map_err(|e| anyhow!("{e}"))?;
        // A vault chiuso i segreti restano, irraggiungibili: l'identificativo non si riusa.
        super::vault::dimentica_profilo(&tolto.id);
        Ok(())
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
    /// `portata`: "cartella", "sottocartelle", "sessioni" o "ramo" (vedi `Portata`).
    /// `valore`: `None` = eredita, `Some("")` = disattiva, altrimenti il valore.
    #[frb(sync)]
    pub fn anteprima(
        &self,
        percorso: String,
        proprieta: String,
        valore: Option<String>,
        portata: String,
    ) -> Result<Vec<String>> {
        let m = self.modifiche(&percorso, &proprieta, valore, &portata)?;
        self.descrivi(&self.albero.anteprima(&m)?)
    }

    /// Applica l'impostazione in un'unica transazione.
    #[frb(sync)]
    pub fn applica(
        &mut self,
        percorso: String,
        proprieta: String,
        valore: Option<String>,
        portata: String,
    ) -> Result<Vec<String>> {
        let m = self.modifiche(&percorso, &proprieta, valore, &portata)?;
        let inverse = self.albero.inverse(&m)?;
        let prima = self.albero.clone();
        let v = self.albero.applica(&m)?;
        self.annullabile = Some((format!("{proprieta} su {percorso}"), inverse));
        // Le descrizioni usano i percorsi di prima, come l'anteprima.
        let corrente = std::mem::replace(&mut self.albero, prima);
        let testo = self.descrivi(&v);
        self.albero = corrente;
        testo
    }

    /// Quanti elementi sotto la cartella tornerebbero a ereditare, per ogni portata.
    #[frb(sync)]
    pub fn conteggi_propagazione(
        &self,
        percorso: String,
        proprieta: String,
    ) -> Result<ConteggiPropagazione> {
        let conta = |portata: &str| -> Result<u32> {
            Ok(self.modifiche(&percorso, &proprieta, None, portata)?.len() as u32 - 1)
        };
        Ok(ConteggiPropagazione {
            sottocartelle: conta("sottocartelle")?,
            sessioni: conta("sessioni")?,
            ramo: conta("ramo")?,
        })
    }

    /// Descrizione dell'ultima modifica annullabile.
    #[frb(sync)]
    pub fn annullabile(&self) -> Option<String> {
        self.annullabile.as_ref().map(|(d, _)| d.clone())
    }

    /// Annulla l'ultima modifica, propagazione compresa.
    #[frb(sync)]
    pub fn annulla(&mut self) -> Result<()> {
        let (_, inverse) = self.annullabile.clone().context("niente da annullare")?;
        self.albero.applica(&inverse)?;
        self.annullabile = None;
        Ok(())
    }

    /// La modifica richiesta seguita dai valori propri da togliere sotto, secondo la portata.
    fn modifiche(
        &self,
        percorso: &str,
        proprieta: &str,
        valore: Option<String>,
        portata: &str,
    ) -> Result<Vec<Modifica>> {
        let portata = leggi_portata(portata)?;
        let m = self.modifica(percorso, proprieta, valore)?;
        let mut tutte = Vec::new();
        if let Modifica::Imposta {
            nodo, proprieta, ..
        } = &m
        {
            tutte = self.albero.propaga(nodo, *proprieta, portata);
        }
        tutte.insert(0, m);
        Ok(tutte)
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

    pub(super) fn origine<T>(&self, r: &Risolto<T>) -> Result<String> {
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

pub(super) fn leggi_portata(portata: &str) -> Result<Portata> {
    Ok(match portata {
        "cartella" => Portata::Cartella,
        "sottocartelle" => Portata::Sottocartelle,
        "sessioni" => Portata::Sessioni,
        "ramo" => Portata::Ramo,
        altro => bail!("portata sconosciuta: {altro}"),
    })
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

#[cfg(test)]
mod prove {
    /// Con i Documenti spostati (OneDrive) il percorso giusto lo sa solo Windows: deve venire per primo.
    #[cfg(windows)]
    #[test]
    fn i_documenti_li_indica_windows() {
        let attesa = known_folders::get_known_folder_path(known_folders::KnownFolder::Documents);
        assert!(attesa.is_some());
        assert_eq!(super::documenti().into_iter().next(), attesa);
    }
}
