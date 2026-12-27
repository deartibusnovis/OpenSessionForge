//! Archivio locale: l'albero importato salvato in JSON sul dispositivo.
//!
//! Regola di sicurezza: nell'archivio non finiscono segreti. Prima della scrittura si svuotano
//! i valori delle chiavi segrete conservate dal file originale (password, passphrase, PIN,
//! righe inviate da Expect/Send), che arriveranno nel vault (R01, R04, R10).
//! La scrittura passa da un file temporaneo rinominato, cosi' un'interruzione non lascia
//! un archivio troncato.

use std::collections::BTreeMap;
use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::albero::{Albero, Errore, Id, Nodo, Proprieta, Protocollo, Tipo};
use crate::cestino::{Luogo, Tolto};

/// Versione piu' recente del formato. La 2 aggiunge i passi dopo il login (R10), la 3 i dati scritti nell'app
/// al posto di quelli importati, la 4 gli appunti RDP, la 5 colore e gruppo delle schede, la 6 l'area di lavoro
/// (R13), la 7 il blocco per inattivita' (R15), la 8 le sessioni SFTP (R08), la 9 il cestino, la 10 l'accesso degli
/// agenti AI (R17), la 11 le voci archiviate, la 12 le sessioni disattivate, la 13 i
/// Quick Commands (R07). Ogni numero e' di una sola aggiunta:
/// un'app che non la conosce rifiuta il file.
pub const VERSIONE: u32 = 13;

/// Solo la versione, per sapere cosa si sta per sovrascrivere.
#[derive(Deserialize)]
struct SoloVersione {
    versione: u32,
}

#[derive(Serialize, Deserialize)]
struct FileArchivio {
    versione: u32,
    /// Cartella o file da cui e' stato importato l'albero.
    sorgente: String,
    /// Nodi ordinati dalla radice verso le foglie.
    nodi: Vec<Nodo>,
    /// Cartelle e sessioni eliminate o archiviate (campo `luogo`), che si possono ripristinare.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    cestino: Vec<Tolto>,
    /// Percorsi importati da Xshell ed eliminati per sempre.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    tolti: BTreeMap<Id, String>,
}

#[derive(Debug)]
pub struct Archivio {
    pub albero: Albero,
    pub sorgente: String,
}

#[derive(Debug)]
pub enum ErroreArchivio {
    Io(io::Error),
    Formato(String),
    VersioneNonSupportata(u32),
    Albero(Errore),
}

impl fmt::Display for ErroreArchivio {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io(e) => write!(f, "archivio: {e}"),
            Self::Formato(e) => write!(f, "archivio non leggibile: {e}"),
            Self::VersioneNonSupportata(v) => write!(f, "archivio in formato {v}, supportato fino a {VERSIONE}"),
            Self::Albero(e) => write!(f, "archivio incoerente: {e:?}"),
        }
    }
}

impl std::error::Error for ErroreArchivio {}

impl From<io::Error> for ErroreArchivio {
    fn from(e: io::Error) -> Self {
        Self::Io(e)
    }
}

/// Vero per le chiavi il cui valore e' un segreto e non deve uscire dal vault.
pub fn chiave_segreta(chiave: &str) -> bool {
    let c = chiave.to_ascii_lowercase();
    c.contains("password") || c.contains("passphrase") || c.ends_with("pin") || c.starts_with("expectsend_send_")
}

/// Copia del nodo con i valori segreti dell'originale svuotati (le chiavi restano).
pub fn senza_segreti(nodo: &Nodo) -> Nodo {
    let mut n = nodo.clone();
    for s in &mut n.originale {
        for (k, v) in &mut s.chiavi {
            if chiave_segreta(k) {
                v.clear();
            }
        }
    }
    n
}

/// Percorso predefinito: `%APPDATA%\OpenSessionForge\archivio.json` su Windows,
/// `$XDG_CONFIG_HOME/opensessionforge/archivio.json` (o `~/.config/...`) altrove.
pub fn percorso_predefinito() -> Option<PathBuf> {
    let var = |k: &str| std::env::var_os(k).filter(|v| !v.is_empty()).map(PathBuf::from);
    if cfg!(windows) {
        return var("APPDATA").map(|d| d.join("OpenSessionForge").join("archivio.json"));
    }
    let base = var("XDG_CONFIG_HOME").or_else(|| var("HOME").map(|h| h.join(".config")))?;
    Some(base.join("opensessionforge").join("archivio.json"))
}

/// Salva l'albero senza segreti.
pub fn salva(percorso: &Path, albero: &Albero, sorgente: &str) -> Result<(), ErroreArchivio> {
    let mut nodi: Vec<Nodo> = Vec::with_capacity(albero.len());
    let mut livello: Vec<Option<String>> = vec![None];
    while !livello.is_empty() {
        let mut prossimo = Vec::new();
        for g in &livello {
            for n in albero.nodi().filter(|n| n.genitore == *g) {
                nodi.push(senza_segreti(n));
                prossimo.push(Some(n.id.clone()));
            }
        }
        livello = prossimo;
    }
    let cestino: Vec<Tolto> = albero
        .fuori()
        .map(|t| Tolto {
            nodo: senza_segreti(&t.nodo),
            ..t.clone()
        })
        .collect();
    let tolti = albero.cancellati().clone();
    let versione = versione_per(&nodi, &cestino, &tolti);
    let file = FileArchivio {
        versione,
        sorgente: sorgente.to_owned(),
        nodi,
        cestino,
        tolti,
    };
    let json = serde_json::to_vec_pretty(&file).map_err(|e| ErroreArchivio::Formato(e.to_string()))?;
    if let Some(cartella) = percorso.parent() {
        fs::create_dir_all(cartella)?;
    }
    conserva_precedente(percorso, versione)?;
    let temporaneo = percorso.with_extension("json.tmp");
    fs::write(&temporaneo, json)?;
    fs::rename(&temporaneo, percorso)?;
    Ok(())
}

