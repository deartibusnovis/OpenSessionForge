//! OpenSessionForge: vault locale cifrato delle credenziali (R04).
//!
//! Un file JSON (`vault.osf`) accanto all'archivio, aperto da una password principale:
//!
//! - la password principale passa da Argon2id e protegge solo una chiave casuale da 256 bit;
//! - la chiave cifra con XChaCha20-Poly1305 ogni segreto, uno per uno, e un indice con
//!   proprietari e host approvati. In chiaro restano solo parametri, identificativi casuali e
//!   numero delle voci (la lunghezza dei segreti e' arrotondata);
//! - l'indice contiene il nonce di ogni voce, quindi una voce tolta, scambiata o riportata a una
//!   versione precedente si riconosce;
//! - una password esce solo verso una destinazione approvata ([`Vault::password`]).
//!
//! Limiti: il ripristino dell'intero file a una copia vecchia ma autentica non si riconosce, e un
//! programma che gira con lo stesso utente puo' leggere la memoria mentre il vault e' aperto.

mod avvio;
mod blocco;
mod cifra;
mod disco;
mod rapido;

use std::collections::{BTreeMap, BTreeSet};
use std::fmt;
use std::io;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

pub use avvio::{Avvio, percorso_avvio};
pub use blocco::{TEMPORANEA_MINIMA, Temporanea, Tentativi};
use cifra::Chiave;
pub use cifra::Kdf;
use disco::FileVault;
pub use rapido::{Rapido, Sfida};

/// Versione piu' recente del formato: la 2 aggiunge i collegamenti a un vault esterno, la 3 chiave e token della
/// sincronizzazione (R09). Si scrive la piu' bassa che basta, cosi' si puo' tornare a una versione precedente dell'app.
pub const VERSIONE: u32 = 3;
/// Lunghezza minima, in caratteri, della password principale.
pub const PRINCIPALE_MINIMA: usize = 12;
/// Dimensione massima di un segreto, in byte.
pub const SEGRETO_MASSIMO: usize = 64 * 1024;

/// Valore segreto: azzerato alla distruzione, mai stampato.
#[derive(Clone)]
pub struct Segreto(Zeroizing<String>);

impl Segreto {
    pub fn new(valore: impl Into<String>) -> Self {
        Self(Zeroizing::new(valore.into()))
    }

    /// Il valore in chiaro, da usare solo per consegnarlo al protocollo.
    pub fn esponi(&self) -> &str {
        &self.0
    }
}

impl fmt::Debug for Segreto {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Segreto(***)")
    }
}

/// A chi appartiene un segreto, con l'identificativo stabile (non il nome, che puo' cambiare).
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Ambito {
    Profilo(String),
    Sessione(String),
    /// Un passo «attendi / invia» dei comandi dopo il login (R10).
    Passo(String),
    /// La sincronizzazione dei dati (R09): non appartiene a nessuna sessione e non va a nessun server SSH o RDP.
    Sincronia(Sincronia),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Sincronia {
    /// Chiave del file cifrato, come codice di recupero.
    Chiave,
    /// Token per scrivere nel deposito.
    Token,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Tipo {
    /// Password inviata a un server: legata agli host approvati.
    Password,
    /// Passphrase della chiave privata: resta su questo dispositivo, quindi senza host.
    Passphrase,
}

/// Vault esterno da cui si puo' leggere una password.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Fornitore {
    Dashlane,
}

/// Collegamento a una voce di un vault esterno: qui resta solo dove leggere la password.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Esterno {
    pub fornitore: Fornitore,
    /// Identificativo della voce nel vault esterno.
    pub voce: String,
    /// Titolo al momento del collegamento, solo da mostrare.
    pub titolo: String,
}

impl Esterno {
    /// Il titolo da mostrare. I collegamenti creati prima della 0.1.33 possono averlo vuoto.
    pub fn nome(&self) -> &str {
        match self.titolo.trim() {
            "" => "senza titolo",
            t => t,
        }
    }
}

