//! File su una connessione SSH (R08): elenco delle cartelle remote e copia nei due sensi.
//!
//! Una copia si fa in due tempi. Prima il [`Piano`]: cosa si copia, dove, e quali file di
//! destinazione esistono gia', senza scrivere nulla. Poi [`Sftp::esegui`], con la scelta per ogni
//! file esistente. Ogni file si scrive con un nome provvisorio accanto alla destinazione e prende il
//! suo posto solo quando e' arrivato intero: un'interruzione non rovina mai cio' che c'era.
//!
//! I nomi remoti sono byte: un server non e' tenuto a usare UTF-8. Per il disco locale passano da
//! [`nome_locale`], perche' un server ostile non deve poter scrivere fuori dalla cartella scelta.

use std::collections::{HashMap, HashSet};
use std::ffi::OsStr;
use std::future::Future;
use std::hash::{BuildHasher, RandomState};
use std::io;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::Arc;
use std::task::{Context, Poll};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use russh_sftp::client::error::Error as ErroreSftp;
use russh_sftp::client::fs::File as FileRemoto;
use russh_sftp::client::{Config, SftpSession};
use russh_sftp::protocol::{FileAttributes, OpenFlags, StatusCode};
use tokio::fs;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, ReadBuf};
use tokio::task::JoinSet;
use tokio_util::sync::{CancellationToken, DropGuard};

/// Estensione dei file provvisori: se cade la connessione uno puo' restare sul server.
const PROVVISORIO: &str = "parte";
/// Attesa massima della risposta a una singola richiesta.
const ATTESA_RISPOSTA: u64 = 60;
/// Ogni quanto si racconta l'avanzamento.
const PASSO_AVANZAMENTO: Duration = Duration::from_millis(100);
/// Collegamenti risolti insieme nell'elenco di una cartella.
const RISOLTI_INSIEME: usize = 32;

/// Una voce di una cartella remota.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Voce {
    pub nome: Vec<u8>,
    pub percorso: Vec<u8>,
    /// Cartella, o collegamento a una cartella.
    pub cartella: bool,
    pub collegamento: bool,
    /// File normale, o collegamento a un file normale: gli altri (dispositivi, pipe) non si copiano.
    pub normale: bool,
    pub dimensione: u64,
    /// Secondi dal 1970.
    pub modificato: Option<u32>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Verso {
    /// Dal PC al server.
    Carica,
    /// Dal server al PC.
    Scarica,
    /// Da una cartella all'altra del server. I byte passano da qui: SFTP non sa copiare da solo.
    Duplica,
}

