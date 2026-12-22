//! Testo della riga su cui si trova il cursore, senza colori e sequenze di controllo.
//!
//! Non e' un emulatore di terminale: gli spostamenti del cursore si ignorano. Basta per i prompt,
//! che si scrivono in fondo all'output.

/// Oltre questa lunghezza si tiene solo la fine della riga.
const MASSIMO: usize = 8 * 1024;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
enum Sequenza {
    #[default]
    Nessuna,
    /// Dopo ESC.
    Esc,
    /// Dopo ESC e un carattere intermedio, per esempio la scelta del set di caratteri.
    Intermedia,
    /// `ESC [ ... finale`.
    Csi,
    /// Titoli e simili, fino a BEL oppure `ESC \`.
    Stringa,
    StringaEsc,
}

#[derive(Default)]
pub struct Riga {
    byte: Vec<u8>,
    sequenza: Sequenza,
    /// Arrivato un ritorno a capo senza avanzamento: il prossimo carattere riscrive la riga.
    riscrive: bool,
}

impl Riga {
    pub fn aggiungi(&mut self, dati: &[u8]) {
        for &b in dati {
            self.sequenza = match (self.sequenza, b) {
                (Sequenza::Stringa, 0x07) => Sequenza::Nessuna,
                (Sequenza::Stringa, 0x1b) => Sequenza::StringaEsc,
                (Sequenza::Stringa, _) => Sequenza::Stringa,
                (Sequenza::StringaEsc, b'\\') => Sequenza::Nessuna,
                (_, 0x1b) => Sequenza::Esc,
                (Sequenza::Esc | Sequenza::StringaEsc, b'[') => Sequenza::Csi,
                (Sequenza::Esc | Sequenza::StringaEsc, b']' | b'P' | b'X' | b'^' | b'_') => Sequenza::Stringa,
                (Sequenza::Esc | Sequenza::StringaEsc | Sequenza::Intermedia, 0x20..=0x2f) => Sequenza::Intermedia,
                (Sequenza::Esc | Sequenza::StringaEsc | Sequenza::Intermedia, _) => Sequenza::Nessuna,
                (Sequenza::Csi, 0x40..=0x7e) => Sequenza::Nessuna,
                (Sequenza::Csi, 0x20..=0x3f) => Sequenza::Csi,
                (Sequenza::Csi | Sequenza::Nessuna, _) => {
                    self.carattere(b);
                    self.sequenza
                }
            };
        }
        if self.byte.len() > MASSIMO {
            self.byte.drain(..self.byte.len() - MASSIMO);
        }
    }

    fn carattere(&mut self, b: u8) {
        match b {
            b'\n' => {
                self.byte.clear();
                self.riscrive = false;
            }
            b'\r' => self.riscrive = true,
            0x08 => {
                // Un carattere UTF-8 intero, non un solo byte.
                while self.byte.pop().is_some_and(|b| b & 0xc0 == 0x80) {}
            }
            0x09 | 0x20..=0x7e | 0x80.. => {
                if std::mem::take(&mut self.riscrive) {
                    self.byte.clear();
                }
                self.byte.push(b);
            }
            _ => {}
        }
    }

    pub fn testo(&self) -> String {
        String::from_utf8_lossy(&self.byte).into_owned()
    }

    /// Dimentica il testo ma non una sequenza di controllo a meta'.
    pub fn svuota(&mut self) {
        self.byte.clear();
        self.riscrive = false;
    }
}

#[cfg(test)]
mod test {
    use super::*;

    fn riga(blocchi: &[&[u8]]) -> String {
        let mut r = Riga::default();
        for b in blocchi {
            r.aggiungi(b);
        }
        r.testo()
    }

    #[test]
    fn toglie_colori_titoli_e_righe_concluse() {
        assert_eq!(riga(&[b"motd\r\n\x1b]0;titolo\x07\x1b[1;32mlab\x1b[0m$ "]), "lab$ ");
        assert_eq!(riga(&[b"\x1b]0;titolo\x1b\\\x1b(Bok"]), "ok");
        assert_eq!(riga(&[b"attesa 10%\rattesa 20%"]), "attesa 20%");
        assert_eq!(riga(&["perch\u{e9}\u{8}".as_bytes()]), "perch");
    }

    #[test]
    fn sequenze_e_caratteri_spezzati_tra_blocchi() {
        assert_eq!(riga(&[b"Pass\x1b[", b"1", b"mword: "]), "Password: ");
        assert_eq!(riga(&[b"citt\xc3", b"\xa0>"]), "citt\u{e0}>");
    }
}
