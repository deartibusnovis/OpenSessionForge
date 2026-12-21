# OpenSessionForge · Requisiti e collaudo

Ogni prova parte nello stato «da eseguire». Registrare versione, sistema operativo, esito ed evidenza anonimizzata. Una prova superata su Windows lascia aperte le corrispondenti prove su Android e iOS.

## Requisiti per la migrazione

| ID | Funzione | Prova di accettazione |
|---|---|---|
| R01 | Importazione Xshell 8 in sola lettura | Classificare tutte le sessioni in importate, parziali o escluse. Indicare campo e motivo per ogni perdita. Ripetere senza duplicati e verificare che gli originali siano invariati. Consentire l'importazione dell'intera cartella Sessions, di una sottocartella o di un singolo file, con anteprima prima della scrittura. Le password salvate in Xshell vengono importate direttamente nel vault del profilo, dopo lo sblocco del vault: decifrate solo in memoria sul PC di origine, mai in chiaro su disco, log o sync. Resta disponibile l'opzione di non importarle. Verificare con file sintetici che nessun valore marcato compaia fuori dal vault. |
| R02 | Ereditarietà ricorsiva | Eseguire il caso a tre livelli sotto descritto per porta, profilo, timeout e gateway. |
| R03 | Profili di autenticazione | Verificare password, richiesta interattiva, chiave con passphrase, certificato e chiave seguita da MFA su server configurati per ciascun metodo. Interrompere se manca un fattore. |
| R04 | Vault interno e Dashlane | Selezionare il provider per profilo. Cambiare password nel provider e riconnettersi. Verificare annullamento, blocco e assenza di copie persistenti indesiderate. |
| R05 | SSH e apparati di rete | Provare host Linux e apparati rappresentativi con prompt, resize, sequenze di controllo, copia e incolla e disconnessione. |
| R06 | RDP diretto e tramite RD Gateway | Usare identità distinte per gateway e host. Verificare NLA, riconnessione e rifiuto di certificati non attendibili su entrambe le tratte. |
| R07 | Quick Commands e Highlight Sets | Confrontare su un campione Xshell 8 cartelle, ordine, testo inviato, espressioni regolari e colori. Evidenziare le incompatibilità. |
| R08 | Trasferimenti tipo Xftp | Verificare SFTP e SCP su file binari e nomi Unicode, integrità, interruzione e gestione delle sovrascritture. Precisare le ulteriori funzioni Xftp usate. |
| R09 | Sincronizzazione e uso offline | Modificare offline la stessa proprietà su due dispositivi. Conservare entrambe le varianti fino alla risoluzione. Verificare ripristino da backup su dispositivo nuovo. |
| R10 | Expect/Send all'accesso | Importare le sequenze attesa/invio di un campione Xshell 8 sintetico. Le righe nascoste vanno nel vault e mai in chiaro su disco, log o sync. Verificare ordine, timeout e interruzione se il prompt non arriva. |
| R11 | Finestre divise e schermo intero | Dividere una finestra in verticale e in orizzontale, anche annidando, fino ad almeno quattro sessioni SSH e RDP. Ridimensionare ogni divisore in modo indipendente, anche da tastiera, e ricentrarlo con doppio clic. In griglia scegliere se i divisori sono indipendenti per riga o per colonna. Ridimensionare, chiudere e riaprire anche i pannelli albero e proprietà. Ingrandire e ridurre il carattere della singola finestra con Ctrl e rotellina, o con il pinch su mobile, e tornare al 100%. Passare a griglia (tiled), a schermo intero per tutte o per la sola finestra attiva, poi tornare indietro senza perdere connessioni né cronologia. Verificare l'invio simultaneo dei Quick Commands alle sole finestre visibili. Su Android e iOS ogni finestra occupa lo schermo e si passa alla successiva con uno swipe orizzontale, con un indicatore di posizione e la finestra attiva che segue lo swipe. Verificare che lo swipe non entri in conflitto con lo scroll o la selezione nel terminale. |
| R12 | Salvataggio, esportazione e caricamento della configurazione | Esportare tutto, una cartella o sessioni selezionate, con albero, valori locali ed ereditati, profili, Quick Commands, Highlight Sets e impostazioni. L'export senza credenziali non contiene segreti: verificarlo cercando i valori sintetici marcati. L'export con credenziali è un archivio con cifratura autenticata, protetto da password, da passkey o da entrambe: senza sblocco non è leggibile e un file alterato viene rifiutato. Con la sola passkey avvisare che una passkey legata al dispositivo non apre l'archivio altrove e proporre una password di recupero. Verificare il supporto passkey per piattaforma. Caricare un salvataggio in modalità unione, con scelta sui conflitti e senza eliminazioni, o in sostituzione, preceduta da backup automatico della configurazione attuale. In entrambi i casi mostrare prima l'anteprima di aggiunte, modifiche, conflitti ed eliminazioni, senza creare duplicati grazie agli identificatori stabili. Verificare il ripristino su dispositivo nuovo e il backup automatico periodico, sempre senza credenziali. |
| R13 | Nomi, colori e gruppi di finestre | Assegnare e modificare nome, colore e gruppo di ogni finestra. Inviare comando o Quick Command alla finestra attiva, al suo gruppo, al suo colore, alle finestre il cui nome corrisponde a un filtro con caratteri jolly o a tutte. Mostrare prima dell'invio quali finestre ricevono. Escludere le sessioni RDP e quelle disconnesse. Conservare nomi, colori e gruppi nel layout salvato. |
| R14 | Log delle finestre e ricerca | Avviare e fermare il log di una singola finestra, anche automaticamente per sessione o cartella con ereditarietà, con nome file per host e data. Cercare nello scrollback, nella history dei comandi e nei log salvati, con evidenziazione e conteggio dei risultati. Non registrare ciò che viene digitato con eco disattivato, come password e risposte Expect/Send. Verificare con valori sintetici marcati che non finiscano nei log. Definire conservazione e cifratura dei log a riposo. |
| R15 | Password all'avvio e blocco per inattività | Opzione per richiedere la password principale all'avvio, con sblocco alternativo Windows Hello, impronta o Face ID. Senza sblocco l'app si può aprire a vault chiuso, ma nessuna password memorizzata è accessibile e ogni connessione chiede le credenziali a mano. Blocco per inattività globale e per singola connessione, con tempi a scelta tra 1, 5 e 15 minuti oppure mai. Il tempo per connessione si eredita lungo l'albero come le altre proprietà R02. Al blocco nascondere il contenuto e rifiutare l'input senza chiudere le connessioni, e cancellare dalla memoria i segreti sbloccati. Verificare anche il blocco insieme a quello di sistema e il limite ai tentativi errati. |

## Caso di prova per R02

Creare Azienda / Linux / Produzione con host A e B. Impostare porta 22 e profilo P su Azienda, porta 2222 su B. Cambiare su Azienda porta in 2200 e profilo in Q.

| Oggetto | Porta attesa | Profilo atteso |
|---|---|---|
| Linux e Produzione | 2200 | Q |
| A | 2200 | Q |
| B | 2222 locale | Q |

Ripristinare l'ereditarietà della porta su B e verificare 2200. Impostare un profilo locale su Produzione e verificare che prevalga su entrambi gli host. Prima di spostare la cartella mostrare tutte le variazioni di identità e destinazione. Annullando, nessun valore deve cambiare.

## Copertura da completare

Confrontare il [catalogo Xshell 8](https://www.netsarang.com/en/xshell-all-features/) con l'uso effettivo. Includere schede, pannelli, input simultaneo, logging, tunnel, jump host, proxy, tastiera, agent, seriale, Telnet e X11. Per gli script chiarire linguaggi e compatibilità richiesta. Tenerli disattivati durante la migrazione. Ogni lacuna resta aperta fino a verifica o esclusione concordata. La somiglianza grafica con Xshell è facoltativa.