/// Cosa fare di un file che nella destinazione esiste gia'.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Azione {
    Sovrascrivi,
    Salta,
    /// Copia accanto, come «nome (2).txt».
    Rinomina,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Esistente {
    pub dimensione: u64,
    pub modificato: Option<u32>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FilePiano {
    /// Sul PC; vuoto per una copia dentro il server.
    pub locale: PathBuf,
    /// Da dove si copia, solo per una copia dentro il server: `remoto` e' la destinazione.
    pub origine: Vec<u8>,
    pub remoto: Vec<u8>,
    /// Percorso da mostrare, a partire dalla cartella di destinazione.
    pub mostrato: String,
    pub dimensione: u64,
    pub modificato: Option<u32>,
    pub esistente: Option<Esistente>,
}

#[derive(Debug, Clone)]
struct CartellaPiano {
    locale: PathBuf,
    remoto: Vec<u8>,
    mostrato: String,
    /// I permessi della cartella copiata, solo per una copia dentro il server.
    permessi: Option<u32>,
}

/// Voce da copiare, cartella di arrivo, nome nuovo, prefisso da mostrare; vero se scelta dall'utente.
type DaDuplicare = (Voce, Vec<u8>, Vec<u8>, String, bool);

/// Cosa si eliminerebbe dal server. Non ha ancora tolto nulla.
#[derive(Debug, Clone, Default)]
pub struct PianoElimina {
    /// File e collegamenti: di un collegamento si toglie lui, mai cio' a cui porta.
    file: Vec<(Vec<u8>, String)>,
    /// Cartelle, dalla piu' esterna: si tolgono al contrario, quando sono vuote.
    cartelle: Vec<(Vec<u8>, String)>,
    /// Cio' che non si e' potuto leggere, con il motivo.
    esclusi: Vec<(Vec<u8>, String, String)>,
}

impl PianoElimina {
    pub fn file(&self) -> usize {
        self.file.len()
    }

    pub fn cartelle(&self) -> usize {
        self.cartelle.len()
    }

    /// Cartelle che non si riescono a leggere: resteranno, con quelle che le contengono.
    pub fn illeggibili(&self) -> usize {
        self.esclusi.len()
    }
}

/// Cosa farebbe una copia. Non ha ancora scritto nulla.
#[derive(Debug, Clone)]
pub struct Piano {
    pub verso: Verso,
    /// Cartelle da creare, dalla piu' esterna.
    cartelle: Vec<CartellaPiano>,
    pub file: Vec<FilePiano>,
    /// Cio' che non si copia, con il motivo.
    pub esclusi: Vec<(String, String)>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Avanzamento {
    pub file: u64,
    pub file_totali: u64,
    pub byte: u64,
    pub byte_totali: u64,
    /// File in copia.
    pub corrente: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Esito {
    pub copiati: u64,
    pub saltati: u64,
    /// File non copiati, con il motivo; comprende gli esclusi del piano.
    pub errori: Vec<(String, String)>,
    pub annullata: bool,
    /// La connessione e' caduta: cio' che mancava non e' stato tentato.
    pub interrotta: bool,
}

/// Perche' un'operazione si e' fermata.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Guasto {
    Annullata,
    Errore(String),
}

impl From<String> for Guasto {
    fn from(e: String) -> Self {
        Self::Errore(e)
    }
}

impl From<ErroreSftp> for Guasto {
    fn from(e: ErroreSftp) -> Self {
        Self::Errore(testo(&e))
    }
}

impl From<io::Error> for Guasto {
    fn from(e: io::Error) -> Self {
        // Durante la copia gli errori del server arrivano dentro un errore di I/O.
        Self::Errore(match e.get_ref().and_then(|x| x.downcast_ref::<ErroreSftp>()) {
            Some(s) => testo(s),
            None => match e.kind() {
                io::ErrorKind::NotFound => "non esiste".into(),
                io::ErrorKind::PermissionDenied => "permesso negato".into(),
                io::ErrorKind::StorageFull => "spazio esaurito".into(),
                _ => e.to_string(),
            },
        })
    }
}

fn testo(e: &ErroreSftp) -> String {
    match e {
        ErroreSftp::Status(s) => match s.status_code {
            StatusCode::NoSuchFile => "non esiste".into(),
            StatusCode::PermissionDenied => "permesso negato".into(),
            _ if s.error_message.is_empty() => format!("il server risponde {}", s.status_code),
            _ => format!("il server risponde «{}»", s.error_message),
        },
        ErroreSftp::Timeout => "il server non risponde".into(),
        altro => altro.to_string(),
    }
}

fn manca(e: &ErroreSftp) -> bool {
    matches!(e, ErroreSftp::Status(s) if s.status_code == StatusCode::NoSuchFile)
}

/// Aspetta `f`, a meno che si annulli prima.
async fn salvo<T, E: Into<Guasto>>(
    annulla: &CancellationToken,
    f: impl Future<Output = Result<T, E>>,
) -> Result<T, Guasto> {
    tokio::select! {
        biased;
        _ = annulla.cancelled() => Err(Guasto::Annullata),
        r = f => r.map_err(Into::into),
    }
}

fn mostra(b: &[u8]) -> String {
    String::from_utf8_lossy(b).into_owned()
}

/// `cartella/nome`.
pub fn unisci(cartella: &[u8], nome: &[u8]) -> Vec<u8> {
    let mut p = cartella.to_vec();
    if !p.ends_with(b"/") {
        p.push(b'/');
    }
    p.extend_from_slice(nome);
    p
}

/// La cartella che contiene `percorso`; `None` per la radice.
pub fn genitore(percorso: &[u8]) -> Option<Vec<u8>> {
    let p = percorso.strip_suffix(b"/").unwrap_or(percorso);
    let i = p.iter().rposition(|b| *b == b'/')?;
    Some(if i == 0 { b"/".to_vec() } else { p[..i].to_vec() })
}

/// Vero se `percorso` e' `cartella` o sta sotto. Entrambi assoluti e senza collegamenti.
fn dentro(percorso: &[u8], cartella: &[u8]) -> bool {
    let c = cartella.strip_suffix(b"/").unwrap_or(cartella);
    percorso.strip_prefix(c).is_some_and(|r| r.is_empty() || r[0] == b'/')
}

fn ultimo(percorso: &[u8]) -> &[u8] {
    let p = percorso.strip_suffix(b"/").unwrap_or(percorso);
    p.rsplit(|b| *b == b'/').next().unwrap_or(p)
}

/// Un nome remoto come nome di file locale: un solo elemento di percorso, mai «..», e con `windows`
/// senza i caratteri e i nomi che quel sistema non ammette. `None` se non ne resta nulla di usabile.
pub fn nome_locale(nome: &[u8], windows: bool) -> Option<String> {
    let mut s: String = mostra(nome)
        .chars()
        .map(|c| match c {
            '/' | '\0' => '_',
            '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' if windows => '_',
            c if windows && c.is_control() => '_',
            c => c,
        })
        .collect();
    if s.is_empty() || s == "." || s == ".." {
        return None;
    }
    if windows {
        // Punti e spazi finali spariscono in silenzio: due nomi diversi diventerebbero lo stesso.
        let tenuti = s.trim_end_matches(['.', ' ']).len();
        let tolti = s[tenuti..].chars().count();
        s.truncate(tenuti);
        s.extend(std::iter::repeat_n('_', tolti));
        let base = s.split('.').next().unwrap_or_default().trim_end().to_uppercase();
        let numerata = |p: &str| {
            base.strip_prefix(p).is_some_and(|n| {
                matches!(
                    n,
                    "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" | "¹" | "²" | "³"
                )
            })
        };
        if matches!(base.as_str(), "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$")
            || numerata("COM")
            || numerata("LPT")
        {
            s.insert(0, '_');
        }
    }
    Some(s)
}

/// «nome (2).txt», «nome (3).txt»...
fn numerato(nome: &str, n: u32) -> String {
    match nome.rfind('.') {
        Some(i) if i > 0 => format!("{} ({n}){}", &nome[..i], &nome[i..]),
        _ => format!("{nome} ({n})"),
    }
}

/// Come `numerato`, senza toccare i byte che non sono UTF-8.
fn numerato_remoto(nome: &[u8], n: u32) -> Vec<u8> {
    let i = nome
        .iter()
        .rposition(|b| *b == b'.')
        .filter(|i| *i > 0)
        .unwrap_or(nome.len());
    [&nome[..i], format!(" ({n})").as_bytes(), &nome[i..]].concat()
}

#[cfg(unix)]
fn nome_remoto(nome: &OsStr) -> Option<Vec<u8>> {
    use std::os::unix::ffi::OsStrExt;
    Some(nome.as_bytes().to_vec())
}

#[cfg(not(unix))]
fn nome_remoto(nome: &OsStr) -> Option<Vec<u8>> {
    nome.to_str().map(|s| s.as_bytes().to_vec())
}

fn provvisorio(suffisso: &str) -> String {
    // Basta che non si ripeta: il file si crea solo se non c'e' gia'.
    format!(".osf-{:016x}.{suffisso}", RandomState::new().hash_one(0))
}

/// Percorsi locali uguali per il file system: Windows non distingue maiuscole e minuscole.
fn chiave_locale(p: &Path) -> String {
    let s = p.to_string_lossy();
    if cfg!(windows) {
        s.to_lowercase()
    } else {
        s.into_owned()
    }
}

fn secondi(t: io::Result<SystemTime>) -> Option<u32> {
    let s = t.ok()?.duration_since(UNIX_EPOCH).ok()?.as_secs();
    u32::try_from(s).ok()
}

/// Racconta l'avanzamento senza inondare chi ascolta.
struct Racconto<'a> {
    stato: Avanzamento,
    ultimo: Option<Instant>,
    avvisa: &'a mut (dyn FnMut(Avanzamento) + Send),
}

impl Racconto<'_> {
    fn racconta(&mut self, subito: bool) {
        if subito || self.ultimo.is_none_or(|u| u.elapsed() >= PASSO_AVANZAMENTO) {
            self.ultimo = Some(Instant::now());
            (self.avvisa)(self.stato.clone());
        }
    }

    fn byte(&mut self, n: usize) {
        self.stato.byte += n as u64;
        self.racconta(false);
    }
}

/// Il canale, che alla sua fine sveglia chi aspetta [`Sftp::finita`]: la connessione e' caduta o il
/// server ha chiuso.
struct Canale<S> {
    flusso: S,
    _fine: DropGuard,
}

impl<S: AsyncRead + Unpin> AsyncRead for Canale<S> {
    fn poll_read(mut self: Pin<&mut Self>, cx: &mut Context<'_>, b: &mut ReadBuf<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.flusso).poll_read(cx, b)
    }
}