/// Da dove arriva una password approvata.
#[derive(Debug, Clone)]
pub enum Origine {
    Vault(Segreto),
    Esterno(Esterno),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Protocollo {
    Ssh,
    Rdp,
}

/// Server a cui una password puo' essere inviata. L'host e' normalizzato (minuscolo, senza punto finale).
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Destinazione {
    protocollo: Protocollo,
    host: String,
    porta: u16,
}

impl Destinazione {
    pub fn new(protocollo: Protocollo, host: &str, porta: u16) -> Self {
        let host = host.trim();
        let host = host.strip_suffix('.').unwrap_or(host).to_lowercase();
        Self {
            protocollo,
            host,
            porta,
        }
    }

    pub fn protocollo(&self) -> Protocollo {
        self.protocollo
    }

    pub fn host(&self) -> &str {
        &self.host
    }

    pub fn porta(&self) -> u16 {
        self.porta
    }
}

/// Descrizione di una voce, senza il segreto.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Scheda {
    pub ambito: Ambito,
    pub tipo: Tipo,
    pub approvati: BTreeSet<Destinazione>,
    /// Presente se la password sta in un vault esterno.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub esterno: Option<Esterno>,
    /// Nonce della voce cifrata: lega l'indice a quella precisa versione del segreto.
    nonce: String,
}

/// Indice cifrato: identificativo casuale della voce e sua scheda.
type Indice = BTreeMap<String, Scheda>;

#[derive(Debug)]
pub enum ErroreVault {
    Io(io::Error),
    /// Il file non e' un vault leggibile.
    Formato(String),
    VersioneNonSupportata(u32),
    /// Parametri Argon2id fuori dai limiti accettati.
    ParametriNonValidi,
    Esiste,
    Chiuso,
    /// Password principale errata, oppure intestazione alterata: i due casi non si distinguono.
    NonSbloccato,
    /// Contenuto alterato, tolto o scambiato.
    Alterato,
    PrincipaleCorta,
    TemporaneaCorta,
    SegretoNonValido,
    Assente,
    /// La password esiste ma non e' approvata per questa destinazione.
    HostNonApprovato(Destinazione),
    /// La password sta in un vault esterno: si legge con [`Vault::origine`].
    NelVaultEsterno,
    /// Il file e' cambiato dopo l'ultima lettura (altra istanza dell'app): bloccare e risbloccare.
    ModificatoAltrove,
    /// La riapertura rapida non vale piu': la password principale e' cambiata, o la firma e' un'altra.
    RapidoScaduto,
    Crittografia,
}

impl fmt::Display for ErroreVault {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io(e) => write!(f, "vault: {e}"),
            Self::Formato(e) => write!(f, "vault non leggibile: {e}"),
            Self::VersioneNonSupportata(v) => write!(f, "vault in formato {v}, supportato fino a {VERSIONE}"),
            Self::ParametriNonValidi => write!(f, "vault con parametri di protezione non accettabili"),
            Self::Esiste => write!(f, "esiste gia' un vault"),
            Self::Chiuso => write!(f, "il vault e' chiuso"),
            Self::NonSbloccato => write!(f, "password principale errata o vault alterato"),
            Self::Alterato => write!(f, "il contenuto del vault e' alterato"),
            Self::PrincipaleCorta => {
                write!(
                    f,
                    "la password principale deve avere almeno {PRINCIPALE_MINIMA} caratteri"
                )
            }
            Self::TemporaneaCorta => write!(f, "servono almeno {TEMPORANEA_MINIMA} caratteri"),
            Self::SegretoNonValido => write!(f, "segreto vuoto o troppo lungo"),
            Self::Assente => write!(f, "nessun segreto salvato"),
            Self::HostNonApprovato(d) => write!(f, "password non approvata per {}:{}", d.host, d.porta),
            Self::NelVaultEsterno => write!(f, "la password sta in un vault esterno"),
            Self::ModificatoAltrove => write!(f, "il vault e' stato modificato da un'altra finestra dell'app"),
            Self::RapidoScaduto => write!(f, "serve la password principale"),
            Self::Crittografia => write!(f, "errore del modulo di cifratura"),
        }
    }
}

