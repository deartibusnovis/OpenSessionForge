//! Creare, duplicare, spostare, archiviare, eliminare e ripristinare cartelle e sessioni. Le voci si indicano per
//! identificatore: due con lo stesso percorso (possibili in archivi vecchi) non si confondono.
//! Nulla si salva da solo, tranne lo svuotamento del cestino.

use std::collections::BTreeMap;
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{bail, Context, Result};
use flutter_rust_bridge::frb;
use osf_core::cestino::{Luogo, NuovaSessione};
use osf_core::{Albero, Impostazione, Modifica, Protocollo, Tipo};

use super::albero::Archivio;
use super::vault::{con_vault, stato_vault};
use osf_vault::Ambito;

/// Come si torna indietro dall'ultima modifica.
pub(super) enum Annullo {
    Modifiche(Vec<Modifica>),
    /// Cio' che si era creato o ripristinato va nel cestino.
    Elimina(String),
    /// Cio' che si era ripristinato torna tra gli archiviati.
    Archivia(String),
    Ripristina(String, Luogo),
    CambiaLuogo {
        id: String,
        da: Luogo,
        a: Luogo,
    },
}

/// Una cartella o una sessione archiviata o eliminata, con cio' che conteneva.
pub struct VoceTolta {
    pub id: String,
    pub nome: String,
    /// Dove tornerebbe. Segue la cartella d'origine se intanto ha cambiato nome.
    pub percorso: String,
    pub cartella: bool,
    /// Percorsi delle sessioni che tornerebbero ripristinandola.
    pub sessioni: Vec<String>,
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

    /// Attiva o disattiva una sessione, o una cartella con tutto il contenuto: disattivata non si collega.
    #[frb(sync)]
    pub fn cambia_stato(&mut self, id: String, attivo: bool) -> Result<()> {
        let m = self.albero.cambia_stato(&id, attivo)?;
        let cosa = if attivo {
            "attivazione"
        } else {
            "disattivazione"
        };
        let descrizione = format!("{cosa} di {}", self.albero.percorso(&id)?);
        self.applica_modifiche(descrizione, &m)
    }

    /// Mette nel cestino una sessione, o una cartella con tutto il contenuto.
    #[frb(sync)]
    pub fn elimina(&mut self, id: String) -> Result<()> {
        let percorso = self.albero.percorso(&id)?;
        self.albero.elimina(&id, adesso())?;
        self.annullabile = Some((
            format!("eliminazione di {percorso}"),
            Annullo::Ripristina(id, Luogo::Cestino),
        ));
        Ok(())
    }

    /// Mette da parte una sessione, o una cartella con tutto il contenuto. Le password restano nel vault.
    #[frb(sync)]
    pub fn archivia(&mut self, id: String) -> Result<()> {
        let percorso = self.albero.percorso(&id)?;
        self.albero.archivia(&id, adesso())?;
        self.annullabile = Some((
            format!("archiviazione di {percorso}"),
            Annullo::Ripristina(id, Luogo::Archiviati),
        ));
        Ok(())
    }

    /// Sposta nel cestino cio' che era archiviato.
    #[frb(sync)]
    pub fn elimina_archiviata(&mut self, id: String) -> Result<()> {
        let (da, a) = (Luogo::Archiviati, Luogo::Cestino);
        self.albero.cambia_luogo(&id, da, a, adesso())?;
        self.annullabile = Some((
            "eliminazione dall'archivio".into(),
            Annullo::CambiaLuogo { id, da: a, a: da },
        ));
        Ok(())
    }

    /// Le eliminazioni che si possono annullare, dalla piu' recente.
    #[frb(sync)]
    pub fn cestino(&self) -> Vec<VoceTolta> {
        self.tolte(Luogo::Cestino)
    }

    /// Le voci archiviate, dalla piu' recente.
    #[frb(sync)]
    pub fn archiviate(&self) -> Vec<VoceTolta> {
        self.tolte(Luogo::Archiviati)
    }

    fn tolte(&self, luogo: Luogo) -> Vec<VoceTolta> {
        let mut voci: BTreeMap<&str, VoceTolta> = BTreeMap::new();
        for t in self.albero.fuori_in(luogo) {
            let voce = voci.entry(&t.con).or_insert_with(|| VoceTolta {
                id: t.con.clone(),
                nome: t.nodo.nome.clone(),
                percorso: t.percorso.clone(),
                cartella: false,
                sessioni: Vec::new(),
                quando: t.quando,
            });
            if t.nodo.id == t.con {
                let sopra = t.nodo.genitore.as_deref();
                voce.nome = t.nodo.nome.clone();
                voce.percorso = match sopra.and_then(|g| self.albero.percorso(g).ok()) {
                    Some(g) => format!("{g}/{}", t.nodo.nome),
                    None => t.percorso.clone(),
                };
                voce.cartella = t.nodo.tipo == Tipo::Cartella;
            }
            if t.nodo.tipo != Tipo::Cartella {
                voce.sessioni.push(t.percorso.clone());
            }
            voce.quando = voce.quando.max(t.quando);
        }
        let mut voci: Vec<_> = voci.into_values().collect();
        for v in &mut voci {
            v.sessioni.sort();
        }
        voci.sort_by(|a, b| (b.quando, &a.percorso).cmp(&(a.quando, &b.percorso)));
        voci
    }