impl<S: AsyncWrite + Unpin> AsyncWrite for Canale<S> {
    fn poll_write(mut self: Pin<&mut Self>, cx: &mut Context<'_>, b: &[u8]) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.flusso).poll_write(cx, b)
    }

    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.flusso).poll_flush(cx)
    }

    fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.flusso).poll_shutdown(cx)
    }
}

pub struct Sftp {
    s: Arc<SftpSession>,
    fine: CancellationToken,
}

impl Sftp {
    pub(crate) async fn nuovo<S>(flusso: S) -> Result<Self, String>
    where
        S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
    {
        let fine = CancellationToken::new();
        let canale = Canale {
            flusso,
            _fine: fine.clone().drop_guard(),
        };
        let config = Config {
            max_concurrent_writes: 64,
            request_timeout_secs: ATTESA_RISPOSTA,
            ..Config::default()
        };
        let s = SftpSession::new_with_config(canale, config)
            .await
            .map_err(|e| testo(&e))?;
        Ok(Self { s: Arc::new(s), fine })
    }

    /// Aspetta che il canale finisca, da solo o con [`Self::chiudi`].
    pub async fn finita(&self) {
        self.fine.cancelled().await;
    }

    pub fn e_finita(&self) -> bool {
        self.fine.is_cancelled()
    }

    pub async fn chiudi(&self) {
        let _ = self.s.close().await;
    }

    /// Percorso assoluto, senza «..» ne' collegamenti. «.» e' la cartella iniziale dell'utente.
    pub async fn assoluto(&self, percorso: &[u8]) -> Result<Vec<u8>, String> {
        let p = self.s.canonicalize(percorso).await.map_err(|e| testo(&e))?;
        Ok(p.into_bytes())
    }

    /// Contenuto di una cartella, senza un ordine. I collegamenti dicono a cosa portano.
    pub async fn elenca(&self, cartella: &[u8]) -> Result<Vec<Voce>, String> {
        self.voci(cartella).await.map_err(|e| testo(&e))
    }

    async fn voci(&self, cartella: &[u8]) -> Result<Vec<Voce>, ErroreSftp> {
        let mut voci = Vec::new();
        let mut da_risolvere = Vec::new();
        for e in self.s.read_dir(cartella).await? {
            let (nome, m) = (e.file_name().into_bytes(), e.metadata());
            let percorso = unisci(cartella, &nome);
            if m.is_symlink() || m.permissions.is_none() {
                da_risolvere.push(voci.len());
            }
            voci.push(voce(nome, percorso, &m, m.is_symlink()));
        }
        for gruppo in da_risolvere.chunks(RISOLTI_INSIEME) {
            let mut insieme = JoinSet::new();
            for &i in gruppo {
                let (s, p) = (self.s.clone(), voci[i].percorso.clone());
                insieme.spawn(async move { (i, s.metadata(p).await) });
            }
            while let Some(Ok((i, m))) = insieme.join_next().await {
                // Un collegamento rotto resta com'e': ne' cartella ne' file.
                if let Ok(m) = m {
                    let v = &voci[i];
                    voci[i] = voce(v.nome.clone(), v.percorso.clone(), &m, v.collegamento);
                }
            }
        }
        Ok(voci)
    }

    /// Prepara la copia dal PC alla cartella remota `destinazione`.
    pub async fn prepara_carico(
        &self,
        sorgenti: &[PathBuf],
        destinazione: &[u8],
        annulla: &CancellationToken,
    ) -> Result<Piano, Guasto> {
        let mut piano = Piano::nuovo(Verso::Carica);
        // Cosa c'e' gia' in ogni cartella di destinazione: un elenco solo invece di una domanda per file.
        let mut presenti: HashMap<Vec<u8>, HashMap<Vec<u8>, Voce>> = HashMap::new();
        presenti.insert(
            destinazione.to_vec(),
            salvo(annulla, self.per_nome(destinazione)).await?,
        );
        let mut coda: Vec<(PathBuf, Vec<u8>, String, bool)> = sorgenti
            .iter()
            .rev()
            .map(|p| (p.clone(), destinazione.to_vec(), String::new(), true))
            .collect();
        while let Some((locale, dove, prefisso, scelto)) = coda.pop() {
            let nome = locale.file_name().unwrap_or(locale.as_os_str());
            let mostrato = format!("{prefisso}{}", nome.to_string_lossy());
            let Some(nome) = nome_remoto(nome) else {
                piano.escludi(mostrato, "nome non valido");
                continue;
            };
            let (collegamento, m) = match salvo(annulla, async {
                let l = fs::symlink_metadata(&locale).await?;
                Ok::<_, io::Error>((l.is_symlink(), fs::metadata(&locale).await?))
            })
            .await
            {
                Ok(x) => x,
                Err(Guasto::Annullata) => return Err(Guasto::Annullata),
                Err(Guasto::Errore(e)) => {
                    piano.escludi(mostrato, &e);
                    continue;
                }
            };
            let remoto = unisci(&dove, &nome);
            let qui = presenti.get(&dove).and_then(|p| p.get(&nome));
            if m.is_dir() {
                // Dentro una cartella un collegamento puo' portare in un giro senza fine.
                if collegamento && !scelto {
                    piano.escludi(mostrato, "collegamento a una cartella");
                    continue;
                }
                let contenuto = match qui {
                    Some(v) if v.cartella => match salvo(annulla, self.per_nome(&remoto)).await {
                        Ok(p) => p,
                        Err(Guasto::Annullata) => return Err(Guasto::Annullata),
                        Err(Guasto::Errore(e)) => {
                            piano.escludi(mostrato, &e);
                            continue;
                        }
                    },
                    Some(_) => {
                        piano.escludi(mostrato, "sul server c'è un file con lo stesso nome");
                        continue;
                    }
                    None => {
                        piano.cartelle.push(CartellaPiano {
                            locale: locale.clone(),
                            remoto: remoto.clone(),
                            mostrato: mostrato.clone(),
                            permessi: None,
                        });
                        HashMap::new()
                    }
                };
                presenti.insert(remoto.clone(), contenuto);
                let figli = salvo(annulla, async {
                    let mut figli = Vec::new();
                    let mut d = fs::read_dir(&locale).await?;
                    while let Some(f) = d.next_entry().await? {
                        figli.push(f.path());
                    }
                    Ok::<_, io::Error>(figli)
                })
                .await;
                match figli {
                    Ok(mut figli) => {
                        figli.sort_unstable_by(|a, b| b.cmp(a));
                        let prefisso = format!("{mostrato}/");
                        coda.extend(figli.into_iter().map(|f| (f, remoto.clone(), prefisso.clone(), false)));
                    }
                    Err(Guasto::Annullata) => return Err(Guasto::Annullata),
                    Err(Guasto::Errore(e)) => piano.escludi(mostrato, &e),
                }
            } else if !m.is_file() {
                piano.escludi(mostrato, "non è un file normale");
            } else if qui.is_some_and(|v| v.cartella) {
                piano.escludi(mostrato, "sul server c'è una cartella con lo stesso nome");
            } else {
                piano.file.push(FilePiano {
                    locale,
                    origine: Vec::new(),
                    remoto,
                    mostrato,
                    dimensione: m.len(),
                    modificato: secondi(m.modified()),
                    esistente: qui.map(|v| Esistente {
                        dimensione: v.dimensione,
                        modificato: v.modificato,
                    }),
                });
            }
        }
        Ok(piano)
    }

