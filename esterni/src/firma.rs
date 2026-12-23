//! Firma Authenticode di un programma scaricato: catena valida per Windows e firmatario atteso.
//! La sola impronta non basta, perche' arriva dallo stesso posto del file.

use std::path::Path;

/// L'organizzazione nel certificato di `dcli-win-x64-signed.exe`, verificata sulla 6.2652.0.
pub const FIRMATARIO: &str = "Dashlane USA, Inc.";

/// Errore, con il motivo da mostrare, se il file non e' firmato da `atteso`.
#[cfg(windows)]
pub fn controlla(file: &Path, atteso: &str) -> Result<(), String> {
    let trovato = sistema::firmatario(file)?;
    if trovato == atteso {
        Ok(())
    } else {
        Err(format!("firmato da «{trovato}» e non da «{atteso}»"))
    }
}

#[cfg(not(windows))]
pub fn controlla(_: &Path, _: &str) -> Result<(), String> {
    Err("la firma si controlla solo su Windows".into())
}

#[cfg(windows)]
mod sistema {
    use std::ffi::c_void;
    use std::os::windows::ffi::OsStrExt;
    use std::path::Path;

    use windows::Win32::Foundation::{
        CERT_E_REVOCATION_FAILURE, CRYPT_E_NO_REVOCATION_CHECK, CRYPT_E_REVOCATION_OFFLINE, HANDLE, HWND,
    };
    use windows::Win32::Security::Cryptography::{CERT_NAME_ATTR_TYPE, CertGetNameStringW, szOID_ORGANIZATION_NAME};
    use windows::Win32::Security::WinTrust::*;
    use windows::core::{HRESULT, PCWSTR};

    const INVALIDA: HWND = HWND(-1isize as *mut c_void);

    /// L'organizzazione che ha firmato il file, solo se Windows ritiene valida la firma.
    pub fn firmatario(file: &Path) -> Result<String, String> {
        // Con la rete filtrata le liste di revoca possono non arrivare: allora si controlla il resto,
        // come fanno i browser. Un certificato revocato di cui si ha notizia si rifiuta sempre.
        match prova(file, WTD_REVOKE_WHOLECHAIN) {
            Err(e)
                if [
                    CERT_E_REVOCATION_FAILURE,
                    CRYPT_E_REVOCATION_OFFLINE,
                    CRYPT_E_NO_REVOCATION_CHECK,
                ]
                .contains(&e) =>
            {
                prova(file, WTD_REVOKE_NONE)
            }
            r => r,
        }
        .map_err(|e| format!("firma non valida (0x{:08X})", e.0))
    }

    fn prova(file: &Path, revoca: WINTRUST_DATA_REVOCATION_CHECKS) -> Result<String, HRESULT> {
        let percorso: Vec<u16> = file.as_os_str().encode_wide().chain([0]).collect();
        let mut scelto = WINTRUST_FILE_INFO {
            cbStruct: size_of::<WINTRUST_FILE_INFO>() as u32,
            pcwszFilePath: PCWSTR(percorso.as_ptr()),
            hFile: HANDLE::default(),
            pgKnownSubject: std::ptr::null_mut(),
        };
        let mut dati = WINTRUST_DATA {
            cbStruct: size_of::<WINTRUST_DATA>() as u32,
            dwUIChoice: WTD_UI_NONE,
            fdwRevocationChecks: revoca,
            dwUnionChoice: WTD_CHOICE_FILE,
            Anonymous: WINTRUST_DATA_0 { pFile: &mut scelto },
            dwStateAction: WTD_STATEACTION_VERIFY,
            ..Default::default()
        };
        let mut azione = WINTRUST_ACTION_GENERIC_VERIFY_V2;
        // SAFETY: strutture valide e vive per tutta la chiamata; lo stato si legge prima di chiuderlo.
        unsafe {
            let esito = WinVerifyTrust(INVALIDA, &mut azione, (&raw mut dati).cast());
            let nome = if esito == 0 {
                organizzazione(dati.hWVTStateData)
            } else {
                Err(HRESULT(esito))
            };
            dati.dwStateAction = WTD_STATEACTION_CLOSE;
            WinVerifyTrust(INVALIDA, &mut azione, (&raw mut dati).cast());
            nome
        }
    }

    /// L'organizzazione nel certificato della firma principale. Vuota se non c'e'.
    ///
    /// # Safety
    /// `stato` viene da una verifica riuscita e non ancora chiusa.
    unsafe fn organizzazione(stato: HANDLE) -> Result<String, HRESULT> {
        const NESSUNA: HRESULT = windows::Win32::Foundation::TRUST_E_NOSIGNATURE;
        // SAFETY: i puntatori appartengono allo stato, che resta aperto per tutta la funzione.
        unsafe {
            let dati = WTHelperProvDataFromStateData(stato);
            if dati.is_null() {
                return Err(NESSUNA);
            }
            let firma = WTHelperGetProvSignerFromChain(dati, 0, false, 0);
            if firma.is_null() {
                return Err(NESSUNA);
            }
            let certificato = WTHelperGetProvCertFromChain(firma, 0);
            if certificato.is_null() || (*certificato).pCert.is_null() {
                return Err(NESSUNA);
            }
            let mut nome = [0u16; 256];
            let n = CertGetNameStringW(
                (*certificato).pCert,
                CERT_NAME_ATTR_TYPE,
                0,
                Some(szOID_ORGANIZATION_NAME.as_ptr().cast()),
                Some(&mut nome),
            );
            Ok(String::from_utf16_lossy(&nome[..(n as usize).saturating_sub(1)]))
        }
    }
}
