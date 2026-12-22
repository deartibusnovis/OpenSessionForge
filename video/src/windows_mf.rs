//! Codifica con Media Foundation: Sink Writer con uscita H.264 e ingresso NV12.

use std::path::Path;
use std::time::Duration;

use windows::Win32::Media::MediaFoundation::*;
use windows::Win32::System::Com::{COINIT_MULTITHREADED, CoInitializeEx, CoUninitialize};
use windows::core::{Error, GUID, HSTRING};

use crate::{Codificatore, ErroreVideo, Esame, converti};

/// Bit rate medio di riferimento per 1280x800: testo leggibile senza file enormi.
const BIT_AL_SECONDO: u32 = 2_000_000;
/// Unita' di Media Foundation: 100 ns.
const AL_MS: i64 = 10_000;

impl From<Error> for ErroreVideo {
    fn from(e: Error) -> Self {
        Self::Sistema(e.to_string())
    }
}

/// COM e Media Foundation attivi finche' il valore vive, nel thread che lo crea.
struct Ambiente;

impl Ambiente {
    fn nuovo() -> Result<Self, ErroreVideo> {
        // SAFETY: ogni inizializzazione riuscita e' bilanciata in Drop; se MFStartup fallisce si
        // chiude subito COM.
        unsafe {
            CoInitializeEx(None, COINIT_MULTITHREADED).ok()?;
            if let Err(e) = MFStartup(MF_VERSION, MFSTARTUP_FULL) {
                CoUninitialize();
                return Err(e.into());
            }
        }
        Ok(Self)
    }
}

impl Drop for Ambiente {
    fn drop(&mut self) {
        // SAFETY: bilancia le inizializzazioni di `nuovo`.
        unsafe {
            let _ = MFShutdown();
            CoUninitialize();
        }
    }
}

/// Media Foundation tiene coppie di u32 in un u64.
fn coppia(a: u32, b: u32) -> u64 {
    u64::from(a) << 32 | u64::from(b)
}

fn tipo_video(formato: &GUID, w: u32, h: u32) -> Result<IMFMediaType, ErroreVideo> {
    // SAFETY: chiamate COM su un oggetto appena creato, con valori per copia.
    unsafe {
        let t = MFCreateMediaType()?;
        t.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)?;
        t.SetGUID(&MF_MT_SUBTYPE, formato)?;
        t.SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)?;
        t.SetUINT64(&MF_MT_FRAME_SIZE, coppia(w, h))?;
        t.SetUINT64(&MF_MT_FRAME_RATE, coppia(15, 1))?;
        t.SetUINT32(&MF_MT_YUV_MATRIX, MFVideoTransferMatrix_BT709.0 as u32)?;
        t.SetUINT32(&MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235.0 as u32)?;
        t.SetUINT64(&MF_MT_PIXEL_ASPECT_RATIO, coppia(1, 1))?;
        Ok(t)
    }
}

pub struct Registratore {
    // Prima di `_ambiente`: i campi si rilasciano in ordine, e gli oggetti COM vanno via per primi.
    scrittore: IMFSinkWriter,
    flusso: u32,
    larghezza: usize,
    altezza: usize,
    /// Ultima immagine non ancora scritta (gia' convertita) e il suo istante.
    in_attesa: Option<(Vec<u8>, Duration)>,
    _ambiente: Ambiente,
}

impl Codificatore for Registratore {
    fn avvia(file: &Path, larghezza: usize, altezza: usize) -> Result<Self, ErroreVideo> {
        let (w, h) = ((larghezza & !1) as u32, (altezza & !1) as u32);
        if w == 0 || h == 0 {
            return Err(ErroreVideo::Dimensioni);
        }
        let ambiente = Ambiente::nuovo()?;
        // SAFETY: chiamate COM su oggetti validi creati qui; i puntatori passati vivono per tutta
        // la chiamata.
        let (scrittore, flusso) = unsafe {
            let mut attributi = None;
            MFCreateAttributes(&mut attributi, 2)?;
            let attributi = attributi.ok_or_else(|| ErroreVideo::Sistema("attributi".into()))?;
            // Niente convertitori: i tempi dei fotogrammi restano quelli dati qui.
            attributi.SetUINT32(&MF_READWRITE_DISABLE_CONVERTERS, 1)?;
            // MP4 qualunque sia l'estensione scelta.
            attributi.SetGUID(&MF_TRANSCODE_CONTAINERTYPE, &MFTranscodeContainerType_MPEG4)?;
            let s = MFCreateSinkWriterFromURL(&HSTRING::from(file), None, &attributi)?;
            let uscita = tipo_video(&MFVideoFormat_H264, w, h)?;
            uscita.SetUINT32(&MF_MT_AVG_BITRATE, BIT_AL_SECONDO)?;
            let flusso = s.AddStream(&uscita)?;
            let ingresso = tipo_video(&MFVideoFormat_NV12, w, h)?;
            s.SetInputMediaType(flusso, &ingresso, None)?;
            s.BeginWriting()?;
            (s, flusso)
        };
        Ok(Self {
            scrittore,
            flusso,
            larghezza,
            altezza,
            in_attesa: None,
            _ambiente: ambiente,
        })
    }