    async fn per_nome(&self, cartella: &[u8]) -> Result<HashMap<Vec<u8>, Voce>, ErroreSftp> {
        let voci = self.voci(cartella).await?;
        Ok(voci.into_iter().map(|v| (v.nome.clone(), v)).collect())
    }

    /// Prepara la copia dal server alla cartella locale `destinazione`.
    pub async fn prepara_scarico(
        &self,
        sorgenti: &[Vec<u8>],
        destinazione: &Path,
        annulla: &CancellationToken,
    ) -> Result<Piano, Guasto> {
        let mut piano = Piano::nuovo(Verso::Scarica);
        // Destinazioni gia' prese: nomi diversi sul server possono diventare lo stesso sul PC.
        let mut presi = HashSet::new();
        let mut coda: Vec<(Voce, PathBuf, String, bool)> = Vec::new();
        for p in sorgenti.iter().rev() {
            let nome = ultimo(p).to_vec();
            match salvo(annulla, self.s.metadata(p)).await {
                Ok(m) => coda.push((
                    voce(nome, p.clone(), &m, false),
                    destinazione.to_owned(),
                    String::new(),
                    true,
                )),
                Err(Guasto::Annullata) => return Err(Guasto::Annullata),
                Err(Guasto::Errore(e)) => piano.escludi(mostra(&nome), &e),
            }
        }
        while let Some((v, dove, prefisso, scelto)) = coda.pop() {
            let Some(nome) = nome_locale(&v.nome, cfg!(windows)) else {
                piano.escludi(format!("{prefisso}{}", mostra(&v.nome)), "nome non valido");
                continue;
            };
            let mut locale = dove.join(&nome);
            let mut n = 2;
            while !presi.insert(chiave_locale(&locale)) {
                locale = dove.join(numerato(&nome, n));
                n += 1;
            }
            let mostrato = format!("{prefisso}{}", locale.file_name().unwrap_or_default().to_string_lossy());
            let qui = salvo(annulla, async {
                match fs::metadata(&locale).await {
                    Ok(m) => Ok(Some(m)),
                    Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
                    Err(e) => Err(e),
                }
            })
            .await;
            let qui = match qui {
                Ok(q) => q,
                Err(Guasto::Annullata) => return Err(Guasto::Annullata),
                Err(Guasto::Errore(e)) => {
                    piano.escludi(mostrato, &e);
                    continue;
                }
            };
            if v.cartella {
                if v.collegamento && !scelto {
                    piano.escludi(mostrato, "collegamento a una cartella");
                    continue;
                }
                match &qui {
                    Some(m) if !m.is_dir() => {
                        piano.escludi(mostrato, "sul PC c'è un file con lo stesso nome");
                        continue;
                    }
                    Some(_) => {}
                    None => piano.cartelle.push(CartellaPiano {
                        locale: locale.clone(),
                        remoto: v.percorso.clone(),
                        mostrato: mostrato.clone(),
                        permessi: None,
                    }),
                }
                match salvo(annulla, self.voci(&v.percorso)).await {
                    Ok(mut figli) => {
                        figli.sort_unstable_by(|a, b| b.nome.cmp(&a.nome));
                        let prefisso = format!("{mostrato}/");
                        coda.extend(figli.into_iter().map(|f| (f, locale.clone(), prefisso.clone(), false)));
                    }
                    Err(Guasto::Annullata) => return Err(Guasto::Annullata),
                    Err(Guasto::Errore(e)) => piano.escludi(mostrato, &e),
                }
            } else if !v.normale {
                piano.escludi(mostrato, "non è un file normale");
            } else if qui.as_ref().is_some_and(|m| m.is_dir()) {
                piano.escludi(mostrato, "sul PC c'è una cartella con lo stesso nome");
            } else {
                piano.file.push(FilePiano {
                    locale,
                    origine: Vec::new(),
                    remoto: v.percorso,
                    mostrato,
                    dimensione: v.dimensione,
                    modificato: v.modificato,
                    esistente: qui.map(|m| Esistente {
                        dimensione: m.len(),
                        modificato: secondi(m.modified()),
                    }),
                });
            }
        }
        Ok(piano)
    }