/// La versione piu' bassa del formato che contiene tutto l'albero, archiviati e cestino compresi.
pub fn versione_minima(albero: &Albero) -> u32 {
    let nodi: Vec<Nodo> = albero.nodi().cloned().collect();
    let cestino: Vec<Tolto> = albero.fuori().cloned().collect();
    versione_per(&nodi, &cestino, albero.cancellati())
}

fn versione_per(nodi: &[Nodo], cestino: &[Tolto], tolti: &BTreeMap<Id, String>) -> u32 {
    // Si scrive la versione piu' bassa che basta, leggibile anche dalle app precedenti. Un'app che
    // non conosce passi o dati propri li ignorerebbe e li perderebbe al primo salvataggio.
    let usa = |p: Proprieta| nodi.iter().any(|n| !n.impostazione(p).eredita());
    let nel_cestino = |p: Proprieta| cestino.iter().any(|e| !e.nodo.impostazione(p).eredita());
    if usa(Proprieta::QuickCommands) || nel_cestino(Proprieta::QuickCommands) {
        13
    } else if usa(Proprieta::Stato) || nel_cestino(Proprieta::Stato) {
        12
    } else if cestino.iter().any(|t| t.luogo == Luogo::Archiviati) {
        11
    } else if usa(Proprieta::AccessoAi) || nel_cestino(Proprieta::AccessoAi) {
        10
    } else if !cestino.is_empty() || !tolti.is_empty() {
        9
    } else if nodi.iter().any(|n| n.tipo == Tipo::Sessione(Protocollo::Sftp)) {
        8
    } else if usa(Proprieta::BloccoInattivita) {
        7
    } else if usa(Proprieta::Area) {
        6
    } else if usa(Proprieta::Colore) || usa(Proprieta::Gruppo) {
        5
    } else if usa(Proprieta::Appunti) {
        4
    } else if nodi.iter().any(|n| !n.propri.vuoti()) {
        3
    } else if nodi.iter().any(|n| !n.passi.eredita()) {
        2
    } else {
        1
    }
}

/// Copia dell'archivio in un formato precedente, scritta una volta sola prima di passare al successivo.
pub fn percorso_copia(percorso: &Path, versione: u32) -> PathBuf {
    percorso.with_extension(format!("v{versione}.json"))
}

fn conserva_precedente(percorso: &Path, nuova: u32) -> io::Result<()> {
    let dati = match fs::read(percorso) {
        Ok(d) => d,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(e) => return Err(e),
    };
    let Ok(SoloVersione { versione }) = serde_json::from_slice(&dati) else {
        return Ok(());
    };
    let copia = percorso_copia(percorso, versione);
    if versione < nuova && !copia.exists() {
        fs::write(copia, dati)?;
    }
    Ok(())
}

/// Carica l'archivio, ricostruendo l'albero con gli stessi controlli dell'importazione.
pub fn carica(percorso: &Path) -> Result<Archivio, ErroreArchivio> {
    let dati = fs::read(percorso)?;
    let file: FileArchivio = serde_json::from_slice(&dati).map_err(|e| ErroreArchivio::Formato(e.to_string()))?;
    if file.versione > VERSIONE {
        return Err(ErroreArchivio::VersioneNonSupportata(file.versione));
    }
    let mut albero = Albero::new();
    for mut n in file.nodi {
        // Importata prima che l'app conoscesse SFTP.
        if let Tipo::Sessione(p) = &n.tipo {
            n.tipo = Tipo::Sessione(Protocollo::da_nome(p.nome()));
        }
        albero.aggiungi(senza_segreti(&n)).map_err(ErroreArchivio::Albero)?;
    }
    let cestino = file.cestino.into_iter().map(|t| Tolto {
        nodo: senza_segreti(&t.nodo),
        ..t
    });
    albero
        .carica_fuori(cestino.collect(), file.tolti)
        .map_err(ErroreArchivio::Albero)?;
    albero.verifica_passi().map_err(ErroreArchivio::Albero)?;
    Ok(Archivio {
        albero,
        sorgente: file.sorgente,
    })
}

#[cfg(test)]
mod test {
    use super::*;

    #[test]
    fn chiavi_segrete() {
        for k in [
            "Password",
            "Passphrase",
            "Pkcs11Pin",
            "ProxyPassword",
            "ExpectSend_Send_0",
        ] {
            assert!(chiave_segreta(k), "{k}");
        }
        for k in [
            "UserName",
            "Host",
            "ExpectSend_Expect_0",
            "ExpectSend_Hide_0",
            "Port",
            "AuthProfile",
            "KeepAlivePing",
        ] {
            assert!(!chiave_segreta(k), "{k}");
        }
    }
}
