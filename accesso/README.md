# osf-accesso · passi dopo il login (R10)

Esegue la lista «attendi / invia» di una sessione SSH: comandi dopo la connessione e Login Prompts di Xshell.
Nell'app lo usa `app/rust/src/esecuzione.rs`. Il modello dei passi e l'import stanno in `core/` (`passi`, `import_passi`).

`Motore` è una macchina a stati senza rete né orologio: riceve output, tasti e tempo, e restituisce le azioni da compiere. L'uso è descritto in testa a [src/lib.rs](src/lib.rs).

## Regole

| Situazione | Comportamento |
|---|---|
| Testo atteso | Letterale, maiuscole comprese. Deve stare sulla riga del cursore, con l'output fermo da 150 ms |
| Nessun testo atteso | Il passo parte con l'output fermo da 500 ms. Non ammesso per i segreti |
| Segreto | Chiesto al chiamante solo davanti al prompt, una volta sola |
| Segreto con conferma | Il timeout si sospende. Invio conferma e non arriva al server, ogni altro tasto ferma |
| Il prompt sparisce prima dell'invio del segreto | Stop |
| Timeout, tasto, «Ferma», segreto non disponibile, connessione chiusa | Stop, senza altri invii. La sessione resta utilizzabile |
| Il server rimanda indietro il segreto | Sostituito con `•••` nell'output, per 10 secondi dopo l'invio |

## Limiti

- Un server approvato ma ostile può imitare un prompt e ricevere quel segreto.
- L'approvazione riguarda l'host della sessione, non quelli raggiunti con un `ssh` lanciato da un passo.
- La maschera riconosce il segreto identico: non quello spezzato, trasformato o rimandato con pause oltre 150 ms.
- Gli spostamenti del cursore si ignorano: un prompt disegnato a tutto schermo può non essere riconosciuto.
- Provato con output simulato e, tramite l'app, con un sshd Linux di laboratorio (bash e `su`). Non ancora con apparati di rete.

Prove: `cargo test`, solo con dati sintetici.
