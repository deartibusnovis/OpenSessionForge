# osf-vault · vault locale delle credenziali (R04)

Un file `vault.osf` accanto all'archivio, aperto da una password principale di almeno 12 caratteri.
L'app lo usa dalla 0.1.6 tramite `app/rust/src/api/vault.rs`.

## Formato

| Parte | Protezione |
|---|---|
| Versione, id casuale, parametri Argon2id, sale | In chiaro. Tutti tranne la versione sono autenticati allo sblocco |
| Chiave del vault (256 bit casuali) | XChaCha20-Poly1305 con la chiave derivata dalla password principale: Argon2id, 64 MiB, 3 passaggi, 4 corsie ([RFC 9106](https://www.rfc-editor.org/rfc/rfc9106.html), seconda opzione) |
| Indice: profilo, sessione o passo dopo il login (R10), tipo, host approvati, collegamento a un vault esterno, nonce di ogni voce | Cifrato con la chiave del vault |
| Voci: un segreto ciascuna, riempito a multipli di 64 byte | Cifrate una per una con la chiave del vault |

Il file rivela quante voci esistono, non nomi, host o lunghezza delle password.

La versione è 3 se contiene chiave e token della sincronizzazione (vedi [sincronia/README.md](../sincronia/README.md)), 2 se
almeno una password sta in un vault esterno (vedi [esterni/README.md](../esterni/README.md)), altrimenti 1. Il numero rivela quindi
quali funzioni si usano, non quale voce sia. Le app fino alla 0.1.27 aprono solo la versione 1, quelle fino alla 0.1.64 anche la 2.

## Regole

- Una password esce solo verso protocollo, host e porta approvati. Unica eccezione `Vault::esporta`, che vuole la password principale. La passphrase di una chiave resta sul dispositivo e non ha host.
- I collegamenti a un vault esterno possono arrivare dalla sincronizzazione (`Vault::allinea_collegamenti`): una voce nuova parte senza host approvati, una password salvata qui non si tocca.
- Il cambio della password principale rinnova anche la chiave e ricifra le voci.
- Voci alterate, tolte, scambiate o riportate a una versione precedente vengono rifiutate.
- Se un'altra istanza ha modificato il file, la scrittura si ferma con `ModificatoAltrove`.
- La scrittura è atomica: se fallisce restano validi sia il file sia lo stato in memoria.
- `Rapido` riapre il vault con una firma ripetibile (Windows Hello, R15). La chiave cifrata sta solo in memoria e non vale più se
  cambia la password principale. Il formato del file non cambia.
- `Avvio` fa lo stesso tra un avvio e l'altro (R15), solo se l'utente lo sceglie: la chiave cifrata sta in `vault-avvio.json` e la apre
  un valore di 256 bit che l'app affida al sistema operativo. Vale finché non cambia la password principale o non si chiama `sospendi`.

## Limiti

- Con `Avvio` attivo il vault vale quanto l'account del sistema operativo: un programma dello stesso utente può aprirlo.
- Senza password principale i segreti non si recuperano.
- Il ripristino dell'intero file a una copia vecchia ma autentica non viene riconosciuto. La copia vecchia si apre con la password di allora.
- Un programma che gira con lo stesso utente può leggere la memoria mentre il vault è aperto. Ci sono la chiave e l'indice
  (identificativi e host approvati); i segreti si decifrano uno alla volta. Alla chiusura la chiave si azzera, l'indice
  si libera senza azzerarlo.
- Un segreto decifrato si azzera nel nostro codice Rust, non in tutte le copie che ne fanno le librerie SSH e RDP per l'accesso.
  Ciò che si digita, password principale compresa, passa dal campo di testo di Flutter, che non si può azzerare.
- `Tentativi` calcola l'attesa crescente dopo le password errate (R15), ma la fa rispettare l'app e il conteggio sta solo in
  memoria: riavviando si riparte da zero.
- `Temporanea` tiene l'impronta Argon2id di una password temporanea, solo in memoria. Non apre il vault.
- Il modulo non ha ricevuto una revisione indipendente.

Prove: `cargo test`, solo con dati sintetici.
