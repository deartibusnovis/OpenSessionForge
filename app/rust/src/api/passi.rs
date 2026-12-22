//! Passi dopo il login (R10) verso Dart: lettura e modifica della lista di una cartella o sessione,
//! risposte segrete nel vault, import dei Login Prompts di Xshell.
//! Le risposte entrano da Dart solo quando l'utente le digita e non ne escono mai.

use std::collections::{BTreeSet, HashMap};
use std::path::Path;

use anyhow::{anyhow, Context, Result};
use flutter_rust_bridge::frb;
use osf_core::albero::{Albero, Impostazione, Modifica, Nodo, Origine, Proprieta, Tipo, Valore};
use osf_core::import_passi::{self, Gruppo, PassiLetti};
use osf_core::passi::{self, Fonte, Invio, ListaPassi, Passo, TIMEOUT_PREDEFINITO};
use osf_core::profili::Profilo;
use osf_vault::{Ambito, Segreto};

use super::albero::{
    carica_profili, leggi_portata, percorso_archivio, Archivio, ConteggiPropagazione,
};
use super::esterni;
use super::struttura::Annullo;
use super::vault::{
    carica_albero, con_vault, destinazioni, host_da_approvare, nel_cestino, stato_vault,
    EsitoVault, HostVault, RiferimentoVault,
};
use crate::esecuzione::Sequenza;

/// Un passo «attendi / invia» come si vede nell'editor. Le risposte segrete non ci sono.
#[derive(Clone)]
pub struct PassoLogin {
    /// Identificatore stabile: lega il passo alla sua risposta nel vault.
    pub id: String,
    pub attendi: String,
    /// Testo da inviare; vuoto per un segreto.
    pub testo: String,
    pub segreto: bool,
    /// Il segreto e' la password del profilo di autenticazione, non una risposta propria.
    pub dal_profilo: bool,
    /// Chiede conferma prima di inviare il segreto.
    pub conferma: bool,
    pub a_capo: bool,
}

/// Lista effettiva di una cartella o sessione.
pub struct PassiNodo {
    pub passi: Vec<PassoLogin>,
    /// Secondi di attesa per passo.
    pub timeout: u32,
    /// Percorso del nodo da cui arriva, "predefinito" o "non applicabile".
    pub origine: String,
    /// Vero se impostata (o disattivata) sul nodo stesso.
    pub locale: bool,
}

pub enum ModoPassi {
    Eredita,
    Disattiva,
    /// Lista propria: sostituisce per intero quella ereditata.
    Propria,
}

/// Una sessione da connettere, con le risposte digitate per questa sola connessione.
pub struct PassiConnessione {
    pub archivio: Option<String>,
    /// Identificativo della sessione.
    pub sessione: String,
    pub risposte: Vec<RispostaPasso>,
}

pub struct RispostaPasso {
    pub passo: String,
    pub valore: String,
}

/// Un passo segreto da eseguire e se la sua risposta e' pronta nel vault.
pub struct SegretoPasso {
    pub id: String,
    /// Posizione nella lista, da 1.
    pub numero: u32,
    pub atteso: String,
    pub dal_profilo: bool,
    pub esito: EsitoVault,
}

pub struct PassiSessione {
    pub totale: u32,
    pub segreti: Vec<SegretoPasso>,
}

/// Identificatore per un passo aggiunto nell'editor.
#[frb(sync)]
pub fn nuovo_id_passo() -> Result<String> {
    Ok(passi::id_casuale()?)
}

/// Posizioni (da 0) dei segreti che seguono un `ssh` o un `telnet`: la risposta puo' finire su un
/// host diverso da quello approvato.
#[frb(sync)]
pub fn segreti_dopo_un_salto(passi: Vec<PassoLogin>) -> Vec<u32> {
    lista(passi, TIMEOUT_PREDEFINITO)
        .segreti_dopo_un_salto()
        .into_iter()
        .map(|i| i as u32)
        .collect()
}

