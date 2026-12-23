//! Blocco di una scheda o dell'app (R15) verso Dart: imposta il blocco e controlla le password.
//! Si sblocca con la password temporanea, se c'e', o con quella principale del vault, che vale sempre.
//! La temporanea resta solo in memoria, come impronta: sparisce con lo sblocco o chiudendo l'app.

use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::time::{Duration, Instant};

use anyhow::{bail, Result};
use flutter_rust_bridge::frb;
use osf_vault::{ErroreVault, Segreto, Temporanea, Tentativi, Vault};

use super::vault::{apri_vault, file_vault, testo};

#[frb(ignore)]
struct Serratura {
    temporanea: Option<Temporanea>,
    tentativi: Mutex<Tentativi>,
}

#[frb(ignore)]
impl Serratura {
    fn tentativi(&self) -> MutexGuard<'_, Tentativi> {
        self.tentativi.lock().unwrap_or_else(|e| e.into_inner())
    }
}

/// Blocchi in corso, per chiave della scheda (o dell'app). Le schede bloccate insieme hanno la stessa
/// serratura: in comune la password e anche i tentativi, o con N schede se ne avrebbero N volte tanti.
static SERRATURE: Mutex<BTreeMap<String, Arc<Serratura>>> = Mutex::new(BTreeMap::new());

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
    /// Chiavi dei blocchi tolti; vuoto se la password e' sbagliata.
    pub aperte: Vec<String>,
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

/// Vero se la scheda (o l'app) con quella chiave e' bloccata.
pub(crate) fn bloccata(chiave: &str) -> bool {
    prendi(&SERRATURE).contains_key(chiave)
}

/// Caratteri minimi della password temporanea.
#[frb(sync)]
pub fn minimo_temporanea() -> u32 {
    osf_vault::TEMPORANEA_MINIMA as u32
}

/// Blocca le chiavi con una serratura sola. Chi e' gia' bloccato tiene la sua.
fn chiudi(chiavi: Vec<String>, temporanea: Option<Temporanea>) {
    let nuova = Arc::new(Serratura {
        temporanea,
        tentativi: Mutex::new(Tentativi::NUOVI),
    });
    let mut serrature = prendi(&SERRATURE);
    for c in chiavi {
        serrature.entry(c).or_insert_with(|| nuova.clone());
    }
}

/// Blocco che si apre solo con la password principale: immediato, senza calcoli.
#[frb(sync)]
pub fn blocca_con_principale(archivio: Option<String>, chiavi: Vec<String>) -> Result<()> {
    if !file_vault(archivio)?.exists() {
        bail!("senza vault serve una password temporanea");
    }
    chiudi(chiavi, None);
    Ok(())
}

/// Blocco con una password temporanea, la stessa per tutte le chiavi. Impiega qualche decimo di secondo.
pub fn blocca_con_temporanea(chiavi: Vec<String>, password: String) -> Result<()> {
    let temporanea = Temporanea::nuova(&Segreto::new(password)).map_err(testo)?;
    chiudi(chiavi, Some(temporanea));
    Ok(())
}

/// Serrature delle chiavi, ognuna una volta sola: le schede di un gruppo ne hanno una in comune.
fn serrature_di(chiavi: &[String]) -> Vec<Arc<Serratura>> {
    let tutte = prendi(&SERRATURE);
    let mut trovate: Vec<Arc<Serratura>> = Vec::new();
    for s in chiavi.iter().filter_map(|c| tutte.get(c)) {
        if !trovate.iter().any(|t| Arc::ptr_eq(t, s)) {
            trovate.push(s.clone());
        }
    }
    trovate
}

/// Millisecondi prima di poter provare una password su almeno uno di questi blocchi.
#[frb(sync)]
pub fn attesa_sblocco(chiavi: Vec<String>) -> u32 {
    let ora = ora();
    let attesa = serrature_di(&chiavi)
        .iter()
        .map(|s| {
            let sua = s.tentativi().attesa(ora);
            match s.temporanea {
                Some(_) => sua,
                None => sua.max(prendi(&PRINCIPALE).attesa(ora)),
            }
        })
        .min();
    attesa.unwrap_or_default().as_millis() as u32
}

