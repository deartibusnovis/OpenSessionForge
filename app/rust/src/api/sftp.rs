//! API per le sessioni SFTP (R08): cartelle del server e del PC, copia nei due sensi.
//! La logica sta in `osf_ssh::sftp`. I percorsi remoti sono byte, che Dart rimanda come li riceve.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, UNIX_EPOCH};

use anyhow::{anyhow, Context, Result};
use flutter_rust_bridge::{frb, DartFnFuture};
use osf_ssh::sftp::{self, Azione, Esito, Guasto, Piano, PianoElimina};
use osf_ssh::Sessione;
use tokio::sync::{Mutex, OwnedMutexGuard};
use tokio_util::sync::CancellationToken;

use crate::api::terminale::{autentica, lascia, DomandaSsh, ParametriSsh};
use crate::frb_generated::StreamSink;

/// Una voce di una cartella, del server o del PC.
pub struct VoceFile {
    /// Da mostrare: i byte che non sono UTF-8 sono sostituiti.
    pub nome: String,
    /// Percorso remoto, vuoto per una voce del PC.
    pub remoto: Vec<u8>,
    /// Percorso sul PC, vuoto per una voce del server.
    pub locale: String,
    pub cartella: bool,
    pub collegamento: bool,
    /// Falso per cio' che non si puo' copiare: dispositivi, pipe, collegamenti rotti.
    pub copiabile: bool,
    pub dimensione: i64,
    /// Secondi dal 1970.
    pub modificato: Option<i64>,
}

/// Contenuto di una cartella: prima le cartelle, poi i file, in ordine alfabetico.
pub struct Cartella {
    /// Percorso assoluto da mostrare. Vuoto = l'elenco dei dischi di Windows.
    pub mostrato: String,
    /// Percorso remoto, vuoto per una cartella del PC.
    pub remoto: Vec<u8>,
    /// Cartella superiore; `None` se non ce n'e'. Per il PC e' un testo in UTF-8.
    pub sopra: Option<Vec<u8>>,
    pub voci: Vec<VoceFile>,
}

/// Un file che nella destinazione esiste gia'.
pub struct ConflittoFile {
    pub percorso: String,
    pub dimensione_nuova: i64,
    pub modificato_nuovo: Option<i64>,
    pub dimensione_esistente: i64,
    pub modificato_esistente: Option<i64>,
}

#[derive(Clone, Copy)]
pub enum SceltaConflitto {
    Sovrascrivi,
    Salta,
    Rinomina,
}

/// Avanzamento di una copia o di un'eliminazione, che non conta i byte (struttura piatta). L'ultimo evento ha `finita`.
#[derive(Default)]
pub struct EventoCopia {
    pub file: u32,
    pub file_totali: u32,
    pub byte: i64,
    pub byte_totali: i64,
    pub corrente: String,
    pub finita: bool,
    /// Copiati, o eliminati.
    pub copiati: u32,
    pub saltati: u32,
    pub errori: Vec<ErroreCopia>,
    pub annullata: bool,
    /// La connessione e' caduta durante la copia.
    pub interrotta: bool,
}

pub struct ErroreCopia {
    pub percorso: String,
    pub motivo: String,
}

fn ordina(voci: &mut [VoceFile]) {
    voci.sort_by_cached_key(|v| (!v.cartella, v.nome.to_lowercase(), v.nome.clone()));
}

/// Cartella personale sul PC, da cui parte il pannello locale.
#[frb(sync)]
pub fn cartella_personale() -> String {
    let var = if cfg!(windows) { "USERPROFILE" } else { "HOME" };
    std::env::var(var).unwrap_or_default()
}

#[cfg(windows)]
fn dischi() -> Vec<String> {
    #[link(name = "kernel32")]
    extern "system" {
        fn GetLogicalDrives() -> u32;
    }
    // SAFETY: nessun parametro, restituisce una maschera con un bit per lettera.
    let maschera = unsafe { GetLogicalDrives() };
    (0..26u8)
        .filter(|i| maschera & (1 << i) != 0)
        .map(|i| format!("{}:\\", char::from(b'A' + i)))
        .collect()
}

#[cfg(not(windows))]
fn dischi() -> Vec<String> {
    vec!["/".to_owned()]
}

