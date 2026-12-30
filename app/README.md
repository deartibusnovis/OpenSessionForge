# osf_app · guscio Flutter (spike fase 1, passo 2)

Interfaccia minima per validare Flutter + [flutter_rust_bridge](https://cjycode.com/flutter_rust_bridge/) 2.12
sopra il core Rust (`../core`). Importa in sola lettura il laboratorio sintetico, mostra l'albero con i
valori risolti e la loro origine, e permette di cambiare porta, profilo, timeout o gateway con anteprima
delle variazioni prima di applicarle.

- `rust/`: crate `osf_bridge`, API sottile in `src/api/albero.rs`; tutta la logica sta in `osf-core`.
- `lib/src/rust/`: codice Dart generato, non modificare a mano.
- `rust_builder/`: cargokit, compila il crate Rust dentro la build Flutter.

## Archivio locale

All'avvio l'app carica `%APPDATA%\OpenSessionForge\archivio.json` (su Linux `~/.config/opensessionforge/`).
Senza archivio, il pulsante al centro apre l'import; dopo si trova in File › Importa, con tre voci:

- **Sessioni**: propone l'ultima cartella importata, altrimenti la cartella Sessions di Xshell 8 nei Documenti,
  anche se spostati su OneDrive. L'icona della cartella apre il selettore di sistema. La lettura è in sola lettura,
  l'anteprima mostra sessioni importate, parziali ed escluse e si scrive solo dopo la conferma. Con un archivio già
  presente si sceglie tra «unisci» (predefinito: aggiunge solo le sessioni nuove, le altre restano come le hai
  modificate nell'app) e «sostituisci», che salva prima una copia in `copie/` accanto all'archivio.
- **Profili di autenticazione**: legge `Common\Credential`, mai le password.
- **Login Prompts**: i passi dopo il login (sotto).

Password, passphrase, PIN e righe inviate da Expect/Send non vengono salvati (restano le chiavi, con valore
vuoto). Le modifiche alle proprietà si salvano subito.

Sotto l'albero il riepilogo mostra i valori effettivi dell'elemento selezionato: nome, host, utente, protocollo,
porta, accesso e descrizione; per una cartella, il numero di sessioni e i valori impostati lì. Tasto destro per
copiare. Il pannello si nasconde da Visualizza › Pannelli › Dettagli.

Dalla 0.1.11 un clic modifica il valore sul posto: Invio salva, Esc annulla, e un valore non valido resta nel campo
con il motivo. «Annulla» vale come per le altre modifiche. I file di Xshell non cambiano.

- Nome, host, utente, porta e descrizione si scrivono; il protocollo si sceglie tra SSH, RDP e SFTP; accesso apre la scelta
  del profilo. Di una cartella si cambia il nome; le sue proprietà si aprono nella finestra con la propagazione.
- Porta e utente ereditati cambiano solo per quella sessione. La freccia accanto al campo, o il tasto destro, torna al
  valore ereditato o a quello di Xshell; per porta e utente basta anche svuotare il campo.
- Dalla 0.1.19 un pallino segna host, utente e descrizione modificati a mano. Gli stessi dati stanno in cima alle
  proprietà con la loro origine (da Xshell, dal profilo, modificato a mano), il valore sostituito e il pulsante per
  ripristinarlo. La porta mostra «locale» nella sua riga: può essere propria anche perché importata così.
- Cambiando protocollo, la porta standard diventa quella del protocollo nuovo; una porta scelta resta. Se la sessione ha
  passi dopo il login o un gateway propri, che il protocollo nuovo non ammette, l'app chiede di toglierli prima.
- L'utente scritto nella sessione vince su quello del profilo. La password salvata per il profilo allora non si usa: la
  sessione ha la sua. La passphrase della chiave resta quella del profilo.
- Host, porta o protocollo nuovi richiedono una conferma prima di inviare una password del vault. Una scheda già aperta
  resta collegata a dov'era e usa i valori nuovi alla riconnessione; un protocollo nuovo vale da una scheda nuova.
- Una sessione rinominata o spostata si riconosce anche reimportando da Xshell con «unisci».
- Con host, utente o descrizione cambiati l'archivio passa alla versione 3, che la 0.1.10 non legge. La copia
  precedente è `archivio.v1.json` o `archivio.v2.json`.

La versione dell'app è nel titolo della finestra e in Aiuto › Informazioni, raggiungibile anche a schermo intero.

## Creare, spostare, archiviare ed eliminare

Tasto destro su una sessione: nuova sessione nella stessa cartella, duplica, rinomina, sposta, archivia, elimina. Su una
cartella: nuova sessione, nuova cartella, rinomina, archivia, elimina. Nello spazio vuoto sotto l'elenco: nuova cartella e Cestino. In File ci
sono «Nuova sessione», «Nuova cartella» e «Cestino». «Annulla» vale anche per queste operazioni, tranne lo svuotamento.

- Una sessione sta sempre in una cartella. La porta proposta è quella della cartella, ma mai la porta standard di un altro
  protocollo: la 22 di una cartella non finisce su una sessione RDP. Vale anche spostando.
- «Duplica» copia tutto tranne i segreti: password e risposte salvate appartengono all'originale.
- «Sposta in» vale per le sessioni e mostra prima quali valori ereditati cambiano.
- Dalla 0.1.53 una sessione si sposta anche trascinandola con il mouse su una cartella, o su una sessione di quella
  cartella. Se un valore ereditato cambia si apre la stessa finestra di «Sposta in», altrimenti si sposta subito con
  «Annulla» per qualche secondo. L'ordine dentro la cartella resta alfabetico. Cartelle e più sessioni insieme non si
  trascinano.
- «Archivia» (dalla 0.1.47) toglie dall'elenco ciò che non serve ora ma si vuole tenere, con tutto il contenuto se è una
  cartella. Non chiede conferma: «Annulla» resta per qualche secondo. Le password restano nel vault e una scheda aperta
  resta collegata. Un profilo usato da una voce archiviata non si elimina.
- Schede › Archivio elenca le voci archiviate, con ricerca anche tra le sessioni di una cartella. «Ripristina» riporta
  nella cartella d'origine, anche se ha cambiato nome, e la ricrea se manca. «Elimina» sposta nel Cestino.
- «Elimina» manda nel Cestino, con tutto il contenuto se è una cartella. «Ripristina» riporta al posto di prima, ricreando
  le cartelle che mancano; se il nome è stato ripreso aggiunge «(2)». Una scheda aperta resta collegata.
- «Svuota» cancella per sempre, con le password e le risposte del vault che erano solo di quelle sessioni. Con il vault
  chiuso chiede di aprirlo, altrimenti non svuota. Restano le copie dell'archivio fatte prima, che non hanno segreti.
- Reimportando con «unisci», le sessioni archiviate o eliminate si elencano a parte e tornano solo se spuntate:
  dall'archivio o dal Cestino com'erano nell'app, altrimenti come in Xshell. Con «sostituisci» tornano tutte quelle che la cartella contiene.
- Con qualcosa nel Cestino, o dopo averlo svuotato di sessioni importate, l'archivio passa alla versione 9, che le app
  precedenti non leggono. Con una voce archiviata passa alla 11.
- «Esporta per Dashlane» lascia fuori le sessioni archiviate e quelle nel Cestino.

### Disattivare un host (0.1.55)

«Disattiva host», dal tasto destro su una sessione o una cartella, la lascia nell'elenco in grigio e ne impedisce ogni
collegamento: doppio clic, menu, Recenti, SFTP, «Apri tutti gli hosts», riapertura dell'ultima disposizione e agenti AI.

- È la proprietà ereditabile `stato` (R02), quindi vale per tutto il contenuto di una cartella. «Attiva host» su una sola
  sessione fa eccezione; disattivando di nuovo la cartella le eccezioni si tolgono. Riattivando la cartella, gli host
  disattivati uno per uno restano disattivati.
- Una scheda già aperta resta collegata, ma non si riconnette e non si duplica. Il controllo si ripete subito prima di ogni
  collegamento (`SessioneDisattivata` in `lib/vault.dart`).
- «Annulla» vale come per le altre modifiche. Con almeno uno stato impostato l'archivio passa alla versione 12, che le app
  precedenti non leggono.

## Aprire le sessioni

Doppio clic su una sessione dell'albero (o il pulsante ▶) apre una scheda SSH, RDP o SFTP. Al primo collegamento
l'app mostra l'impronta della chiave host (SSH) o del certificato (RDP) e chiede di fidarsi; l'impronta si
salva in `known_hosts.json` accanto all'archivio e le volte dopo viene verificata senza chiedere.
Password e passphrase si chiedono alla connessione, oppure arrivano dal vault (sotto). Per RDP un
utente nella forma `DOMINIO\utente` viene diviso in dominio e utente; NLA è attivo di default.

Un clic su un nodo dell'albero ne mostra subito le proprietà; un clic su una scheda aperta mostra quelle
della sessione di quella scheda. La sezione «Recenti» in cima all'albero tiene le ultime 10 sessioni
aperte (solo il percorso nell'albero, nessun segreto, in `ui.json`): doppio clic o ▶ per riaprirle.
La X accanto al titolo la svuota, con «Annulla» per qualche secondo (0.1.38).

Dalla 0.1.55:

- Un clic su un host, nell'albero o in Recenti, porta alla sua scheda aperta, anche in un'altra area. La scheda e, dalla
  0.1.60, il bordo della sua sessione lampeggiano tre volte; la scheda resta evidenziata poco più di un secondo; con le animazioni di sistema spente è solo evidenziata. Con più schede
  dello stesso host ogni clic passa alla successiva. Il doppio clic apre sempre una scheda nuova.
- «Apri tutti gli hosts (N)», dal tasto destro su una cartella, apre in sequenza gli host che contiene, sottocartelle
  comprese, tranne quelli disattivati e quelli che hanno già una scheda. La prima prende il posto davanti, le altre si aprono
  dietro; ognuna aspetta che la precedente abbia finito l'accesso, domande comprese. «Ferma», nella barra in basso,
  interrompe la sequenza e lascia le schede già aperte. Sopra i 10 host chiede conferma.

## File con SFTP (0.1.29)

Una scheda SFTP ha due pannelli: il PC a sinistra, il server a destra (uno sopra l'altro se il riquadro è stretto). Si apre
in tre modi:

- da una scheda SSH, con «Apri SFTP» nel tasto destro o in Schede › Connessione: usa la connessione già autenticata. Se
  il server non accetta un altro canale si passa all'accesso normale; se SFTP è spento lo dice e si ferma;
- da una sessione SSH dell'albero, tasto destro › «Apri SFTP»: una connessione sua;
- da una sessione di tipo SFTP, che si ottiene cambiando Protocollo nel riepilogo. L'archivio passa alla versione 8, che le
  app precedenti non leggono, e torna alla 7 o meno quando di sessioni SFTP non ce ne sono più.

Profili, chiavi, impronte dell'host e password del vault sono quelli di SSH: per il vault è la stessa destinazione.

- Doppio clic o Invio apre una cartella, Backspace risale, F5 rilegge, Ctrl e Maiusc estendono la selezione, Ctrl+A prende
  tutto. Il percorso si può scrivere; sul PC, vuoto mostra i dischi.
- Prima si prepara l'elenco completo, senza scrivere nulla. Per ogni file già presente si sceglie se sovrascrivere, saltare
  o copiare con un altro nome; si parte da «Salta».
- Ogni file arriva come `.osf-….parte` accanto alla destinazione e ne prende il posto solo quando è completo. Annullando il
  provvisorio si toglie; se cade la connessione può restare sul server e si può cancellare.
- Sovrascrivendo sul server restano proprietario e permessi. Se il proprietario non si può mantenere, il file non si tocca e
  finisce tra quelli non copiati, con il motivo.
- I nomi arrivati dal server che Windows non ammette si adattano, e nessun nome può uscire dalla cartella scelta. Dentro una
  cartella copiata i collegamenti a cartelle e i file speciali si saltano, e l'esito li elenca.
- A scheda bloccata non parte nulla di nuovo; una copia già avviata finisce. Chiudere la scheda durante una copia chiede
  conferma.

Dalla 0.1.46 il tasto destro sui file del server ha Rinomina (F2), Copia (Ctrl+C), Incolla (Ctrl+V) ed Elimina (Canc). Sul
PC ci sono solo Copia e Incolla.

- Incolla copia nella cartella aperta nel pannello, con le stesse regole sui file già presenti. Dal server al server i byte
  passano dal PC, perché SFTP non copia da solo. Nella stessa cartella la copia si chiama «nota (2).txt»; permessi e
  accessi di file e cartelle copiati non si allargano.
- Rinomina non sostituisce e non sposta: un nome già preso o con una «/» resta nella finestra, con il motivo.
- Elimina elenca prima tutto il contenuto e lo dice nella conferma, dove Invio vale «Annulla». Si toglie solo ciò che era in
  elenco: una cartella in cui nel frattempo è arrivato altro resta. I collegamenti non si seguono. Non c'è un cestino.

Una copia o un'eliminazione alla volta per scheda. Non ancora: nuova cartella, trascinamento, ripresa, SCP. Il motore è
in `ssh/src/sftp.rs`, la scheda in `app/lib/sftp.dart`.

## Profili di autenticazione

Il pulsante con il badge nella barra in alto apre i profili: nome, utente (per RDP anche
`DOMINIO\utente`), metodo (password, chiave, agente SSH, chiave da Dashlane, interattiva) e file della chiave privata. Nessun segreto:
password e passphrase stanno nel vault o si chiedono alla connessione. Un profilo si assegna con la proprietà «profilo» di
una cartella o sessione e si eredita lungo l'albero (R02); modificandola, i profili esistenti compaiono
come suggerimenti. Alla connessione il dialogo arriva con utente, metodo e chiave del profilo. L'import
legge anche i profili di Xshell (`Common\Credential\*.xcrf`, cercata sopra la cartella Sessions): utente e
metodo, mai la password; anche «Importa da Xshell» nella finestra dei profili, senza toccare quelli già
compilati nell'app. Le chiavi di Xshell stanno nel suo gestore in formato proprio: vanno esportate in
formato OpenSSH e indicate nel profilo. I nomi usati dalle sessioni ma assenti in Xshell compaiono come
profili da completare, e l'elenco dice cosa manca. Un clic su «n sessioni» elenca chi usa il profilo, con la
cartella e la provenienza (impostato lì o ereditato); un clic su una riga la seleziona nell'albero. Alcune versioni di Xshell salvano il nome utente in forma cifrata: l'import
lo riconoscе dalla struttura, non lo decifra e lascia il profilo da compilare, così nel campo utente
non compare mai una stringa cifrata (vale anche per i profili già importati da una versione precedente). Rinominare
un profilo aggiorna l'albero; un profilo in uso non si elimina. File: `profili.json` accanto all'archivio,
che rifiuta campi sconosciuti (una password aggiunta a mano rende il file non valido).

### Chiavi dall'agente SSH (0.1.37)

Con il metodo «Agente SSH» la chiave privata resta nell'agente: l'app legge l'elenco delle chiavi e chiede una firma a ogni
connessione, SSH o SFTP. In RDP non si usa.

- Su Windows si interrogano l'agente di OpenSSH (servizio «OpenSSH Authentication Agent», di serie disattivato) e Pageant,
  anche insieme. `SSH_AUTH_SOCK` conta solo se indica una named pipe. Su Linux conta solo `SSH_AUTH_SOCK`.
- Il profilo ricorda l'impronta di una chiave sola, nessun percorso e nessun segreto. Si prova soltanto quella: le altre chiavi
  dell'agente non arrivano al server, che spesso chiude dopo pochi tentativi.
- Agente spento, chiave non caricata o firma rifiutata: l'app lo dice e apre la finestra di accesso, senza ripiegare sulla password.
- Se il server chiede altro dopo la chiave (OTP), la domanda compare come con una chiave su file.
- L'elenco si aspetta per 15 secondi per agente, la firma per 60: l'agente può chiedere conferma o un PIN.
- L'agente non viene inoltrato ai server. I certificati OpenSSH caricati nell'agente non si vedono.
- Al primo profilo con l'agente `profili.json` passa alla versione 3, che le versioni precedenti alla 0.1.37 non leggono.
- `tool/prova_terminale.sh` lo prova con un agente vero su Linux. In CI su Windows `ssh/tests/agente.rs` prova l'agente di
  OpenSSH e Pageant contro un server nel processo.

## Vault (0.1.6)

- La casella «Ricorda nel vault» salva password o passphrase solo se la connessione riesce. Al primo uso si crea
  la password principale (almeno 12 caratteri). Il file è `vault.osf`, accanto all'archivio.
- Il segreto appartiene al profilo, o alla sessione se non ne ha uno. Si può ricordare solo se utente, metodo e
  chiave sono quelli del profilo; altrimenti serve «Salva nel profilo».
- Salvando una password si sceglie se approvare anche gli altri host del profilo. Un host o una porta non approvati
  richiedono una conferma prima dell'invio.
- Con il vault bloccato la password principale viene chiesta alla prima connessione che ha bisogno di un segreto;
  «Digita a mano» lo salta. Un segreto rifiutato dal server si ridigita e sostituisce quello salvato.
- Il lucchetto nella barra blocca e sblocca. Su Windows il vault si blocca anche con la sessione (Win+L). Le
  connessioni aperte restano. In Strumenti › Vault: elenco di segreti e collegamenti, e cambio della password
  principale.
- «Chiudi il vault» dopo l'ultimo uso (0.1.27), in Opzioni › Blocco e sicurezza: dopo 1, 5 o 15 minuti senza letture o modifiche il vault si
  chiude, anche mentre si usa la tastiera. App e sessioni restano aperte; finché girano i passi dopo il login il tempo
  non scorre, perché leggono le risposte al loro turno. Di serie è spento.
- «Tieni chiuso il vault all'avvio» (0.1.72), nella stessa pagina: vedi [sotto](#vault-aperto-allavvio-0172).
- I segreti salvati li legge solo Rust al momento della connessione. Quelli digitati passano dal campo di testo.
- Dopo tre password principali errate l'attesa raddoppia, da 2 a 60 secondi. Il conteggio riparte riavviando l'app.
- Il blocco per inattività è descritto [più sotto](#blocco-di-sessione-e-app-0118). Windows Hello qui sotto.

### Vault aperto all'avvio (0.1.72)

- Di serie il vault parte chiuso. Togliendo la spunta in Opzioni › Blocco e sicurezza, e scrivendo la password principale,
  dal prossimo avvio si apre da solo.
- La copia cifrata della chiave sta in `vault-avvio.json`, accanto al vault. La apre un valore casuale custodito da DPAPI su
  Windows e dal portachiavi del desktop (Secret Service: GNOME, KDE) su Linux (`rust/src/custode.rs`). Su un altro PC, o con
  un altro utente, il file non apre nulla e la scelta si spegne. Non entra nella sincronizzazione né nelle copie fatte
  prima di un aggiornamento.
- Lucchetto, chiusura a tempo e blocco dell'app buttano la copia: il prossimo avvio chiede la password principale, che la
  ricrea. Win+L invece chiude il vault ma non la butta: per rientrare serve già l'accesso a Windows.
- Su Linux con l'accesso automatico il portachiavi parte bloccato: il desktop chiede la sua password.
- Windows Hello non cambia: dopo un'apertura da solo serve ancora una volta la password principale per prepararlo.
- Le prove dell'interfaccia usano un portachiavi finto. Quello vero: `cargo test` su Windows, `tool/prova_portachiavi.sh` su Linux.

### Windows Hello (0.1.30)

- «Poi riapri con Windows Hello», nella finestra della password principale, compare se Hello è configurato. La scelta si
  ricorda; di serie è spenta. Dopo la password Hello chiede una conferma (due la prima volta in assoluto, quando crea la
  chiave) e da lì riapre il vault fino alla chiusura dell'app. A ogni avvio serve di nuovo la password principale.
- Hello firma un valore casuale con una chiave dell'utente di Windows, nel TPM se c'è. Dalla firma si ricava la chiave che
  cifra quella del vault, tenuta solo in memoria. Senza la firma non c'è niente da aggirare; il formato di `vault.osf` non cambia.
- Vale come la password principale anche sui blocchi. Annullando, o con il PIN azzerato, resta la password.
- La chiave di Windows (`OpenSessionForge-vault`) è una per utente e resta anche togliendo l'app: da sola non apre nulla.
- Limite: un programma dello stesso utente può far comparire una richiesta di Hello con la stessa chiave. Per usarla dovrebbe
  anche leggere la memoria dell'app.
- Le prove automatiche usano una firma finta, che esiste solo nelle build di debug. Hello vero si prova a mano;
  `tools/prova-hello.ps1` controlla se un PC è adatto.
- Dopo il primo segreto salvato su un profilo, `profili.json` passa alla versione 2, che la 0.1.5 non legge.

## Password da Dashlane (0.1.28)

Una password può restare in Dashlane: il vault conserva solo il collegamento alla voce, cifrato, e l'app rilegge la
password a ogni connessione. Serve `dcli`, la CLI di Dashlane: installazione, regole e limiti sono in
[esterni/README.md](../esterni/README.md).

- Si collega dalla finestra di connessione («Leggi la password da Dashlane...») o dalla nuvola nell'elenco dei profili.
  Si cerca per titolo, URL o utente. Il collegamento sostituisce la password salvata nel vault, se c'è.
- Il vault deve essere aperto e l'host approvato, come per le altre password. Se il vault si chiude mentre Dashlane
  risponde, la connessione si ferma.
- Se `dcli` manca, Dashlane è bloccato o il server rifiuta la password, si apre la finestra con il motivo: si scrive la
  password a mano per quella volta, oppure «Aggiorna da Dashlane e riprova».
- Per scollegare: Strumenti › Vault › «Segreti e collegamenti», oppure una password nuova con «Ricorda nel vault». Il
  cestino toglie collegamento e host approvati, e la passphrase della chiave se il profilo ne ha una nel vault. La voce
  in Dashlane resta.
- Riepilogo e Proprietà mostrano da dove arriva la password (0.1.32). Guardarlo non conta come uso del vault, quindi non
  ne rimanda la chiusura; a vault chiuso l'origine non si può sapere.
- `dashlane.txt`, accanto all'archivio, contiene il percorso di `dcli` scelto a mano.
- Con un collegamento il vault è in versione 2, che la 0.1.27 non apre. Senza collegamenti torna alla 1.

### Chiave SSH da Dashlane (0.1.51)

Con il metodo «Chiave da Dashlane» la chiave privata sta in una nota sicura. OSF la legge a ogni connessione, SSH o SFTP, e
la usa solo in memoria: non la scrive su disco e non la passa all'interfaccia. In RDP non si usa.

- Preparazione: in Dashlane creare una nota sicura con tutto il testo del file della chiave, comprese le righe BEGIN ed END.
  Nel profilo scegliere il metodo e poi la nota; «Aggiorna» scarica quelle appena create.
- L'elenco mostra solo le note che contengono una chiave privata, e solo il titolo. `profili.json` ricorda identificativo e
  titolo della nota, in chiaro come il percorso di un file.
- Il vault di OSF deve essere aperto, come per le password da Dashlane. Se si chiude mentre Dashlane risponde, la connessione
  si ferma.
- Se la chiave ha una passphrase l'app la chiede, e «Ricorda la passphrase nel vault» la salva per il profilo.
- Dashlane bloccato, nota tolta o chiave rifiutata: si apre la finestra di accesso con il motivo e «Aggiorna da Dashlane e
  riprova». Non si ripiega su un altro metodo.
- Finché il file della chiave resta sul PC, Dashlane ne contiene solo una copia in più. Prima di togliere il file controllare
  chi altro lo usa: altri profili, Ansible, git.
- Al primo profilo di questo tipo `profili.json` passa alla versione 4, che le versioni precedenti alla 0.1.51 non leggono.
- `tool/prova_terminale.sh` lo prova contro un sshd vero, con una finta `dcli` e una chiave cifrata generata al momento.

### Installa dcli (0.1.33)

Strumenti › Vault › Dashlane mostra il `dcli` in uso, la versione e lo stato. Su Windows a 64 bit lo installa o lo aggiorna.

- Il download parte solo con un clic. Finisce in `%LOCALAPPDATA%\OpenSessionForge\strumenti\dcli.exe`, fuori dai dati che
  l'aggiornamento dell'app copia. I controlli sono in [esterni/README.md](../esterni/README.md#installazione).
- Installandolo si toglie `dashlane.txt`, quindi vale il nuovo. L'accesso e i collegamenti non dipendono dal percorso.
- Ordine di ricerca: scelto a mano, installato dall'app, `PATH`.
- All'avvio e una volta al giorno l'app chiede a GitHub l'ultima versione, solo se `dcli` l'ha installato lei e se gli
  avvisi di versione sono accesi.
- Se l'antivirus trattiene il file l'app lo dice e non insiste: resta «Scegli dcli...».

### Esporta per Dashlane (0.1.32)

`dcli` non scrive in Dashlane: Strumenti › Vault › Esporta per Dashlane crea un CSV da importare dal
[sito di Dashlane](https://support.dashlane.com/hc/en-us/articles/33050358427666-Import-your-data-to-Dashlane-with-a-CSV-file).

- Si scelgono le voci una per una e si scrive la password principale, anche a vault aperto o con Windows Hello.
- Si esportano le password di profili e sessioni, con utente e host. Restano fuori passphrase, risposte dei passi,
  password già in Dashlane e voci non più in uso.
- Con un solo host approvato il suo nome va nell'URL. Tutti gli host sono nella nota, la raccolta è «OpenSessionForge».
- Il file è in chiaro. Il suo percorso resta in `esportazioni.txt`, accanto all'archivio, finché il file esiste: «Segreti
  salvati» propone di eliminarlo. L'eliminazione è normale: su un SSD il contenuto può restare recuperabile.
- Il vault non cambia. Dopo l'importazione la password si collega con la nuvola, e la copia locale sparisce.

## Passi dopo il login (0.1.8)

Una cartella o una sessione SSH può avere una lista di passi «attendi / invia», eseguita appena si apre la shell.
Si imposta nelle proprietà, voce «passi dopo il login»; la lista propria sostituisce per intero quella ereditata.

- «Attendi» è un testo letterale, da trovare sulla riga del cursore. Vuoto: il passo parte quando l'output è fermo.
- Un passo invia un testo, una risposta segreta propria o la password del profilo. Le risposte segrete vanno nel
  vault e valgono solo per gli host approvati; il testo resta in chiaro nell'archivio, e l'editor avvisa se il
  testo atteso sembra una richiesta di password.
- Le risposte mancanti si chiedono prima di connettersi, per quella sola volta o con «Ricorda nel vault».
- «Chiedi conferma prima di inviare» ferma la sequenza sul prompt finché premi Invio. Si accende da sola se il segreto
  segue un `ssh` o un `telnet`.
- La striscia sopra il terminale dice a che punto è la sequenza. «Ferma», un tasto, un prompt che non arriva in tempo
  o una risposta mancante la fermano, e la sessione resta aperta.
- Tasto destro sulla scheda: «Riesegui i passi dopo il login». Tasto destro sulla sessione: «Connetti senza eseguire i passi».
- File › Importa › Login Prompts legge l'ultima cartella Sessions importata, dopo l'import delle sessioni.
  Propone di mettere le liste uguali sulla cartella; le risposte nascoste restano da compilare.
  Una sessione con una risposta segreta vuota in Xshell resta senza passi, con una nota nell'anteprima.
- Togliere un passo non toglie la sua risposta dal vault, così «Annulla» la ritrova: si elimina da Strumenti › Vault.
- Con almeno una lista l'archivio passa alla versione 2, che la 0.1.7 non legge. La copia precedente è `archivio.v1.json`.
- Reimportare le sessioni con «unisci» conserva i passi; con «sostituisci» si perdono, ma resta la copia.

## Riquadri, griglia e schermo intero (0.1.13)

Tutto sta in Visualizza › Disposizione e Visualizza › Schermo intero (R11). Ogni riquadro mostra una sessione e si può
dividere ancora; la barra delle schede resta unica, e quelle visibili hanno il bordo blu.

- «Dividi a destra» (Ctrl+Maiusc+E) e «Dividi sotto» (Ctrl+Maiusc+O) aprono un riquadro vuoto: si sceglie una scheda
  già aperta o si fa doppio clic nell'albero. Anche con il tasto destro su una scheda («Affianca a destra»,
  «Affianca sotto») o trascinandola sul bordo di un riquadro; al centro ne prende il posto.
- «Griglia» (Ctrl+Maiusc+G) dispone tutte le schede aperte; «Riquadro singolo» torna alla vista normale. Dalla 0.1.63:
  - un riquadro non scende sotto 46 colonne × 11 righe, misurate sul carattere scelto per i terminali (non sullo zoom della
    singola scheda); si cambia in Opzioni › Schede. RDP e SFTP usano gli stessi pixel. Se non ci stanno, la griglia scorre;
  - le schede nuove entrano in fondo, anche quelle aperte da un agente, che non spostano vista e tastiera; quella di un
    gruppo accoglie solo le schede del gruppo. Chiudendone una le righe si ricompattano. Dividere un riquadro o spostarlo
    su un bordo ferma l'aggiunta automatica, non lo scorrimento; scambiarne due no;
  - la rotella sopra una sessione è della sessione; Maiusc+rotella, o la rotella sulle barre del titolo, scorre la griglia;
  - un clic sull'host nell'elenco, o sulla linguetta, scorre fino al suo riquadro.
- Un riquadro si sposta trascinandone la barra del titolo, con gli stessi punti di rilascio di una scheda: al centro di un
  altro riquadro i due si scambiano, su un bordo lo divide (0.1.24).
- Il divisore si trascina; il doppio clic riporta a metà i due vicini, Ctrl+Maiusc+Alt+frecce lo sposta da tastiera.
- Il riquadro attivo ha il bordo blu e riceve la tastiera. Si cambia con un clic o con Ctrl+Maiusc+frecce; un clic su una
  scheda che non si vede la mette lì.
- La X nella barra del titolo chiude la sessione come quella sulla scheda, conferme comprese (0.1.35).
- Chiusa una sessione, il vicino ne prende lo spazio. Il «−» nasconde il riquadro e lascia aperta la scheda: un clic
  sulla linguetta, o sull'host nell'elenco, lo riporta dov'era con le stesse misure (0.1.60). Se intanto si è rifatta la
  griglia rientra in fondo; «Riquadro singolo» dimentica i posti. Cambiare
  disposizione non tocca le connessioni; il server SSH riceve la misura nuova quando ci si ferma.
- Schermo intero: tutta l'app (Ctrl+Maiusc+F11 o l'icona in alto a destra, nasconde i pannelli laterali) o la sola sessione attiva
  (Ctrl+Maiusc+Invio, o il pulsante nell'intestazione). Si esce con la stessa scorciatoia, che funziona anche dentro
  RDP, o portando il mouse sul bordo in alto.
- Le schede si riordinano trascinandole, anche da una riga all'altra. «Blocca schede» tiene fermi schede e riquadri.
- L'ultima disposizione con almeno due sessioni si salva in `ui.json` (percorsi e proporzioni, nessun segreto).
  «Riapri ultima disposizione» la ricostruisce, usa le schede già aperte e collega le altre; l'avvio non apre nulla da solo.

Limite: di R11 manca la scelta fra divisori della griglia indipendenti per riga o per colonna (oggi per riga).

## Risoluzione del desktop RDP (0.1.23)

- Il desktop si apre con i pixel del suo riquadro e li segue a sessione aperta, 0,3 secondi dopo che ci si ferma
  (canale Display Control, MS-RDPEDISP). La larghezza è sempre pari; ogni lato sta fra 200 e 8192 pixel.
- Con la risoluzione giusta ogni pixel remoto ne occupa uno dello schermo, quindi il testo è nitido.
- La scala dello schermo locale arriva al server alla connessione e a ogni cambio; xrdp la ignora.
- Una scheda nascosta o una finestra ridotta a icona conserva la risoluzione.
- Durante un video la richiesta aspetta la fine della registrazione. Un video avviato mentre il cambio è ancora in
  corso può interrompersi per la risoluzione cambiata: basta riavviarlo.
- Un server senza Display Control, o con il ridimensionamento spento, tiene la risoluzione iniziale e l'immagine si
  scala.

## Colori e gruppi (0.1.15)

Colore e gruppo (R13) sono proprietà ereditabili come le altre (R02): si impostano con il tasto destro su una cartella o
una sessione, o dal pannello proprietà, con anteprima, portata e «Annulla». Le schede aperte si aggiornano subito.

- Il colore, uno di otto, si vede sulla scheda, con un punto nell'albero e sul bordo del riquadro, anche a schermo intero.
- Le schede dello stesso gruppo restano vicine nella barra, dietro un'etichetta con il nome. Un clic nasconde
  linguette e riquadri del gruppo e gli altri ne prendono lo spazio; il successivo rimette tutto dov'era, con le stesse
  misure (0.1.60). Le sessioni restano collegate. I tasti per cambiare scheda saltano un gruppo nascosto; il clic su un
  suo host nell'elenco lo riapre. Con tutti i gruppi nascosti restano solo le etichette. Con il tasto destro: «Griglia del gruppo»,
  «Blocca gruppo» e «Chiudi il gruppo».
- «Gruppo», dal tasto destro su una scheda, apre accanto al menu i gruppi esistenti con la spunta su quello attuale, «Nuovo
  gruppo...» e, se la scheda è in un gruppo, le stesse azioni dell'etichetta (0.1.55).
- «Ordinamento», nello stesso menu, riordina una volta le schede dell'area che si vede: «Alfabetico» (i numeri contano come
  numeri, `web-2` prima di `web-10`) o «Recente» (dall'ultima usata). La freccia dice il verso; scegliendo un ordine che c'è
  già lo si inverte. I gruppi restano uniti e le schede nuove vanno in fondo (0.1.55).
- Il tasto destro su una scheda cambia nome («Rinomina...») e colore di quella sola scheda; «Come la sessione» torna
  all'ereditato. La sessione nell'albero non cambia.
- Il gruppo scelto da una scheda si salva invece sulla sua sessione, con «Annulla»: torna quando la si riapre, dai Recenti o
  dall'elenco, e dopo un riavvio. «Come la cartella» lo toglie dalla sessione (0.1.61). Le schede messe in un gruppo con una
  versione precedente lo tengono finché restano nella disposizione salvata.
- «Colore» ha una freccia a destra che apre i colori accanto al menu, con la spunta su quello scelto (0.1.21). Una scheda
  duplicata tiene nome e colore dati alla scheda di partenza.
- «Riapri ultima disposizione» riporta anche nome, colore e gruppo dati alle singole schede (`ultimiAspetti` in `ui.json`).
- Con almeno un colore o un gruppo nell'albero l'archivio passa alla versione 5, che le app precedenti non leggono. La copia
  di prima resta accanto, con il numero della sua versione (per esempio `archivio.v3.json`).

## Aree di lavoro (0.1.16)

Un'area di lavoro (R13) raccoglie schede, riquadri e gruppi, per esempio Casa e Lavoro. Finché non se ne crea una il
selettore non compare e tutto resta com'era. Eliminandole fino a una sola, quella resta in vista anche vuota (0.1.26); il
suo tasto destro può nascondere il selettore.

- Visualizza › Area di lavoro crea, rinomina ed elimina. Il selettore sopra le schede cambia area; il tasto destro su
  un'area la blocca con una password, la rinomina o la elimina. «Elimina» (0.1.60) ha due voci: «Lascia schede aperte», che
  le passa alla prima area che resta, e «Chiudi anche le schede», che chiede conferma se qualcuna è collegata.
- «Chiudi tutte le schede» (0.1.67), sul tasto destro di un'area, la svuota anche se se ne sta guardando un'altra. L'area
  e i suoi collegamenti restano. Chiede conferma se qualche sessione è collegata; le schede chiuse non tornano con
  «Annulla».
- Un'area collegata a cartelle o sessioni si elimina togliendo anche il collegamento, dopo una conferma che le nomina.
  «Annulla» rimette collegamento, area e schede, tranne quelle chiuse (0.1.60).
- Le sessioni delle aree nascoste restano collegate e non ricevono mai la tastiera. Se una connessione cade, accanto al
  nome dell'area compare un avviso finché non la si guarda.
- «Area di lavoro» sul tasto destro di una cartella o di una sessione dice dove si apre: è una proprietà ereditabile
  come le altre (R02). Senza, si apre nell'area che si vede. Dalla 0.1.60 è
  un sottomenu: ereditata, nessuna, le aree che ci sono e «Nuova area...»; la modifica passa dall'anteprima come prima.
- Una scheda si sposta trascinandola sull'area, o dal sottomenu «Area di lavoro» del suo tasto destro (0.1.60), con la
  spunta su quella dove sta e «Nuova area...».
- Dalla 0.1.60 le schede già aperte seguono l'area della loro sessione quando cambia (collegamento a una cartella o a una
  sessione, sessione spostata in un'altra cartella), senza scollegarsi:
  - una scheda spostata a mano resta dov'è, finché non la si riporta nell'area della sua sessione. Lo stesso vale per
    una scheda duplicata o riaperta con la disposizione fuori da quell'area;
  - la vista cambia area solo se si sposta la scheda in primo piano, che resta davanti con la tastiera. I riquadri divisi
    non si ricreano nell'area di arrivo;
  - «Annulla» riporta le schede dov'erano. Un'area creata con il collegamento resta, vuota;
  - tolto il collegamento, le schede restano dove sono;
  - chi cambia area esce dalla digitazione in diretta e non rientra da solo. Se la vista segue la scheda in primo piano,
    la diretta si ferma.
- Griglia, «Chiudi tutte» e «Riapri ultima disposizione» valgono per la sola area che si vede. Nomi e disposizioni stanno in
  `ui.json`; l'avvio non apre nulla da solo.
- Con almeno un'area collegata all'albero l'archivio passa alla versione 6, che le app precedenti non leggono.

## Componi e invia (0.1.17, riquadro dalla 0.1.22)

Ctrl+Maiusc+I, Visualizza › Pannelli › «Componi e invia» o il tasto destro su una scheda o su un gruppo aprono un
riquadro sotto i terminali per mandare lo stesso testo a più sessioni SSH. L'altezza si trascina e si ricorda.

- Il testo sta su più righe e si modifica prima dell'invio: Invio va a capo, Ctrl+Invio invia. Se una parte è selezionata,
  parte solo quella. Il testo resta nel riquadro anche chiudendolo, fino alla chiusura dell'app, e non finisce mai su disco.
- I destinatari si scelgono tra scheda attiva, area (o tutte, se ce n'è una sola), gruppo, colore e nome con caratteri
  jolly (`web-*`, `db-0?`). Gruppo e colore compaiono solo se qualche scheda ne ha uno (0.1.60).
  Valgono solo le schede dell'area attiva, comprese quelle dei gruppi compressi.
- Chi riceve e chi resta fuori, con il motivo, è sempre in vista e si aggiorna se una connessione cade. Desktop RDP,
  sessioni non collegate, bloccate o con i passi dopo il login in corso non ricevono mai.
- La conferma, con testo e destinatari, arriva al primo invio e ogni volta che cambia chi riceve; parte da «Annulla». Verso
  la sola scheda attiva non c'è. Chi si scollega durante la conferma non riceve, e l'esito lo dice.
- Il testo passa dalla stessa pulizia dell'incolla. «Premi Invio alla fine» si può togliere.

### Digitazione in diretta (0.1.22)

Con almeno due sessioni che ricevono, «Digita in diretta...» manda a tutte ogni tasto e ogni incolla, dopo una conferma. Il
riquadro si chiude e la tastiera passa al terminale. Dalla 0.1.57 non ricompare quando la diretta si ferma: il testo già
composto non parte e si ritrova riaprendolo con Ctrl+Maiusc+I.

- Una barra rossa con il numero di sessioni resta sopra i terminali, anche a schermo intero; schede e riquadri che
  ricevono hanno un'icona rossa. La freccia apre l'elenco dei nomi (0.1.57), che non toglie la tastiera al terminale: Esc
  lo chiude senza arrivare alle sessioni, gli altri tasti si ripetono come sempre. In una scheda fuori elenco si scrive solo lì e la barra dice «in pausa».
- Si ferma con Ctrl+Maiusc+I o «Ferma invio», cambiando area, bloccando l'app o dopo 5 minuti senza tasti. Chi cade, si blocca o
  cambia area esce e non rientra da solo; le schede nuove non si aggiungono. Con una sola sessione la diretta finisce.
- Si ripetono i tasti e non i byte: ogni terminale li traduce per il programma che ha davanti (`app/lib/diretta.dart`).
  Mouse, rotella e risposte automatiche non si ripetono.
- Una password digitata va a tutte, e chi non è alla richiesta della password la mostra in chiaro. La conferma lo ricorda.

## Quick Commands (0.1.59)

Una barra sotto i terminali con i comandi del gruppo di comandi della scheda attiva (R07; «insieme»
fino alla 0.1.62). I gruppi si creano e si modificano in
Strumenti › «Quick Commands...», con + sulla barra o con il tasto destro su un comando.

Dalla 0.1.61 la linguetta «Quick Commands», in fondo al bordo destro, è sempre visibile e apre o chiude la barra, come
Visualizza › Pannelli. Senza gruppi la barra parte chiusa: aperta, propone «Crea...» e «Importa da Xshell...», e il primo
gruppo creato da lì vale subito per la scheda attiva. Con il primo gruppo si apre da sé, se non è stata chiusa a mano.

Dalla 0.1.62 la barra ha la puntina dei pannelli laterali (`comandiFissi` in `ui.json`, di serie sì). Senza, sta sopra i
terminali e si richiude con le stesse regole; Ctrl+F1...F12 valgono anche a barra chiusa.

- Il gruppo di comandi arriva dalla proprietà ereditabile «quick commands» (R02), su cartelle e sessioni SSH: quello proprio sostituisce
  quello ereditato. Il nome a sinistra ne sceglie un altro per la sola scheda, finché resta aperta.
- Dalla 0.1.62 «Usa in...», nella finestra dei gruppi di comandi, ne associa uno a cartelle, aree di lavoro e gruppi di
  schede. Se una scheda ne ha più d'uno vince il più specifico: quello scelto a mano nella barra, poi il gruppo di schede, la
  sessione o la cartella, e per ultima l'area. «Nessuno» su una sessione ferma anche l'area. Il menu del nome, nella barra,
  dice da dove arriva. Un'area rinominata tiene i suoi comandi; con aree o gruppi associati `quick_commands.json` passa alla
  versione 2, che le app precedenti non leggono.
- Ogni comando dice dove va: scheda attiva, suo gruppo, stesso colore o tutte quelle dell'area. Verso più schede valgono le
  regole di «Componi e invia»: chi riceve e chi no, conferma la prima volta e quando i destinatari cambiano. «Chiedi conferma
  ogni volta» vale anche per una scheda sola. Durante la digitazione in diretta un comando per la scheda attiva va a chi è
  in diretta.
- Il testo arriva come dalla tastiera, non come un incolla: con più righe ognuna si esegue da sé. Dalla 0.1.60 una riga
  parte quando il server mostra di nuovo un prompt o una domanda, così vale anche come risposta a un `read`; senza prompt
  prosegue dopo una breve attesa (`lib/righe.dart`). Intanto ciò che si scrive aspetta la fine, e Ctrl+C ferma il resto. Chi
  svuota l'input prima di chiedere, come `sudo` e `ssh` con le password, resta fuori: per quelle ci sono i passi dopo il login.
- Ctrl+F1 ... Ctrl+F12 mandano i primi dodici, nell'ordine della barra. Dove non c'è un comando, o con l'opzione spenta
  (Opzioni › Terminale), il tasto arriva al server.
- Una scheda bloccata ha la barra spenta e gli invii a più schede la saltano. Gli agenti AI non vedono i gruppi di comandi.
- La barra mostra sempre tutti i comandi (dalla 0.1.64): quelli che non ci stanno vanno a capo, e allargando la finestra torna
  a una riga. I terminali cedono lo spazio, o lo riprendono, anche passando a una scheda con un altro gruppo di comandi. Oltre
  il 40% dell'altezza della finestra la barra si ferma e scorre, per lasciare posto al terminale.
- I gruppi di comandi stanno in `quick_commands.json`, accanto all'archivio, in chiaro: niente password. Rinominandone uno, cartelle e
  sessioni lo seguono; uno in uso non si elimina. Con almeno un gruppo impostato l'archivio passa alla versione 13, che le
  app precedenti non leggono.
- File › Importa › «Quick Commands da Xshell...» (anche da «Importa da Xshell» nella finestra dei gruppi di comandi) legge i `.qbl` di
  `QuickButton Files`, accanto alla cartella delle sessioni, senza modificarli: un file sciolto è un gruppo di comandi, quelli di una
  sottocartella ne formano uno solo, con il nome della sottocartella. L'anteprima mostra gruppi, nomi dei comandi e
  dove finiscono: sulla cartella se tutte le sue sessioni SSH usano lo stesso, altrimenti sulla singola sessione. Un valore già
  impostato non cambia e ripetere l'import non duplica. I pulsanti che non mandano un testo (per esempio gli script) si
  segnalano e non si importano; la destinazione diversa da «scheda attiva» si sceglie a mano.

## Sincronizzazione (0.1.65)

Strumenti › Sincronizzazione › «Attiva...» guida in tre passi: repo GitHub privato e vuoto, token limitato a quel repo, chiave.
Sul primo PC l'app crea la chiave e mostra il codice di recupero, da salvare in un gestore di password; sugli altri si incolla
quel codice. Cosa passa, regole dell'unione, formato e limiti: [sincronia/README.md](../sincronia/README.md).

- **Prima** di attivarla aggiornare l'app su tutti i PC: il vault passa al formato 3, che le versioni fino alla 0.1.64 non aprono.
- Alla prima unione con dati già nel repo l'app mostra i conteggi e aspetta la conferma. Una copia dei dati locali resta in
  `copia-prima-sincronia-<data>`, accanto all'archivio.
- Parte da sola all'apertura del vault, 10 secondi dopo l'ultima modifica, ogni 5 minuti e alla chiusura dell'app, che aspetta al
  massimo 15 secondi e poi chiede. A mano: Ctrl+Maiusc+Y o lo stato in basso a destra. Con una finestra aperta aspetta che si chiuda.
- La barra in basso dice quando è riuscita l'ultima sincronizzazione (0.1.69), anche se non c'era niente da passare: «Ultima
  sincronizzazione: 19:01», con «ieri» o la data nei giorni dopo. Senza rete diventa «Non sincronizzato», con le voci da inviare e la
  stessa ora, e l'app riprova da sola.
- Chiave e token stanno nel vault. Aperto il vault una volta, restano in memoria finché l'app si chiude o si blocca.
- Conflitti: si sceglie voce per voce, o «Tutto da questo PC» / «Tutto dall'altro PC», che lasciano fuori le impronte dei server.
- Impostazioni: scadenza e rinnovo del token, codice di recupero (chiede la password principale), disattivazione. Il token si rinnova
  dall'app, che avvisa un mese prima della scadenza.
- Password collegate a Dashlane (0.1.67): passa il collegamento alla voce, senza password né host approvati. Si riceve e si invia solo
  a vault aperto; una password salvata nel vault non viene mai sostituita. Da quando ce n'è una nel repo, le versioni 0.1.65 e 0.1.66
  si fermano e chiedono di aggiornare.
- «Versioni precedenti...» (0.1.67): i commit del repo dei dati, chi li ha scritti e cosa cambierebbe tornandoci. Il ripristino vale
  come una modifica fatta qui e arriva agli altri PC. Le impronte dei server restano quelle di adesso, i conflitti vanno risolti prima, e
  una copia dei dati resta in `copia-prima-ripristino-<data>`. Le versioni cifrate con una chiave precedente non si leggono.
- «Cambia la chiave...» (0.1.67): chiede la password principale, mostra il codice nuovo e solo dopo cifra di nuovo il file. Sugli altri
  PC lo stato diventa «La chiave è cambiata» e un pulsante chiede il codice. Per un PC perso va revocato anche il suo token su GitHub.
- File sparito dal repo o più vecchio dell'ultimo visto: l'app si ferma. «Riparti da questo PC...» pubblica i dati locali al suo posto.
- `sincronia.json`, accanto all'archivio, ricorda repo, ultima versione comune e conflitti aperti. Dalla 0.1.67 questi dati sono
  cifrati con la chiave della sincronizzazione.

## Blocco di sessione e app (0.1.18)

«Blocca sessione» (Schede, tasto destro sulla scheda, lucchetto nel riquadro, Ctrl+Maiusc+L) copre il contenuto di una
scheda. Strumenti › «Blocca app» (Ctrl+Maiusc+Alt+L) copre tutta la finestra e chiude il vault.

- La connessione resta aperta: i comandi in corso continuano e una registrazione già avviata prosegue. Tastiera, mouse,
  incolla, appunti RDP, «Invia a» e nuove copie SFTP non raggiungono il server: li scarta il ponte Rust, non solo la copertura. I passi
  dopo il login ancora da inviare si fermano e si rilanciano a mano.
- Si sblocca con la password temporanea scelta al momento (almeno 4 caratteri) o con quella principale, che vale sempre.
  Della temporanea resta in memoria solo un'impronta Argon2id: non si salva e sparisce chiudendo l'app. Se si dimentica
  e non c'è un vault, resta solo chiudere la scheda, con conferma.
- «Blocca area» (0.1.26), nel tasto destro sulla linguetta di un'area di lavoro, copre tutte le sue schede con una sola
  password temporanea, anche se l'area non è quella che si vede. «Blocca gruppo» fa lo stesso dall'etichetta di un
  gruppo. «Sblocca area» e «Sblocca gruppo» riaprono le schede che hanno la password scritta, o tutte con la
  principale; dalla singola scheda se ne sblocca una sola. Chi era già bloccato tiene la sua password, e i tentativi
  errati si contano insieme. Una scheda che entra dopo non è bloccata.
- Blocco automatico dopo 1, 5 o 15 minuti senza tastiera né mouse: per l'app in Opzioni, per sessione con la proprietà
  «blocco per inattività», ereditabile dalla cartella. Serve un vault, perché si sblocca con la password principale.
  Con la proprietà impostata l'archivio passa alla versione 7, che le app precedenti non leggono.
- Le sessioni che ereditano il tempo dalla stessa cartella hanno il cronometro in comune (0.1.39): finché si lavora in una
  restano aperte tutte, poi si bloccano insieme. Una sessione con un tempo suo conta da sola.
- Dalla 0.1.45 il tempo si sceglie anche dal tasto destro sulla scheda, «Blocco per inattività», e vale solo lì finché
  resta aperta; non si salva tra le schede da riaprire, ma una scheda duplicata lo tiene. «Salva sulla sessione» lo
  scrive nella proprietà. Vince il più vicino: scheda, sessione, cartella, e infine «Blocca le sessioni» in Opzioni, di
  serie «Mai», con un cronometro in comune (`tempoBlocco` in `lib/blocco.dart`). «Mai» scelto su una cartella vince su
  Opzioni. Un tempo appena scelto si conta da quel momento; su una scheda bloccata non si cambia.
- Dopo tre password errate l'attesa raddoppia, da 2 a 60 secondi.
- Con la tastiera in un desktop RDP la scorciatoia va al server: si usa il lucchetto o il menu.

Protegge da chi passa davanti al PC, non da chi può usare altri programmi con lo stesso utente di Windows: per quello c'è
Win+L. A sola sessione bloccata l'albero resta usabile e può aprire altre sessioni: per chiudere tutto c'è «Blocca app».

## Agenti AI (0.1.36, invio dalla 0.1.41, apertura dalla 0.1.49)

Un client MCP sullo stesso PC, come Claude Code o Claude Desktop, legge schermo e scrollback delle finestre SSH collegate.
Scrive e apre sessioni solo dove lo si permette, e non ne chiude. Protocollo, filtro dei segreti, comandi a
rischio e limiti: [mcp/README.md](../mcp/README.md).

- Strumenti › «Agenti AI...» accende l'accesso, spento di serie, e mostra il comando per Claude Code e la configurazione
  per Claude Desktop. Da lì si revocano i client e si scollega tutto.
- Il primo collegamento apre una richiesta con il nome che il programma dichiara. Dura 45 secondi e senza risposta vale come
  un no; dopo un rifiuto le altre si respingono da sole per un minuto.
- Una finestra si collega dal tasto destro sulla scheda, una cartella o una sessione con la proprietà «accesso AI» (sola
  lettura, può aprirle o mai), tutte le sessioni SSH dalla finestra Agenti AI con la password principale. La scelta sulla scheda vince,
  ma non scavalca «mai». Con la proprietà impostata l'archivio passa alla versione 10.
- Il segno «AI» (sola lettura) o «AI attiva» (può scrivere) compare sulla scheda e sul riquadro, anche a schermo intero: un clic scollega. Una copia della scheda
  segue l'albero e il consenso globale, non la scelta fatta su quella di partenza.
- «Lascia scrivere l'agente AI...», dal tasto destro sulla scheda, permette i comandi: tutti da confermare, oppure solo quelli
  a rischio. Vale per quella scheda finché è aperta e gli agenti sono accesi. Con «accesso AI» su «sola lettura» o «mai»
  nell'albero la voce è spenta.
- Con «accesso AI» su «può aprirle» un agente vede i percorsi delle sessioni SSH e le apre senza conferma, al massimo 5 al
  minuto. La scheda resta in secondo piano e non prende la tastiera. Se serve l'utente (vault chiuso, credenziali non salvate
  o rifiutate, host nuovo o da approvare, domande del server) l'accesso si ferma senza finestre (`ServeUtente` in
  `lib/vault.dart`) e lo stato lo dice. «Riconnetti» rifà l'accesso normale.
- Cosa si può scrivere nelle schede aperte da un agente si sceglie nella finestra Agenti AI. Di serie tutto, con conferma dei
  comandi a rischio. Vale per le aperture successive; la singola scheda si cambia dal suo menu.
- La conferma mostra comando, scheda, programma e motivo. Dura 45 secondi, senza risposta vale come un no.
- Dalla 0.1.54 «Consenti per 10 minuti», nella conferma, sospende le richieste in quella scheda. Cancellazioni, dischi, riavvii e
  spegnimenti si confermano comunque, come cronologia e Invio da solo. Il segno sulla scheda dice fino a che ora; si torna a confermare prima dal tasto
  destro, con un blocco, se cade la connessione o togliendo il permesso di scrivere. Il tempo passato con il PC sospeso conta.
- Dalla 0.1.66 «Consenti sempre» fa lo stesso senza scadenza, finché si chiude la scheda o l'app: resta dopo un blocco o una
  riconnessione. Non si salva e non passa alle copie della scheda. Si toglie dal tasto destro o togliendo il permesso di scrivere.
- Dalla 0.1.70 c'è «Controllo completo», dopo un secondo avviso: non si chiede mai, nemmeno per cancellare. Serve una scheda collegata
  e non bloccata. Segno rosso pieno. Blocco della scheda o dell'app, connessione caduta e «Togli il controllo completo» riportano
  a confermare i comandi a rischio.
- Dalla 0.1.71 si sceglie anche per le schede aperte da un agente, nella finestra Agenti AI e con lo stesso avviso. La scheda lo
  riceve quando l'accesso riesce: se serve l'utente resta a confermare i comandi a rischio. La scelta è salvata in `agenti.json`;
  la tolgono un'altra scelta, l'accesso spento e «Scollega tutto».
- Dalla 0.1.70 il permesso si dà e si toglie anche dal tasto destro di un gruppo o di un'area. È una scorciatoia: lo scrive su
  ogni scheda SSH aperta in quel momento, quindi chi entra dopo non lo riceve e chi esce lo tiene. Restano fuori, elencate con
  il motivo, RDP, SFTP, schede bloccate e quelle che l'albero tiene in «sola lettura» o «mai». Un pallino rosso segna gruppi e
  aree con almeno una scheda in controllo completo.
- L'agente non può scrivere mentre l'utente ha una riga a metà, durante i passi dopo il login e quando il server chiede una
  password. I suoi comandi restano evidenziati nel terminale e il segno sulla scheda diventa «AI attiva». Dalla 0.1.73
  l'evidenza se ne va quando lo schermo viene pulito e non si vede sopra i programmi a tutto schermo.
- Il registro sta in `registro-agenti.jsonl` accanto all'archivio, in chiaro, e si apre dalla finestra Agenti AI. Oltre 4 MB
  ricomincia e tiene il file precedente.
- Dalla 0.1.49 un programma che si dichiara `local-agent-mode-...` compare come «Claude Desktop». Il file del registro tiene
  il nome dichiarato, e la richiesta di abbinamento lo mostra sotto. È solo un'etichetta: l'app non può verificarlo.
- Schede o app bloccate non si leggono e non si scrivono. Delle finestre non collegate l'agente sa solo quante sono.
- `osf-mcp.exe` sta accanto all'app; i client usano la copia in `%LOCALAPPDATA%\OpenSessionForge\strumenti`, rinnovata a ogni
  avvio con l'accesso acceso, così un client aperto non ferma gli aggiornamenti.
- Con due copie dell'app aperte risponde l'ultima avviata o accesa.

## Menu, scorciatoie e opzioni (0.1.4)

Dalla 0.1.58 le voci simili di Visualizza e Schede stanno insieme in un sottomenu; le scorciatoie non cambiano:

- Visualizza: Pannelli, Disposizione, Area di lavoro, Schermo intero, Carattere;
- Schede: Connessione, Gruppo, Duplica, Vai a e Chiudi. Registrazione, blocco, «Invia a» e Archivio restano a un clic,
  come «Ferma la digitazione in diretta», che prende il posto di «Invia a» finché si scrive in più sessioni.

File, Modifica, Visualizza, Strumenti, Schede, Finestra e Aiuto contengono solo funzioni che esistono. Le
scorciatoie dell'app usano Ctrl+Maiusc, più Ctrl+Tab per le schede e Ctrl+0 per lo zoom (elenco in Aiuto ›
Scorciatoie); Ctrl+V e Maiusc+Ins incollano, Ctrl+Ins copia, Ctrl+F1 ... Ctrl+F12 mandano i Quick Commands, tutto il resto arriva al server, Ctrl+A compreso. In una scheda RDP attiva
i tasti vanno al desktop remoto, tranne le due scorciatoie dello schermo intero. «Chiudi tutte» e
«Chiudi le altre» chiedono conferma solo se c'è una connessione attiva. In Strumenti › Opzioni › Schede: «Chiudi l'app con l'ultima
scheda», spenta di serie, salvata in `ui.json`.

Dalla 0.1.69 nella stessa pagina si sceglie che cosa fa la X della finestra (`lib/alla_x.dart`, `allaX` in `ui.json`):

- «Chiudi l'app», di serie;
- «Riduci a icona»;
- «Nascondi vicino all'orologio», solo Windows: GNOME di norma non ha un posto per quelle icone. Un clic sull'icona riapre
  la finestra, il tasto destro permette di uscire, e rilanciare l'app riporta la finestra nascosta invece di aprirne una
  seconda. Se Windows rifiuta l'icona, la finestra si riduce a icona. La prova con l'app vera è
  `tool/prova_area_notifica.ps1`.

Finché l'app resta aperta sessioni, registrazioni, blocchi a tempo e sincronizzazione continuano. Le domande dell'app, come la
conferma di un comando di un agente AI, si vedono solo riaprendo la finestra. Per aggiornare con l'installer bisogna prima uscire.

Dalla 0.1.70, sempre lì, «X delle schede» la mette a sinistra, di serie, oppure a destra dopo il nome (`latoX` in `ui.json`,
quindi per PC). I segni della scheda restano prima del nome e la X dei riquadri resta a destra.

Dalla 0.1.7 il doppio clic su una scheda chiede se duplicarla o chiuderla; in Opzioni si può fissare una delle
due scelte e saltare la domanda. «Duplica» (anche nel tasto destro) apre un'altra scheda della stessa
sessione.

Dalla 0.1.20 «Duplica» in SSH usa la connessione già autenticata, come «Duplicate SSH Channel» di Xshell: apre un'altra
shell senza chiedere password né MFA, e nessun segreto resta in memoria per questo. I passi dopo il login si eseguono
anche nella copia.

- Le schede che condividono la connessione cadono insieme se la rete si interrompe. Chiuderne una non tocca le altre: la
  connessione si chiude con l'ultima.
- Serve un accesso normale se la connessione è caduta, se il server non accetta altre shell (`MaxSessions` di OpenSSH,
  di serie 10) o se host, porta o utente della sessione sono cambiati. L'app lo fa da sé.
- «Duplica con nuova connessione» apre una scheda indipendente. È la scelta giusta con gli apparati di rete che ammettono
  un solo canale, perché alcuni chiudono tutta la connessione alla richiesta di un secondo.
- Una scheda bloccata non si duplica. In RDP ogni desktop richiede il suo accesso, come prima.

La proprietà «profilo» si sceglie da un elenco con ricerca: ogni riga dice utente, tipo di accesso (password,
chiave privata, agente SSH, interattiva), cosa manca e, a vault aperto, se il segreto è già salvato. «Eredita» mostra quale
profilo arriverebbe e da quale cartella, «Nessun profilo» disattiva anche quello ereditato; da lì si crea o si
modifica un profilo. Utente e tipo di accesso compaiono anche nelle proprietà, sotto il nome.

## Aggiornamenti (0.1.10)

All'avvio e ogni ora l'app cerca una versione nuova nel repo pubblico delle release; in Aiuto › Controlla nuova
versione lo fa subito. Se c'è, nella barra in alto «Disponibile la X» lampeggia per qualche secondo e resta, e sotto si apre
un riquadro con le novità, che non toglie il focus al terminale:

- «Aggiorna» scarica, verifica la firma, copia i dati, sostituisce l'app e riavvia. Con sessioni collegate chiede
  prima di chiuderle. Se la versione nuova non parte torna quella di prima.
  Su Fedora (dalla 0.1.68, solo con l'app installata dall'.rpm) il sistema chiede la password e installa con `dnf`, poi l'app si
  riapre; se annulli non cambia niente. Lì il ritorno alla versione di prima non è automatico.
- «Posponi» ripropone il riquadro dopo 24 ore o al prossimo avvio; un clic sull'avviso lo riapre.
- «Salta versione» tace fino alla versione successiva (`versioneSaltata` in `ui.json`).

Si spegne in Opzioni › Aggiornamenti. Le build di sviluppo non controllano nulla. Dettagli e pubblicazione: [aggiornamento/](../aggiornamento/README.md).

## Registrazione dell'output (0.1.5)

Schede › Registra output, o il tasto destro su una scheda SSH collegata: si sceglie il file (proposti nome,
data e ora) e un pallino rosso segna la scheda finché registra. Il file è testo UTF-8 senza colori: contiene
ciò che il server manda da quel momento, a partire dalla riga del prompt; i tasti non si registrano, quindi
una password chiesta con eco spento non ci entra. Le righe si scrivono appena complete. Si ferma da sola quando
la scheda si chiude o la connessione cade. I programmi a schermo intero (vim, top) lasciano solo un segnaposto.
Il file è in chiaro e può contenere dati sensibili. Di R14 mancano ancora: avvio automatico ed ereditato,
ricerca, conservazione e cifratura dei log.

## Registrazione video RDP (0.1.12)

Su Windows, Schede › Registra video, o il tasto destro su una scheda RDP collegata, registra il desktop remoto
in un file MP4 (H.264 di Windows, crate `video/`), con lo stesso pallino rosso. Il video contiene solo quella
scheda, ma mostra tutto ciò che ci passa. Un fotogramma si scrive solo quando l'immagine cambia, al massimo 10 al
secondo: circa 4 MB l'ora a schermo fermo, fino a 290 MB l'ora se cambia sempre. Si ferma a mano, alla
disconnessione, chiudendo la scheda o uscendo dall'app; un errore del disco ferma il video, non la sessione.
Limiti: il puntatore del mouse non si vede, non c'è audio, e se l'app si chiude di colpo il file resta incompleto.
`tool/prova_video_rdp.ps1` lo verifica sulla CI contro un desktop Windows vero con NLA.

## Copia e incolla nel terminale (0.1.9)

Nel terminale SSH il testo evidenziato va negli appunti appena si rilascia il mouse; doppio clic prende la parola,
triplo clic la riga. Le righe andate a capo solo per la larghezza della finestra si copiano come una riga sola. Un
clic semplice o una zona vuota non toccano gli appunti. Dalla 0.1.48 anche Ctrl+Ins copia la selezione, come
Ctrl+Maiusc+C.

Il tasto destro, Ctrl+V, Ctrl+Maiusc+V, Maiusc+Ins (dalla 0.1.48) e Modifica › Incolla mandano al server il testo degli appunti di sistema,
anche copiato da altri programmi. Se il testo contiene degli a capo, l'app lo mostra e chiede conferma: ogni a capo
vale come Invio. Nei programmi che usano il mouse (vim, htop) il tasto destro va al programma: lì si incolla con Ctrl+V.
Copia e incolla si spengono in Strumenti › Opzioni. Ogni incolla toglie i caratteri di controllo dal testo.

## Appunti condivisi con RDP (0.1.14)

Il testo copiato sul PC si incolla nel desktop remoto e viceversa; immagini e file no. Condivide solo la scheda
attiva, cioè quella che riceve la tastiera con l'app in primo piano: le altre non sanno che si è copiato qualcosa e
non cambiano gli appunti del PC. Il server sa che c'è del testo, il contenuto parte solo quando lo chiede e non
finisce nei log. Dopo un cambio di scheda restano 2 secondi per completare una copia o un incolla già iniziati.

Un server può chiedere il testo in qualsiasi momento mentre la scheda è attiva, anche senza Ctrl+V: una password
copiata allora è leggibile. Per questo la proprietà «appunti», ereditabile dalla cartella, ha tre scelte: «due versi»
(predefinita), «solo dal PC al server», oppure spenti, e allora il canale non si apre nemmeno. Vale dalla connessione
successiva. Se è impostata da qualche parte l'archivio passa alla versione 4, che la 0.1.13 non legge.

`tool/prova_rdp.sh` lo prova contro xrdp e `tool/prova_video_rdp.ps1`, sulla CI, contro un desktop Windows vero.

Limiti: fino a 8 MB di testo verso il server; oltre 64 MB copiati sul server la sessione si chiude.

## Propagazione (0.1.4)

Modificando una proprietà di una cartella, l'anteprima chiede fin dove applicarla: solo la cartella, anche le
sottocartelle (a ogni livello), anche le sessioni direttamente dentro, oppure tutto il ramo. Chi non ha un
valore proprio eredita già: propagare toglie i valori propri sotto, e accanto a ogni scelta c'è quanti sono.
«Annulla» in fondo al pannello proprietà ripristina l'ultima modifica, propagazione compresa, finché l'app
resta aperta.

## Connessione (0.1.3)

- Profilo completo con chiave senza passphrase, o metodo interattivo: connessione diretta, senza finestra.
- Serve una passphrase o una password: finestra ridotta che chiede solo quella.
- Profilo incompleto, chiave non valida o accesso rifiutato: finestra completa, con il motivo. Si apre anche
  con «Altre credenziali» o dal tasto destro sulla sessione. «Salva nel profilo» compila il profilo con
  utente, metodo e percorso della chiave, solo se la connessione riesce.
- L'impronta dell'host si verifica sempre prima.

Il campo della chiave ha il selettore di file e propone le chiavi note: quelle degli altri profili, le ultime
usate (`chiavi_recenti.json`) e quelle in `.ssh` nella cartella dell'utente. Si salvano solo percorsi. Il file
si controlla dall'intestazione: se manca, è pubblico o ha un formato non riconosciuto arriva un avviso che non
blocca il salvataggio.

Quando la shell termina (`exit`, Ctrl+D) la scheda si chiude; se cade la connessione, o se la shell termina
da sola entro 2 secondi, resta aperta con l'output. «Riconnetti», nel tasto destro sulla scheda e in Schede › Connessione,
rifà la connessione nella stessa scheda SSH o RDP.
Una sessione scollegata è tutta grigia (0.1.40): scheda, con una catena spezzata, barra del titolo, bordo e terminale, che
resta leggibile e copiabile. In SFTP diventa grigio il pannello del server. Restano a colori i pulsanti per ricollegarsi e il
colore dato alla scheda o al gruppo. I colori tornano solo a connessione riuscita; durante il primo collegamento non è grigia.
Ctrl+rotella cambia il carattere della scheda, Ctrl+0 lo ripristina.
Le schede che non ci stanno vanno a capo. Le finestre di dialogo si ridimensionano e ricordano la dimensione
(`finestre.json`).

## Aspetto (0.1)

Tema scuro del mockup della finestra principale, fisso in `lib/tema.dart` (palette, font Inter per
l'interfaccia e JetBrains Mono per terminale e valori, licenza SIL OFL in `assets/fonts/`). Tre pannelli:
albero a sinistra, schede delle sessioni al centro, proprietà a destra con l'origine di ogni valore
(locale, da cartella, predefinito). I pannelli si ridimensionano trascinando il bordo, e la scelta si ricorda in `ui.json` insieme alle cartelle aperte.

Dalla 0.1.50 i pannelli si aprono e si chiudono dalle linguette sui bordi (`lib/linguette.dart`), come in Xshell: Sessioni
e, in basso, Dettagli a sinistra; Proprietà a destra. La puntina in cima a Sessioni e a Proprietà li fissa accanto alle
sessioni. Un pannello non fissato si apre sopra le sessioni, che non cambiano misura, e si richiude quando si apre una
sessione, con un clic fuori o con Esc; al riavvio è chiuso. Dalla 0.1.62 si richiude anche da solo, tre secondi dopo che il
mouse è uscito dal pannello e dalle linguette (`Richiusura`): il conto aspetta menu, finestre, campi aperti e trascinamenti. Dettagli è alto quanto le sue righe, fino al 40% della
finestra, e con Sessioni chiuso si apre da solo nello stesso punto.
Colori e misure sono fissi.

Dalla 0.1.56 nelle proprietà si vedono solo le righe con un valore, proprio o ereditato. Le altre stanno in fondo sotto
«Altro» (`lib/altro.dart`), chiuso di serie, con il loro numero; aperto o chiuso si ricorda in `ui.json` (`altroAperto`).
Una riga esce da «Altro» appena riceve un valore. «Non applicabile», «come in Opzioni» e «non impostato» contano come
vuote; un valore tolto apposta, sulla voce o su una cartella sopra, resta in vista con la sua origine.

Dalla 0.1.44 Opzioni è divisa in schede per tipologia: Schede, Terminale, Blocco e sicurezza, Caratteri, Aggiornamenti
(`chiediOpzioni` in `lib/menu.dart`). I campi stanno affiancati e in una finestra stretta vanno uno sotto l'altro. Una
nuova opzione si aggiunge all'elenco della sua scheda.

Dalla 0.1.38 si scelgono i caratteri (prima parte di R16), in Strumenti › Opzioni: famiglia e dimensione per menu,
elenco delle sessioni e terminali, per tutta l'app, salvati in `ui.json`. L'altezza delle righe segue la dimensione. Su
Windows l'elenco viene da DirectWrite (`windows/runner/fonts.cpp`), la stessa fonte da cui Flutter risolve i nomi; per i
terminali mostra solo i caratteri a larghezza fissa. Un carattere disinstallato lascia il posto a quello incluso
nell'app. Mancano tema, colori, sfondo e i valori per cartella, sessione e scheda.

## Comandi (dalla cartella `app/`)

```
flutter run -d windows                          # avvia l'app sul laboratorio ../lab/xshell8-sintetico/Sessions
flutter test integration_test -d windows        # prova end-to-end R02 (anche -d linux)
./tool/prova_terminale.sh                       # terminale SSH e vault contro sshd di laboratorio (Linux, root)
./tool/prova_rdp.sh                             # desktop RDP contro xrdp di laboratorio (Linux, root)
pwsh tool/prova_rdp.ps1                         # desktop RDP su Windows contro xrdp in Docker (127.0.0.1:3390)
flutter_rust_bridge_codegen generate            # dopo ogni modifica all'API Rust
pwsh tool/rilascio.ps1                          # zip di rilascio Windows in dist/ (+ .sha256), app chiusa
pwsh tool/installer.ps1                         # installer Windows dalla cartella preparata sopra (Inno Setup 6)
./tool/rilascio.sh                              # pacchetto .rpm per Fedora x86_64 in dist/ (+ .sha256)
./tool/prova_linux.sh integration_test/linux_test.dart   # prove su Linux con schermo virtuale e bus di sessione
```

Il pacchetto `.rpm` installa l'app in `/usr/lib/opensessionforge`, con il comando `opensessionforge` e la voce di menu
(`linux/pacchetto/`). `tool/prova_rpm.sh` lo installa, avvia e rimuove in un container Fedora: gira solo in CI, nel
workflow `app-linux`. Sessioni, profili e vault si portano da Windows come dice [LEGGIMI-linux.txt](tool/LEGGIMI-linux.txt).

Lo zip di rilascio contiene `OpenSessionForge.exe` con le sue DLL, i runtime Visual C++ presi dalla cartella
dei ridistribuibili di Visual Studio, `LICENSE`, `LEGGIMI.txt` (da `tool/LEGGIMI-rilascio.txt`) e le licenze
dei componenti: `OFL-*.txt` per i font, `LICENZE-RUST.txt` per le librerie Rust. Quest'ultimo elenco si rigenera
con `python tools/genera_licenze.py`, dalla radice, quando cambia un `Cargo.lock` di quelli nello zip (`app/rust`, `aggiornamento`, `mcp`): la CI lo controlla. La versione viene da `pubspec.yaml`.

### Installer Windows (0.1.34)

`installer/OpenSessionForge.iss` installa in `%LOCALAPPDATA%\Programs\OpenSessionForge`, per il solo utente. L'app sta nella
sottocartella `app`: accanto ci sono `app-precedente` e `app-aggiornamento` di `osf-aggiorna`, e `disinstalla`. Così
l'aggiornamento con un clic scambia `app` come fa con la versione portatile, e il collegamento nel menu Start resta valido.

- Con l'app aperta, anche in versione portatile, installer e disinstallatore chiedono di chiuderla. Una versione più
  recente già installata non si sostituisce.
- I dati in `%APPDATA%\OpenSessionForge` sono gli stessi della versione portatile e l'installer non li tocca. La
  disinstallazione chiede se tenerli; con `/VERYSILENT` restano, salvo `/DATI=elimina`.
- Installazione silenziosa: `OpenSessionForge-<versione>-windows-x64-setup.exe /VERYSILENT`, con `/TASKS=desktop` per l'icona.
- `tool/prova_installer.ps1` prova tutto questo in CI. Cancella i dati dell'app, quindi altrove si rifiuta di partire.
- Installer ed eseguibili non sono ancora firmati: vedi [ROADMAP](../ROADMAP.md#installer-windows-e-firma-del-codice).

Requisiti: Flutter stable 3.50, Rust stable, su Windows Visual Studio Build Tools con C++ e Modalità sviluppatore
attiva (Impostazioni › Sistema › Per sviluppatori), necessaria per i symlink dei plugin.
