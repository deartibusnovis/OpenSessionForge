# OpenSessionForge · Architettura proposta

## Confini dei componenti

Valutare Flutter per l'interfaccia e Rust per la logica condivisa. Prima di adottarli provare soprattutto RD Gateway, input da tastiera mobile, accessibilità e interazione con i gestori di credenziali. Isolare terminale, SSH, trasferimenti e RDP dietro interfacce distinte. Una libreria candidata deve superare la verifica di licenza, manutenzione e compatibilità su ciascuna piattaforma.

## Dati e risoluzione delle proprietà

- Cartella e sessione hanno un identificatore stabile, un genitore e una revisione. Impedire cicli e riferimenti orfani.
- Ogni campo può ereditare, fissare un valore o disabilitare esplicitamente una funzione opzionale. Conservare anche valori locali falsi o vuoti validi.
- Cercare il primo valore esplicito dalla sessione alla radice, poi usare il valore predefinito. Restituire valore e origine. Un riferimento a un profilo mancante blocca la connessione.
- Calcolare le differenze per ogni discendente prima di una modifica. Applicare in un'unica transazione dopo conferma e invalidare le configurazioni derivate. Le connessioni attive mantengono le impostazioni fino alla riconnessione.
- Il profilo indica la sequenza dei fattori e i riferimenti alle credenziali. Separare i ruoli host, jump host e RD Gateway. Risolvere i segreti al momento dell'uso.

## Integrazioni da provare

Su Windows valutare la [CLI Dashlane](https://cli.dashlane.com/install). Su Android e iOS provare [Autofill](https://support.dashlane.com/hc/en-us/articles/360017489860-Features-available-in-Dashlane) nei moduli dell'app. Verificare se serve selezione manuale per distinguere host diversi. Trattare l'uso delle chiavi SSH come prova separata. Il vault locale deve funzionare anche senza Dashlane.

## Sincronizzazione

Prima proposta con WebDAV via HTTPS e cifratura autenticata lato client. Sincronizzare identificatori, gerarchia e sole proprietà esplicite. Escludere i segreti per impostazione iniziale. Usare un archivio nativo separato dagli originali Xshell.

Conservare la revisione di partenza. Scrivere con ETag forte e [If-Match](https://www.rfc-editor.org/rfc/rfc9110.html#section-13.1.1). Se la precondizione fallisce, rileggere e confrontare base, copia locale e remota. Richiedere conferma per conflitti, eliminazioni contro modifiche e cambi di identità ereditata. Se il server non garantisce scritture condizionali sospendere la scrittura automatica.

Aggiornare all'apertura e su richiesta. Su [iOS](https://developer.apple.com/documentation/backgroundtasks/choosing-background-strategies-for-your-app) prevedere sospensioni. Mostrare lo stato reale della connessione e offrire riconnessione esplicita senza ripetere comandi.
