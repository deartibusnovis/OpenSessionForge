# osf-mcp · sessioni per agenti AI (R17)

Un client [MCP](https://modelcontextprotocol.io/specification) sullo stesso PC legge le finestre SSH aperte in OpenSessionForge,
solo quelle che l'utente collega. Sola lettura: non esistono strumenti per scrivere, aprire o chiudere.

```
client MCP ──stdio── osf-mcp ──named pipe / socket Unix── app
```

- `src/ponte.rs` e il binario `osf-mcp`: il server stdio che il client avvia. Una connessione all'app per ogni chiamata.
- `src/app.rs`, `src/canale.rs` (feature `app`): la parte dentro l'app, con abbinamenti, ascolto e controlli.
- `src/nascosti.rs`: toglie i segreti dal testo.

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
| `read_screen` | `window_id` | Ciò che si vede adesso, anche con un programma a tutto schermo |
| `read_scrollback` | `window_id`, `cursor`, `max_lines` (1-2000, 200 se manca) | Senza cursore le ultime righe, con `start` dalla più vecchia, con un cursore ricevuto il seguito |

La prima riga letta può ripetere l'ultima di prima: è quella del cursore, che intanto può essere cresciuta. Cambiando la larghezza
del terminale il cursore scade: la risposta lo dice e riparte dalle ultime righe.

## Cosa non arriva all'agente

Al posto di un segreto c'è `[nascosto]`, anche se il terminale lo spezza su due righe:

- password e passphrase dell'accesso, risposte alle domande senza eco (OTP), segreti dei passi dopo il login;
- ciò che si digita o si incolla dove il server non lo mostra, come la password di `sudo`. Si riconosce confrontando i tasti con lo
  schermo, e nel dubbio si nasconde.

L'elenco vale per la scheda finché è aperta, passa alle sue copie e contiene solo lunghezze e impronte.

## Limiti

- Segreti sotto i 4 caratteri, o trasformati (base64, URL, maiuscole), non si riconoscono.
- Chiavi, token e password stampati da un comando, che l'app non ha mai visto, arrivano com'è.
- Una password scritta dove si vede, per esempio al posto di un comando, è testo qualunque, salvo che l'app la conoscesse già.
- Su una linea con più di un secondo di ritardo un comando può sembrare digitato senza eco: verrà nascosto pur non essendo un segreto.
- Un programma che gira con lo stesso utente può leggere il token di un client abbinato. Il canale protegge dagli altri utenti e dalla rete.
- Il nome del client lo dichiara il client.
- L'output dei server è un dato non fidato: un host può scriverci istruzioni per l'agente. Con la sola lettura l'agente non può
  usarle contro le sessioni, ma le legge.

## Prove

```
cargo test --features app            # ponte vero contro un'app finta
../app/tool/prova_terminale.sh integration_test/mcp_ssh_test.dart   # app vera e sshd di laboratorio (Linux, root)
```

Solo dati sintetici. `app/integration_test/mcp_test.dart` gira anche su Windows, sulla named pipe.
