//! Lettore dei file di sessione Xshell 8 (`.xsh`), in sola lettura.
//!
//! Formato verificato: INI in UTF-16 LE con BOM `FF FE` e fine riga CRLF.
//! Il lettore non perde nulla: sezioni e chiavi restano nell'ordine originale,
//! comprese quelle sconosciute, e ogni riga non interpretabile produce un avviso.

use std::fmt;

/// Soglia proposta in SECURITY.md: oltre questa dimensione il file e' rifiutato.
pub const LIMITE_BYTE: usize = 1024 * 1024;

/// Errori che impediscono la lettura dell'intero file.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErroreXsh {
    TroppoGrande { byte: usize },
    BomMancante,
    LunghezzaDispari,
    Utf16NonValido,
}

impl fmt::Display for ErroreXsh {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::TroppoGrande { byte } => write!(f, "file di {byte} byte oltre il limite di {LIMITE_BYTE}"),
            Self::BomMancante => write!(f, "manca il BOM UTF-16 LE (FF FE)"),
            Self::LunghezzaDispari => write!(f, "numero di byte dispari per UTF-16"),
            Self::Utf16NonValido => write!(f, "sequenza UTF-16 non valida"),
        }
    }
}

impl std::error::Error for ErroreXsh {}

/// Problema su una singola riga: il file resta leggibile.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Avviso {
    /// Numero di riga, da 1.
    pub riga: usize,
    pub motivo: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Default, serde::Serialize, serde::Deserialize)]
pub struct Sezione {
    pub nome: String,
    /// Coppie chiave/valore nell'ordine del file.
    pub chiavi: Vec<(String, String)>,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Documento {
    pub sezioni: Vec<Sezione>,
    pub avvisi: Vec<Avviso>,
}

impl Documento {
    pub fn sezione(&self, nome: &str) -> Option<&Sezione> {
        self.sezioni.iter().find(|s| s.nome == nome)
    }

    pub fn valore(&self, sezione: &str, chiave: &str) -> Option<&str> {
        self.sezione(sezione)?
            .chiavi
            .iter()
            .find(|(k, _)| k == chiave)
            .map(|(_, v)| v.as_str())
    }
}

/// Decodifica e interpreta il contenuto grezzo di un `.xsh`.
pub fn leggi(byte: &[u8]) -> Result<Documento, ErroreXsh> {
    if byte.len() > LIMITE_BYTE {
        return Err(ErroreXsh::TroppoGrande { byte: byte.len() });
    }
    let corpo = byte.strip_prefix(&[0xFF, 0xFE]).ok_or(ErroreXsh::BomMancante)?;
    if corpo.len() % 2 != 0 {
        return Err(ErroreXsh::LunghezzaDispari);
    }
    let unita: Vec<u16> = corpo
        .as_chunks::<2>()
        .0
        .iter()
        .map(|c| u16::from_le_bytes(*c))
        .collect();
    let testo = String::from_utf16(&unita).map_err(|_| ErroreXsh::Utf16NonValido)?;
    Ok(interpreta(&testo))
}

/// Interpreta il testo INI gia' decodificato.
pub fn interpreta(testo: &str) -> Documento {
    let mut doc = Documento::default();
    // Le righe prima di una sezione valida, o dopo un'intestazione rotta,
    // non hanno una sezione certa: vengono segnalate e scartate.
    let mut corrente: Option<usize> = None;
    for (i, riga) in testo.split('\n').enumerate() {
        let n = i + 1;
        let riga = riga.strip_suffix('\r').unwrap_or(riga);
        if riga.trim().is_empty() {
            continue;
        }
        if let Some(resto) = riga.strip_prefix('[') {
            match resto.strip_suffix(']') {
                Some(nome) if !nome.is_empty() => {
                    doc.sezioni.push(Sezione {
                        nome: nome.to_string(),
                        chiavi: Vec::new(),
                    });
                    corrente = Some(doc.sezioni.len() - 1);
                }
                _ => {
                    doc.avvisi.push(Avviso {
                        riga: n,
                        motivo: format!("intestazione di sezione non chiusa: {riga}"),
                    });
                    corrente = None;
                }
            }
            continue;
        }
        let Some((chiave, valore)) = riga.split_once('=') else {
            doc.avvisi.push(Avviso {
                riga: n,
                motivo: "riga senza '='".into(),
            });
            continue;
        };
        match corrente {
            Some(s) => doc.sezioni[s].chiavi.push((chiave.to_string(), valore.to_string())),
            None => doc.avvisi.push(Avviso {
                riga: n,
                motivo: format!("chiave {chiave} fuori da una sezione valida"),
            }),
        }
    }
    doc
}

#[cfg(test)]
mod test {
    use super::*;

    fn codifica(t: &str) -> Vec<u8> {
        let mut v = vec![0xFF, 0xFE];
        v.extend(t.encode_utf16().flat_map(u16::to_le_bytes));
        v
    }

    #[test]
    fn legge_sezioni_e_chiavi_in_ordine() {
        let d = leggi(&codifica("[A]\r\nx=1\r\ny=\r\n[B]\r\nz=a=b\r\n")).unwrap();
        assert_eq!(d.valore("A", "x"), Some("1"));
        assert_eq!(d.valore("A", "y"), Some(""));
        assert_eq!(d.valore("B", "z"), Some("a=b"));
        assert!(d.avvisi.is_empty());
    }

    #[test]
    fn rifiuta_senza_bom_e_troppo_grande() {
        assert_eq!(leggi(b"[A]\r\n"), Err(ErroreXsh::BomMancante));
        let grande = vec![0u8; LIMITE_BYTE + 1];
        assert!(matches!(leggi(&grande), Err(ErroreXsh::TroppoGrande { .. })));
    }
}
