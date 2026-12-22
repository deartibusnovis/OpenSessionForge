# osf-vault · vault locale delle credenziali (R04)

Un file `vault.osf` accanto all'archivio, aperto da una password principale di almeno 12 caratteri.
L'app lo usa dalla 0.1.6 tramite `app/rust/src/api/vault.rs`.

## Formato

| Parte | Protezione |
|---|---|
| Versione, id casuale, parametri Argon2id, sale | In chiaro, autenticati allo sblocco |
| Chiave del vault (256 bit casuali) | XChaCha20-Poly1305 con la chiave derivata dalla password principale: Argon2id, 64 MiB, 3 passaggi, 4 corsie ([RFC 9106](https://www.rfc-editor.org/rfc/rfc9106.html), seconda opzione) |
| Indice: profilo, sessione o passo dopo il login (R10), tipo, host approvati, nonce di ogni voce | Cifrato con la chiave del vault |
| Voci: un segreto ciascuna, riempito a multipli di 64 byte | Cifrate una per una con la chiave del vault |

Il file rivela quante voci esistono, non nomi, host o lunghezza delle password.

## Regole

- Una password esce solo verso protocollo, host e porta approvati. La passphrase di una chiave resta sul dispositivo e non ha host.
- Il cambio della password principale rinnova anche la chiave e ricifra le voci.
- Voci alterate, tolte, scambiate o riportate a una versione precedente vengono rifiutate.
- Se un'altra istanza ha modificato il file, la scrittura si ferma con `ModificatoAltrove`.
- La scrittura è atomica: se fallisce restano validi sia il file sia lo stato in memoria.

## Limiti

- Senza password principale i segreti non si recuperano.
- Il ripristino dell'intero file a una copia vecchia ma autentica non viene riconosciuto. La copia vecchia si apre con la password di allora.
- Un programma che gira con lo stesso utente può leggere la memoria mentre il vault è aperto.
- Il ritardo crescente dopo i tentativi errati (R15) spetta all'app e manca ancora.
- Il modulo non ha ricevuto una revisione indipendente.

Prove: `cargo test`, solo con dati sintetici.
