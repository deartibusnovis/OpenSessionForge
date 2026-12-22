# OpenSessionForge · Architettura proposta

## Confini dei componenti

Valutare Flutter per l'interfaccia e Rust per la logica condivisa. Prima di adottarli provare soprattutto RD Gateway, input da tastiera mobile, accessibilità e interazione con i gestori di credenziali. Isolare terminale, SSH, trasferimenti e RDP dietro interfacce distinte. Una libreria candidata deve superare la verifica di licenza, manutenzione e compatibilità su ciascuna piattaforma.

## Dati e risoluzione delle proprietà

- Cartella e sessione hanno un identificatore stabile, un genitore e una revisione. Impedire cicli e riferimenti orfani.
- Ogni campo può ereditare, fissare un valore o disabilitare esplicitamente una funzione opzionale. Conservare anche valori locali falsi o vuoti validi.
- Cercare il primo valore esplicito dalla sessione alla radice, poi usare il valore predefinito. Restituire valore e origine. Un riferimento a un profilo mancante blocca la connessione.
- Calcolare le differenze per ogni discendente prima di una modifica. Applicare in un'unica transazione dopo conferma e invalidare le configurazioni derivate. Le connessioni attive mantengono le impostazioni fino alla riconnessione.
- Il profilo indica la sequenza dei fattori e i riferimenti alle credenziali. Separare i ruoli host, jump host e RD Gateway. Risolvere i segreti al momento dell'uso.
- Con una chiave in un agente SSH il profilo conserva solo l'impronta; elenco e firma passano da `ssh/src/agente.rs`. `profili.json` è in versione 3 solo se un profilo usa l'agente.

## Integrazioni da provare

