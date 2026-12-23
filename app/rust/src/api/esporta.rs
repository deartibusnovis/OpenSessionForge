//! Esportazione delle password in un CSV che Dashlane sa importare (R04).
//! Il file e' in chiaro: richiede sempre la password principale, e il suo percorso si ricorda
//! finche' esiste, per proporre di eliminarlo.

use std::path::{Path, PathBuf};

use anyhow::{bail, Context, Result};
use flutter_rust_bridge::frb;
use osf_esterni::csv::{self, VoceCsv};
use osf_vault::{Ambito, Segreto, Vault};

use super::albero::{carica_profili, percorso_archivio, Archivio};
use super::blocco::con_principale;
use super::vault::{con_vault, file_vault, voci_vault, HostVault};

/// Una password che si puo' esportare, senza il valore.
pub struct VoceEsportabile {
    /// "profilo" o "sessione".
    pub ambito: String,
    pub id: String,
    /// Nome del profilo o percorso della sessione.
    pub nome: String,
    pub utente: String,
    pub host: Vec<HostVault>,
}

/// Le password custodite nel vault di profili e sessioni esistenti. Restano fuori passphrase,
/// risposte dei passi, sessioni archiviate o nel cestino e cio' che sta gia' in Dashlane. Richiede il vault aperto.
#[frb(sync)]
pub fn voci_esportabili(archivio: Option<String>) -> Result<Vec<VoceEsportabile>> {
    let profili = carica_profili(archivio.clone())?;
    let albero = Archivio::carica_locale(archivio.clone())?;
    let mut voci = Vec::new();
    for v in voci_vault(archivio.clone())? {
        if v.passphrase || v.esterno.is_some() || v.nome.is_empty() {
            continue;
        }
        let utente = match v.ambito.as_str() {
            "profilo" => profili.voci.get(&v.nome).map(|p| p.utente.clone()),
            // Una sessione archiviata o nel cestino non si trova per percorso.
            "sessione" => match albero
                .as_ref()
                .and_then(|a| a.connessione(v.nome.clone(), archivio.clone()).ok())
            {
                Some(d) => Some(d.utente),
                None => continue,
            },
            _ => continue,
        };
        voci.push(VoceEsportabile {
            ambito: v.ambito,
            id: v.id,
            nome: v.nome,
            utente: utente.unwrap_or_default(),
            host: v.approvati,
        });
    }
    Ok(voci)
}

fn in_csv(v: VoceEsportabile, password: Segreto) -> VoceCsv {
    let elenco: Vec<_> = v
        .host
        .iter()
        .map(|h| format!("{} {}:{}", h.protocollo, h.host, h.porta))
        .collect();
    let mut nota = format!("Da OpenSessionForge, {} {}", v.ambito, v.nome);
    if !elenco.is_empty() {
        nota += &format!("\nHost: {}", elenco.join(", "));
    }
    // Con piu' host diversi nessuno e' quello giusto: restano nella nota.
    let url = match v.host.split_first() {
        Some((primo, altri)) if altri.iter().all(|h| h.host == primo.host) => primo.host.clone(),
        _ => String::new(),
    };
    let nome = match v.ambito.as_str() {
        "sessione" => v.nome.rsplit('/').next().unwrap_or_default().to_owned(),
        _ => v.nome,
    };
    VoceCsv {
        nome,
        url,
        utente: v.utente,
        password,
        nota,
    }
}

