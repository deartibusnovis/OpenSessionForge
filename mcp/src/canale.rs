//! L'ascolto locale: named pipe su Windows, socket Unix altrove. Solo per lo stesso utente.

use std::io;
use std::path::Path;

#[cfg(unix)]
mod sistema {
    use super::*;
    use tokio::net::{UnixListener, UnixStream};

    pub type Collegamento = UnixStream;

    pub struct Ascolto {
        ascolto: UnixListener,
        nome: String,
    }

    impl Ascolto {
        /// La cartella e' gia' leggibile solo dall'utente.
        pub fn nuovo(cartella: &Path, casuale: &str) -> io::Result<Self> {
            let nome = cartella.join(format!("{}.sock", &casuale[..16]));
            Ok(Self {
                ascolto: UnixListener::bind(&nome)?,
                nome: nome.to_string_lossy().into_owned(),
            })
        }

        pub fn nome(&self) -> &str {
            &self.nome
        }

        pub async fn accetta(&mut self) -> io::Result<Collegamento> {
            Ok(self.ascolto.accept().await?.0)
        }
    }

    impl Drop for Ascolto {
        fn drop(&mut self) {
            let _ = std::fs::remove_file(&self.nome);
        }
    }
}

#[cfg(windows)]
mod sistema {
    use super::*;
    use std::ffi::c_void;
    use tokio::net::windows::named_pipe::{NamedPipeServer, ServerOptions};
    use windows::Win32::Foundation::{CloseHandle, HANDLE, HLOCAL, LocalFree};
    use windows::Win32::Security::Authorization::{
        ConvertSidToStringSidW, ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1,
    };
    use windows::Win32::Security::{
        GetTokenInformation, PSECURITY_DESCRIPTOR, SECURITY_ATTRIBUTES, TOKEN_QUERY, TOKEN_USER, TokenUser,
    };
    use windows::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};
    use windows::core::{HSTRING, PWSTR};

    pub type Collegamento = NamedPipeServer;

    pub struct Ascolto {
        nome: String,
        sddl: String,
        pronta: NamedPipeServer,
    }

    impl Ascolto {
        pub fn nuovo(_: &Path, casuale: &str) -> io::Result<Self> {
            let nome = format!(r"\\.\pipe\opensessionforge-{casuale}");
            // Senza questo la pipe sarebbe leggibile da tutti. Solo l'utente, niente eredita'.
            let sddl = format!("D:P(A;;GA;;;{})", utente()?);
            let pronta = crea(&nome, &sddl, true)?;
            Ok(Self { nome, sddl, pronta })
        }

        pub fn nome(&self) -> &str {
            &self.nome
        }

        pub async fn accetta(&mut self) -> io::Result<Collegamento> {
            self.pronta.connect().await?;
            let nuova = crea(&self.nome, &self.sddl, false)?;
            Ok(std::mem::replace(&mut self.pronta, nuova))
        }
    }

    fn crea(nome: &str, sddl: &str, prima: bool) -> io::Result<NamedPipeServer> {
        let mut descrittore = PSECURITY_DESCRIPTOR::default();
        // SAFETY: il descrittore e' allocato da Windows, resta valido fino a LocalFree qui sotto e la
        // creazione della pipe lo copia.
        unsafe {
            ConvertStringSecurityDescriptorToSecurityDescriptorW(
                &HSTRING::from(sddl),
                SDDL_REVISION_1,
                &mut descrittore,
                None,
            )?;
            let mut attributi = SECURITY_ATTRIBUTES {
                nLength: size_of::<SECURITY_ATTRIBUTES>() as u32,
                lpSecurityDescriptor: descrittore.0,
                bInheritHandle: false.into(),
            };
            let pipe = ServerOptions::new()
                .first_pipe_instance(prima)
                .reject_remote_clients(true)
                .create_with_security_attributes_raw(nome, (&raw mut attributi).cast::<c_void>());
            LocalFree(Some(HLOCAL(descrittore.0)));
            pipe
        }
    }

    /// SID dell'utente del processo.
    fn utente() -> io::Result<String> {
        // SAFETY: il buffer e' allineato per TOKEN_USER e grande quanto chiede Windows; il SID punta
        // dentro il buffer, che vive fino alla fine; la stringa si libera dopo averla copiata.
        unsafe {
            let mut token = HANDLE::default();
            OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token)?;
            let mut serve = 0;
            let _ = GetTokenInformation(token, TokenUser, None, 0, &mut serve);
            let mut buffer = vec![0u64; (serve as usize).div_ceil(8).max(1)];
            let letto = GetTokenInformation(token, TokenUser, Some(buffer.as_mut_ptr().cast()), serve, &mut serve);
            let _ = CloseHandle(token);
            letto?;
            let dati = &*buffer.as_ptr().cast::<TOKEN_USER>();
            let mut testo = PWSTR::null();
            ConvertSidToStringSidW(dati.User.Sid, &mut testo)?;
            let sid = testo.to_string();
            LocalFree(Some(HLOCAL(testo.0.cast())));
            sid.map_err(io::Error::other)
        }
    }
}

pub use sistema::Ascolto;