/// Prova a togliere i blocchi indicati: con una password temporanea si aprono quelli che hanno
/// proprio quella, con la principale tutti. Con `riapri_vault` la principale riapre anche il vault.
pub fn sblocca(
    archivio: Option<String>,
    chiavi: Vec<String>,
    password: String,
    riapri_vault: bool,
) -> Result<EsitoSblocco> {
    let _una = prendi(&VERIFICA);
    let password = Segreto::new(password);
    let serrature = serrature_di(&chiavi);
    if serrature.is_empty() {
        bail!("blocco non trovato");
    }
    // Quelle in attesa dopo troppi errori non si provano.
    let adesso = ora();
    let pronte: Vec<_> = serrature
        .into_iter()
        .filter(|s| s.tentativi().attesa(adesso).is_zero())
        .collect();
    if pronte.is_empty() {
        return Ok(non_riuscito(chiavi));
    }
    let mut giuste = Vec::new();
    for s in &pronte {
        if let Some(t) = &s.temporanea {
            if t.verifica(&password).map_err(testo)? {
                giuste.push(s.clone());
            }
        }
    }
    if !giuste.is_empty() {
        for s in &giuste {
            s.tentativi().riuscito();
        }
        return Ok(aperte(chiavi, |s| giuste.iter().any(|g| Arc::ptr_eq(g, s))));
    }
    let mut principale_provata = false;
    let file = file_vault(archivio)?;
    if file.exists() {
        let prova = prova_principale(|| {
            let mut v = Vault::carica(&file)?;
            v.sblocca(&password)?;
            Ok(v)
        });
        match prova {
            Ok(Prova::Giusta(v)) => {
                if riapri_vault {
                    apri_vault(v);
                }
                return Ok(apri_tutte(chiavi));
            }
            Ok(Prova::Errata) => principale_provata = true,
            Ok(Prova::Attendi(_)) => {}
            // Un vault illeggibile non deve nascondere che la temporanea e' sbagliata.
            Err(e) if pronte.iter().all(|s| s.temporanea.is_none()) => return Err(e),
            Err(_) => {}
        }
    }
    // Senza temporanea e senza aver provato la principale non e' un errore in piu'.
    for s in &pronte {
        if s.temporanea.is_some() || principale_provata {
            s.tentativi().errato(ora());
        }
    }
    Ok(non_riuscito(chiavi))
}

/// Toglie i blocchi delle chiavi la cui serratura va bene.
fn aperte(chiavi: Vec<String>, va_bene: impl Fn(&Arc<Serratura>) -> bool) -> EsitoSblocco {
    let mut serrature = prendi(&SERRATURE);
    let aperte = chiavi
        .into_iter()
        .filter(|c| serrature.get(c).is_some_and(&va_bene) && serrature.remove(c).is_some())
        .collect();
    EsitoSblocco { aperte, attesa: 0 }
}

/// Toglie tutti questi blocchi: chi chiama ha gia' verificato la password principale o Hello.
pub(super) fn apri_tutte(chiavi: Vec<String>) -> EsitoSblocco {
    aperte(chiavi, |_| true)
}