    /// Immagine cambiata all'istante `quando` dall'avvio. Si scrive la precedente, che e' durata
    /// fino ad adesso.
    fn fotogramma(&mut self, rgba: &[u8], quando: Duration) -> Result<(), ErroreVideo> {
        let nuova = converti(rgba, self.larghezza, self.altezza)?;
        if let Some((prima, inizio)) = self.in_attesa.take() {
            self.scrivi(&prima, inizio, quando)?;
        }
        self.in_attesa = Some((nuova, quando));
        Ok(())
    }

    /// Scrive l'ultima immagine fino a `fine` e completa il file.
    fn chiudi(mut self, fine: Duration) -> Result<(), ErroreVideo> {
        if let Some((ultima, inizio)) = self.in_attesa.take() {
            self.scrivi(&ultima, inizio, fine)?;
        }
        // SAFETY: lo scrittore e' valido e non si usa piu' dopo.
        unsafe { self.scrittore.Finalize()? };
        Ok(())
    }
}

impl Registratore {
    fn scrivi(&self, nv12: &[u8], inizio: Duration, fine: Duration) -> Result<(), ErroreVideo> {
        let (da, a) = (inizio.as_millis() as i64, fine.as_millis() as i64);
        // SAFETY: il buffer e' di `nv12.len()` byte, bloccato mentre ci si copia dentro.
        unsafe {
            let buffer = MFCreateMemoryBuffer(nv12.len() as u32)?;
            let mut p = std::ptr::null_mut();
            buffer.Lock(&mut p, None, None)?;
            std::ptr::copy_nonoverlapping(nv12.as_ptr(), p, nv12.len());
            buffer.Unlock()?;
            buffer.SetCurrentLength(nv12.len() as u32)?;
            let campione = MFCreateSample()?;
            campione.AddBuffer(&buffer)?;
            campione.SetSampleTime(da * AL_MS)?;
            campione.SetSampleDuration((a - da).max(1) * AL_MS)?;
            self.scrittore.WriteSample(self.flusso, &campione)?;
        }
        Ok(())
    }
}

/// Rilegge un video e ne riporta dimensioni, durata e ultimo fotogramma.
pub fn esamina(file: &Path) -> Result<Esame, ErroreVideo> {
    let _ambiente = Ambiente::nuovo()?;
    let video = MF_SOURCE_READER_FIRST_VIDEO_STREAM.0 as u32;
    // SAFETY: chiamate COM su oggetti validi creati qui; il buffer si legge solo mentre e' bloccato
    // e per la lunghezza che dichiara.
    unsafe {
        let mut attributi = None;
        MFCreateAttributes(&mut attributi, 1)?;
        let attributi = attributi.ok_or_else(|| ErroreVideo::Sistema("attributi".into()))?;
        attributi.SetUINT32(&MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, 1)?;
        let lettore = MFCreateSourceReaderFromURL(&HSTRING::from(file), &attributi)?;
        let rgb = MFCreateMediaType()?;
        rgb.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)?;
        rgb.SetGUID(&MF_MT_SUBTYPE, &MFVideoFormat_RGB32)?;
        lettore.SetCurrentMediaType(video, None, &rgb)?;
        let tipo = lettore.GetCurrentMediaType(video)?;
        let dimensioni = tipo.GetUINT64(&MF_MT_FRAME_SIZE)?;
        let capovolto = tipo.GetUINT32(&MF_MT_DEFAULT_STRIDE).is_ok_and(|p| (p as i32) < 0);
        let (w, h) = ((dimensioni >> 32) as u32, dimensioni as u32);

        let mut esame = Esame {
            larghezza: w,
            altezza: h,
            durata_ms: 0,
            fotogrammi: 0,
            ultimo: Vec::new(),
        };
        loop {
            let (mut stato, mut campione) = (0u32, None);
            lettore.ReadSample(video, 0, None, Some(&mut stato), None, Some(&mut campione))?;
            if let Some(c) = campione {
                esame.fotogrammi += 1;
                let fine = c.GetSampleTime()? + c.GetSampleDuration().unwrap_or(0);
                esame.durata_ms = (fine / AL_MS) as u64;
                let buffer = c.ConvertToContiguousBuffer()?;
                let (mut p, mut n) = (std::ptr::null_mut(), 0u32);
                buffer.Lock(&mut p, None, Some(&mut n))?;
                let dati = std::slice::from_raw_parts(p, n as usize);
                // RGB32 e' BGRX. Il passo dichiarato e' negativo se le righe vanno dal basso in alto.
                let riga = w as usize * 4;
                let righe = dati.chunks_exact(riga).take(h as usize);
                let rgb = |r: &[u8]| {
                    r.as_chunks::<4>()
                        .0
                        .iter()
                        .flat_map(|p| [p[2], p[1], p[0]])
                        .collect::<Vec<u8>>()
                };
                esame.ultimo = if capovolto {
                    righe.rev().flat_map(rgb).collect()
                } else {
                    righe.flat_map(rgb).collect()
                };
                buffer.Unlock()?;
            }
            if stato & MF_SOURCE_READERF_ENDOFSTREAM.0 as u32 != 0 {
                return Ok(esame);
            }
        }
    }
}
