# Matrice delle funzioni per piattaforma (fase 0)

Righe da "Copertura da completare" in REQUIREMENTS.md, più le funzioni trovate nei file `.xsh`.
**Priorità = bozza** proposta.

Legenda priorità: M (must), S (should), C (could), X (esclusa per ora). Lacuna: da verificare finché non c'è un caso di test superato.

## Matrice

| Funzione | Chiavi .xsh | Win | Android | iOS | Lacuna | Caso di test |
|---|---|---|---|---|---|---|
| Albero cartelle ed ereditarietà | struttura cartelle | M | M | M | da verificare | R02 |
| Profili di autenticazione | CONNECTION:AUTHENTICATION (UseAuthProfile, AuthProfile) | M | M | M | da verificare | R02, R03 |
| Autenticazione a chiave | CONNECTION:AUTHENTICATION (UserKey, Passphrase) | M | M | M | da verificare | R03 |
| Expect/Send | CONNECTION:AUTHENTICATION (ExpectSend_*) | M | M | M | da verificare | R10 |
| Quick Commands | USERINTERFACE (QuickCommandSet), `QuickButton Files\*.qbl` | M | S | S | Windows dalla 0.1.59: testi e insieme per sessione. Non importati: script, icone, destinazioni diverse dalla scheda attiva | R07 |
| Highlight Sets | HIGHLIGHT (HighlightSet) | S | S | S | da verificare | R07 |
| Tastiera (keymap, Alt/Meta) | TERMINAL (KeyMap, UseLAltAsMeta...) | M | M | M | da verificare | R05 |
| Schede | — (globale) | M | S | S | da verificare | |
| Pannelli (split) | — (globale) | S | C | C | da verificare | |
| Input simultaneo | — (globale) | S | C | C | da verificare | |
| RDP | CONNECTION:RDP | M | S | S | da verificare | R06 |
| RD Gateway ereditato da cartella | nessuna (Xshell non lo salva) | M | S | S | da verificare | R02, R06 |
| Agent forwarding | CONNECTION:SSH (AgentForwarding) | S | C | C | da verificare | R03 |
| Tunnel (port forwarding) | CONNECTION:SSH (FwdReqCount) | S | C | C | da verificare | |
| X11 | CONNECTION:SSH (ForwardX11, Display) | M | C | C | da verificare | nuovo, vedi nota 2 |
| Trasferimenti (Zmodem, SFTP) | TRANSFER, CONNECTION:FTP | S | S | S | SFTP su Windows dalla 0.1.29, con rinomina ed eliminazione dalla 0.1.46; manca la ripresa; Zmodem da verificare | R08 |
| Logging | LOGGING | S | C | C | da verificare | |
| Keepalive / riconnessione | CONNECTION:KEEPALIVE, CONNECTION (AutoReconnect*) | S | S | S | da verificare | R02 timeout |
| Jump host | CONNECTION:PROXY (Proxy) | C | C | C | da verificare | nota 3 |
| Proxy | CONNECTION:PROXY | C | C | C | da verificare | |
| Script | CONNECTION:AUTHENTICATION (ScriptPath) | X | X | X | esclusa | disattivati in migrazione |
| Telnet | CONNECTION:TELNET | X | X | X | esclusa | |
| Seriale | CONNECTION:SERIAL | X | X | X | esclusa | |

## Note

1. **Expect/Send**: le righe `ExpectSend_Send_*` possono contenere segreti (vedi `ExpectSend_Hide_*`): l'importatore le tratta come credenziali e le sposta nel vault, mai in chiaro. Requisito R10.
2. **X11**: su Windows serve un server X locale (es. VcXsrv o Xming); su Android e iOS non esiste un server X di sistema, quindi resta C.
3. **Proxy/jump host**: il "gateway" di R02 è l'RD Gateway: si imposta sulla cartella dei server Windows e lo ereditano solo gli host RDP. Xshell 8 non ha una chiave per salvarlo, quindi va reinserito a mano dopo l'import.
