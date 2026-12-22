# osf-esterni · password da vault esterni (R04)

Legge una password da un altro gestore al momento della connessione. Il primo è Dashlane, tramite la sua CLI
[`dcli`](https://cli.dashlane.com). L'app lo usa dalla 0.1.28 tramite `app/rust/src/api/esterni.rs`.

## Prima di usarlo con Dashlane

1. Dalle [release di dcli](https://github.com/Dashlane/dashlane-cli/releases) scaricare `dcli-win-x64-signed.exe`, quello
   firmato. Si può mettere in una cartella di `PATH`, anche come `dcli.exe`, oppure indicarlo nell'app.
2. Eseguire `dcli sync`: chiede email, codice di verifica e password principale di Dashlane, e registra il dispositivo.
   Lo apre anche l'app, in una finestra a parte.

Gli account Dashlane senza password principale [non sono supportati da dcli](https://cli.dashlane.com/personal/authentication).

## Regole

- `dcli` si usa in sola lettura. La password principale di Dashlane non passa mai da OSF.
- `dcli read dl://<id>/password` stampa solo la password. Mai gli appunti, che per `dcli password` sono l'uscita predefinita.
- La ricerca usa l'uscita JSON, che contiene anche password, note e codici OTP delle voci trovate: si tengono solo
  identificativo, titolo, utente e URL, e il resto si azzera.
- Gli argomenti contengono l'identificativo della voce o il testo cercato, mai un segreto.
- `dcli` parte senza input e senza finestra, uno alla volta, con un limite di 30 secondi (60 per la sincronizzazione).
- I messaggi d'errore non riportano mai l'output di `dcli`.
- Un'uscita con caratteri di controllo si rifiuta: un avviso non deve finire a un server come password.

## Esportazione

`csv` compone il file che Dashlane importa, con le colonne del suo
[modello ufficiale](https://support.dashlane.com/hc/en-us/articles/33050358427666-Import-your-data-to-Dashlane-with-a-CSV-file).
Il file è in chiaro: password principale, avviso ed eliminazione sono compito dell'app (`app/rust/src/api/esporta.rs`).

## Limiti

- Di serie `dcli` conserva la chiave nel Gestore credenziali di Windows: finché non si esegue `dcli lock`, altri programmi
  dello stesso utente possono leggere Dashlane. OSF non può impedirlo.
- Con `dcli configure save-master-password false` Dashlane risulta sempre bloccato e OSF non può leggerlo.
- `dcli` si sincronizza al massimo una volta l'ora: dopo un cambio di password serve «Aggiorna da Dashlane e riprova».
- Solo password: niente passphrase, chiavi SSH o codici OTP.
- Le prove usano una finta `dcli`. Con un account vero su Windows è provata a mano la lettura per SSH, non per RDP.

Prove: `cargo test`, solo con dati sintetici.