Su Windows la [CLI Dashlane](https://cli.dashlane.com/install) è in uso dalla 0.1.28. Su Android e iOS provare [Autofill](https://support.dashlane.com/hc/en-us/articles/360017489860-Features-available-in-Dashlane) nei moduli dell'app. Verificare se serve selezione manuale per distinguere host diversi. Trattare l'uso delle chiavi SSH come prova separata. Il vault locale deve funzionare anche senza Dashlane.

## Vault locale (R04)

Il modulo Rust `vault/` conserva i segreti in `vault.osf`, accanto all'archivio. Formato, regole e limiti sono in [vault/README.md](vault/README.md).

- Apertura con password principale; dalla 0.1.30 Windows Hello lo riapre, dopo almeno uno sblocco con password a ogni avvio. Hello firma un valore casuale e dalla firma si ricava la chiave che cifra quella del vault, solo in memoria (`vault/src/rapido.rs`). Chi firma sta dietro un'interfaccia piccola (`app/rust/src/hello.rs`), da sostituire su Linux con TPM o FIDO2.
- Ogni segreto appartiene a un profilo o a una sessione tramite identificatore stabile. Il profilo riceve l'identificatore in `profili.json` al primo segreto salvato e lo conserva se cambia nome.
- L'app chiede il segreto indicando la destinazione. Se protocollo, host o porta non sono approvati il vault rifiuta e l'app chiede conferma.
- Il segreto passa dal vault al protocollo dentro Rust; l'interfaccia maneggia solo riferimenti, tranne quando l'utente lo digita.
- Una password può stare in un vault esterno: il vault locale ne conserva solo il collegamento, con gli host approvati. Vedi sotto.

## Vault esterni (R04)

Il modulo Rust `esterni/` legge le password da altri gestori dietro l'interfaccia `VaultEsterno` (stato, ricerca, password, sincronizzazione). Il primo è Dashlane, tramite la sua CLI. Regole e limiti sono in [esterni/README.md](esterni/README.md).

- Il collegamento sta nel vault locale, quindi a vault chiuso o app bloccata non si chiede nulla al vault esterno. Se il vault si chiude mentre la CLI risponde, la password si scarta.
- La password si legge a ogni connessione e resta in Rust. Nessuna cache.
- L'interfaccia riceve solo titolo, utente e URL delle voci trovate.

## Dati modificati nell'app

Host, utente e descrizione scritti nell'app stanno in `Nodo::propri`, separati dal file Xshell importato, che resta com'era. Nome e protocollo si cambiano sul nodo: l'identificatore non dipende dal nome, quindi segreti e reimport ritrovano la sessione. Un utente proprio diverso da quello del profilo sposta la password dal profilo alla sessione (`Nodo::password_propria`). Con almeno un dato proprio l'archivio è in versione 3; prima di ogni passaggio di versione resta una copia (`archivio.v1.json`, `archivio.v2.json`).

Un nodo sta nell'albero o nel cestino (`core/src/cestino.rs`), mai in entrambi, e conserva l'identificatore: ripristinandolo ritrova i suoi segreti. Svuotando il cestino resta l'elenco `tolti`, identificatore e percorso di ciò che arrivava da Xshell, perché un reimport non lo riporti senza chiederlo. I nodi creati nell'app hanno il prefisso `osf-`, che un import non può produrre. I segreti si tolgono dal vault prima di svuotare; a vault chiuso non si svuota.

## Passi dopo il login (R10)

Il core conserva la lista dei passi, il modulo Rust `accesso/` la esegue. Regole e limiti sono in [accesso/README.md](accesso/README.md).

- La lista è una proprietà ereditabile con un tipo proprio (`Nodo::passi`): prima di una modifica o di uno spostamento va mostrata anche `Albero::anteprima_passi`.
- Un passo segreto contiene solo la fonte: password del profilo o risposta propria. Il segreto è legato all'identificatore del passo, unico in tutto l'albero.
- Il motore sta tra la shell e l'interfaccia, dentro Rust. Terminale, registrazione e agenti ricevono l'output già mascherato.
- Nell'app il motore lavora in `app/rust/src/esecuzione.rs`, tra la lettura della shell e l'invio dei tasti. Dart dice quali dati ha digitato l'utente: le risposte automatiche del terminale non fermano la sequenza.
- Le risposte salvate si leggono dal vault solo al loro turno. A Dart arriva solo se ci sono.
- Con almeno una lista l'archivio passa alla versione 2, che le app precedenti rifiutano. Una copia della versione 1 resta in `archivio.v1.json`.
- I Login Prompts si rileggono dai file di Xshell: l'archivio ne ha svuotato le risposte, anche quelle visibili.

## Accesso per agenti AI (R17)

Un modulo Rust `osf-agent` nel core espone le sessioni come server [MCP](https://modelcontextprotocol.io/specification) (Model Context Protocol). L'app resta l'unico punto che apre connessioni e risolve credenziali: l'agente vede solo finestre, testo e stato.

- Trasporto: l'app ascolta su una named pipe Windows (socket Unix altrove) accessibile al solo utente. Un piccolo eseguibile `osf-mcp` fa da ponte stdio, così i client MCP (Claude Code, Claude Desktop) lo avviano come un normale server locale. Nessuna porta TCP aperta.
- Abbinamento: al primo collegamento l'app mostra il nome del client e chiede conferma; il token emesso si revoca dalle impostazioni.
- Strumenti: `list_sessions`, `open_session`, `read_screen`, `read_scrollback` (con cursore), `send_input`, `wait_for` (testo o regex, timeout), `close_session`. Le risposte usano gli id stabili di sessione e finestra.
- Filtro dei segreti: il terminale marca le regioni digitate con eco disattivato e i passi Expect/Send nascosti; il modulo le sostituisce con un segnaposto prima di rispondere.
- Consenso e audit: livello risolto come le altre proprietà R02 (globale, cartella, sessione), con la finestra aperta che può solo restringerlo; ogni `send_input` passa da un controllo su lock, modalità collega, lista dei comandi da confermare e limite di frequenza, poi viene scritto nel log di audit.

## Passaggio delle sessioni a mobile (R18)

Il PC genera una coppia di chiavi effimera X25519 e un codice monouso, e mostra un QR con versione, codice, chiave pubblica e indirizzo (IP locale e porta, oppure id di una casella sul server di sync). Il telefono si collega, completa lo scambio di chiavi e entrambi mostrano un codice di verifica di 6 cifre derivato dalla chiave di sessione. Solo dopo la conferma su entrambi i lati il PC invia, con cifratura autenticata, un pacchetto con id stabili delle sessioni, layout e metadati delle finestre e, se scelti, scrollback e history. Il telefono riapre le connessioni con le proprie credenziali. Il canale si chiude dopo il trasferimento e le chiavi effimere vengono cancellate. Libreria di riferimento da valutare: Noise (pattern con PSK dal QR) o un PAKE come SPAKE2, scelti con la stessa verifica di licenza e manutenzione delle altre dipendenze.

## Aggiornamenti (R19)

Il crate `aggiornamento/` controlla l'elenco firmato delle versioni e prepara quella nuova accanto all'app; un eseguibile separato, `osf-aggiorna`, scambia le cartelle mentre l'app è chiusa e torna indietro se la versione nuova non conferma l'avvio. Zip ed elenco stanno in un repo pubblico, firmati da un workflow con approvazione. L'installer Windows (`app/installer/`) mette l'app in una sottocartella tutta sua, così lo scambio funziona allo stesso modo per la versione installata e per quella portatile. Vale solo per Windows: su Android e iOS gli aggiornamenti passano dai rispettivi canali.

## Sincronizzazione

Prima proposta con WebDAV via HTTPS e cifratura autenticata lato client. Sincronizzare identificatori, gerarchia e sole proprietà esplicite. Escludere i segreti per impostazione iniziale. Usare un archivio nativo separato dagli originali Xshell.

Conservare la revisione di partenza. Scrivere con ETag forte e [If-Match](https://www.rfc-editor.org/rfc/rfc9110.html#section-13.1.1). Se la precondizione fallisce, rileggere e confrontare base, copia locale e remota. Richiedere conferma per conflitti, eliminazioni contro modifiche e cambi di identità ereditata. Se il server non garantisce scritture condizionali sospendere la scrittura automatica.

Aggiornare all'apertura e su richiesta. Su [iOS](https://developer.apple.com/documentation/backgroundtasks/choosing-background-strategies-for-your-app) prevedere sospensioni. Mostrare lo stato reale della connessione e offrire riconnessione esplicita senza ripetere comandi.
