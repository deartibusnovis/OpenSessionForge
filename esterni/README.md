# osf-esterni · password e chiavi da vault esterni (R04)

Legge una password o una chiave SSH da un altro gestore al momento della connessione. Il primo è Dashlane, tramite la sua CLI
[`dcli`](https://cli.dashlane.com). L'app lo usa dalla 0.1.28 tramite `app/rust/src/api/esterni.rs`.

## Prima di usarlo con Dashlane

1. Nell'app: Strumenti › Vault › Dashlane › Installa dcli (0.1.33). A mano: dalle
   [release di dcli](https://github.com/Dashlane/dashlane-cli/releases) scaricare `dcli-win-x64-signed.exe`, quello firmato, e
   indicarlo nell'app o metterlo in una cartella di `PATH`, anche come `dcli.exe`.
2. Eseguire `dcli sync`: chiede email, codice di verifica e password principale di Dashlane, e registra il dispositivo.
   Lo apre anche l'app, in una finestra a parte.

Gli account Dashlane senza password principale [non sono supportati da dcli](https://cli.dashlane.com/personal/authentication).

## Regole

- `dcli` si usa in sola lettura. La password principale di Dashlane non passa mai da OSF.
- `dcli read dl://<id>/password` stampa solo la password. Mai gli appunti, che per `dcli password` sono l'uscita predefinita.
- La ricerca usa l'uscita JSON, che contiene anche password, note e codici OTP delle voci trovate: si tengono solo
  identificativo, titolo, utente e URL, e il resto si azzera. Senza titolo si usa l'host del sito, o l'utente.
- Gli argomenti contengono l'identificativo della voce o il testo cercato, mai un segreto.
- `dcli` parte senza input e senza finestra, uno alla volta, con un limite di 30 secondi (60 per la sincronizzazione).
- I messaggi d'errore non riportano mai l'output di `dcli`.
- Le chiavi SSH stanno in note sicure. `dcli note` riceve un filtro sul contenuto (`PRIVATE KEY-----` e, per PuTTY,
  `PuTTY-User-Key-File-`): le altre note non escono da `dcli`. Di quelle trovate si tengono identificativo e titolo.
- `dcli read dl://<id>/content` stampa solo la nota scelta. Se ne prende la prima chiave, dalla riga BEGIN alla riga END;
  il resto del testo si ignora. Una chiave interrotta si rifiuta.
- Un'uscita con caratteri di controllo si rifiuta: un avviso non deve finire a un server come password. Vale per le password, non per le note.

## Installazione

`installa` scarica l'ultimo `dcli-win-x64-signed.exe` dalle release di Dashlane. Nell'ordine, e fermandosi al primo no:

1. dimensione e SHA-256 pubblicati da GitHub;
2. firma Authenticode valida per Windows, con «Dashlane USA, Inc.» come organizzazione del firmatario (`firma`);
3. versione dichiarata dal programma uguale a quella annunciata. Solo qui si esegue per la prima volta.

Poi sostituisce quello di prima, che resta se qualcosa non torna. L'impronta arriva dallo stesso posto del file: la garanzia
è la firma. Se le liste di revoca non sono raggiungibili si accetta la firma valida; un certificato che risulta revocato si
rifiuta sempre.

## Esportazione

`csv` compone il file che Dashlane importa, con le colonne del suo
[modello ufficiale](https://support.dashlane.com/hc/en-us/articles/33050358427666-Import-your-data-to-Dashlane-with-a-CSV-file).
Il file è in chiaro: password principale, avviso ed eliminazione sono compito dell'app (`app/rust/src/api/esporta.rs`).

## Limiti

- Di serie `dcli` conserva la chiave nel Gestore credenziali di Windows: finché non si esegue `dcli lock`, altri programmi
  dello stesso utente possono leggere Dashlane. OSF non può impedirlo.
- Con `dcli configure save-master-password false` Dashlane risulta sempre bloccato e OSF non può leggerlo.
- Se l'ultima sincronizzazione ha più di un'ora, `dcli` ne fa una prima di rispondere, e se non raggiunge Dashlane la lettura
  fallisce. Letto nel codice della 6.2652, non provato. `dcli configure disable-auto-sync true` la spegne.
- `dcli` si sincronizza al massimo una volta l'ora: dopo un cambio di password serve «Aggiorna da Dashlane e riprova».
- Password e chiavi SSH in note sicure. Niente passphrase (stanno nel vault di OSF), codici OTP o chiavi in altri tipi di voce.
- Le prove usano una finta `dcli`. Con un account vero su Windows sono provate a mano le password per SSH e RDP e le
  chiavi per SSH.

Prove: `cargo test`, solo con dati sintetici. Su Windows `cargo test --test installa -- --ignored` scarica e controlla il file vero.
