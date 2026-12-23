//! Agenti AI (R17) verso Dart: il server MCP dell'app, in sola lettura, e i segreti da togliere da
//! cio' che leggono. Consensi per finestra e lettura del testo stanno in Dart, che ha gli schermi;
//! abbinamenti, revoca e blocco si controllano in `osf-mcp`, prima e dopo ogni lettura.

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};

use anyhow::{anyhow, Context, Result};
use flutter_rust_bridge::{frb, DartFnFuture};
use osf_mcp::app::{FinestraApp, Futuro, Interfaccia, Server};
use osf_mcp::nascosti::{Nascosti, Riga};
use osf_mcp::Domanda;
use osf_vault::{Segreto, Vault};

use super::albero::percorso_archivio;
use super::blocco;
use super::vault::file_vault;

/// Chiave del blocco di tutta l'app (R15), la stessa che usa Dart.
const APP: &str = "app";
const PONTE: &str = if cfg!(windows) {
    "osf-mcp.exe"
} else {
    "osf-mcp"
};

/// Password, risposte dei passi e testo digitato senza eco in una scheda.
#[frb(opaque)]
pub struct SegretiNascosti(pub(crate) Nascosti);

/// Una riga dello schermo, larga quanto il terminale se la successiva la continua.
pub struct RigaTesto {
    pub testo: String,
    /// Continua quella di prima, mandata a capo dal terminale.
    pub continua: bool,
    /// Scritta fino all'ultima colonna.
    pub piena: bool,
}

impl SegretiNascosti {
    #[frb(sync)]
    pub fn nuovo() -> SegretiNascosti {
        SegretiNascosti(Nascosti::default())
    }

    #[frb(sync)]
    pub fn aggiungi(&self, testo: String) {
        self.0.aggiungi(&testo);
    }

    /// Digitato di cui non si e' ancora vista l'eco: si nasconde finche' non arriva.
    #[frb(sync)]
    pub fn dubita(&self, testo: String) {
        self.0.dubita(&testo);
    }

    #[frb(sync)]
    pub fn visto(&self, testo: String) {
        self.0.visto(&testo);
    }

    /// Righe intere, senza segreti.
    #[frb(sync)]
    pub fn filtra(&self, righe: Vec<RigaTesto>) -> Vec<String> {
        let righe: Vec<Riga> = righe
            .into_iter()
            .map(|r| Riga {
                testo: r.testo,
                continua: r.continua,
                piena: r.piena,
            })
            .collect();
        self.0.filtra(&righe)
    }
}

/// Una finestra SSH aperta, collegata agli agenti o no.
pub struct FinestraMcp {
    pub chiave: String,
    pub nome: String,
    /// Percorso della sessione nell'albero.
    pub sessione: String,
    pub stato: String,
    pub leggibile: bool,
}

/// Cosa leggere di una finestra.
pub struct LetturaMcp {
    /// Vero per la parte visibile, falso per lo scrollback.
    pub schermo: bool,
    /// Segno restituito dalla lettura precedente, o "start" per partire dalla riga piu' vecchia.
    pub da: Option<String>,
    pub massimo: u32,
}

pub struct TestoMcp {
    pub nome: String,
    pub stato: String,
    /// Gia' passate da [`SegretiNascosti::filtra`].
    pub righe: Vec<String>,
    pub segno: String,
    pub restano: u32,
    /// Il segno ricevuto non vale piu': queste sono le ultime righe.
    pub ripartito: bool,
    pub colonne: u32,
    pub altezza: u32,
    pub schermo_intero: bool,
}

pub struct ClientMcp {
    pub id: String,
    pub nome: String,
    /// Millisecondi dal 1970.
    pub dal: i64,
    /// Ultima lettura da quando l'app e' aperta.
    pub ultimo: Option<i64>,
}

pub struct StatoMcp {
    pub attivo: bool,
    /// Consenso globale: tutte le sessioni SSH.
    pub tutte: bool,
    pub client: Vec<ClientMcp>,
}

/// Le funzioni di Dart viste dal server.
#[frb(ignore)]
struct VersoDart<A, F, L> {
    abbina: A,
    finestre: F,
    leggi: L,
}

