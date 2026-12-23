# osf-ssh · spike R03

Autenticazione SSH a fattori in sequenza sopra [russh](https://github.com/Eugeny/russh) 0.66.
Il profilo elenca i fattori in ordine; dopo un successo parziale si prova solo cio' che il server
chiede ancora, e se il profilo non ha il fattore richiesto la connessione si interrompe
(`FattoreMancante`). La chiave dell'host va sempre confermata con l'impronta SHA256 attesa.

Prova di laboratorio (Linux, root): `OSF_SSH_LAB=1 cargo test`. Servono `sshd`, `ssh-keygen`,
`oathtool`, `pam_oath` e l'utente `lab-user`. Senza la variabile il test viene saltato.

## Chiavi da un agente

`Fattore::Agente` firma con una chiave custodita da un agente SSH, scelta per impronta. `agente.rs` parla con OpenSSH e Pageant
su Windows, con `SSH_AUTH_SOCK` altrove. Offre al server solo la chiave indicata e non inoltra mai l'agente.

`tests/agente.rs` prova l'agente di sistema contro un server nel processo, quindi anche su Windows: `OSF_AGENTE_LAB` vale
`openssh`, `pageant` o `spento`. Rifiuto della firma, OTP dopo la chiave e agente che si spegne sono nel laboratorio.

## SFTP

`Sessione::apri_sftp` apre un canale SFTP sulla connessione già autenticata, con
[russh-sftp](https://github.com/AspectUnk/russh-sftp) 4.0 (Apache 2.0). I nomi remoti sono byte, non testo:
un nome non UTF-8 si copia senza perdite.

Una copia ha due fasi. `prepara_carico` e `prepara_scarico` leggono soltanto e danno un `Piano` con i file già presenti;
`esegui` scrive, con una scelta per ognuno. Ogni file va in un provvisorio `.osf-….parte` accanto alla destinazione e
la sostituisce alla fine, con `posix-rename` dove c'è. `prepara_duplicato` fa lo stesso tra due cartelle del server, `prepara_elimina` ed `elimina` tolgono solo ciò che è in
elenco. La prova `sftp_copie_conflitti_e_interruzioni` del laboratorio copre
copie nei due sensi, conflitti, annullamento e caduta della connessione.