impl std::error::Error for ErroreVault {}

impl From<io::Error> for ErroreVault {
    fn from(e: io::Error) -> Self {
        Self::Io(e)
    }
}

struct Aperto {
    chiave: Chiave,
    indice: Indice,
}

pub struct Vault {
    percorso: PathBuf,
    file: FileVault,
    aperto: Option<Aperto>,
}

impl fmt::Debug for Vault {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Vault")
            .field("aperto", &self.aperto.is_some())
            .finish_non_exhaustive()
    }
}

/// `vault.osf` nella stessa cartella dell'archivio.
pub fn percorso_accanto(archivio: &Path) -> PathBuf {
    archivio.with_file_name("vault.osf")
}

impl Vault {
    /// Crea un vault vuoto e lo lascia aperto. Non sovrascrive un vault esistente.
    pub fn crea(percorso: &Path, principale: &Segreto) -> Result<Self, ErroreVault> {
        controlla_principale(principale)?;
        if percorso.try_exists()? {
            return Err(ErroreVault::Esiste);
        }
        let chiave = Chiave::casuale()?;
        let indice = Indice::new();
        let id = cifra::id_casuale()?;
        let file = FileVault::nuovo(id, principale, &chiave, &indice, BTreeMap::new())?;
        file.scrivi(percorso)?;
        Ok(Self {
            percorso: percorso.to_owned(),
            file,
            aperto: Some(Aperto { chiave, indice }),
        })
    }

    /// Legge il file senza aprirlo: serve [`Vault::sblocca`].
    pub fn carica(percorso: &Path) -> Result<Self, ErroreVault> {
        Ok(Self {
            percorso: percorso.to_owned(),
            file: FileVault::leggi(percorso)?,
            aperto: None,
        })
    }

    /// Rilegge il file e lo apre. Argon2id impiega volutamente qualche decimo di secondo:
    /// da chiamare fuori dal thread dell'interfaccia.
    pub fn sblocca(&mut self, principale: &Segreto) -> Result<(), ErroreVault> {
        self.blocca();
        let file = FileVault::leggi(&self.percorso)?;
        let chiave = file.apri_chiave(principale)?;
        let indice = file.apri_indice(&chiave)?;
        self.file = file;
        self.aperto = Some(Aperto { chiave, indice });
        Ok(())
    }

    /// Chiude il vault e azzera la chiave in memoria.
    pub fn blocca(&mut self) {
        self.aperto = None;
    }

    pub fn percorso(&self) -> &Path {
        &self.percorso
    }

    pub fn aperto(&self) -> bool {
        self.aperto.is_some()
    }

    /// Le voci salvate, senza segreti.
    pub fn schede(&self) -> Result<impl Iterator<Item = &Scheda>, ErroreVault> {
        Ok(self.stato()?.indice.values())
    }

    /// Password per una destinazione, oppure dove leggerla. Se la destinazione non e' approvata il
    /// segreto non viene nemmeno decifrato, e il collegamento non esce.
    pub fn origine(&self, ambito: &Ambito, destinazione: &Destinazione) -> Result<Origine, ErroreVault> {
        let (id, scheda) = self.trova(ambito, Tipo::Password)?;
        if !scheda.approvati.contains(destinazione) {
            return Err(ErroreVault::HostNonApprovato(destinazione.clone()));
        }
        match &scheda.esterno {
            Some(e) => Ok(Origine::Esterno(e.clone())),
            None => self.decifra(id).map(Origine::Vault),
        }
    }

    /// Come [`Vault::origine`], per chi accetta solo una password custodita qui.
    pub fn password(&self, ambito: &Ambito, destinazione: &Destinazione) -> Result<Segreto, ErroreVault> {
        match self.origine(ambito, destinazione)? {
            Origine::Vault(s) => Ok(s),
            Origine::Esterno(_) => Err(ErroreVault::NelVaultEsterno),
        }
    }

    pub fn passphrase(&self, ambito: &Ambito) -> Result<Segreto, ErroreVault> {
        let (id, _) = self.trova(ambito, Tipo::Passphrase)?;
        self.decifra(id)
    }