/// Vero se il testo atteso sembra una richiesta di password: scriverla come testo la salverebbe in
/// chiaro nell'archivio.
#[frb(sync)]
pub fn chiede_un_segreto(attendi: String) -> bool {
    import_passi::parla_di_segreti(&attendi)
}

/// Problema della lista da mostrare nell'editor, `None` se si puo' salvare.
#[frb(sync)]
pub fn controlla_passi(passi: Vec<PassoLogin>, timeout: u32) -> Option<String> {
    lista(passi, timeout)
        .controlla()
        .err()
        .map(|e| e.to_string())
}

fn lista(passi: Vec<PassoLogin>, timeout: u32) -> ListaPassi {
    let passi = passi
        .into_iter()
        .map(|p| Passo {
            id: p.id,
            attendi: p.attendi,
            invia: if p.segreto {
                Invio::Segreto {
                    fonte: if p.dal_profilo {
                        Fonte::Profilo
                    } else {
                        Fonte::Passo
                    },
                    conferma: p.conferma,
                }
            } else {
                Invio::Testo(p.testo)
            },
            a_capo: p.a_capo,
        })
        .collect();
    ListaPassi { passi, timeout }
}

impl PassoLogin {
    fn da(p: &Passo) -> Self {
        let (testo, segreto, dal_profilo, conferma) = match &p.invia {
            Invio::Testo(t) => (t.clone(), false, false, false),
            Invio::Segreto { fonte, conferma } => {
                (String::new(), true, *fonte == Fonte::Profilo, *conferma)
            }
        };
        Self {
            id: p.id.clone(),
            attendi: p.attendi.clone(),
            testo,
            segreto,
            dal_profilo,
            conferma,
            a_capo: p.a_capo,
        }
    }
}

/// Lista effettiva di una sessione, dall'archivio salvato.
/// I passi della sessione; nessuno se nel frattempo e' stata eliminata e la sua scheda e' ancora aperta.
fn lista_di(albero: &Albero, sessione: &str) -> Result<Option<ListaPassi>> {
    if albero.nodo(sessione).is_err() {
        return Ok(None);
    }
    Ok(albero.risolvi_passi(sessione)?.valore)
}

/// Dove sta la password del profilo della sessione (o della sessione, se non ha un profilo o se
/// accede con un utente suo).
fn riferimento(
    archivio: Option<String>,
    albero: &Albero,
    sessione: &str,
) -> Result<RiferimentoVault> {
    let profilo = match albero.risolvi(sessione, Proprieta::Profilo)?.valore {
        Some(Valore::Testo(t)) if !password_propria(&archivio, albero, sessione, &t)? => t,
        _ => String::new(),
    };
    Ok(RiferimentoVault {
        archivio,
        profilo,
        sessione: sessione.to_owned(),
    })
}

fn password_propria(
    archivio: &Option<String>,
    albero: &Albero,
    sessione: &str,
    profilo: &str,
) -> Result<bool> {
    let voci = carica_profili(archivio.clone())?.voci;
    let vuoto = Profilo::default();
    Ok(albero
        .nodo(sessione)?
        .password_propria(voci.get(profilo).unwrap_or(&vuoto)))
}

fn cerca(
    archivio: &Option<String>,
    ambito: Option<Ambito>,
    host: &HostVault,
) -> Result<EsitoVault> {
    let stato = stato_vault(archivio.clone())?;
    let Some(ambito) = ambito.filter(|_| stato.esiste) else {
        return Ok(EsitoVault::Assente);
    };
    if !stato.aperto {
        return Ok(EsitoVault::Chiuso);
    }
    let d = host.destinazione()?;
    con_vault(archivio.clone(), |v| {
        let scheda = v
            .schede()?
            .find(|s| s.ambito == ambito && s.tipo == osf_vault::Tipo::Password);
        Ok(match scheda {
            None => EsitoVault::Assente,
            Some(s) if s.approvati.contains(&d) => EsitoVault::Pronto,
            Some(_) => EsitoVault::DaApprovare,
        })
    })
}

