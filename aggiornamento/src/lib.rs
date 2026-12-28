//! OpenSessionForge: avviso di nuova versione e aggiornamento con un clic.
//!
//! L'app scarica un solo file, il catalogo (`versioni.json`), e lo accetta solo se porta una
//! firma Ed25519 di una chiave compilata nell'app. Il catalogo dice qual e' l'ultima versione, le
//! novita' e, per ogni pacchetto, nome, dimensione e SHA-256: firmare il catalogo firma quindi
//! anche i pacchetti. L'aggiornamento con un clic sta in [`installa`] e, per Fedora, in [`rpm`].
//!
//! Limite: chi controlla la rete puo' nascondere una versione nuova (rimandando un catalogo
//! vecchio ma autentico), non farne accettare una falsa. Un catalogo vecchio non propone mai di
//! tornare indietro, perche' conta solo una versione maggiore di quella installata.

use std::error::Error;

mod catalogo;
pub mod installa;
mod pacchetto;
mod rete;
pub mod rpm;

pub use catalogo::{
    Catalogo, ChiaveFidata, ErroreCatalogo, Nota, Pacchetto, Versione, dato_riservato, firma, verifica,
};
pub use pacchetto::{estrai, verifica_pacchetto};
pub use rete::{ErroreRete, scarica};

/// Chiavi pubbliche accettate, come (identificativo, base64). Due voci insieme permettono di
/// cambiare chiave: prima esce una versione che le conosce entrambe, poi si firma con la nuova.
pub const CHIAVI: &[(&str, &str)] = &[
    ("2026-12", "QZNsWlJJlSDL6UvE5S5My+Ewo8MzmRGdYPWhnNlJS0A="),
    // Chiave pubblica a tutti (32 byte 42), solo per provare il pacchetto in CI: mai in una build da distribuire.
    #[cfg(feature = "prova")]
    ("prova", "GX9rI+FshTLGq8g4+s1ep4m+DHaykgM0A5v6iz02jWE="),
];

/// Repo pubblico da cui si scaricano le versioni.
pub const REPO: &str = "deartibusnovis/OpenSessionForge-releases";

/// Il pacchetto .rpm nel catalogo. Un altro pacchetto Linux avra' un nome suo.
pub const PIATTAFORMA_RPM: &str = "fedora-x64";

/// Piattaforma di questa build, come compare nei pacchetti del catalogo.
pub const PIATTAFORMA: &str = if cfg!(all(target_os = "windows", target_arch = "x86_64")) {
    "windows-x64"
} else if cfg!(all(target_os = "linux", target_arch = "x86_64")) {
    PIATTAFORMA_RPM
} else {
    "altra"
};

/// Una versione piu' recente di quella installata.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Avviso {
    pub versione: Versione,
    pub data: String,
    /// Novita' di tutte le versioni successive a quella installata, la piu' recente prima.
    pub novita: Vec<Nota>,
    pub pacchetto: Pacchetto,
}

/// Da dove arrivano le versioni e di quali firme fidarsi. Gli indirizzi si costruiscono qui: il
/// catalogo, anche se firmato, non puo' portare altrove.
pub struct Fonte {
    /// Indirizzo delle release, senza barra finale.
    pub release: String,
    pub chiavi: Vec<ChiaveFidata>,
    /// Falso solo nelle prove, contro un server su loopback.
    pub solo_https: bool,
}

impl Fonte {
    /// Quella vera, `None` finche' non e' configurata.
    pub fn produzione() -> Option<Self> {
        if !configurato() {
            return None;
        }
        let chiavi = CHIAVI
            .iter()
            .filter_map(|(id, base64)| ChiaveFidata::da_base64(id, base64).ok())
            .collect();
        Some(Self {
            release: format!("https://github.com/{REPO}/releases"),
            chiavi,
            solo_https: true,
        })
    }

    /// Cerca una versione piu' recente. Il catalogo e' un allegato dell'ultima release e non passa
    /// dalle API di GitHub, che hanno un limite di richieste per indirizzo IP.
    pub fn cerca(&self, installata: Versione, piattaforma: &str) -> Result<Option<Avviso>, Box<dyn Error>> {
        let indirizzo = format!("{}/latest/download/versioni.json", self.release);
        let file = scarica(
            &indirizzo,
            catalogo::DIMENSIONE_MASSIMA as u64,
            self.solo_https,
            &mut |_| true,
        )?;
        Ok(confronta(&verifica(&file, &self.chiavi)?, installata, piattaforma))
    }

    /// Scarica il pacchetto e lo restituisce solo se e' quello descritto nel catalogo firmato.
    pub fn scarica_pacchetto(
        &self,
        avviso: &Avviso,
        avanza: &mut dyn FnMut(u64) -> bool,
    ) -> Result<Vec<u8>, Box<dyn Error>> {
        let p = &avviso.pacchetto;
        let indirizzo = format!("{}/download/v{}/{}", self.release, avviso.versione, p.nome);
        let byte = scarica(&indirizzo, p.dimensione, self.solo_https, avanza)?;
        verifica_pacchetto(&byte, p)?;
        Ok(byte)
    }

    /// Il catalogo firmato di quella versione, per chi deve ricontrollarlo da solo ([`rpm`]).
    pub fn scarica_catalogo(&self, versione: Versione) -> Result<Vec<u8>, Box<dyn Error>> {
        let indirizzo = format!("{}/download/v{versione}/versioni.json", self.release);
        let file = scarica(
            &indirizzo,
            catalogo::DIMENSIONE_MASSIMA as u64,
            self.solo_https,
            &mut |_| true,
        )?;
        verifica(&file, &self.chiavi)?;
        Ok(file)
    }

    pub fn pagina(&self, versione: Versione) -> String {
        format!("{}/tag/v{versione}", self.release)
    }
}

/// Vero se esistono repo e chiave di pubblicazione: altrimenti l'app non deve nemmeno provare.
pub fn configurato() -> bool {
    !REPO.is_empty() && !CHIAVI.is_empty()
}

/// C'e' una versione piu' recente per questa piattaforma? Senza pacchetto adatto non si avvisa.
pub fn confronta(catalogo: &Catalogo, installata: Versione, piattaforma: &str) -> Option<Avviso> {
    if catalogo.versione <= installata {
        return None;
    }
    let pacchetto = catalogo
        .pacchetti
        .iter()
        .find(|p| p.piattaforma == piattaforma)?
        .clone();
    let mut novita: Vec<Nota> = catalogo
        .novita
        .iter()
        .filter(|n| n.versione > installata)
        .cloned()
        .collect();
    novita.sort_by_key(|n| std::cmp::Reverse(n.versione));
    Some(Avviso {
        versione: catalogo.versione,
        data: catalogo.data.clone(),
        novita,
        pacchetto,
    })
}