impl<A, F, L> Interfaccia for VersoDart<A, F, L>
where
    A: Fn(String) -> DartFnFuture<bool> + Send + Sync + 'static,
    F: Fn() -> DartFnFuture<Vec<FinestraMcp>> + Send + Sync + 'static,
    L: Fn(String, LetturaMcp) -> DartFnFuture<Option<TestoMcp>> + Send + Sync + 'static,
{
    fn abbina(&self, nome: String) -> Futuro<bool> {
        (self.abbina)(nome)
    }

    fn finestre(&self) -> Futuro<Vec<FinestraApp>> {
        let f = (self.finestre)();
        Box::pin(async move {
            f.await
                .into_iter()
                .map(|f| FinestraApp {
                    chiave: f.chiave,
                    nome: f.nome,
                    sessione: f.sessione,
                    stato: f.stato,
                    leggibile: f.leggibile,
                })
                .collect()
        })
    }

    fn leggi(&self, chiave: String, domanda: Domanda) -> Futuro<Option<osf_mcp::Testo>> {
        let lettura = match domanda {
            Domanda::Elenco => return Box::pin(async { None }),
            Domanda::Schermo { .. } => LetturaMcp {
                schermo: true,
                da: None,
                massimo: 0,
            },
            Domanda::Righe { da, massimo, .. } => LetturaMcp {
                schermo: false,
                da,
                massimo,
            },
        };
        let f = (self.leggi)(chiave, lettura);
        Box::pin(async move {
            f.await.map(|t| osf_mcp::Testo {
                nome: t.nome,
                stato: t.stato,
                righe: t.righe,
                segno: t.segno,
                restano: t.restano,
                ripartito: t.ripartito,
                colonne: t.colonne,
                altezza: t.altezza,
                schermo_intero: t.schermo_intero,
            })
        })
    }

    fn bloccata(&self, chiave: Option<&str>) -> bool {
        blocco::bloccata(chiave.unwrap_or(APP))
    }
}

static SERVER: Mutex<Option<Arc<Server>>> = Mutex::new(None);

fn posto() -> MutexGuard<'static, Option<Arc<Server>>> {
    SERVER.lock().unwrap_or_else(|e| e.into_inner())
}

fn server() -> Result<Arc<Server>> {
    posto()
        .clone()
        .context("il server per gli agenti AI non è disponibile")
}

/// Prepara il server; ascolta solo se l'utente l'aveva acceso. Scelte e abbinamenti stanno in
/// `agenti.json` accanto all'archivio. `cartella` sostituisce quella del recapito nelle prove.
pub async fn avvia_mcp(
    archivio: Option<String>,
    cartella: Option<String>,
    abbina: impl Fn(String) -> DartFnFuture<bool> + Send + Sync + 'static,
    finestre: impl Fn() -> DartFnFuture<Vec<FinestraMcp>> + Send + Sync + 'static,
    leggi: impl Fn(String, LetturaMcp) -> DartFnFuture<Option<TestoMcp>> + Send + Sync + 'static,
) -> Result<()> {
    let file = percorso_archivio(archivio)?.with_file_name("agenti.json");
    let cartella = cartella
        .map(PathBuf::from)
        .or_else(osf_mcp::cartella)
        .context("cartella dei dati dell'utente non trovata")?;
    let interfaccia = VersoDart {
        abbina,
        finestre,
        leggi,
    };
    let nuovo = Server::nuovo(file, cartella, Box::new(interfaccia))?;
    let vecchio = posto().replace(nuovo.clone());
    if let Some(v) = vecchio {
        v.ferma();
    }
    nuovo
        .riprendi()
        .context("gli agenti AI non possono collegarsi")
}

#[frb(sync)]
pub fn stato_mcp() -> StatoMcp {
    match posto().as_ref() {
        Some(s) => StatoMcp {
            attivo: s.attivo(),
            tutte: s.tutte(),
            client: s
                .client()
                .into_iter()
                .map(|c| ClientMcp {
                    id: c.id,
                    nome: c.nome,
                    dal: c.dal * 1000,
                    ultimo: c.ultimo.map(|u| u * 1000),
                })
                .collect(),
        },
        None => StatoMcp {
            attivo: false,
            tutte: false,
            client: Vec::new(),
        },
    }
}

/// Accende o spegne il server. E' asincrona perche' l'ascolto vive nel runtime.
pub async fn attiva_mcp(si: bool) -> Result<()> {
    Ok(server()?.attiva(si)?)
}

/// Consenso globale: per darlo serve la password principale del vault.
pub fn consenti_tutte_mcp(archivio: Option<String>, password: String) -> Result<()> {
    let file = file_vault(archivio)?;
    if !file.exists() {
        return Err(anyhow!("senza vault il consenso globale non si può dare"));
    }
    let password = Segreto::new(password);
    blocco::con_principale(|| Vault::carica(&file)?.sblocca(&password))?;
    Ok(server()?.consenti_tutte(true)?)
}