    /// Password da portare in un altro gestore, nell'ordine di `ambiti`. E' l'unica uscita senza una
    /// destinazione approvata, quindi vuole sempre la password principale: un vault gia' aperto non
    /// basta. Le password in un vault esterno danno [`ErroreVault::NelVaultEsterno`].
    pub fn esporta(percorso: &Path, principale: &Segreto, ambiti: &[Ambito]) -> Result<Vec<Segreto>, ErroreVault> {
        let mut v = Self::carica(percorso)?;
        v.sblocca(principale)?;
        ambiti
            .iter()
            .map(|a| {
                let (id, scheda) = v.trova(a, Tipo::Password)?;
                if scheda.esterno.is_some() {
                    return Err(ErroreVault::NelVaultEsterno);
                }
                v.decifra(id)
            })
            .collect()
    }

    /// Salva o aggiorna una password. Le destinazioni si aggiungono a quelle gia' approvate.
    pub fn salva_password(
        &mut self,
        ambito: Ambito,
        segreto: &Segreto,
        approvati: impl IntoIterator<Item = Destinazione>,
    ) -> Result<(), ErroreVault> {
        self.salva(ambito, Tipo::Password, segreto, None, approvati.into_iter().collect())
    }

    /// Collega la password a una voce di un vault esterno. Sostituisce quella salvata qui, se c'e'.
    pub fn collega(
        &mut self,
        ambito: Ambito,
        esterno: Esterno,
        approvati: impl IntoIterator<Item = Destinazione>,
    ) -> Result<(), ErroreVault> {
        // Anche un collegamento ha la sua voce cifrata: dal file non si distingue da una password.
        let voce = Segreto::new(esterno.voce.clone());
        let approvati = approvati.into_iter().collect();
        self.salva(ambito, Tipo::Password, &voce, Some(esterno), approvati)
    }

    /// Salva o aggiorna la passphrase di una chiave privata.
    pub fn salva_passphrase(&mut self, ambito: Ambito, segreto: &Segreto) -> Result<(), ErroreVault> {
        self.salva(ambito, Tipo::Passphrase, segreto, None, BTreeSet::new())
    }

    /// Chiave o token della sincronizzazione.
    pub fn sincronia(&self, cosa: Sincronia) -> Result<Segreto, ErroreVault> {
        self.passphrase(&Ambito::Sincronia(cosa))
    }

    pub fn salva_sincronia(&mut self, cosa: Sincronia, segreto: &Segreto) -> Result<(), ErroreVault> {
        self.salva_passphrase(Ambito::Sincronia(cosa), segreto)
    }

    /// Alla prima sincronizzazione un profilo puo' prendere l'identificativo gia' usato altrove: i suoi segreti lo
    /// seguono, con gli host approvati. Se il nuovo ne ha gia' uno dello stesso tipo resta quello, e il vecchio non si
    /// tocca. Restituisce quanti ne ha spostati.
    pub fn rinomina_profili(&mut self, nuovi: &BTreeMap<String, String>) -> Result<usize, ErroreVault> {
        let indice = &self.stato()?.indice;
        let mut da_spostare = Vec::new();
        for (id, s) in indice {
            let Ambito::Profilo(vecchio) = &s.ambito else { continue };
            let Some(nuovo) = nuovi.get(vecchio).map(|n| Ambito::Profilo(n.clone())) else {
                continue;
            };
            if !indice.values().any(|x| x.ambito == nuovo && x.tipo == s.tipo) {
                da_spostare.push((id.clone(), nuovo));
            }
        }
        if da_spostare.is_empty() {
            return Ok(0);
        }
        self.modifica(|_, _, indice| {
            let quanti = da_spostare.len();
            for (id, nuovo) in da_spostare {
                indice.get_mut(&id).ok_or(ErroreVault::Assente)?.ambito = nuovo;
            }
            Ok(quanti)
        })
    }

