//! Blocco di una scheda o dell'app (R15) verso Dart: imposta il blocco e controlla le password.
//! Si sblocca con la password temporanea, se c'e', o con quella principale del vault, che vale sempre.
//! La temporanea resta solo in memoria, come impronta: sparisce con lo sblocco o chiudendo l'app.

use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::time::{Duration, Instant};

use anyhow::{anyhow, bail, Result};
use flutter_rust_bridge::frb;
use osf_vault::{ErroreVault, Segreto, Temporanea, Tentativi, Vault};

use super::vault::{apri_vault, file_vault, testo};

#[frb(ignore)]
struct Serratura {
    temporanea: Option<Arc<Temporanea>>,
    tentativi: Tentativi,
}

/// Blocchi in corso, per chiave della scheda (o dell'app).
static SERRATURE: Mutex<BTreeMap<String, Serratura>> = Mutex::new(BTreeMap::new());

/// Tentativi sulla password principale, comuni a sblocco del vault e di ogni blocco: con piu'
/// schede bloccate non se ne guadagnano altri.
static PRINCIPALE: Mutex<Tentativi> = Mutex::new(Tentativi::NUOVI);

/// Una verifica alla volta, o piu' richieste insieme salterebbero l'attesa.
static VERIFICA: Mutex<()> = Mutex::new(());

