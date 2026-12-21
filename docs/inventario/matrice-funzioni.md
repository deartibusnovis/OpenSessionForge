# Matrice delle funzioni per piattaforma (fase 0)

Righe da "Copertura da completare" in REQUIREMENTS.md. Le **priorità sono vuote**: le decide il responsabile del progetto.
Colonna "Chiavi .xsh" = dove la funzione compare nei file di sessione Xshell 8 (verificato solo sui nomi, 2026-12-21). "—" = configurazione globale o non presente nel file di sessione.

Legenda priorità: M (must), S (should), C (could), X (esclusa). Lacuna: sì / no / da verificare.

| Funzione | Chiavi .xsh | Win prio | Win lacuna | Android prio | Android lacuna | iOS prio | iOS lacuna | Caso di test |
|---|---|---|---|---|---|---|---|---|
| Schede | — | | da verificare | | da verificare | | da verificare | |
| Pannelli (split) | — | | da verificare | | da verificare | | da verificare | |
| Input simultaneo | — | | da verificare | | da verificare | | da verificare | |
| Logging | LOGGING | | da verificare | | da verificare | | da verificare | |
| Tunnel (port forwarding) | CONNECTION:SSH (FwdReqCount) | | da verificare | | da verificare | | da verificare | |
| Jump host | CONNECTION:PROXY (Proxy) | | da verificare | | da verificare | | da verificare | R02 gateway |
| Proxy | CONNECTION:PROXY | | da verificare | | da verificare | | da verificare | |
| Tastiera (keymap, Alt/Meta) | TERMINAL (KeyMap, UseLAltAsMeta...) | | da verificare | | da verificare | | da verificare | |
| Agent SSH | CONNECTION:SSH (UseAuthAgent, AgentForwarding) | | da verificare | | da verificare | | da verificare | R03 |
| Seriale | CONNECTION:SERIAL | | da verificare | | da verificare | | da verificare | |
| Telnet | CONNECTION:TELNET | | da verificare | | da verificare | | da verificare | |
| X11 | CONNECTION:SSH (ForwardX11, Display) | | da verificare | | da verificare | | da verificare | |
| Script e Expect/Send | CONNECTION:AUTHENTICATION (ScriptPath, ExpectSend_*) | | da verificare | | da verificare | | da verificare | disattivati in migrazione |
| Quick Commands | USERINTERFACE (QuickCommandSet) | | da verificare | | da verificare | | da verificare | R07 |
| Highlight Sets | HIGHLIGHT (HighlightSet) | | da verificare | | da verificare | | da verificare | R07 |
| Profili di autenticazione | CONNECTION:AUTHENTICATION (UseAuthProfile, AuthProfile) | | da verificare | | da verificare | | da verificare | R02, R03 |
| RDP | CONNECTION:RDP | | da verificare | | da verificare | | da verificare | R06 |
| Trasferimenti (Zmodem, SFTP) | TRANSFER, CONNECTION:FTP | | da verificare | | da verificare | | da verificare | R08 |
| Keepalive / riconnessione | CONNECTION:KEEPALIVE, CONNECTION (AutoReconnect*) | | da verificare | | da verificare | | da verificare | R02 timeout |