/// I passi che la sessione eseguira' e lo stato delle risposte segrete per l'host indicato.
#[frb(sync)]
pub fn passi_sessione(
    archivio: Option<String>,
    sessione: String,
    host: HostVault,
) -> Result<PassiSessione> {
    let albero = carica_albero(&percorso_archivio(archivio.clone())?)?;
    // Una sessione aperta e poi tolta dall'albero non ha piu' passi.
    let lista = match albero.nodo(&sessione) {
        Ok(_) => lista_di(&albero, &sessione)?,
        Err(_) => None,
    };
    let Some(lista) = lista else {
        return Ok(PassiSessione {
            totale: 0,
            segreti: Vec::new(),
        });
    };
    let mut segreti = Vec::new();
    for (i, p) in lista.passi.iter().enumerate() {
        let Invio::Segreto { fonte, .. } = p.invia else {
            continue;
        };
        let ambito = match fonte {
            Fonte::Passo => Some(Ambito::Passo(p.id.clone())),
            Fonte::Profilo => riferimento(archivio.clone(), &albero, &sessione)?.ambito()?,
        };
        segreti.push(SegretoPasso {
            id: p.id.clone(),
            numero: i as u32 + 1,
            atteso: p.atteso().to_owned(),
            dal_profilo: fonte == Fonte::Profilo,
            esito: cerca(&archivio, ambito, &host)?,
        });
    }
    Ok(PassiSessione {
        totale: lista.passi.len() as u32,
        segreti,
    })
}

/// Proprietario della risposta di un passo della lista di `sessione`.
fn ambito_risposta(archivio: &Option<String>, sessione: &str, passo: &str) -> Result<Ambito> {
    let albero = carica_albero(&percorso_archivio(archivio.clone())?)?;
    let lista = lista_di(&albero, sessione)?.unwrap_or(ListaPassi {
        passi: Vec::new(),
        timeout: 0,
    });
    let p = lista
        .passi
        .iter()
        .find(|p| p.id == passo)
        .context("il passo non e' piu' nella lista")?;
    match p.invia {
        Invio::Segreto {
            fonte: Fonte::Profilo,
            ..
        } => riferimento(archivio.clone(), &albero, sessione)?.ambito_da_creare(),
        _ => Ok(Ambito::Passo(passo.to_owned())),
    }
}

/// Approva l'host della sessione per la risposta gia' salvata di un passo.
#[frb(sync)]
pub fn approva_risposta(
    archivio: Option<String>,
    sessione: String,
    passo: String,
    host: HostVault,
) -> Result<()> {
    let ambito = ambito_risposta(&archivio, &sessione, &passo)?;
    let host = destinazioni(&[host])?;
    con_vault(archivio, |v| v.approva(&ambito, host))
}

/// Salva nel vault la risposta di un passo e approva gli host indicati. `sessione`: quella che si
/// sta connettendo, oppure `None` dall'editor, dove le risposte sono sempre del passo.
#[frb(sync)]
pub fn salva_risposta(
    archivio: Option<String>,
    sessione: Option<String>,
    risposta: RispostaPasso,
    approvati: Vec<HostVault>,
) -> Result<()> {
    let valore = Segreto::new(risposta.valore);
    let ambito = match sessione {
        Some(s) => ambito_risposta(&archivio, &s, &risposta.passo)?,
        None => Ambito::Passo(risposta.passo),
    };
    let host = destinazioni(&approvati)?;
    con_vault(archivio, |v| v.salva_password(ambito, &valore, host))
}

