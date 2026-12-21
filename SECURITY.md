# OpenSessionForge · Piano di sicurezza

Stato preliminare. Nessuna versione è stata sottoposta ad audit. Prima del rilascio definire versioni supportate, responsabili e canale privato di segnalazione. Evitare segreti e dati reali nelle issue pubbliche.

| Rischio | Controllo progettato | Verifica richiesta |
|---|---|---|
| File Xshell alterato | Importazione limitata, senza esecuzione di script, percorsi esterni o comandi | File malformati, troppo grandi o con percorsi fuori cartella vengono isolati |
| Destinazione sostituita | Controllo chiave host SSH e certificati RDP e gateway prima dell'invio di credenziali | Cambio inatteso interrompe la connessione |
| Profilo propagato per errore | Anteprima delle identità effettive e approvazione delle nuove associazioni host-credenziale | Spostamento di una cartella o modifica remota non invia segreti a nuovi host senza consenso |
| Dispositivo perso | Protezione delle chiavi locali tramite DPAPI, Android Keystore o Keychain, blocco per inattività e revoca sincronizzazione | Verificare blocco e revoca. Una revoca non cancella le copie offline già presenti |
| Server compromesso | Cifratura autenticata lato client con librerie consolidate e backup separati | Rifiutare dati alterati. Testare ripristino e rilevamento di revisioni precedenti rispetto allo stato locale |
| Export con credenziali sottratto | Archivio con cifratura autenticata. La chiave dell'archivio è protetta da password con derivazione robusta, da passkey o da entrambe. Avviso esplicito prima dell'export. Backup automatici sempre senza segreti | Senza password o passkey l'archivio non rivela segreti né nomi host. Un archivio alterato viene rifiutato. L'export senza credenziali non contiene valori sintetici marcati |
| Caricamento di un salvataggio ostile o vecchio | Stesse difese dell'importazione Xshell, anteprima delle differenze e backup prima della sostituzione | Un archivio vecchio ma autentico viene segnalato. Nessun segreto va a nuovi host senza conferma |
| Segreti nei log di sessione o nelle password importate da Xshell | Niente registrazione dell'input con eco disattivato, log con conservazione limitata e cifratura a riposo da valutare. Password Xshell decifrate solo in memoria e scritte nel vault | Valori sintetici marcati digitati a un prompt di password, o importati da Xshell, non compaiono nei log, nella history né su disco |
| Postazione lasciata incustodita | Password principale all'avvio e blocco per inattività, globale o per connessione. Al blocco si azzera il materiale segreto in memoria e si attende con ritardo crescente dopo tentativi errati | Dopo il tempo impostato il contenuto è nascosto e l'input rifiutato. Dopo lo sblocco nessun segreto è riutilizzabile senza nuova autenticazione. Avvio senza sblocco: nessun valore marcato è leggibile |
| Uso della postazione da parte di un collega | Modalità collega limitata a una finestra, con password temporanea, scadenza, permessi ridotti e log attivo. Uscita solo con la password principale | Dalla finestra affidata non si raggiungono altre sessioni, il vault, i menu né l'esportazione. Alla scadenza la finestra si blocca. La password temporanea non sblocca nient'altro |
| Esposizione accidentale | Escludere segreti da log, parametri CLI, diagnostica e archivio sincronizzato | Cercare valori sintetici marcati negli artefatti di prova |
| Dipendenza compromessa | Versioni bloccate, inventario software, verifica avvisi e firma dei pacchetti | Controllare ogni build distribuita e rifiutare aggiornamenti con firma errata |

## Condizioni prima dell'uso reale

Progettare e far revisionare gestione delle chiavi, recupero, associazione del nuovo dispositivo e protezione dai ripristini fraudolenti. Una copia locale appena installata può non riconoscere da sola un archivio vecchio ma autentico. Documentare il rischio residuo.

Per ogni difetto registrare impatto, sistemi coinvolti, correzione e prova di regressione. Richiedere revisione indipendente e nuova verifica dei rilievi critici o alti prima della migrazione. Un audit riguarda la versione esaminata e non garantisce assenza di vulnerabilità.