/// Contenuto di una cartella del PC; con un percorso vuoto, l'elenco dei dischi.
pub fn elenca_locale(percorso: String) -> Result<Cartella> {
    if percorso.is_empty() {
        let voci = dischi().into_iter().map(|d| VoceFile {
            nome: d.clone(),
            remoto: Vec::new(),
            locale: d,
            cartella: true,
            collegamento: false,
            copiabile: false,
            dimensione: 0,
            modificato: None,
        });
        return Ok(Cartella {
            mostrato: String::new(),
            remoto: Vec::new(),
            sopra: None,
            voci: voci.collect(),
        });
    }
    let mut p = PathBuf::from(&percorso);
    // Su Windows «C:» e' la cartella corrente di quel disco, non la sua radice.
    if cfg!(windows) && percorso.len() == 2 && percorso.ends_with(':') {
        p.push("\\");
    }
    let p = std::path::absolute(&p).context("percorso non valido")?;
    let mut voci = Vec::new();
    for e in std::fs::read_dir(&p).map_err(|e| anyhow!("{}", motivo_locale(&e)))? {
        let Ok(e) = e else { continue };
        // Un nome che non si puo' scrivere come testo non tornerebbe indietro uguale.
        let Some(locale) = e.path().to_str().map(str::to_owned) else {
            continue;
        };
        let collegamento = e.file_type().is_ok_and(|t| t.is_symlink());
        let m = if collegamento {
            std::fs::metadata(e.path())
        } else {
            e.metadata()
        }
        .ok();
        voci.push(VoceFile {
            nome: e.file_name().to_string_lossy().into_owned(),
            remoto: Vec::new(),
            locale,
            cartella: m.as_ref().is_some_and(|m| m.is_dir()),
            collegamento,
            copiabile: m.as_ref().is_some_and(|m| m.is_dir() || m.is_file()),
            dimensione: m.as_ref().map_or(0, |m| m.len() as i64),
            modificato: m
                .and_then(|m| m.modified().ok())
                .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                .map(|d| d.as_secs() as i64),
        });
    }
    ordina(&mut voci);
    let sopra = match p.parent() {
        Some(s) => Some(s.to_string_lossy().into_owned().into_bytes()),
        None if cfg!(windows) => Some(Vec::new()),
        None => None,
    };
    Ok(Cartella {
        mostrato: p.to_string_lossy().into_owned(),
        remoto: Vec::new(),
        sopra,
        voci,
    })
}

fn motivo_locale(e: &std::io::Error) -> String {
    match e.kind() {
        std::io::ErrorKind::NotFound => "la cartella non esiste".into(),
        std::io::ErrorKind::PermissionDenied => "permesso negato".into(),
        _ => e.to_string(),
    }
}

#[frb(opaque)]
pub struct Sftp {
    canale: Arc<sftp::Sftp>,
    /// La connessione, che puo' essere anche di altre schede.
    sessione: Arc<Mutex<Option<Arc<Sessione>>>>,
    /// Scheda bloccata (R15): non parte nulla di nuovo.
    bloccato: Arc<AtomicBool>,
    /// Ferma tutte le copie: la scheda si chiude.
    fine: CancellationToken,
    /// Lo tiene la copia in corso: chi chiude aspetta che abbia tolto i file provvisori.
    turno: Arc<Mutex<()>>,
}

/// Una copia preparata: niente e' ancora stato scritto.
#[frb(opaque)]
pub struct Copia {
    canale: Arc<sftp::Sftp>,
    bloccato: Arc<AtomicBool>,
    turno: Arc<Mutex<()>>,
    piano: Piano,
    annulla: CancellationToken,
}

/// Un'eliminazione preparata, da confermare: niente e' ancora stato tolto.
#[frb(opaque)]
pub struct Eliminazione {
    canale: Arc<sftp::Sftp>,
    bloccato: Arc<AtomicBool>,
    turno: Arc<Mutex<()>>,
    piano: PianoElimina,
    annulla: CancellationToken,
}

/// Ferma una copia o un'eliminazione, anche mentre si prepara.
#[frb(opaque)]
pub struct Freno(CancellationToken);

impl Freno {
    #[frb(sync)]
    pub fn annulla(&self) {
        self.0.cancel();
    }
}