/// Passi, tra quelli indicati, con una risposta propria nel vault. Vuoto se il vault e' bloccato.
#[frb(sync)]
pub fn risposte_salvate(archivio: Option<String>, passi: Vec<String>) -> Result<Vec<String>> {
    if !stato_vault(archivio.clone())?.aperto {
        return Ok(Vec::new());
    }
    con_vault(archivio, |v| {
        Ok(v.schede()?
            .filter_map(|s| match &s.ambito {
                Ambito::Passo(id) if passi.contains(id) => Some(id.clone()),
                _ => None,
            })
            .collect())
    })
}

/// Host delle sessioni SSH che eseguono uno dei passi indicati. Legge l'archivio salvato.
#[frb(sync)]
pub fn host_dei_passi(archivio: Option<String>, passi: Vec<String>) -> Result<Vec<HostVault>> {
    let albero = carica_albero(&percorso_archivio(archivio)?)?;
    let mut host = BTreeSet::new();
    for n in albero
        .nodi()
        .filter(|n| matches!(n.tipo, Tipo::Sessione(_)))
    {
        let esegue = lista_di(&albero, &n.id)?
            .is_some_and(|l| l.passi.iter().any(|p| passi.contains(&p.id)));
        if esegue {
            host.extend(host_da_approvare(&albero, n));
        }
    }
    Ok(host.iter().map(HostVault::da).collect())
}

/// Nome di un passo per l'elenco del vault.
pub(super) fn nome_passo(albero: &Albero, id: &str) -> Option<String> {
    let posto = |n: &Nodo| match &n.passi {
        Impostazione::Fissa(l) => l.passi.iter().position(|p| p.id == id),
        _ => None,
    };
    let nome = |proprietario: String, i: usize| format!("{proprietario} · passo {}", i + 1);
    albero
        .nodi()
        .find_map(|n| Some(nome(albero.percorso(&n.id).ok()?, posto(n)?)))
        .or_else(|| {
            albero
                .eliminati()
                .find_map(|e| Some(nome(nel_cestino(e), posto(&e.nodo)?)))
        })
}

/// La lista da eseguire su una connessione verso `host`, `None` se la sessione non ne ha.
/// Le risposte non digitate si leggono dal vault solo al loro turno.
pub(crate) fn sequenza(c: PassiConnessione, host: &str, porta: u16) -> Result<Option<Sequenza>> {
    let albero = carica_albero(&percorso_archivio(c.archivio.clone())?)?;
    let Some(lista) = lista_di(&albero, &c.sessione)? else {
        return Ok(None);
    };
    let destinazione = HostVault {
        protocollo: "SSH".to_owned(),
        host: host.to_owned(),
        porta,
    }
    .destinazione()?;
    let profilo = riferimento(c.archivio.clone(), &albero, &c.sessione)?;
    let archivio = c.archivio;
    Ok(Some(Sequenza {
        lista,
        risposte: c
            .risposte
            .into_iter()
            .filter(|r| !r.valore.is_empty())
            .map(|r| (r.passo, Segreto::new(r.valore)))
            .collect::<HashMap<_, _>>(),
        leggi: Box::new(move |fonte, id| {
            let ambito = match fonte {
                Fonte::Passo => Ambito::Passo(id.to_owned()),
                Fonte::Profilo => profilo.ambito().ok()??,
            };
            esterni::attendi(|| esterni::password(archivio.clone(), &ambito, &destinazione)).ok()
        }),
    }))
}

impl Archivio {
    /// Lista effettiva di passi di una cartella o sessione.
    #[frb(sync)]
    pub fn passi(&self, percorso: String) -> Result<PassiNodo> {
        let n = self.nodo_di(&percorso)?;
        let r = self.albero.risolvi_passi(&n.id)?;
        Ok(PassiNodo {
            origine: self.origine(&r)?,
            locale: r.origine == Origine::Nodo(n.id.clone()),
            timeout: r.valore.as_ref().map_or(TIMEOUT_PREDEFINITO, |l| l.timeout),
            passi: r
                .valore
                .iter()
                .flat_map(|l| &l.passi)
                .map(PassoLogin::da)
                .collect(),
        })
    }

