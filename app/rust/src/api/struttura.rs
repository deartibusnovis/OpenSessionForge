//! Creare, duplicare, spostare, eliminare e ripristinare cartelle e sessioni. Le voci si indicano per
//! identificatore: due con lo stesso percorso (possibili in archivi vecchi) non si confondono.
//! Nulla si salva da solo, tranne lo svuotamento del cestino.

use std::collections::BTreeMap;
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{bail, Context, Result};
use flutter_rust_bridge::frb;
use osf_core::cestino::NuovaSessione;
use osf_core::{Albero, Impostazione, Modifica, Protocollo, Tipo};

use super::albero::Archivio;
use super::vault::{con_vault, stato_vault};
use osf_vault::Ambito;

/// Come si torna indietro dall'ultima modifica.
pub(super) enum Annullo {
    Modifiche(Vec<Modifica>),
    /// Cio' che si era creato o ripristinato va nel cestino.
    Elimina(String),
    Ripristina(String),
}

/// Una cartella o una sessione eliminata, con cio' che conteneva.
pub struct VoceCestino {
    pub id: String,
    pub percorso: String,
    pub cartella: bool,
    /// Sessioni che tornerebbero ripristinandola.
    pub sessioni: u32,
    /// Secondi dal 1970.
    pub quando: i64,
}

fn adesso() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64)
}

fn protocollo_noto(nome: &str) -> Result<Protocollo> {
    match nome {
        "SSH" | "RDP" | "SFTP" => Ok(Protocollo::da_nome(nome)),
        _ => bail!("protocollo non supportato"),
    }
}

impl Archivio {
    /// Archivio senza nulla, per chi comincia senza importare.
    #[frb(sync)]
    pub fn vuoto() -> Archivio {
        Archivio::da_albero(Albero::new(), String::new())
    }

    /// Crea una cartella, in cima all'albero se `genitore` manca. Restituisce l'identificatore.
    #[frb(sync)]
    pub fn crea_cartella(&mut self, genitore: Option<String>, nome: String) -> Result<String> {
        let id = self
            .albero
            .crea_cartella(genitore.as_deref(), nome.trim())?;
        self.nato("nuova cartella", &id)?;
        Ok(id)
    }

    /// Porta da proporre per una sessione nuova in quella cartella.
    #[frb(sync)]
    pub fn porta_proposta(&self, cartella: String, protocollo: String) -> Result<String> {
        let porta = self
            .albero
            .porta_proposta(&cartella, &protocollo_noto(&protocollo)?)?;
        Ok(porta.map(|p| p.to_string()).unwrap_or_default())
    }

    /// Crea una sessione. `utente` vuoto = quello del profilo. Restituisce l'identificatore.
    #[frb(sync)]
    pub fn crea_sessione(
        &mut self,
        cartella: String,
        nome: String,
        protocollo: String,
        host: String,
        porta: String,
        utente: String,
    ) -> Result<String> {
        let porta = porta
            .trim()
            .parse()
            .ok()
            .filter(|p| (1..=65535).contains(p))
            .context("La porta va da 1 a 65535.")?;
        let id = self.albero.crea_sessione(&NuovaSessione {
            cartella: &cartella,
            nome: nome.trim(),
            protocollo: protocollo_noto(&protocollo)?,
            host: host.trim(),
            utente: utente.trim(),
            porta,
        })?;
        self.nato("nuova sessione", &id)?;
        Ok(id)
    }

    /// Copia una sessione nella stessa cartella, senza le password salvate per l'originale.
    #[frb(sync)]
    pub fn duplica_sessione(&mut self, id: String) -> Result<String> {
        let copia = self.albero.duplica(&id)?;
        self.nato("copia", &copia)?;
        Ok(copia)
    }

    /// Cosa cambierebbe per una sessione spostata in `cartella`, senza spostarla.
    #[frb(sync)]
    pub fn anteprima_spostamento(&self, id: String, cartella: String) -> Result<Vec<String>> {
        let m = self.albero.spostamento(&id, &cartella)?;
        let mut righe = self.descrivi_valori(&self.albero.anteprima(&m)?)?;
        righe.extend(self.descrivi_passi(&m)?);
        Ok(righe)
    }