impl Sftp {
    /// Connette, autentica e apre i file. `passi` si ignora: non c'e' una shell.
    pub async fn connetti(
        p: ParametriSsh,
        rispondi: impl Fn(String, Vec<DomandaSsh>) -> DartFnFuture<Option<Vec<String>>>
            + Send
            + Sync
            + 'static,
    ) -> Result<Sftp> {
        let (sessione, _) = autentica(p, None, rispondi).await?;
        Self::su(Arc::new(sessione)).await
    }

    /// Su una connessione gia' autenticata.
    pub(crate) async fn su(sessione: Arc<Sessione>) -> Result<Sftp> {
        match sessione.apri_sftp(Duration::from_secs(15)).await {
            Ok(canale) => Ok(Sftp {
                canale: Arc::new(canale),
                sessione: Arc::new(Mutex::new(Some(sessione))),
                bloccato: Arc::default(),
                fine: CancellationToken::new(),
                turno: Arc::default(),
            }),
            Err(e) => {
                lascia(sessione).await;
                Err(anyhow!("{e}"))
            }
        }
    }

    fn libero(&self) -> Result<()> {
        libero(&self.bloccato)
    }

    /// Contenuto di una cartella remota. `percorso` puo' essere relativo alla cartella iniziale:
    /// vuoto la indica, e cosi' una «~» in testa.
    pub async fn elenca(&self, percorso: Vec<u8>) -> Result<Cartella> {
        self.libero()?;
        let p = match percorso.as_slice() {
            b"" | b"~" | b"~/" => &b"."[..],
            p => p.strip_prefix(b"~/").unwrap_or(p),
        };
        let p = self.canale.assoluto(p).await.map_err(|e| anyhow!(e))?;
        let voci = self.canale.elenca(&p).await.map_err(|e| anyhow!(e))?;
        let mut voci: Vec<VoceFile> = voci
            .into_iter()
            .map(|v| VoceFile {
                nome: String::from_utf8_lossy(&v.nome).into_owned(),
                remoto: v.percorso,
                locale: String::new(),
                cartella: v.cartella,
                collegamento: v.collegamento,
                copiabile: v.cartella || v.normale,
                dimensione: v.dimensione as i64,
                modificato: v.modificato.map(i64::from),
            })
            .collect();
        ordina(&mut voci);
        Ok(Cartella {
            mostrato: String::from_utf8_lossy(&p).into_owned(),
            sopra: sftp::genitore(&p),
            remoto: p,
            voci,
        })
    }

    /// Un freno per la prossima copia: si crea prima, cosi' si puo' annullare anche la preparazione.
    #[frb(sync)]
    pub fn freno(&self) -> Freno {
        Freno(self.fine.child_token())
    }

    /// Prepara la copia di file e cartelle del PC nella cartella remota.
    pub async fn prepara_carico(
        &self,
        sorgenti: Vec<String>,
        destinazione: Vec<u8>,
        freno: &Freno,
    ) -> Result<Copia> {
        self.libero()?;
        let sorgenti: Vec<PathBuf> = sorgenti.into_iter().map(PathBuf::from).collect();
        let annulla = freno.0.clone();
        let piano = self
            .canale
            .prepara_carico(&sorgenti, &destinazione, &annulla)
            .await;
        self.copia(piano, annulla)
    }

    /// Prepara la copia di file e cartelle del server nella cartella del PC.
    pub async fn prepara_scarico(
        &self,
        sorgenti: Vec<Vec<u8>>,
        destinazione: String,
        freno: &Freno,
    ) -> Result<Copia> {
        self.libero()?;
        let annulla = freno.0.clone();
        let piano = self
            .canale
            .prepara_scarico(&sorgenti, Path::new(&destinazione), &annulla)
            .await;
        self.copia(piano, annulla)
    }

    /// Prepara la copia di file e cartelle del server in un'altra cartella del server.
    pub async fn prepara_duplicato(
        &self,
        sorgenti: Vec<Vec<u8>>,
        destinazione: Vec<u8>,
        freno: &Freno,
    ) -> Result<Copia> {
        self.libero()?;
        let annulla = freno.0.clone();
        let piano = self
            .canale
            .prepara_duplicato(&sorgenti, &destinazione, &annulla)
            .await;
        self.copia(piano, annulla)
    }