    /// Nodi la cui lista cambierebbe, senza applicare. `portata` come in `anteprima`.
    #[frb(sync)]
    pub fn anteprima_passi(
        &self,
        percorso: String,
        modo: ModoPassi,
        passi: Vec<PassoLogin>,
        timeout: u32,
        portata: String,
    ) -> Result<Vec<String>> {
        self.descrivi_passi(&self.modifiche_passi(&percorso, modo, passi, timeout, &portata)?)
    }

    #[frb(sync)]
    pub fn applica_passi(
        &mut self,
        percorso: String,
        modo: ModoPassi,
        passi: Vec<PassoLogin>,
        timeout: u32,
        portata: String,
    ) -> Result<()> {
        let m = self.modifiche_passi(&percorso, modo, passi, timeout, &portata)?;
        self.applica_modifiche(format!("passi dopo il login su {percorso}"), &m)
    }

    /// Quanti elementi sotto la cartella tornerebbero a ereditare la lista, per ogni portata.
    #[frb(sync)]
    pub fn conteggi_passi(&self, percorso: String) -> Result<ConteggiPropagazione> {
        let id = &self.nodo_di(&percorso)?.id;
        let conta = |portata: &str| -> Result<u32> {
            Ok(self.albero.propaga_passi(id, leggi_portata(portata)?).len() as u32)
        };
        Ok(ConteggiPropagazione {
            sottocartelle: conta("sottocartelle")?,
            sessioni: conta("sessioni")?,
            ramo: conta("ramo")?,
        })
    }

    pub(super) fn nodo_di(&self, percorso: &str) -> Result<&Nodo> {
        self.albero
            .trova(percorso)
            .with_context(|| format!("nodo {percorso} inesistente"))
    }

    fn modifiche_passi(
        &self,
        percorso: &str,
        modo: ModoPassi,
        passi: Vec<PassoLogin>,
        timeout: u32,
        portata: &str,
    ) -> Result<Vec<Modifica>> {
        let id = &self.nodo_di(percorso)?.id;
        let impostazione = match modo {
            ModoPassi::Eredita => Impostazione::Eredita,
            ModoPassi::Disattiva => Impostazione::Disattiva,
            ModoPassi::Propria => {
                let l = lista(passi, timeout);
                l.controlla().map_err(|e| anyhow!("{e}"))?;
                Impostazione::Fissa(l)
            }
        };
        let mut m = vec![Modifica::ImpostaPassi {
            nodo: id.clone(),
            impostazione,
        }];
        m.extend(self.albero.propaga_passi(id, leggi_portata(portata)?));
        Ok(m)
    }

    pub(super) fn applica_modifiche(&mut self, descrizione: String, m: &[Modifica]) -> Result<()> {
        let inverse = self.albero.inverse(m)?;
        self.albero.applica(m)?;
        self.annullabile = Some((descrizione, Annullo::Modifiche(inverse)));
        Ok(())
    }

    pub(super) fn descrivi_passi(&self, m: &[Modifica]) -> Result<Vec<String>> {
        let mostra = |l: &Option<ListaPassi>| match l.as_ref().map(|l| l.passi.len()) {
            None => "nessun passo".to_owned(),
            Some(1) => "1 passo".to_owned(),
            Some(n) => format!("{n} passi"),
        };
        let mut righe = self
            .albero
            .anteprima_passi(m)?
            .iter()
            .map(|v| {
                Ok(format!(
                    "{}: {} → {} (da {})",
                    self.albero.percorso(&v.nodo)?,
                    mostra(&v.prima.valore),
                    mostra(&v.dopo.valore),
                    self.origine(&v.dopo)?,
                ))
            })
            .collect::<Result<Vec<_>>>()?;
        righe.sort();
        Ok(righe)
    }
}