    /// I collegamenti arrivati dalla sincronizzazione sostituiscono quelli di qui; chi manca viene tolto. Le password
    /// salvate qui non si toccano. Una voce nuova parte senza host approvati: su questo dispositivo l'utente non ha
    /// ancora detto a quali server puo' andare. Restituisce quanti ne ha cambiati.
    pub fn allinea_collegamenti(&mut self, voluti: &BTreeMap<Ambito, Esterno>) -> Result<usize, ErroreVault> {
        let mut restano = voluti.clone();
        let (mut tolti, mut titoli) = (Vec::new(), Vec::new());
        for (id, s) in self.stato()?.indice.iter().filter(|(_, s)| s.tipo == Tipo::Password) {
            let voluto = restano.remove(&s.ambito);
            let Some(e) = &s.esterno else { continue };
            match voluto {
                Some(v) if v == *e => {}
                Some(v) if (v.fornitore, &v.voce) == (e.fornitore, &e.voce) => titoli.push((id.clone(), v)),
                altra => {
                    tolti.push(id.clone());
                    restano.extend(altra.map(|v| (s.ambito.clone(), v)));
                }
            }
        }
        let persi = tolti.len() + titoli.len();
        if persi == 0 && restano.is_empty() {
            return Ok(0);
        }
        self.modifica(|file, chiave, indice| {
            for id in &tolti {
                indice.remove(id);
                file.voci.remove(id);
            }
            for (id, e) in titoli {
                indice.get_mut(&id).ok_or(ErroreVault::Assente)?.esterno = Some(e);
            }
            let nuovi = restano.len();
            for (ambito, e) in restano {
                let id = cifra::id_casuale()?;
                let voce = chiave.sigilla(&cifra::riempi(&Segreto::new(e.voce.clone())), &file.contesto_voce(&id))?;
                let scheda = Scheda {
                    ambito,
                    tipo: Tipo::Password,
                    approvati: BTreeSet::new(),
                    esterno: Some(e),
                    nonce: voce.nonce.clone(),
                };
                indice.insert(id.clone(), scheda);
                file.voci.insert(id, voce);
            }
            Ok(persi + nuovi)
        })
    }

    /// Approva altre destinazioni per una password gia' salvata.
    pub fn approva(
        &mut self,
        ambito: &Ambito,
        destinazioni: impl IntoIterator<Item = Destinazione>,
    ) -> Result<(), ErroreVault> {
        let id = self.trova(ambito, Tipo::Password)?.0.to_owned();
        self.modifica(|_, _, indice| {
            let scheda = indice.get_mut(&id).ok_or(ErroreVault::Assente)?;
            scheda.approvati.extend(destinazioni);
            Ok(())
        })
    }

    /// Toglie l'approvazione a una destinazione.
    pub fn revoca(&mut self, ambito: &Ambito, destinazione: &Destinazione) -> Result<(), ErroreVault> {
        let id = self.trova(ambito, Tipo::Password)?.0.to_owned();
        self.modifica(|_, _, indice| {
            let scheda = indice.get_mut(&id).ok_or(ErroreVault::Assente)?;
            scheda.approvati.remove(destinazione);
            Ok(())
        })
    }

    /// Elimina tutti i segreti di un profilo o di una sessione. Restituisce quanti erano.
    pub fn elimina(&mut self, ambito: &Ambito) -> Result<usize, ErroreVault> {
        let da_togliere: Vec<String> = self
            .stato()?
            .indice
            .iter()
            .filter(|(_, s)| s.ambito == *ambito)
            .map(|(id, _)| id.clone())
            .collect();
        if da_togliere.is_empty() {
            return Ok(0);
        }
        self.modifica(|file, _, indice| {
            for id in &da_togliere {
                indice.remove(id);
                file.voci.remove(id);
            }
            Ok(da_togliere.len())
        })
    }

