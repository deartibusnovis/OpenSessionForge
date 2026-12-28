# osf-mcp · sessioni per agenti AI (R17)

Un client [MCP](https://modelcontextprotocol.io/specification) sullo stesso PC usa le finestre SSH aperte in OpenSessionForge,
solo quelle che l'utente collega. Scrive e apre sessioni solo dove l'utente lo permette; non ne chiude.

```
client MCP ──stdio── osf-mcp ──named pipe / socket Unix── app
```

- `src/ponte.rs` e il binario `osf-mcp`: il server stdio che il client avvia. Una connessione all'app per ogni chiamata.
- `src/app.rs`, `src/canale.rs` (feature `app`): la parte dentro l'app, con abbinamenti, ascolto e controlli.
- `src/nascosti.rs`: toglie i segreti dal testo.
- `src/rischio.rs`: i comandi da confermare sempre. `src/registro.rs`: cosa hanno scritto gli agenti.

## Collegare un client

In OpenSessionForge: Strumenti › Agenti AI, accendi «Accetta agenti AI» e copia il comando. Per Claude Code:

```
claude mcp add -s user opensessionforge -- "<percorso di osf-mcp mostrato dall'app>"
```

Alla prima richiesta l'app chiede conferma. Poi si collega una finestra dal tasto destro sulla sua scheda.

## Strumenti

| Nome | Argomenti | Risposta |
|---|---|---|
| `list_sessions` | nessuno | Finestre collegate con id, nome, sessione e stato. Delle altre solo quante sono |
| `list_openable_sessions` | `search`, parole da cercare nel percorso | Percorsi delle sessioni SSH che si possono aprire, al massimo 500 |
| `open_session` | `session`, il percorso | La finestra aperta, con stato e permessi, anche se l'accesso non è riuscito |
| `read_screen` | `window_id` | Ciò che si vede adesso, anche con un programma a tutto schermo |
| `read_scrollback` | `window_id`, `cursor`, `max_lines` (1-2000, 200 se manca) | Senza cursore le ultime righe, con `start` dalla più vecchia, con un cursore ricevuto il seguito |
| `run_command` | `window_id`, `command` (una riga), `timeout_seconds` (1-50, 20 se manca) | L'output, quando torna il prompt; `still_running` se non è tornato |
| `send_keys` | `window_id`, `keys` (nomi come `ctrl_c`, `q`, `up`) | Ciò che è cambiato |
| `wait_for` | `window_id`, `text` o niente per il prompt, `cursor`, `timeout_seconds` | Ciò che è arrivato |

La prima riga letta può ripetere l'ultima di prima: è quella del cursore, che intanto può essere cresciuta. Cambiando la larghezza
del terminale il cursore scade: la risposta lo dice e riparte dalle ultime righe.

## Quando può aprire una sessione

Solo dove l'albero dice «accesso AI: può aprirle», e senza conferma, per scelta dell'utente. Perciò:

- una sessione vietata e una che non esiste danno la stessa risposta; host, porta e utente non compaiono nell'elenco;
- l'apertura va nel registro prima di partire, e senza registro non parte;
- al massimo 5 al minuto, riuscite o no: un agente che riprova farebbe bloccare un utente sul server;
- l'app non apre finestre di domanda: se serve l'utente l'accesso si ferma e `state` dice perché;
- i passi dopo il login della sessione partono come quando la apre l'utente.

## Quando può scrivere

L'utente lo permette scheda per scheda, o con una scelta che vale per le schede aperte da un agente (di serie: conferma dei soli
comandi a rischio). Sceglie se confermare tutto o solo ciò che sembra a rischio. In entrambi i casi:

- il comando sta su una riga, senza caratteri di controllo o invisibili: ciò che si conferma è ciò che parte;
- non parte con la scheda o l'app bloccata, con una riga lasciata a metà, durante i passi dopo il login o se il server chiede un
  segreto;