/// Login Prompts letti dai file di Xshell, in attesa della scelta dell'utente.
#[frb(opaque)]
pub struct LoginPrompts {
    letti: Vec<PassiLetti>,
    gruppi: Vec<Gruppo>,
}

/// Sessioni con la stessa lista, che si puo' mettere una volta sola sulla cartella.
pub struct GruppoPassi {
    /// Identificativo della cartella.
    pub cartella: String,
    pub percorso: String,
    pub sessioni: u32,
    pub passi: Vec<PassoLogin>,
}

pub struct AnteprimaLoginPrompts {
    /// Una riga per ogni cartella o sessione la cui lista cambia.
    pub variazioni: Vec<String>,
    /// Risposte segrete da compilare dopo l'import.
    pub da_compilare: u32,
}

impl LoginPrompts {
    /// Legge in sola lettura la cartella `Sessions` di Xshell.
    #[frb(sync)]
    pub fn leggi(archivio: &Archivio, cartella: String) -> Result<LoginPrompts> {
        let letti = import_passi::leggi_cartella(Path::new(&cartella))
            .with_context(|| format!("lettura di {cartella}"))?;
        let gruppi = import_passi::proponi(&archivio.albero, &letti);
        Ok(LoginPrompts { letti, gruppi })
    }

    /// File con Login Prompts attivi e interpretati.
    #[frb(sync)]
    pub fn trovati(&self) -> u32 {
        self.letti.iter().filter(|l| l.lista.is_some()).count() as u32
    }

    /// Cartelle su cui conviene mettere la lista.
    #[frb(sync)]
    pub fn gruppi(&self, archivio: &Archivio) -> Result<Vec<GruppoPassi>> {
        self.gruppi
            .iter()
            .map(|g| {
                Ok(GruppoPassi {
                    cartella: g.cartella.clone(),
                    percorso: archivio.albero.percorso(&g.cartella)?,
                    sessioni: g.sessioni.len() as u32,
                    passi: g.lista.passi.iter().map(PassoLogin::da).collect(),
                })
            })
            .collect()
    }

    /// Cosa controllare a mano, senza i valori delle risposte.
    #[frb(sync)]
    pub fn note(&self) -> Vec<String> {
        self.letti
            .iter()
            .filter(|l| !l.note.is_empty())
            .map(|l| format!("{}: {}", l.file, l.note.join("; ")))
            .collect()
    }

    fn modifiche(&self, archivio: &Archivio, scelti: &[String]) -> Result<Vec<Modifica>> {
        let scelti: Vec<Gruppo> = self
            .gruppi
            .iter()
            .filter(|g| scelti.contains(&g.cartella))
            .cloned()
            .collect();
        Ok(import_passi::modifiche(
            &archivio.albero,
            &self.letti,
            &scelti,
        )?)
    }
}

impl Archivio {
    /// Effetto dell'import con la lista sulle cartelle `scelti` (identificativi dei gruppi).
    #[frb(sync)]
    pub fn anteprima_login_prompts(
        &self,
        prompts: &LoginPrompts,
        scelti: Vec<String>,
    ) -> Result<AnteprimaLoginPrompts> {
        let m = prompts.modifiche(self, &scelti)?;
        let da_compilare = m
            .iter()
            .filter_map(|m| match m {
                Modifica::ImpostaPassi {
                    impostazione: Impostazione::Fissa(l),
                    ..
                } => Some(l.passi.iter().filter(|p| p.segreto()).count() as u32),
                _ => None,
            })
            .sum();
        Ok(AnteprimaLoginPrompts {
            variazioni: self.descrivi_passi(&m)?,
            da_compilare,
        })
    }

    #[frb(sync)]
    pub fn importa_login_prompts(
        &mut self,
        prompts: &LoginPrompts,
        scelti: Vec<String>,
    ) -> Result<()> {
        let m = prompts.modifiche(self, &scelti)?;
        self.applica_modifiche("import dei Login Prompts".to_owned(), &m)
    }
}