    /// Riporta nell'albero un'eliminazione. Restituisce il percorso, che puo' essere diverso da prima se
    /// il nome era stato ripreso.
    #[frb(sync)]
    pub fn ripristina(&mut self, id: String) -> Result<String> {
        self.riporta(id, Luogo::Cestino)
    }

    /// Come [`Archivio::ripristina`], per una voce archiviata.
    #[frb(sync)]
    pub fn ripristina_archiviata(&mut self, id: String) -> Result<String> {
        self.riporta(id, Luogo::Archiviati)
    }

    fn riporta(&mut self, id: String, luogo: Luogo) -> Result<String> {
        let prima = self.albero.fuori_in(luogo).find(|t| t.con == id);
        let uno = prima.context("questa voce non c'è più")?.nodo.id.clone();
        self.albero.ripristina(&id, luogo)?;
        // La cartella tolta puo' essere gia' tornata prima, con una sua sessione.
        let percorso = self
            .albero
            .percorso(&id)
            .or_else(|_| self.albero.percorso(&uno))?;
        let indietro = match luogo {
            Luogo::Cestino => Annullo::Elimina(id),
            Luogo::Archiviati => Annullo::Archivia(id),
        };
        self.annullabile = Some((format!("ripristino di {percorso}"), indietro));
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
            for e in self.albero.fuori_in(Luogo::Cestino) {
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
            Annullo::Archivia(id) => self.albero.archivia(id, adesso())?,
            Annullo::Ripristina(id, luogo) => self.albero.ripristina(id, *luogo)?,
            Annullo::CambiaLuogo { id, da, a } => {
                self.albero.cambia_luogo(id, *da, *a, adesso())?
            }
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
        let (tolta, resta, via) = (crea("tolta"), crea("resta"), crea("via"));
        a.salva_locale(file.clone()).unwrap();
        let principale = "una frase di prova".to_owned();
        crea_vault(file.clone(), principale.clone()).unwrap();
        for s in [&tolta, &resta, &via] {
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
        a.archivia(via.clone()).unwrap();
        a.salva_locale(file.clone()).unwrap();
        let archiviata = "Lab/via (archiviata)";
        assert_eq!(nomi(), ["Lab/resta", "Lab/tolta (nel cestino)", archiviata]);

        blocca_vault();
        assert!(a.svuota_cestino(file.clone()).is_err());
        assert_eq!(a.cestino().len(), 1, "a vault chiuso non si perde nulla");
        sblocca_vault(file.clone(), principale).unwrap();
        a.svuota_cestino(file.clone()).unwrap();
        assert_eq!(nomi(), ["Lab/resta", archiviata]);
        assert!(a.cestino().is_empty() && a.annullabile().is_none());
        // Un'archiviata perde la password solo passando dal cestino.
        a.elimina_archiviata(via).unwrap();
        a.svuota_cestino(file.clone()).unwrap();
        assert_eq!(nomi(), ["Lab/resta"]);
        blocca_vault();
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn archiviare_ripristinare_ed_eliminare() {
        let mut a = Archivio::vuoto();
        let c = a.crea_cartella(None, "C".into()).unwrap();
        let sotto = a.crea_cartella(Some(c.clone()), "Sotto".into()).unwrap();
        a.crea_sessione(
            sotto.clone(),
            "s".into(),
            "SSH".into(),
            "srv.example.invalid".into(),
            "22".into(),
            String::new(),
        )
        .unwrap();
        a.archivia(sotto.clone()).unwrap();
        a.modifica_dato(
            "C".into(),
            "nome".into(),
            Some("Nuova".into()),
            Some("/inesistente/a.json".into()),
        )
        .unwrap();
        let v = a.archiviate().remove(0);
        assert_eq!((&*v.nome, &*v.percorso), ("Sotto", "Nuova/Sotto"));
        assert!(v.cartella && a.cestino().is_empty());
        assert_eq!(v.sessioni, ["C/Sotto/s"]);

        assert_eq!(
            a.ripristina_archiviata(sotto.clone()).unwrap(),
            "Nuova/Sotto"
        );
        a.annulla().unwrap();
        assert_eq!(a.archiviate().len(), 1);
        a.elimina_archiviata(sotto.clone()).unwrap();
        assert_eq!((a.archiviate().len(), a.cestino().len()), (0, 1));
        a.annulla().unwrap();
        assert_eq!((a.archiviate().len(), a.cestino().len()), (1, 0));
        assert!(a.ripristina(sotto).is_err(), "non e' nel cestino");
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
        assert_eq!((a.cestino().len(), a.cestino()[0].sessioni.len()), (2, 1));
        assert_eq!(a.ripristina(c).unwrap(), "C");
        assert_eq!(percorsi(&a), prima);
        assert!(a.annulla().is_ok());

        // Un dato scritto alla creazione non ha un originale di Xshell a cui tornare.
        a.ripristina(a.cestino()[0].id.clone()).unwrap();
        let campi = a.modificabili("C/s".into(), Some("/inesistente/a.json".into()));
        assert!(campi.unwrap().iter().all(|d| d.da != "Xshell"));
    }
}