    #[frb(sync)]
    pub fn sposta_sessione(&mut self, id: String, cartella: String) -> Result<()> {
        let m = self.albero.spostamento(&id, &cartella)?;
        let da = self.albero.percorso(&id)?;
        self.applica_modifiche(format!("spostamento di {da}"), &m)
    }

    /// Mette nel cestino una sessione, o una cartella con tutto il contenuto.
    #[frb(sync)]
    pub fn elimina(&mut self, id: String) -> Result<()> {
        let percorso = self.albero.percorso(&id)?;
        self.albero.elimina(&id, adesso())?;
        self.annullabile = Some((
            format!("eliminazione di {percorso}"),
            Annullo::Ripristina(id),
        ));
        Ok(())
    }

    /// Le eliminazioni che si possono annullare, dalla piu' recente.
    #[frb(sync)]
    pub fn cestino(&self) -> Vec<VoceCestino> {
        let mut voci: BTreeMap<&str, VoceCestino> = BTreeMap::new();
        for e in self.albero.eliminati() {
            let voce = voci.entry(&e.con).or_insert_with(|| VoceCestino {
                id: e.con.clone(),
                percorso: e.percorso.clone(),
                cartella: false,
                sessioni: 0,
                quando: e.quando,
            });
            if e.nodo.id == e.con {
                voce.percorso = e.percorso.clone();
                voce.cartella = e.nodo.tipo == Tipo::Cartella;
            }
            voce.sessioni += u32::from(e.nodo.tipo != Tipo::Cartella);
            voce.quando = voce.quando.max(e.quando);
        }
        let mut voci: Vec<_> = voci.into_values().collect();
        voci.sort_by(|a, b| (b.quando, &a.percorso).cmp(&(a.quando, &b.percorso)));
        voci
    }

    /// Riporta nell'albero un'eliminazione. Restituisce il percorso, che puo' essere diverso da prima se
    /// il nome era stato ripreso.
    #[frb(sync)]
    pub fn ripristina(&mut self, id: String) -> Result<String> {
        let prima = self.albero.eliminati().find(|e| e.con == id);
        let uno = prima.context("non è più nel cestino")?.nodo.id.clone();
        self.albero.ripristina(&id)?;
        // La cartella eliminata puo' essere gia' tornata prima, con una sua sessione.
        let percorso = self
            .albero
            .percorso(&id)
            .or_else(|_| self.albero.percorso(&uno))?;
        self.annullabile = Some((format!("ripristino di {percorso}"), Annullo::Elimina(id)));
        Ok(percorso)
    }

    /// Cancella per sempre cio' che e' nel cestino, con le password che gli appartengono nel vault, e
    /// salva. Con un vault chiuso non fa nulla: le password resterebbero.
    #[frb(sync)]
    pub fn svuota_cestino(&mut self, archivio: Option<String>) -> Result<()> {
        let vault = stato_vault(archivio.clone())?;
        if vault.esiste {
            if !vault.aperto {
                bail!("Apri prima il vault: contiene le password da togliere.");
            }
            let mut ambiti = Vec::new();
            for e in self.albero.eliminati() {
                ambiti.push(Ambito::Sessione(e.nodo.id.clone()));
                if let Impostazione::Fissa(l) = &e.nodo.passi {
                    ambiti.extend(l.passi.iter().map(|p| Ambito::Passo(p.id.clone())));
                }
            }
            con_vault(archivio.clone(), |v| {
                ambiti.iter().try_for_each(|a| v.elimina(a).map(|_| ()))
            })?;
        }
        self.albero.svuota_cestino();
        // Le modifiche inverse possono riguardare cio' che non esiste piu'.
        self.annullabile = None;
        self.salva_locale(archivio)?;
        Ok(())
    }

    fn nato(&mut self, cosa: &str, id: &str) -> Result<()> {
        let descrizione = format!("{cosa} {}", self.albero.percorso(id)?);
        self.annullabile = Some((descrizione, Annullo::Elimina(id.to_owned())));
        Ok(())
    }

    pub(super) fn torna_indietro(&mut self, a: &Annullo) -> Result<()> {
        match a {
            Annullo::Modifiche(m) => self.albero.applica(m).map(|_| ())?,
            Annullo::Elimina(id) => self.albero.elimina(id, adesso())?,
            Annullo::Ripristina(id) => self.albero.ripristina(id)?,
        }
        Ok(())
    }
}