    /// Prepara la copia dentro il server, nella cartella `destinazione`. Nella cartella in cui sta
    /// gia', un elemento si copia con un altro nome.
    pub async fn prepara_duplicato(
        &self,
        sorgenti: &[Vec<u8>],
        destinazione: &[u8],
        annulla: &CancellationToken,
    ) -> Result<Piano, Guasto> {
        let mut piano = Piano::nuovo(Verso::Duplica);
        let destinazione = salvo(annulla, self.s.canonicalize(destinazione)).await?.into_bytes();
        let mut presenti: HashMap<Vec<u8>, HashMap<Vec<u8>, Voce>> = HashMap::new();
        let mut qui = salvo(annulla, self.per_nome(&destinazione)).await?;
        let mut coda: Vec<DaDuplicare> = Vec::new();
        for p in sorgenti {
            let nome = ultimo(p).to_vec();
            let letta = salvo(annulla, async {
                let m = self.s.metadata(p).await?;
                let vero = self.s.canonicalize(p).await?.into_bytes();
                let dove = self.s.canonicalize(genitore(p).unwrap_or_default()).await?;
                Ok::<_, ErroreSftp>((m, vero, dove.into_bytes()))
            })
            .await;
            let (m, vero, dove) = match letta {
                Ok(x) => x,
                Err(Guasto::Annullata) => return Err(Guasto::Annullata),
                Err(Guasto::Errore(e)) => {
                    piano.escludi(mostra(&nome), &e);
                    continue;
                }
            };
            if m.is_dir() && dentro(&destinazione, &vero) {
                piano.escludi(mostra(&nome), "una cartella non si può copiare dentro se stessa");
                continue;
            }
            let mut nuovo = nome.clone();
            if dove == destinazione {
                let mut n = 2;
                while qui.contains_key(&nuovo) {
                    nuovo = if m.is_dir() {
                        [&nome[..], format!(" ({n})").as_bytes()].concat()
                    } else {
                        numerato_remoto(&nome, n)
                    };
                    n += 1;
                }
                // Il nome e' preso anche per gli altri elementi scelti: qui non conta di cosa.
                let v = voce(nuovo.clone(), Vec::new(), &m, false);
                qui.insert(nuovo.clone(), v);
            }
            coda.push((
                voce(nome, p.clone(), &m, false),
                destinazione.clone(),
                nuovo,
                String::new(),
                true,
            ));
        }
        // Un nome appena scelto non e' un conflitto con se stesso.
        qui.retain(|_, v| !v.percorso.is_empty());
        presenti.insert(destinazione, qui);
        coda.reverse();
        while let Some((v, dove, nome, prefisso, scelto)) = coda.pop() {
            let mostrato = format!("{prefisso}{}", mostra(&nome));
            let remoto = unisci(&dove, &nome);
            let qui = presenti.get(&dove).and_then(|p| p.get(&nome));
            if v.cartella {
                if v.collegamento && !scelto {
                    piano.escludi(mostrato, "collegamento a una cartella");
                    continue;
                }
                let contenuto = match qui {
                    Some(q) if q.cartella => salvo(annulla, self.per_nome(&remoto)).await,
                    Some(_) => {
                        piano.escludi(mostrato, "c'è già un file con lo stesso nome");
                        continue;
                    }
                    None => Ok(HashMap::new()),
                };
                let nuova = qui.is_none();
                let letti = match contenuto {
                    Ok(c) => {
                        presenti.insert(remoto.clone(), c);
                        salvo(annulla, async {
                            let m = self.s.metadata(&v.percorso).await?;
                            Ok::<_, ErroreSftp>((m.permissions, self.voci(&v.percorso).await?))
                        })
                        .await
                    }
                    Err(g) => Err(g),
                };
                match letti {
                    Ok((permessi, mut figli)) => {
                        if nuova {
                            piano.cartelle.push(CartellaPiano {
                                locale: PathBuf::new(),
                                remoto: remoto.clone(),
                                mostrato: mostrato.clone(),
                                permessi,
                            });
                        }
                        figli.sort_unstable_by(|a, b| b.nome.cmp(&a.nome));
                        let prefisso = format!("{mostrato}/");
                        coda.extend(figli.into_iter().map(|f| {
                            let nome = f.nome.clone();
                            (f, remoto.clone(), nome, prefisso.clone(), false)
                        }));
                    }
                    Err(Guasto::Annullata) => return Err(Guasto::Annullata),
                    Err(Guasto::Errore(e)) => piano.escludi(mostrato, &e),
                }
            } else if !v.normale {
                piano.escludi(mostrato, "non è un file normale");
            } else if qui.is_some_and(|q| q.cartella) {
                piano.escludi(mostrato, "c'è già una cartella con lo stesso nome");
            } else {
                piano.file.push(FilePiano {
                    locale: PathBuf::new(),
                    origine: v.percorso,
                    remoto,
                    mostrato,
                    dimensione: v.dimensione,
                    modificato: v.modificato,
                    esistente: qui.map(|q| Esistente {
                        dimensione: q.dimensione,
                        modificato: q.modificato,
                    }),
                });
            }
        }
        Ok(piano)
    }

    /// Cambia nome a un file o a una cartella, che resta dov'e'. Non sostituisce mai nulla.
    pub async fn rinomina(&self, percorso: &[u8], nome: &str) -> Result<(), String> {
        let nome = nome.as_bytes();
        if nome.is_empty() || nome == b"." || nome == b".." || nome.iter().any(|b| matches!(b, b'/' | 0)) {
            return Err("nome non valido".into());
        }
        let dove = genitore(percorso).ok_or("la radice non si rinomina")?;
        let nuovo = unisci(&dove, nome);
        if nuovo == percorso {
            return Ok(());
        }
        if self.esiste(&nuovo).await.map_err(|e| testo(&e))? {
            return Err("c'è già un elemento con questo nome".into());
        }
        self.s.rename(percorso, nuovo).await.map_err(|e| testo(&e))
    }

    /// Elenca cio' che si eliminerebbe, cartelle comprese di tutto il contenuto. I collegamenti non
    /// si seguono mai.
    pub async fn prepara_elimina(
        &self,
        sorgenti: &[Vec<u8>],
        annulla: &CancellationToken,
    ) -> Result<PianoElimina, Guasto> {
        let mut piano = PianoElimina::default();
        let mut coda: Vec<(Vec<u8>, String, Option<FileAttributes>)> = sorgenti
            .iter()
            .rev()
            .map(|p| (p.clone(), mostra(ultimo(p)), None))
            .collect();
        while let Some((p, mostrato, m)) = coda.pop() {
            // Senza il tipo nell'elenco si chiede, sempre del collegamento e non di cio' a cui porta.
            let letta = salvo(annulla, async {
                let m = match m {
                    Some(m) if m.permissions.is_some() => m,
                    _ => self.s.symlink_metadata(&p).await?,
                };
                if !m.is_dir() || m.is_symlink() {
                    return Ok(None);
                }
                self.s.read_dir(&p).await.map(Some)
            })
            .await;
            match letta {
                Ok(None) => piano.file.push((p, mostrato)),
                Ok(Some(figli)) => {
                    coda.extend(figli.map(|f| {
                        let nome = f.file_name().into_bytes();
                        let mostrato = format!("{mostrato}/{}", mostra(&nome));
                        (unisci(&p, &nome), mostrato, Some(f.metadata()))
                    }));
                    piano.cartelle.push((p, mostrato));
                }
                Err(Guasto::Annullata) => return Err(Guasto::Annullata),
                Err(Guasto::Errore(e)) => piano.esclusi.push((p, mostrato, e)),
            }
        }
        Ok(piano)
    }