fn prendi<T>(m: &'static Mutex<T>) -> MutexGuard<'static, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn ora() -> Duration {
    static INIZIO: OnceLock<Instant> = OnceLock::new();
    INIZIO.get_or_init(Instant::now).elapsed()
}

pub struct EsitoSblocco {
    pub riuscito: bool,
    /// Millisecondi prima di poter riprovare.
    pub attesa: u32,
}

enum Prova<T> {
    Giusta(T),
    Errata,
    /// Non provata: troppi tentativi errati.
    Attendi(Duration),
}

fn prova_principale<T>(f: impl FnOnce() -> Result<T, ErroreVault>) -> Result<Prova<T>> {
    let attesa = prendi(&PRINCIPALE).attesa(ora());
    if !attesa.is_zero() {
        return Ok(Prova::Attendi(attesa));
    }
    match f() {
        Ok(v) => {
            prendi(&PRINCIPALE).riuscito();
            Ok(Prova::Giusta(v))
        }
        Err(ErroreVault::NonSbloccato) => {
            prendi(&PRINCIPALE).errato(ora());
            Ok(Prova::Errata)
        }
        Err(e) => Err(testo(e)),
    }
}

/// Esegue un'operazione che richiede la password principale, con l'attesa dopo gli errori.
pub(super) fn con_principale<T>(f: impl FnOnce() -> Result<T, ErroreVault>) -> Result<T> {
    let _una = prendi(&VERIFICA);
    match prova_principale(f)? {
        Prova::Giusta(v) => Ok(v),
        Prova::Errata => Err(testo(ErroreVault::NonSbloccato)),
        Prova::Attendi(d) => bail!(
            "troppi tentativi errati, riprova tra {} secondi",
            d.as_millis().div_ceil(1000)
        ),
    }
}

/// Caratteri minimi della password temporanea.
#[frb(sync)]
pub fn minimo_temporanea() -> u32 {
    osf_vault::TEMPORANEA_MINIMA as u32
}

/// Blocco che si apre solo con la password principale: immediato, senza calcoli.
#[frb(sync)]
pub fn blocca_con_principale(archivio: Option<String>, chiave: String) -> Result<()> {
    if !file_vault(archivio)?.exists() {
        bail!("senza vault serve una password temporanea");
    }
    prendi(&SERRATURE).insert(
        chiave,
        Serratura {
            temporanea: None,
            tentativi: Tentativi::NUOVI,
        },
    );
    Ok(())
}

/// Blocco con una password temporanea. Impiega qualche decimo di secondo.
pub fn blocca_con_temporanea(chiave: String, password: String) -> Result<()> {
    let temporanea = Temporanea::nuova(&Segreto::new(password)).map_err(testo)?;
    prendi(&SERRATURE).insert(
        chiave,
        Serratura {
            temporanea: Some(Arc::new(temporanea)),
            tentativi: Tentativi::NUOVI,
        },
    );
    Ok(())
}

/// Millisecondi prima di poter provare una password su questo blocco.
#[frb(sync)]
pub fn attesa_sblocco(chiave: String) -> u32 {
    let ora = ora();
    let s = prendi(&SERRATURE);
    let Some(s) = s.get(&chiave) else { return 0 };
    let mut attesa = s.tentativi.attesa(ora);
    if s.temporanea.is_none() {
        attesa = attesa.max(prendi(&PRINCIPALE).attesa(ora));
    }
    attesa.as_millis() as u32
}

/// Prova a togliere il blocco. Con `riapri_vault` la password principale riapre anche il vault.
pub fn sblocca(
    archivio: Option<String>,
    chiave: String,
    password: String,
    riapri_vault: bool,
) -> Result<EsitoSblocco> {
    let _una = prendi(&VERIFICA);
    let password = Segreto::new(password);
    let temporanea = {
        let s = prendi(&SERRATURE);
        let s = s
            .get(&chiave)
            .ok_or_else(|| anyhow!("blocco non trovato"))?;
        s.tentativi
            .attesa(ora())
            .is_zero()
            .then(|| s.temporanea.clone())
    };
    let Some(temporanea) = temporanea else {
        return Ok(non_riuscito(chiave));
    };
    let mut giusta = match &temporanea {
        Some(t) => t.verifica(&password).map_err(testo)?,
        None => false,
    };
    let file = file_vault(archivio)?;
    if !giusta && file.exists() {
        let prova = prova_principale(|| {
            let mut v = Vault::carica(&file)?;
            v.sblocca(&password)?;
            Ok(v)
        });
        match prova {
            Ok(Prova::Giusta(v)) => {
                giusta = true;
                if riapri_vault {
                    apri_vault(v);
                }
            }
            Ok(Prova::Errata) => {}
            // Senza temporanea non si e' provato nulla: non e' un errore in piu'.
            Ok(Prova::Attendi(_)) if temporanea.is_none() => return Ok(non_riuscito(chiave)),
            Ok(Prova::Attendi(_)) => {}
            // Un vault illeggibile non deve nascondere che la temporanea e' sbagliata.
            Err(e) if temporanea.is_none() => return Err(e),
            Err(_) => {}
        }
    }
    if giusta {
        prendi(&SERRATURE).remove(&chiave);
        return Ok(EsitoSblocco {
            riuscito: true,
            attesa: 0,
        });
    }
    if let Some(s) = prendi(&SERRATURE).get_mut(&chiave) {
        s.tentativi.errato(ora());
    }
    Ok(non_riuscito(chiave))
}

fn non_riuscito(chiave: String) -> EsitoSblocco {
    EsitoSblocco {
        riuscito: false,
        attesa: attesa_sblocco(chiave),
    }
}

/// Dimentica il blocco di una scheda chiusa.
#[frb(sync)]
pub fn dimentica_blocco(chiave: String) {
    prendi(&SERRATURE).remove(&chiave);
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Azzera le attese come se fosse passato il tempo.
    fn attendi(chiave: &str) {
        *prendi(&PRINCIPALE) = Tentativi::NUOVI;
        if let Some(s) = prendi(&SERRATURE).get_mut(chiave) {
            s.tentativi = Tentativi::NUOVI;
        }
    }

    // Una prova sola: lo stato e' del processo.
    #[test]
    fn temporanea_principale_e_attese() {
        let dir = std::env::temp_dir().join(format!("osf-blocco-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let archivio = Some(dir.join("archivio.json").to_string_lossy().into_owned());
        let prova = |chiave: &str, p: &str| {
            sblocca(archivio.clone(), chiave.into(), p.into(), false).unwrap()
        };

        // Senza vault serve la temporanea, e nessun'altra password apre.
        assert!(blocca_con_principale(archivio.clone(), "a".into()).is_err());
        assert!(blocca_con_temporanea("a".into(), "abc".into()).is_err());
        blocca_con_temporanea("a".into(), "TEMP-MARCATA".into()).unwrap();
        assert!(!prova("a", "").riuscito);
        assert!(!prova("a", "altra").riuscito);
        let terzo = prova("a", "altra");
        assert!(!terzo.riuscito && terzo.attesa > 1000, "{}", terzo.attesa);
        // Durante l'attesa non passa nemmeno quella giusta.
        assert!(!prova("a", "TEMP-MARCATA").riuscito);
        attendi("a");
        assert!(prova("a", "TEMP-MARCATA").riuscito);
        assert!(sblocca(archivio.clone(), "a".into(), "TEMP-MARCATA".into(), false).is_err());

        // Con il vault la principale apre tutto, e il vault si riapre solo a richiesta.
        super::super::vault::crea_vault(archivio.clone(), "principale-di-prova".into()).unwrap();
        super::super::vault::blocca_vault();
        blocca_con_temporanea("a".into(), "TEMP-MARCATA".into()).unwrap();
        blocca_con_principale(archivio.clone(), "b".into()).unwrap();
        assert!(!prova("b", "TEMP-MARCATA").riuscito, "e' di un'altra scheda");
        assert!(prova("a", "principale-di-prova").riuscito);
        let aperto = || {
            super::super::vault::stato_vault(archivio.clone())
                .unwrap()
                .aperto
        };
        assert!(!aperto());

        // I tentativi sulla principale si sommano tra blocchi diversi e sblocco del vault.
        attendi("b");
        for c in ["c", "d", "e"] {
            blocca_con_temporanea(c.into(), "TEMP-MARCATA".into()).unwrap();
            assert!(!prova(c, "sbagliata").riuscito);
        }
        assert!(!prova("b", "principale-di-prova").riuscito);
        assert!(attesa_sblocco("b".into()) > 0);
        let e = super::super::vault::sblocca_vault(archivio.clone(), "principale-di-prova".into());
        assert!(e.unwrap_err().to_string().contains("troppi tentativi"));
        // La temporanea di una scheda non ne risente, e indovinarla non azzera quei tentativi.
        assert!(prova("c", "TEMP-MARCATA").riuscito);
        assert!(attesa_sblocco("b".into()) > 0);
        attendi("b");
        let s = sblocca(
            archivio.clone(),
            "b".into(),
            "principale-di-prova".into(),
            true,
        );
        assert!(s.unwrap().riuscito && aperto());

        // La temporanea non finisce in nessun file.
        for f in std::fs::read_dir(&dir).unwrap() {
            let dati = std::fs::read(f.unwrap().path()).unwrap();
            assert!(!String::from_utf8_lossy(&dati).contains("TEMP-MARCATA"));
        }
        super::super::vault::blocca_vault();
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