    /// Cambia nome a un file o a una cartella del server, senza mai sostituire altro.
    pub async fn rinomina(&self, percorso: Vec<u8>, nome: String) -> Result<()> {
        self.libero()?;
        let _turno = turno(&self.turno)?;
        self.canale
            .rinomina(&percorso, &nome)
            .await
            .map_err(|e| anyhow!(e))
    }

    /// Elenca cio' che si eliminerebbe dal server, contenuto delle cartelle compreso.
    pub async fn prepara_elimina(
        &self,
        sorgenti: Vec<Vec<u8>>,
        freno: &Freno,
    ) -> Result<Eliminazione> {
        self.libero()?;
        let annulla = freno.0.clone();
        let piano = self.canale.prepara_elimina(&sorgenti, &annulla).await;
        Ok(Eliminazione {
            canale: self.canale.clone(),
            bloccato: self.bloccato.clone(),
            turno: self.turno.clone(),
            piano: piano.map_err(guasto)?,
            annulla,
        })
    }

    fn copia(&self, piano: Result<Piano, Guasto>, annulla: CancellationToken) -> Result<Copia> {
        Ok(Copia {
            canale: self.canale.clone(),
            bloccato: self.bloccato.clone(),
            turno: self.turno.clone(),
            piano: piano.map_err(guasto)?,
            annulla,
        })
    }

    /// Finisce quando il canale si chiude: connessione caduta, server che chiude o [`Self::chiudi`].
    pub async fn finita(&self) {
        self.canale.finita().await;
        if let Some(s) = self.sessione.lock().await.take() {
            lascia(s).await;
        }
    }

    /// Con `si` non si elencano cartelle e non partono copie. Quella in corso arriva in fondo.
    #[frb(sync)]
    pub fn blocca(&self, si: bool) {
        self.bloccato.store(si, Ordering::SeqCst);
    }

    /// Annulla la copia in corso, le lascia togliere il file provvisorio e chiude il canale.
    /// La connessione resta se la usano altre schede.
    pub async fn chiudi(&self) {
        self.fine.cancel();
        let _ = tokio::time::timeout(Duration::from_secs(15), self.turno.lock()).await;
        self.canale.chiudi().await;
        if let Some(s) = self.sessione.lock().await.take() {
            lascia(s).await;
        }
    }
}

fn libero(bloccato: &AtomicBool) -> Result<()> {
    if bloccato.load(Ordering::SeqCst) {
        return Err(anyhow!("la sessione e' bloccata"));
    }
    Ok(())
}

fn guasto(g: Guasto) -> anyhow::Error {
    match g {
        Guasto::Annullata => anyhow!("annullata"),
        Guasto::Errore(e) => anyhow!(e),
    }
}

/// Una sola operazione alla volta tra quelle che cambiano i file.
fn turno(t: &Arc<Mutex<()>>) -> Result<OwnedMutexGuard<()>> {
    t.clone()
        .try_lock_owned()
        .map_err(|_| anyhow!("c'e' gia' un'operazione in corso"))
}

fn avanzamento(a: &sftp::Avanzamento) -> EventoCopia {
    EventoCopia {
        file: a.file as u32,
        file_totali: a.file_totali as u32,
        byte: a.byte as i64,
        byte_totali: a.byte_totali as i64,
        corrente: a.corrente.clone(),
        ..EventoCopia::default()
    }
}

fn conclusione(ultimo: EventoCopia, e: Esito) -> EventoCopia {
    EventoCopia {
        finita: true,
        copiati: e.copiati as u32,
        saltati: e.saltati as u32,
        errori: e
            .errori
            .into_iter()
            .map(|(percorso, motivo)| ErroreCopia { percorso, motivo })
            .collect(),
        annullata: e.annullata,
        interrotta: e.interrotta,
        ..ultimo
    }
}

impl Eliminazione {
    #[frb(sync)]
    pub fn file(&self) -> u32 {
        self.piano.file() as u32
    }

    #[frb(sync)]
    pub fn cartelle(&self) -> u32 {
        self.piano.cartelle() as u32
    }

    /// Cartelle che non si riescono a leggere, e che resteranno.
    #[frb(sync)]
    pub fn illeggibili(&self) -> u32 {
        self.piano.illeggibili() as u32
    }

