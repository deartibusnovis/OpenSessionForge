# osf-ssh · spike R03

Autenticazione SSH a fattori in sequenza sopra [russh](https://github.com/Eugeny/russh) 0.66.
Il profilo elenca i fattori in ordine; dopo un successo parziale si prova solo cio' che il server
chiede ancora, e se il profilo non ha il fattore richiesto la connessione si interrompe
(`FattoreMancante`). La chiave dell'host va sempre confermata con l'impronta SHA256 attesa.

Prova di laboratorio (Linux, root): `OSF_SSH_LAB=1 cargo test`. Servono `sshd`, `ssh-keygen`,
`oathtool`, `pam_oath` e l'utente `lab-user`. Senza la variabile il test viene saltato.