#[cfg(test)]
mod prove {
    use super::super::vault::{blocca_vault, sblocca_vault};
    use super::super::vault::{crea_vault, salva_nel_vault, voci_vault, RiferimentoVault};
    use super::*;

    #[test]
    fn svuotare_il_cestino_toglie_le_password() {
        let _una = super::super::vault::PROVE
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("osf-svuota-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let file = Some(dir.join("archivio.json").to_string_lossy().into_owned());
        let mut a = Archivio::vuoto();
        let c = a.crea_cartella(None, " Lab ".into()).unwrap();
        let mut crea = |nome: &str| {
            a.crea_sessione(
                c.clone(),
                nome.into(),
                "SSH".into(),
                "srv.example.invalid".into(),
                "22".into(),
                "lab-user".into(),
            )
            .unwrap()
        };
        let (tolta, resta) = (crea("tolta"), crea("resta"));
        a.salva_locale(file.clone()).unwrap();
        let principale = "una frase di prova".to_owned();
        crea_vault(file.clone(), principale.clone()).unwrap();
        for s in [&tolta, &resta] {
            let rif = RiferimentoVault {
                archivio: file.clone(),
                profilo: String::new(),
                sessione: s.clone(),
            };
            salva_nel_vault(rif, false, "segreto-sintetico".into(), vec![]).unwrap();
        }
        let nomi = || -> Vec<String> {
            let voci = voci_vault(file.clone()).unwrap();
            voci.into_iter().map(|v| v.nome).collect()
        };
        a.elimina(tolta.clone()).unwrap();
        a.salva_locale(file.clone()).unwrap();
        assert_eq!(nomi(), ["Lab/resta", "Lab/tolta (nel cestino)"]);

        blocca_vault();
        assert!(a.svuota_cestino(file.clone()).is_err());
        assert_eq!(a.cestino().len(), 1, "a vault chiuso non si perde nulla");
        sblocca_vault(file.clone(), principale).unwrap();
        a.svuota_cestino(file.clone()).unwrap();
        assert_eq!(nomi(), ["Lab/resta"]);
        assert!(a.cestino().is_empty() && a.annullabile().is_none());
        blocca_vault();
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn annulla_torna_indietro_da_ogni_operazione() {
        let mut a = Archivio::vuoto();
        let c = a.crea_cartella(None, "C".into()).unwrap();
        let altra = a.crea_cartella(None, "Altra".into()).unwrap();
        let s = a
            .crea_sessione(
                c.clone(),
                "s".into(),
                "RDP".into(),
                "srv".into(),
                "3389".into(),
                String::new(),
            )
            .unwrap();
        let percorsi = |a: &Archivio| -> Vec<String> {
            a.voci().unwrap().into_iter().map(|v| v.percorso).collect()
        };
        let prima = percorsi(&a);
        a.duplica_sessione(s.clone()).unwrap();
        assert_eq!(a.annullabile().unwrap(), "copia C/s (2)");
        a.annulla().unwrap();
        assert_eq!(percorsi(&a), prima);
        a.sposta_sessione(s.clone(), altra).unwrap();
        assert!(percorsi(&a).contains(&"Altra/s".into()));
        a.annulla().unwrap();
        a.elimina(c.clone()).unwrap();
        assert_eq!(percorsi(&a), ["Altra"]);
        a.annulla().unwrap();
        assert_eq!(percorsi(&a), prima);
        a.elimina(c.clone()).unwrap();
        assert_eq!((a.cestino().len(), a.cestino()[0].sessioni), (2, 1));
        assert_eq!(a.ripristina(c).unwrap(), "C");
        assert_eq!(percorsi(&a), prima);
        assert!(a.annulla().is_ok());

        // Un dato scritto alla creazione non ha un originale di Xshell a cui tornare.
        a.ripristina(a.cestino()[0].id.clone()).unwrap();
        let campi = a.modificabili("C/s".into(), Some("/inesistente/a.json".into()));
        assert!(campi.unwrap().iter().all(|d| d.da != "Xshell"));
    }
}
