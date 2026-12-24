# Laboratorio sintetico Xshell 8

Solo dati finti: host `*.example.invalid`, utente `lab-user`, chiavi di segreti vuote o con valori marcati `SEGRETO-SINTETICO-*`.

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
| LoginPrompts/Azienda/Linux/lin-a, lin-b, lin-c | R10, Login Prompts uguali: `sudo -i` e risposta nascosta |
| LoginPrompts/Azienda/Linux/lin-senza | R10, Login Prompts spenti |
| LoginPrompts/Azienda/Linux/lin-vuota | R10, come lin-a ma con la risposta nascosta vuota: non va importata |
| LoginPrompts/Azienda/Linux/lin-visibile | R10, risposta visibile a una richiesta di password |
| LoginPrompts/Azienda/Linux/lin-salto | R10, segreto dopo un `ssh` verso un altro host |
| LoginPrompts/Azienda/Linux/lin-cieca | R10, risposta nascosta senza testo atteso |
| LoginPrompts/Azienda/Rete/sw-a, sw-b | R10, sequenza `enable` di un apparato |
| LoginPrompts/Azienda/Rete/srv-rdp | R10, sessione RDP: nessun passo |
| QuickCommands/Sessions | R07, sessioni che rimandano a un insieme: cartella uniforme, mista, rimando a un insieme sparito |
| QuickCommands/QuickButton Files | R07, insiemi `.qbl`, anche in sottocartella e vuoti |
| casi-limite/campi-sconosciuti.xsh | Chiavi e sezioni ignote da conservare e segnalare |
| casi-limite/malformato.xsh | Sezione non chiusa e riga senza `=` |

## Profili di autenticazione (`Common/Credential`)

Xshell 8 salva i profili di autenticazione (AuthProfile) in `Documents\NetSarang Computer\8\Common\Credential`,
un file `<nome profilo>.xcrf` per profilo: UTF-16 LE con BOM, INI con `Version` prima di un'unica sezione
`[SECTION]` (USERNAME, METHOD = `Password` / `Public Key`, USERKEY = nome della chiave nel gestore di Xshell,
PASSWORD, più campi PKCS, GSSAPI e validità). Le sessioni li richiamano con `UseAuthProfile=1` e
`AuthProfile=<nome>`. Il laboratorio ha `P.xcrf` (password, con la password sintetica marcata
`SEGRETO-SINTETICO-P`, che l'import non deve mai portare fuori) e `Q.xcrf` (chiave `lab-chiave`).

## Quick Commands (`QuickButton Files`)

I comandi stanno in `Documents\NetSarang Computer\8\Xshell\QuickButton Files`, anche in sottocartelle, in file
`.qbl`: stesso INI dei `.xsh`, con `[Info]` (Version, Count, Expanded) e `[QuickButton]` (`Button_N_Name`, `_Desc`, `_Type`,
`_Action`, `_Param`, `_Dest`, `_Icon`). Verificati nomi delle chiavi e codici osservati: `Type=1` con il testo in `Action`,
`Dest=0`. La sessione rimanda alla sottocartella in
`USERINTERFACE/QuickCommandSet` (`\nome`). In `Action` l'Invio finale è `\\n`, gli a capo di uno script sono `\r\n` e le altre
barre rovesciate sono semplici.