    /// Cambia la password principale. Rinnova anche la chiave e ricifra ogni voce: chi avesse una
    /// copia vecchia del file e la vecchia password non puo' leggere il file nuovo.
    pub fn cambia_principale(&mut self, vecchia: &Segreto, nuova: &Segreto) -> Result<(), ErroreVault> {
        controlla_principale(nuova)?;
        let stato = self.stato()?;
        self.file.apri_chiave(vecchia)?;
        self.file.verifica_su_disco(&self.percorso)?;

        let chiave = Chiave::casuale()?;
        let mut indice = stato.indice.clone();
        let mut voci = BTreeMap::new();
        for (id, scheda) in &mut indice {
            let segreto = self.decifra(id)?;
            let voce = chiave.sigilla(&cifra::riempi(&segreto), &self.file.contesto_voce(id))?;
            scheda.nonce = voce.nonce.clone();
            voci.insert(id.clone(), voce);
        }
        let file = FileVault::nuovo(self.file.id.clone(), nuova, &chiave, &indice, voci)?;
        file.scrivi(&self.percorso)?;
        self.file = file;
        self.aperto = Some(Aperto { chiave, indice });
        Ok(())
    }

    fn stato(&self) -> Result<&Aperto, ErroreVault> {
        self.aperto.as_ref().ok_or(ErroreVault::Chiuso)
    }

    fn trova(&self, ambito: &Ambito, tipo: Tipo) -> Result<(&str, &Scheda), ErroreVault> {
        self.stato()?
            .indice
            .iter()
            .find(|(_, s)| s.ambito == *ambito && s.tipo == tipo)
            .map(|(id, s)| (id.as_str(), s))
            .ok_or(ErroreVault::Assente)
    }

    fn decifra(&self, id: &str) -> Result<Segreto, ErroreVault> {
        let voce = self.file.voci.get(id).ok_or(ErroreVault::Alterato)?;
        let chiaro = self.stato()?.chiave.apri(voce, &self.file.contesto_voce(id))?;
        cifra::svuota(&chiaro).ok_or(ErroreVault::Alterato)
    }

    fn salva(
        &mut self,
        ambito: Ambito,
        tipo: Tipo,
        segreto: &Segreto,
        esterno: Option<Esterno>,
        approvati: BTreeSet<Destinazione>,
    ) -> Result<(), ErroreVault> {
        if segreto.esponi().is_empty() || segreto.esponi().len() > SEGRETO_MASSIMO {
            return Err(ErroreVault::SegretoNonValido);
        }
        let id = match self.trova(&ambito, tipo) {
            Ok((id, _)) => id.to_owned(),
            Err(ErroreVault::Assente) => cifra::id_casuale()?,
            Err(e) => return Err(e),
        };
        self.modifica(|file, chiave, indice| {
            let voce = chiave.sigilla(&cifra::riempi(segreto), &file.contesto_voce(&id))?;
            let scheda = indice.entry(id.clone()).or_insert_with(|| Scheda {
                ambito,
                tipo,
                approvati: BTreeSet::new(),
                esterno: None,
                nonce: String::new(),
            });
            scheda.approvati.extend(approvati);
            scheda.esterno = esterno;
            scheda.nonce = voce.nonce.clone();
            file.voci.insert(id, voce);
            Ok(())
        })
    }

    /// Applica una modifica a una copia, la scrive e solo dopo la adotta: se la scrittura
    /// fallisce lo stato in memoria resta quello di prima.
    fn modifica<T>(
        &mut self,
        f: impl FnOnce(&mut FileVault, &Chiave, &mut Indice) -> Result<T, ErroreVault>,
    ) -> Result<T, ErroreVault> {
        let aperto = self.aperto.as_mut().ok_or(ErroreVault::Chiuso)?;
        self.file.verifica_su_disco(&self.percorso)?;
        let mut file = self.file.clone();
        let mut indice = aperto.indice.clone();
        let esito = f(&mut file, &aperto.chiave, &mut indice)?;
        file.sigilla_indice(&aperto.chiave, &indice)?;
        file.scrivi(&self.percorso)?;
        self.file = file;
        aperto.indice = indice;
        Ok(esito)
    }
}

fn controlla_principale(principale: &Segreto) -> Result<(), ErroreVault> {
    if principale.esponi().chars().count() < PRINCIPALE_MINIMA {
        return Err(ErroreVault::PrincipaleCorta);
    }
    Ok(())
}