#[frb(sync)]
pub fn togli_tutte_mcp() -> Result<()> {
    Ok(server()?.consenti_tutte(false)?)
}

#[frb(sync)]
pub fn revoca_mcp(id: String) -> Result<()> {
    Ok(server()?.revoca(&id)?)
}

/// Spegne il server e toglie il consenso globale. Gli abbinamenti restano.
#[frb(sync)]
pub fn scollega_tutto_mcp() -> Result<()> {
    Ok(server()?.scollega_tutto()?)
}

/// Smette di ascoltare alla chiusura dell'app, senza cambiare le scelte.
#[frb(sync)]
pub fn ferma_mcp() {
    if let Some(s) = posto().take() {
        s.ferma();
    }
}

/// Il programma da indicare al client MCP. Si usa una copia fuori dalla cartella dell'app: un client
/// la tiene aperta, e l'aggiornamento non potrebbe sostituirla.
pub fn ponte_mcp() -> Result<String> {
    let app = std::env::current_exe()?;
    let origine = app.with_file_name(PONTE);
    if !origine.exists() {
        return Err(anyhow!("{PONTE} non è accanto all'app"));
    }
    let ponte = match super::esterni::strumenti() {
        Some(c) => copia_ponte(&origine, &c)?,
        None => origine,
    };
    Ok(ponte.to_string_lossy().into_owned())
}

fn copia_ponte(origine: &Path, cartella: &Path) -> Result<PathBuf> {
    let copia = cartella.join(PONTE);
    let nuova = std::fs::read(origine)?;
    if std::fs::read(&copia).is_ok_and(|v| v == nuova) {
        return Ok(copia);
    }
    std::fs::create_dir_all(cartella)?;
    // Su Windows un programma in uso non si sovrascrive ma si rinomina.
    let vecchia = copia.with_extension("vecchio");
    let _ = std::fs::remove_file(&vecchia);
    if copia.exists() && std::fs::rename(&copia, &vecchia).is_err() {
        // Anche la vecchia e' in uso: quella che c'e' funziona, si aggiorna al prossimo avvio.
        return Ok(copia);
    }
    std::fs::copy(origine, &copia).context("copia di osf-mcp non riuscita")?;
    let _ = std::fs::remove_file(&vecchia);
    Ok(copia)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn il_ponte_si_aggiorna() {
        let dir = std::env::temp_dir().join(format!("osf-ponte-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let origine = dir.join("origine");
        let strumenti = dir.join("strumenti");
        for versione in ["uno", "uno", "due"] {
            std::fs::write(&origine, versione).unwrap();
            let copia = copia_ponte(&origine, &strumenti).unwrap();
            assert_eq!(std::fs::read_to_string(copia).unwrap(), versione);
        }
        assert_eq!(std::fs::read_dir(&strumenti).unwrap().count(), 1);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// Il consenso globale chiede la password principale, e senza vault non si da'.
    #[test]
    fn consenso_globale() {
        let _una = super::super::vault::PROVE
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("osf-agenti-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let archivio = Some(dir.join("archivio.json").to_string_lossy().into_owned());
        let rt = tokio::runtime::Runtime::new().unwrap();
        rt.block_on(avvia_mcp(
            archivio.clone(),
            Some(dir.join("mcp").to_string_lossy().into_owned()),
            |_| Box::pin(async { false }),
            || Box::pin(async { Vec::new() }),
            |_, _| Box::pin(async { None }),
        ))
        .unwrap();
        assert!(!stato_mcp().attivo, "spento finche' non si accende");
        let dai = |p: &str| consenti_tutte_mcp(archivio.clone(), p.into());
        assert!(dai("principale-di-prova").is_err());
        super::super::vault::crea_vault(archivio.clone(), "principale-di-prova".into()).unwrap();
        super::super::vault::blocca_vault();
        assert!(dai("sbagliata").is_err() && !stato_mcp().tutte);
        dai("principale-di-prova").unwrap();
        assert!(stato_mcp().tutte);
        rt.block_on(attiva_mcp(true)).unwrap();
        assert!(stato_mcp().attivo);
        scollega_tutto_mcp().unwrap();
        assert!(!stato_mcp().attivo && !stato_mcp().tutte);
        ferma_mcp();
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
