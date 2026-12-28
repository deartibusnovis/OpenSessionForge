# osf-sincronia · motore della sincronizzazione (R09)

Unisce i dati di più dispositivi e scambia il file cifrato con un repo GitHub privato. Non tocca i file dell'app: li legge e li
scrive l'app (`app/rust/src/api/sincronia.rs`).

## Cosa contiene

| Dato | Come si confronta |
|---|---|
| Cartelle e sessioni, anche archiviate o nel cestino | Un campo per nome, cartella, protocollo, host, utente, descrizione, passi dopo il login e ogni proprietà |
| Profili | Per identificativo: nome, utente, metodo con la sua chiave. Una rinomina non rompe le assegnazioni |
| Quick Commands | Un campo per gruppo di comandi, uno per ogni assegnazione a gruppi di schede e aree |
| Impronte dei server | Una per host e porta |
| Password collegate a Dashlane | Una per profilo o sessione: identificativo e titolo della voce, mai la password né gli host approvati |

Restano fuori password e valori segreti dei file Xshell, percorsi delle chiavi su file, revisioni e cartella di importazione.

## Regole dell'unione

- Conta chi ha cambiato un campo rispetto all'ultima versione comune. Se lo hanno cambiato entrambi in modo diverso è un
  conflitto: ogni dispositivo tiene il suo valore finché l'utente non sceglie.
- Senza una versione comune, alla prima unione, ogni differenza fra due voci con lo stesso identificativo è un conflitto.
- Tolta di qua e modificata di là: è un conflitto. Una cartella tolta con il suo contenuto è una scelta sola.
- Una cartella tolta di qua in cui di là è arrivata una sessione è una domanda. Finché non c'è risposta di qua resta tolta
  e la sessione nuova non arriva. Scegliendo di eliminare, la sessione nuova va nel cestino con la cartella.
- Un profilo o un gruppo di comandi tolto di qua ma usato da qualcosa di nuovo di là torna, con un avviso.
- Nomi uguali nello stesso posto: il secondo diventa «nome (2)». Due cartelle spostate una nell'altra: vale lo
  spostamento già pubblicato. Entrambi con un avviso.
- Protocollo e passi dopo il login si scelgono insieme quando non sono compatibili.
- Un'impronta diversa da quella nota è sempre un conflitto, anche se l'ha cambiata un dispositivo solo.
- I collegamenti a Dashlane si conoscono solo a vault aperto. A vault chiuso restano fuori dall'unione: nel repo rimangono
  com'erano, e la versione comune resta quella dell'ultima volta che si conoscevano. Vale anche per chi ha una password salvata
  nel vault: il collegamento non la sostituisce e non viene tolto agli altri.
- Due collegamenti alla stessa voce con titoli diversi non sono un conflitto.

`unione::unisci` indica in che ordine salvare e pubblicare perché una rete caduta a metà non perda nulla.

## Formato del file

| Parte | Contenuto |
|---|---|
| 8 byte | `OSFSYNC1`, in chiaro e autenticato |
| 24 byte | Nonce casuale |
| Resto | XChaCha20-Poly1305 di JSON compresso, riempito a multipli di 4 KiB |

Dentro ci sono i formati necessari per leggere i dati, il numero di generazione, il nome del dispositivo e i dati. Fuori si
vede solo la dimensione arrotondata.

Con almeno un collegamento a Dashlane il formato dell'archivio dichiarato aumenta di 1000: le app fino alla 0.1.66, che non li
conoscono, rispondono che serve una versione più recente invece di segnalare dati non validi.

La memoria del dispositivo (ultima versione comune e conflitti aperti) si salva cifrata allo stesso modo, con testa `OSFMEMO1`.

La chiave ha 256 bit casuali. Il codice di recupero la contiene per intero, con un controllo sugli errori di copiatura:
14 gruppi di 4 caratteri, senza lettere che si confondono. **Vale quanto la chiave.**

## Il deposito

`github` usa le API REST di GitHub con un token limitato a quel repo («Contents» in lettura e scrittura); `git` non serve.

- A ogni lettura controlla che il repo sia privato. Se è diventato pubblico si ferma: non legge e non scrive.
- Quando scrive indica la versione che sostituisce. Se un altro dispositivo ha scritto prima, GitHub rifiuta e si ricomincia
  dallo scaricamento.
- I messaggi dei commit sono sempre «Sincronizzazione», senza nomi. Autore e ora di ogni commit restano visibili a chi ha
  accesso al repo.

`giro` esegue una sincronizzazione completa. Riprova se nel frattempo cambiano i dati, di qua o di là, e si ferma prima di
scrivere se è la prima unione con dati già pubblicati: serve la conferma dell'utente. Un file sparito dal repo o più vecchio
dell'ultimo visto è un errore, non viene sostituito in automatico.

Fuori dal giro normale ci sono tre operazioni, sempre volute dall'utente:

- `Giro::cambia_chiave` cifra di nuovo il file del repo così com'è, senza unire. Ripeterla con la stessa chiave dopo una risposta
  persa non fa danni. Le versioni già nel repo restano leggibili con la chiave di prima.
- `ripristino::prepara` calcola i dati di una versione precedente e cosa cambia. Il risultato si salva come una modifica locale.
  Restano di adesso le impronte dei server e, se quella versione non li conosceva, i collegamenti a Dashlane.
- `Giro::riparti` pubblica i dati locali al posto di un file sparito o superato. Se il file va bene non scrive.

Chiave e token stanno nel vault dell'app (formato 3, vedi [vault/README.md](../vault/README.md)).

## Limiti

- Un dispositivo nuovo non può riconoscere un file vecchio ma autentico. Gli altri sì, dal numero di generazione.
- Alla prima unione una voce presente da una parte sola si aggiunge, perché non si sa se dall'altra sia stata cancellata.
  Quelle archiviate, nel cestino o importate da Xshell e poi cancellate si riconoscono.
- Un profilo con identificativi diversi sui due dispositivi prende quello pubblicato: chi chiama deve spostare i segreti del
  vault (`Dati::identifica_profili`).
- Un gruppo di comandi si riconosce dal nome: rinominarlo equivale a toglierlo e crearne uno nuovo.
- Con GitHub vero sono provati configurazione, prima scrittura su un repo vuoto, aggiornamenti e unione fra due PC. Elenco delle
  versioni, cambio della chiave e ripartenza solo con un server finto. La documentazione di GitHub non dice con quale errore
  rifiuta una versione superata: il codice non ne dipende, rilegge e confronta.
- Il modulo non ha ricevuto una revisione indipendente.

Prove: `cargo test`, solo con dati sintetici. `tests/casuale.rs` genera 400 storie di modifiche fra tre dispositivi;
`OSF_STORIE=5000` ne prova di più.