- un invio per finestra e una conferma alla volta. Un rifiuto ferma le altre richieste di conferma per 5 secondi;
- dopo la conferma si ricontrolla tutto, poi si scrive nel registro, poi si invia. Senza registro non parte nulla;
- se il client annulla o si chiude, la richiesta sullo schermo sparisce.

Dalla richiesta l'utente può sospendere le conferme per 10 minuti, solo in quella scheda e per tutti i client abbinati. Si chiedono
comunque per ciò che cancella, tocca i dischi, riavvia o spegne, e dove non si vede cosa parte (cronologia, Invio da solo): qui
`rischio.rs` guarda tutte le parole del comando, anche dentro `sh -c '...'` o `pct exec ... --`. Copie, spostamenti e scritture su
file passano, anche se possono sovrascrivere. La sospensione finisce prima con il blocco, la connessione caduta o il permesso tolto.
«Consenti sempre» segue le stesse regole ma non scade: dura finché si chiude la scheda o l'app, o si toglie a mano.

Con il «controllo completo» non si chiede nulla, cancellazioni comprese. Tutti gli altri controlli qui sopra restano, e il registro
segna ogni invio come «controllo completo». Finisce con il blocco o la connessione caduta. Al ponte arriva come campo a parte, così un
`osf-mcp` di una versione prima lo ignora e continua a funzionare.

Sono a rischio cancellazioni e copie, riavvii, dischi, servizi, pacchetti, permessi, firewall, scritture su file, script e
interpreti, configurazione di apparati, modifiche a database, cronologia (`!!`), risposte come `yes`, Invio da solo, e tutto ciò
che va a un programma a schermo intero. L'elenco è in `src/rischio.rs`, con i casi di prova.

## Cosa non arriva all'agente

Al posto di un segreto c'è `[nascosto]`, anche se il terminale lo spezza su due righe:

- password e passphrase dell'accesso, risposte alle domande senza eco (OTP), segreti dei passi dopo il login;
- ciò che si digita o si incolla dove il server non lo mostra, come la password di `sudo`. Si riconosce confrontando i tasti con lo
  schermo, e nel dubbio si nasconde.

L'elenco vale per la scheda finché è aperta, passa alle sue copie e contiene solo lunghezze e impronte.

## Limiti

- L'elenco dei comandi a rischio aiuta contro gli sbagli, non contro chi vuole aggirarlo: un alias, uno script dal nome innocuo o
  un comando dentro un programma interattivo passano. Dove conta, conferma ogni comando.
- Con il controllo completo non c'è nessun freno tra un agente ingannato e il server: solo per macchine sacrificabili o con uno snapshot.
- Con le conferme sospese vale lo stesso limite: uno script che cancella passa, se il comando non lo fa vedere.
- Il ritorno del prompt è una stima: se un programma stampa qualcosa di identico la risposta può arrivare prima della fine.
- Il registro contiene i comandi in chiaro, con ciò che l'agente ci ha messo.
- Segreti sotto i 4 caratteri, o trasformati (base64, URL, maiuscole), non si riconoscono.
- Chiavi, token e password stampati da un comando, che l'app non ha mai visto, arrivano com'è.
- Una password scritta dove si vede, per esempio al posto di un comando, è testo qualunque, salvo che l'app la conoscesse già.
- Su una linea con più di un secondo di ritardo un comando può sembrare digitato senza eco: verrà nascosto pur non essendo un segreto.
- Un programma che gira con lo stesso utente può leggere il token di un client abbinato e agire al suo posto. Il canale protegge dagli altri utenti e dalla rete.
- Il nome del client lo dichiara il client.
- L'output dei server è un dato non fidato: un host può scriverci istruzioni per l'agente. Con l'invio permesso, la conferma di
  ogni comando è la difesa.

## Prove

```
cargo test --features app            # ponte vero contro un'app finta
../app/tool/prova_terminale.sh integration_test/mcp_ssh_test.dart   # app vera e sshd di laboratorio (Linux, root)
```

Solo dati sintetici. `app/integration_test/mcp_test.dart` gira anche su Windows, sulla named pipe.