/// Scrive il CSV con le voci indicate (identificativi di [`VoceEsportabile`]) e ne restituisce il
/// percorso. Non cambia nulla nel vault.
pub fn scrivi_csv_dashlane(
    archivio: Option<String>,
    principale: String,
    voci: Vec<String>,
    percorso: String,
) -> Result<String> {
    let principale = Segreto::new(principale);
    let scelte: Vec<_> = voci_esportabili(archivio.clone())?
        .into_iter()
        .filter(|v| voci.contains(&v.id))
        .collect();
    if scelte.is_empty() || scelte.len() != voci.len() {
        bail!("le voci scelte non ci sono piu': riapri l'elenco");
    }
    let mut destinazione = PathBuf::from(percorso);
    let csv = destinazione
        .extension()
        .is_some_and(|e| e.eq_ignore_ascii_case("csv"));
    if !csv {
        // Il nome cambia: la conferma a sostituire un file, se c'e' stata, non valeva per questo.
        destinazione.as_mut_os_string().push(".csv");
        if destinazione.exists() {
            bail!(
                "{} esiste gia': scegli un altro nome",
                destinazione.display()
            );
        }
    }
    let ambiti: Vec<_> = scelte
        .iter()
        .map(|v| match v.ambito.as_str() {
            "profilo" => Ambito::Profilo(v.id.clone()),
            _ => Ambito::Sessione(v.id.clone()),
        })
        .collect();
    let file = file_vault(archivio.clone())?;
    let password = con_principale(|| Vault::esporta(&file, &principale, &ambiti))?;
    // App bloccata o vault chiuso durante la verifica: non si scrive nulla.
    con_vault(archivio.clone(), |_| Ok(()))?;
    let righe: Vec<_> = scelte
        .into_iter()
        .zip(password)
        .map(|(v, p)| in_csv(v, p))
        .collect();

    // Prima il promemoria, poi il file: se l'app si chiude nel mezzo non resta dimenticato.
    let testo = destinazione.to_string_lossy().into_owned();
    let mut in_giro = esportazioni_in_chiaro(archivio.clone())?;
    if !in_giro.contains(&testo) {
        in_giro.push(testo.clone());
        ricorda(&file_promemoria(archivio)?, &in_giro)?;
    }
    csv::scrivi(&destinazione, &righe)
        .with_context(|| format!("{} non si puo' scrivere", destinazione.display()))?;
    Ok(testo)
}

/// I percorsi dei CSV esportati, uno per riga, accanto all'archivio.
fn file_promemoria(archivio: Option<String>) -> Result<PathBuf> {
    Ok(percorso_archivio(archivio)?.with_file_name("esportazioni.txt"))
}

fn ricorda(file: &Path, percorsi: &[String]) -> Result<()> {
    if percorsi.is_empty() {
        if file.exists() {
            std::fs::remove_file(file)?;
        }
        return Ok(());
    }
    std::fs::write(file, percorsi.join("\n")).context("promemoria del file non salvato")
}

/// I CSV esportati che esistono ancora.
#[frb(sync)]
pub fn esportazioni_in_chiaro(archivio: Option<String>) -> Result<Vec<String>> {
    Ok(std::fs::read_to_string(file_promemoria(archivio)?)
        .unwrap_or_default()
        .lines()
        .filter(|p| Path::new(p).is_file())
        .map(str::to_owned)
        .collect())
}

/// Elimina un CSV esportato da qui. Altri percorsi si rifiutano.
#[frb(sync)]
pub fn elimina_esportazione(archivio: Option<String>, percorso: String) -> Result<()> {
    let mut in_giro = esportazioni_in_chiaro(archivio.clone())?;
    if let Some(i) = in_giro.iter().position(|p| *p == percorso) {
        std::fs::remove_file(&percorso)
            .with_context(|| format!("{percorso} non si puo' eliminare"))?;
        in_giro.remove(i);
    } else if Path::new(&percorso).exists() {
        bail!("{percorso} non e' un file esportato da qui");
    }
    ricorda(&file_promemoria(archivio)?, &in_giro)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn riga_da_una_voce() {
        let h = |host: &str, porta| HostVault {
            protocollo: "SSH".into(),
            host: host.into(),
            porta,
        };
        let v = |host| VoceEsportabile {
            ambito: "sessione".into(),
            id: "1".into(),
            nome: "Azienda/Linux/uno".into(),
            utente: "lab-user".into(),
            host,
        };
        let r = in_csv(
            v(vec![
                h("a.example.invalid", 22),
                h("a.example.invalid", 2222),
            ]),
            Segreto::new("x"),
        );
        assert_eq!((&*r.nome, &*r.url), ("uno", "a.example.invalid"));
        assert_eq!(
            r.nota,
            "Da OpenSessionForge, sessione Azienda/Linux/uno\n\
             Host: SSH a.example.invalid:22, SSH a.example.invalid:2222"
        );
        let r = in_csv(
            v(vec![h("a.example.invalid", 22), h("b.example.invalid", 22)]),
            Segreto::new("x"),
        );
        assert_eq!(r.url, "");
        assert_eq!(in_csv(v(vec![]), Segreto::new("x")).nota.lines().count(), 1);
    }
}