fn non_riuscito(chiavi: Vec<String>) -> EsitoSblocco {
    EsitoSblocco {
        aperte: Vec::new(),
        attesa: attesa_sblocco(chiavi),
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
        if let Some(s) = prendi(&SERRATURE).get(chiave) {
            *s.tentativi() = Tentativi::NUOVI;
        }
    }

    impl EsitoSblocco {
        fn riuscito(&self) -> bool {
            !self.aperte.is_empty()
        }
    }

    // Una prova sola: lo stato e' del processo.
    #[test]
    fn temporanea_principale_e_attese() {
        let _una = super::super::vault::PROVE
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("osf-blocco-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let archivio = Some(dir.join("archivio.json").to_string_lossy().into_owned());
        let prova = |chiave: &str, p: &str| {
            sblocca(archivio.clone(), vec![chiave.into()], p.into(), false).unwrap()
        };

        // Senza vault serve la temporanea, e nessun'altra password apre.
        assert!(blocca_con_principale(archivio.clone(), vec!["a".into()]).is_err());
        assert!(blocca_con_temporanea(vec!["a".into()], "abc".into()).is_err());
        blocca_con_temporanea(vec!["a".into()], "TEMP-MARCATA".into()).unwrap();
        assert!(!prova("a", "").riuscito());
        assert!(!prova("a", "altra").riuscito());
        let terzo = prova("a", "altra");
        assert!(!terzo.riuscito() && terzo.attesa > 1000, "{}", terzo.attesa);
        // Durante l'attesa non passa nemmeno quella giusta.
        assert!(!prova("a", "TEMP-MARCATA").riuscito());
        attendi("a");
        assert!(prova("a", "TEMP-MARCATA").riuscito());
        assert!(sblocca(
            archivio.clone(),
            vec!["a".into()],
            "TEMP-MARCATA".into(),
            false
        )
        .is_err());

        // Con il vault la principale apre tutto, e il vault si riapre solo a richiesta.
        super::super::vault::crea_vault(archivio.clone(), "principale-di-prova".into()).unwrap();
        super::super::vault::blocca_vault();
        blocca_con_temporanea(vec!["a".into()], "TEMP-MARCATA".into()).unwrap();
        blocca_con_principale(archivio.clone(), vec!["b".into()]).unwrap();
        assert!(
            !prova("b", "TEMP-MARCATA").riuscito(),
            "e' di un'altra scheda"
        );
        assert!(prova("a", "principale-di-prova").riuscito());
        let aperto = || {
            super::super::vault::stato_vault(archivio.clone())
                .unwrap()
                .aperto
        };
        assert!(!aperto());

        // I tentativi sulla principale si sommano tra blocchi diversi e sblocco del vault.
        attendi("b");
        for c in ["c", "d", "e"] {
            blocca_con_temporanea(vec![c.into()], "TEMP-MARCATA".into()).unwrap();
            assert!(!prova(c, "sbagliata").riuscito());
        }
        assert!(!prova("b", "principale-di-prova").riuscito());
        assert!(attesa_sblocco(vec!["b".into()]) > 0);
        let e = super::super::vault::sblocca_vault(archivio.clone(), "principale-di-prova".into());
        assert!(e.unwrap_err().to_string().contains("troppi tentativi"));
        // La temporanea di una scheda non ne risente, e indovinarla non azzera quei tentativi.
        assert!(prova("c", "TEMP-MARCATA").riuscito());
        assert!(attesa_sblocco(vec!["b".into()]) > 0);
        attendi("b");
        let s = sblocca(
            archivio.clone(),
            vec!["b".into()],
            "principale-di-prova".into(),
            true,
        );
        assert!(s.unwrap().riuscito() && aperto());

        // Un gruppo ha una serratura sola; chi era gia' bloccato tiene la sua password.
        let tutte = |p: &str| {
            let g = ["g1", "g2", "g3", "h"].map(String::from).to_vec();
            sblocca(archivio.clone(), g, p.into(), false).unwrap()
        };
        let gruppo = || {
            let g = ["g1", "g2", "g3", "h"].map(String::from).to_vec();
            blocca_con_temporanea(g, "TEMP-MARCATA".into()).unwrap();
        };
        attendi("d");
        blocca_con_temporanea(vec!["h".into()], "sua-password".into()).unwrap();
        gruppo();
        assert_eq!(prova("g2", "TEMP-MARCATA").aperte, ["g2"], "una sola");
        assert_eq!(tutte("TEMP-MARCATA").aperte, ["g1", "g3"]);
        assert!(!prova("h", "TEMP-MARCATA").riuscito());
        assert!(prova("h", "sua-password").riuscito());
        // I tentativi sono in comune: cambiare scheda non ne regala altri.
        gruppo();
        for c in ["g1", "g2", "g3"] {
            assert!(!prova(c, "sbagliata").riuscito());
        }
        assert!(attesa_sblocco(vec!["h".into()]) > 1000);
        assert!(!prova("h", "TEMP-MARCATA").riuscito());
        attendi("h");
        assert_eq!(tutte("principale-di-prova").aperte.len(), 4);

        // La temporanea non finisce in nessun file.
        for f in std::fs::read_dir(&dir).unwrap() {
            let dati = std::fs::read(f.unwrap().path()).unwrap();
            assert!(!String::from_utf8_lossy(&dati).contains("TEMP-MARCATA"));
        }
        super::super::vault::blocca_vault();
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
