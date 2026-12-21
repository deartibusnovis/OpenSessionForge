# Laboratorio sintetico Xshell 8

Solo dati finti: host `*.example.invalid`, utente `lab-user`, chiavi di segreti sempre vuote.

Formato verificato su Xshell 8 (solo nomi di sezioni e chiavi): INI, UTF-16 LE con BOM `FF FE`, CRLF.
I valori sono inventati e il loro formato esatto non è verificato.

Rigenerare con `python tools/genera_lab_xshell.py`. Con `--troppo-grande` si crea anche
`casi-limite/troppo-grande.xsh` (oltre 1 MiB), escluso dal repo.

| File | Scopo |
|---|---|
| Sessions/Azienda/Linux/Produzione/host-a.xsh | R02, porta 22, profilo P |
| Sessions/Azienda/Linux/Produzione/host-b.xsh | R02, porta 2222 locale, profilo P |
| Sessions/Azienda/Windows/srv-rdp.xsh | R02 gateway: host RDP che eredita l'RD Gateway della cartella |
| Sessions/Azienda/Windows/srv-ssh.xsh | R02 gateway: host SSH nella stessa cartella, lo ignora |
| Sessions/Azienda/Rete/host-a.xsh | Omonimo in altra cartella: niente fusioni |
| casi-limite/campi-sconosciuti.xsh | Chiavi e sezioni ignote da conservare e segnalare |
| casi-limite/malformato.xsh | Sezione non chiusa e riga senza `=` |

## Profili di autenticazione (`Common/Credential`)

Xshell 8 salva i profili di autenticazione (AuthProfile) in `Documents\NetSarang Computer\8\Common\Credential`,
un file `<nome profilo>.xcrf` per profilo: UTF-16 LE con BOM, INI con `Version` prima di un'unica sezione
`[SECTION]` (USERNAME, METHOD = `Password` / `Public Key`, USERKEY = nome della chiave nel gestore di Xshell,
PASSWORD, più campi PKCS, GSSAPI e validità). Le sessioni li richiamano con `UseAuthProfile=1` e
`AuthProfile=<nome>`. Il laboratorio ha `P.xcrf` (password, con la password sintetica marcata
`SEGRETO-SINTETICO-P`, che l'import non deve mai portare fuori) e `Q.xcrf` (chiave `lab-chiave`).