    /// Elimina cio' che c'e' nel piano, e solo quello: una cartella in cui nel frattempo e' arrivato
    /// altro resta. In [`Esito::copiati`] c'e' quanti elementi non ci sono piu'.
    pub async fn elimina(
        &self,
        piano: PianoElimina,
        annulla: &CancellationToken,
        avvisa: &mut (dyn FnMut(Avanzamento) + Send),
    ) -> Esito {
        let mut esito = Esito::default();
        // Cartelle che non si svuotano.
        let mut piene = HashSet::new();
        let mut racconto = Racconto {
            stato: Avanzamento {
                file_totali: (piano.file.len() + piano.cartelle.len()) as u64,
                ..Avanzamento::default()
            },
            ultimo: None,
            avvisa,
        };
        for (p, mostrato, motivo) in piano.esclusi {
            piene.extend(genitore(&p));
            esito.errori.push((mostrato, motivo));
        }
        racconto.racconta(true);
        let mut file = piano.file.into_iter();
        loop {
            // Un gruppo partito si aspetta tutto: cosi' si sa cosa e' stato tolto.
            let mut insieme = JoinSet::new();
            for (p, mostrato) in file.by_ref().take(RISOLTI_INSIEME) {
                let s = self.s.clone();
                insieme.spawn(async move { (s.remove_file(&p).await, p, mostrato) });
            }
            if insieme.is_empty() {
                break;
            }
            while let Some(Ok((r, p, mostrato))) = insieme.join_next().await {
                self.tolto(r, p, mostrato, &mut piene, &mut racconto, &mut esito);
            }
            if self.e_finita() || annulla.is_cancelled() {
                break;
            }
        }
        for (p, mostrato) in piano.cartelle.into_iter().rev() {
            if self.e_finita() || annulla.is_cancelled() {
                break;
            }
            if piene.contains(&p) {
                piene.extend(genitore(&p));
                esito.errori.push((mostrato, "contiene elementi non eliminati".into()));
                continue;
            }
            let r = self.s.remove_dir(&p).await;
            self.tolto(r, p, mostrato, &mut piene, &mut racconto, &mut esito);
        }
        let mancano = racconto.stato.file < racconto.stato.file_totali;
        esito.interrotta = mancano && self.e_finita();
        esito.annullata = mancano && !esito.interrotta && annulla.is_cancelled();
        racconto.racconta(true);
        esito
    }

    fn tolto(
        &self,
        r: Result<(), ErroreSftp>,
        p: Vec<u8>,
        mostrato: String,
        piene: &mut HashSet<Vec<u8>>,
        racconto: &mut Racconto<'_>,
        esito: &mut Esito,
    ) {
        racconto.stato.corrente.clone_from(&mostrato);
        match r {
            Ok(()) => esito.copiati += 1,
            // Tolto da qualcun altro nel frattempo: e' cio' che si voleva.
            Err(e) if manca(&e) => esito.copiati += 1,
            Err(e) => {
                piene.extend(genitore(&p));
                esito.errori.push((mostrato, testo(&e)));
            }
        }
        racconto.stato.file += 1;
        racconto.racconta(false);
    }

    /// Esegue un piano. `azioni` dice cosa fare dei file che esistono gia', nell'ordine in cui
    /// compaiono nel piano; quelli senza una scelta si saltano.
    pub async fn esegui(
        &self,
        piano: &Piano,
        azioni: &[Azione],
        annulla: &CancellationToken,
        avvisa: &mut (dyn FnMut(Avanzamento) + Send),
    ) -> Esito {
        let mut esito = Esito {
            errori: piano.esclusi.clone(),
            ..Esito::default()
        };
        let mut azioni = azioni.iter().copied();
        let mut da_fare = Vec::new();
        for f in &piano.file {
            match f.esistente.as_ref().map(|_| azioni.next().unwrap_or(Azione::Salta)) {
                Some(Azione::Salta) => esito.saltati += 1,
                a => da_fare.push((f, a)),
            }
        }
        // Un file rinominato non deve prendere il posto di uno che arriva dopo.
        let presi: HashSet<String> = match piano.verso {
            Verso::Carica | Verso::Duplica => piano.file.iter().map(|f| mostra(&f.remoto)).collect(),
            Verso::Scarica => piano.file.iter().map(|f| chiave_locale(&f.locale)).collect(),
        };
        let mut racconto = Racconto {
            stato: Avanzamento {
                file_totali: da_fare.len() as u64,
                byte_totali: da_fare.iter().map(|(f, _)| f.dimensione).sum(),
                ..Avanzamento::default()
            },
            ultimo: None,
            avvisa,
        };
        racconto.racconta(true);
        for c in &piano.cartelle {
            let r = match piano.verso {
                Verso::Carica | Verso::Duplica => salvo(annulla, self.crea_cartella(&c.remoto, c.permessi)).await,
                Verso::Scarica => salvo(annulla, fs::create_dir_all(&c.locale)).await,
            };
            if self.ferma(r, &c.mostrato, &mut esito).await {
                return esito;
            }
        }
        let mut finiti = 0;
        for (f, azione) in da_fare {
            racconto.stato.corrente.clone_from(&f.mostrato);
            racconto.racconta(false);
            let r = match piano.verso {
                Verso::Carica | Verso::Duplica => self.carica(f, azione, &presi, annulla, &mut racconto).await,
                Verso::Scarica => self.scarica(f, azione, &presi, annulla, &mut racconto).await,
            };
            if r.is_ok() {
                esito.copiati += 1;
            }
            if self.ferma(r, &f.mostrato, &mut esito).await {
                return esito;
            }
            racconto.stato.file += 1;
            // Un file cresciuto, accorciato o non riuscito non deve sfasare il totale.
            finiti += f.dimensione;
            racconto.stato.byte = finiti;
        }
        racconto.racconta(true);
        esito
    }

    /// Annota un errore. Vero se non ha senso proseguire con gli altri file.
    async fn ferma(&self, r: Result<(), Guasto>, cosa: &str, esito: &mut Esito) -> bool {
        match r {
            Ok(()) => return false,
            Err(Guasto::Annullata) => {
                esito.annullata = true;
                return true;
            }
            Err(Guasto::Errore(e)) => esito.errori.push((cosa.to_owned(), e)),
        }
        esito.interrotta = self.e_finita();
        esito.interrotta
    }

    /// `permessi`: quelli della cartella che si copia, che la copia non deve allargare.
    async fn crea_cartella(&self, p: &[u8], permessi: Option<u32>) -> Result<(), ErroreSftp> {
        match self.s.create_dir(p).await {
            Ok(()) => {}
            // Creata nel frattempo da qualcun altro.
            Err(_) if self.s.metadata(p).await.is_ok_and(|m| m.is_dir()) => return Ok(()),
            r => return r,
        }
        if let (Some(suoi), Some(ora)) = (permessi, self.s.metadata(p).await?.permissions) {
            // Chi copia deve poterci scrivere dentro.
            let giusti = (ora & suoi & 0o777) | 0o700;
            if giusti != ora & 0o7777 {
                let m = FileAttributes {
                    permissions: Some(giusti),
                    ..FileAttributes::empty()
                };
                self.s.set_metadata(p, m).await?;
            }
        }
        Ok(())
    }