    /// Elimina davvero: si chiama solo dopo la conferma.
    pub async fn esegui(&self, sink: StreamSink<EventoCopia>) -> Result<()> {
        // La scheda puo' essersi bloccata mentre si confermava.
        libero(&self.bloccato)?;
        let turno = turno(&self.turno)?;
        let (canale, piano, annulla) = (
            self.canale.clone(),
            self.piano.clone(),
            self.annulla.clone(),
        );
        tokio::spawn(async move {
            let _turno = turno;
            let mut ultimo = EventoCopia::default();
            let e = canale
                .elimina(piano, &annulla, &mut |a| {
                    ultimo = avanzamento(&a);
                    let _ = sink.add(avanzamento(&a));
                })
                .await;
            let _ = sink.add(conclusione(ultimo, e));
        });
        Ok(())
    }
}

impl Copia {
    #[frb(sync)]
    pub fn conflitti(&self) -> Vec<ConflittoFile> {
        self.piano
            .conflitti()
            .map(|(f, e)| ConflittoFile {
                percorso: f.mostrato.clone(),
                dimensione_nuova: f.dimensione as i64,
                modificato_nuovo: f.modificato.map(i64::from),
                dimensione_esistente: e.dimensione as i64,
                modificato_esistente: e.modificato.map(i64::from),
            })
            .collect()
    }

    /// Avvia la copia. `scelte`: una per conflitto, nello stesso ordine; senza, il file si salta.
    pub async fn esegui(
        &self,
        scelte: Vec<SceltaConflitto>,
        sink: StreamSink<EventoCopia>,
    ) -> Result<()> {
        // La scheda puo' essersi bloccata mentre si sceglieva.
        libero(&self.bloccato)?;
        let turno = turno(&self.turno)?;
        let (canale, piano, annulla) = (
            self.canale.clone(),
            self.piano.clone(),
            self.annulla.clone(),
        );
        let azioni: Vec<Azione> = scelte
            .into_iter()
            .map(|s| match s {
                SceltaConflitto::Sovrascrivi => Azione::Sovrascrivi,
                SceltaConflitto::Salta => Azione::Salta,
                SceltaConflitto::Rinomina => Azione::Rinomina,
            })
            .collect();
        tokio::spawn(async move {
            let _turno = turno;
            let mut ultimo = EventoCopia::default();
            let e = canale
                .esegui(&piano, &azioni, &annulla, &mut |a| {
                    ultimo = avanzamento(&a);
                    let _ = sink.add(avanzamento(&a));
                })
                .await;
            let _ = sink.add(conclusione(ultimo, e));
        });
        Ok(())
    }
}

#[cfg(test)]
mod test {
    use super::*;

    #[test]
    fn elenco_locale() {
        let dir = std::env::temp_dir().join(format!("osf-elenco-{}", std::process::id()));
        for c in ["b", "A"] {
            std::fs::create_dir_all(dir.join(c)).unwrap();
        }
        std::fs::write(dir.join("Zeta.txt"), "12345").unwrap();
        std::fs::write(dir.join("alfa.txt"), "").unwrap();
        let c = elenca_locale(dir.to_string_lossy().into_owned()).unwrap();
        let nomi: Vec<&str> = c.voci.iter().map(|v| v.nome.as_str()).collect();
        assert_eq!(nomi, ["A", "b", "alfa.txt", "Zeta.txt"]);
        assert!(c.voci[0].cartella && c.voci[3].dimensione == 5 && c.voci[3].modificato.is_some());
        let sopra = String::from_utf8(c.sopra.unwrap()).unwrap();
        assert_eq!(Path::new(&sopra), dir.parent().unwrap());
        std::fs::remove_dir_all(&dir).unwrap();
        assert!(elenca_locale(c.mostrato).is_err());

        // Dalla radice si sale all'elenco dei dischi, solo su Windows.
        let dischi = elenca_locale(String::new()).unwrap();
        assert!(dischi.sopra.is_none() && !dischi.voci.is_empty());
        let radice = if cfg!(windows) { "C:" } else { "/" };
        let radice = elenca_locale(radice.into()).unwrap();
        assert_eq!(radice.sopra, cfg!(windows).then(Vec::new));
    }
}