    async fn esiste(&self, p: &[u8]) -> Result<bool, ErroreSftp> {
        match self.s.symlink_metadata(p).await {
            Ok(_) => Ok(true),
            Err(e) if manca(&e) => Ok(false),
            Err(e) => Err(e),
        }
    }

    async fn carica(
        &self,
        f: &FilePiano,
        azione: Option<Azione>,
        presi: &HashSet<String>,
        annulla: &CancellationToken,
        racconto: &mut Racconto<'_>,
    ) -> Result<(), Guasto> {
        let mut attesi = None;
        let mut permessi = None;
        let mut da: Box<dyn AsyncRead + Unpin + Send> = if f.origine.is_empty() {
            Box::new(salvo(annulla, fs::File::open(&f.locale)).await?)
        } else {
            let da = salvo(annulla, self.s.open(&f.origine)).await?;
            let m = salvo(annulla, da.metadata()).await?;
            attesi = m.size;
            permessi = m.permissions.map(|p| p & 0o777);
            Box::new(da)
        };
        let mut a = f.remoto.clone();
        let mut prima = None;
        match azione {
            Some(Azione::Sovrascrivi) => {
                // Un collegamento resta tale: si sostituisce il file a cui porta.
                a = salvo(annulla, self.s.canonicalize(&a)).await?.into_bytes();
                prima = Some(salvo(annulla, self.s.metadata(&a)).await?);
            }
            Some(_) => {
                let dove = genitore(&a).unwrap_or_default();
                let mut n = 2;
                loop {
                    a = unisci(&dove, &numerato_remoto(ultimo(&f.remoto), n));
                    if !presi.contains(&mostra(&a)) && !salvo(annulla, self.esiste(&a)).await? {
                        break;
                    }
                    n += 1;
                }
            }
            None => {}
        }
        let dove = genitore(&a).unwrap_or_default();
        let parte = unisci(&dove, provvisorio(PROVVISORIO).as_bytes());
        // Finche' non ha i permessi del file che sostituisce, lo legge solo chi lo scrive. La copia di
        // un file del server nasce con i suoi, meno quelli che il server toglie a ogni file nuovo.
        let riservato = FileAttributes {
            permissions: prima.as_ref().map(|_| 0o600).or(permessi),
            ..FileAttributes::empty()
        };
        let nuovo = OpenFlags::CREATE | OpenFlags::EXCLUDE | OpenFlags::WRITE;
        let remoto = salvo(annulla, self.s.open_with_flags_and_attributes(&parte, nuovo, riservato))
            .await
            .map_err(|g| match g {
                Guasto::Errore(e) => Guasto::Errore(format!("non posso creare file in {}: {e}", mostra(&dove))),
                g => g,
            });
        let remoto = match remoto {
            Ok(r) => r,
            Err(g) => {
                // Annullando, il server puo' averlo creato lo stesso.
                if g == Guasto::Annullata {
                    self.pulisci(&parte).await;
                }
                return Err(g);
            }
        };
        let r = async {
            self.riempi(&mut *da, remoto, &parte, attesi, annulla, racconto).await?;
            salvo(annulla, self.come_prima(&parte, prima.as_ref())).await?;
            if let Some(t) = f.modificato {
                let data = FileAttributes {
                    atime: Some(t),
                    mtime: Some(t),
                    ..FileAttributes::empty()
                };
                // Non tutti i server lo permettono: la copia vale lo stesso.
                let _ = self.s.set_metadata(&parte, data).await;
            }
            if annulla.is_cancelled() {
                return Err(Guasto::Annullata);
            }
            // Da qui non si annulla piu': lo scambio va finito.
            self.metti_al_posto(&parte, &a, prima.is_some()).await
        }
        .await;
        if r.is_err() {
            self.pulisci(&parte).await;
        }
        r
    }

    async fn riempi(
        &self,
        da: &mut (dyn AsyncRead + Unpin + Send),
        mut a: FileRemoto,
        parte: &[u8],
        attesi: Option<u64>,
        annulla: &CancellationToken,
        racconto: &mut Racconto<'_>,
    ) -> Result<(), Guasto> {
        let mut inviati = 0u64;
        let mut blocco = vec![0; 128 * 1024];
        loop {
            let n = salvo(annulla, da.read(&mut blocco)).await?;
            if n == 0 {
                break;
            }
            salvo(annulla, a.write_all(&blocco[..n])).await?;
            inviati += n as u64;
            racconto.byte(n);
        }
        if let Some(x) = attesi.filter(|x| *x > inviati) {
            return Err(format!("sono arrivati {inviati} byte su {x}").into());
        }
        // Aspetta la conferma di ogni scrittura.
        salvo(annulla, a.shutdown()).await?;
        let arrivati = salvo(annulla, self.s.metadata(parte)).await?.size;
        match arrivati {
            Some(x) if x != inviati => Err(format!("sul server sono arrivati {x} byte su {inviati}").into()),
            _ => Ok(()),
        }
    }

    /// Proprietario e permessi del file che si sostituisce. Se non si possono mantenere non si
    /// sostituisce: un servizio potrebbe non riuscire piu' a leggere il suo file.
    async fn come_prima(&self, parte: &[u8], prima: Option<&FileAttributes>) -> Result<(), Guasto> {
        let Some(prima) = prima else { return Ok(()) };
        let ora = self.s.metadata(parte).await?;
        if let (Some(uid), Some(gid)) = (prima.uid, prima.gid)
            && (ora.uid, ora.gid) != (prima.uid, prima.gid)
        {
            let proprietario = FileAttributes {
                uid: Some(uid),
                gid: Some(gid),
                ..FileAttributes::empty()
            };
            if self.s.set_metadata(parte, proprietario).await.is_err() {
                return Err(
                    "sul server è di un altro utente o gruppo, che andrebbe perso: non l'ho toccato"
                        .to_owned()
                        .into(),
                );
            }
        }
        if let Some(p) = prima.permissions {
            let permessi = FileAttributes {
                permissions: Some(p & 0o7777),
                ..FileAttributes::empty()
            };
            self.s.set_metadata(parte, permessi).await?;
        }
        Ok(())
    }

    async fn metti_al_posto(&self, parte: &[u8], a: &[u8], sostituisci: bool) -> Result<(), Guasto> {
        if !sostituisci {
            if self.esiste(a).await? {
                return Err("nel frattempo è comparso un file con questo nome".to_owned().into());
            }
            return Ok(self.s.rename(parte, a).await?);
        }
        if self.s.posix_rename(parte, a).await? {
            return Ok(());
        }
        // Il server non sa sostituire in un colpo solo: il file di prima si mette da parte finche'
        // il nuovo non e' al suo posto.
        let scorta = unisci(&genitore(a).unwrap_or_default(), provvisorio("prima").as_bytes());
        self.s.rename(a, &scorta).await?;
        if let Err(e) = self.s.rename(parte, a).await {
            if self.s.rename(&scorta, a).await.is_err() {
                return Err(format!("{}; il file di prima è in {}", testo(&e), mostra(&scorta)).into());
            }
            return Err(e.into());
        }
        let _ = self.s.remove_file(&scorta).await;
        Ok(())
    }

    /// Toglie un file provvisorio dal server, se si puo' ancora.
    async fn pulisci(&self, parte: &[u8]) {
        if !self.e_finita() {
            let _ = tokio::time::timeout(Duration::from_secs(10), self.s.remove_file(parte)).await;
        }
    }

    async fn scarica(
        &self,
        f: &FilePiano,
        azione: Option<Azione>,
        presi: &HashSet<String>,
        annulla: &CancellationToken,
        racconto: &mut Racconto<'_>,
    ) -> Result<(), Guasto> {
        let mut da = salvo(annulla, self.s.open(&f.remoto)).await?;
        let attesi = salvo(annulla, da.metadata()).await?.size;
        let mut a = f.locale.clone();
        match azione {
            Some(Azione::Sovrascrivi) => {
                if fs::symlink_metadata(&a).await?.is_symlink() {
                    a = fs::canonicalize(&a).await?;
                }
            }
            Some(_) => {
                let nome = f.locale.file_name().unwrap_or_default().to_string_lossy().into_owned();
                let mut n = 2;
                loop {
                    a.set_file_name(numerato(&nome, n));
                    if !presi.contains(&chiave_locale(&a)) && !fs::try_exists(&a).await? {
                        break;
                    }
                    n += 1;
                }
            }
            None => {}
        }
        let parte = a.with_file_name(provvisorio(PROVVISORIO));
        let r = async {
            let mut locale = fs::File::create_new(&parte).await?;
            let mut arrivati = 0u64;
            let mut blocco = vec![0; 128 * 1024];
            loop {
                let n = salvo(annulla, da.read(&mut blocco)).await?;
                if n == 0 {
                    break;
                }
                locale.write_all(&blocco[..n]).await?;
                arrivati += n as u64;
                racconto.byte(n);
            }
            if let Some(x) = attesi.filter(|x| *x > arrivati) {
                return Err(format!("sono arrivati {arrivati} byte su {x}").into());
            }
            locale.flush().await?;
            if let Some(t) = f.modificato {
                let quando = UNIX_EPOCH + Duration::from_secs(t.into());
                let _ = locale.into_std().await.set_modified(quando);
            } else {
                drop(locale.into_std().await);
            }
            if azione != Some(Azione::Sovrascrivi) && fs::try_exists(&a).await? {
                return Err("nel frattempo è comparso un file con questo nome".to_owned().into());
            }
            if annulla.is_cancelled() {
                return Err(Guasto::Annullata);
            }
            Ok(fs::rename(&parte, &a).await?)
        }
        .await;
        if r.is_err() {
            let _ = fs::remove_file(&parte).await;
        }
        r
    }
}

fn voce(nome: Vec<u8>, percorso: Vec<u8>, m: &FileAttributes, collegamento: bool) -> Voce {
    Voce {
        nome,
        percorso,
        cartella: m.is_dir(),
        collegamento,
        // Un server che non dice il tipo non puo' far copiare meno del dovuto.
        normale: m.is_regular() || m.permissions.is_none(),
        dimensione: m.len(),
        modificato: m.mtime,
    }
}

impl Piano {
    fn nuovo(verso: Verso) -> Self {
        Self {
            verso,
            cartelle: Vec::new(),
            file: Vec::new(),
            esclusi: Vec::new(),
        }
    }

    fn escludi(&mut self, cosa: String, motivo: &str) {
        self.esclusi.push((cosa, motivo.to_owned()));
    }

    /// I file che nella destinazione esistono gia'.
    pub fn conflitti(&self) -> impl Iterator<Item = (&FilePiano, &Esistente)> {
        self.file.iter().filter_map(|f| Some((f, f.esistente.as_ref()?)))
    }

    /// Niente da copiare e niente da creare.
    pub fn vuoto(&self) -> bool {
        self.file.is_empty() && self.cartelle.is_empty()
    }
}

#[cfg(test)]
mod test {
    use super::*;

    #[test]
    fn i_nomi_remoti_non_escono_dalla_cartella() {
        let w = |n: &[u8]| nome_locale(n, true);
        let u = |n: &[u8]| nome_locale(n, false);
        for n in [&b""[..], b".", b".."] {
            assert_eq!((w(n), u(n)), (None, None));
        }
        assert_eq!(u(b"../x").unwrap(), ".._x");
        assert_eq!(u(b"a\\b:c").unwrap(), "a\\b:c");
        assert_eq!(w(b"..\\..\\x").unwrap(), ".._.._x");
        assert_eq!(w(b"C:\\x").unwrap(), "C__x");
        assert_eq!(w(b"file.txt:nascosto").unwrap(), "file.txt_nascosto");
        assert_eq!(w(b"...").unwrap(), "___");
        assert_eq!(w(b"nota. ").unwrap(), "nota__");
        assert_eq!(w(b"con").unwrap(), "_con");
        assert_eq!(w(b"NUL.txt").unwrap(), "_NUL.txt");
        assert_eq!(w(b"com1.log").unwrap(), "_com1.log");
        assert_eq!(w(b"comune.log").unwrap(), "comune.log");
        assert_eq!(w("perché €.txt".as_bytes()).unwrap(), "perché €.txt");
    }

    #[test]
    fn dentro_una_cartella() {
        assert!(dentro(b"/a/b", b"/a/b") && dentro(b"/a/b/c", b"/a/b") && dentro(b"/a", b"/"));
        assert!(!dentro(b"/a/bc", b"/a/b") && !dentro(b"/a", b"/a/b"));
    }

    #[test]
    fn percorsi_e_nomi_numerati() {
        assert_eq!(unisci(b"/", b"a"), b"/a");
        assert_eq!(unisci(b"/a", b"b"), b"/a/b");
        assert_eq!(genitore(b"/a/b").unwrap(), b"/a");
        assert_eq!(genitore(b"/a").unwrap(), b"/");
        assert_eq!(genitore(b"/"), None);
        assert_eq!(numerato("a.tar.gz", 2), "a.tar (2).gz");
        assert_eq!(numerato(".bashrc", 3), ".bashrc (3)");
        assert_eq!(numerato_remoto(b"a\xff.txt", 2), b"a\xff (2).txt");
        assert_eq!(numerato_remoto(b"LEGGIMI", 2), b"LEGGIMI (2)");
    }
}
