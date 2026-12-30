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
- Con una chiave in Dashlane il profilo conserva identificativo e titolo della nota. La chiave la legge `esterni/` e passa a `osf-ssh` come testo in memoria. `profili.json` è in versione 4 solo se un profilo usa questo metodo.

## Integrazioni da provare

Su Windows la [CLI Dashlane](https://cli.dashlane.com/install) è in uso dalla 0.1.28. Su Android e iOS provare [Autofill](https://support.dashlane.com/hc/en-us/articles/360017489860-Features-available-in-Dashlane) nei moduli dell'app. Verificare se serve selezione manuale per distinguere host diversi. Le chiavi SSH si leggono da note sicure dalla 0.1.51. Il vault locale deve funzionare anche senza Dashlane.

## Vault locale (R04)

Il modulo Rust `vault/` conserva i segreti in `vault.osf`, accanto all'archivio. Formato, regole e limiti sono in [vault/README.md](vault/README.md).

- Apertura con password principale; dalla 0.1.30 Windows Hello lo riapre, dopo almeno uno sblocco con password a ogni avvio dell'app. Hello firma un valore casuale e dalla firma si ricava la chiave che cifra quella del vault, solo in memoria (`vault/src/rapido.rs`). Chi firma sta dietro un'interfaccia piccola (`app/rust/src/hello.rs`), da sostituire su Linux con TPM o FIDO2.
- Dalla 0.1.72, se l'utente lo sceglie, il vault si apre da solo all'avvio: `vault-avvio.json` tiene la chiave cifrata con un valore che custodisce il sistema operativo (`vault/src/avvio.rs`, `app/rust/src/custode.rs`: DPAPI o Secret Service). È un file locale, fuori da sincronizzazione e copie di aggiornamento. Chiudere il vault dall'app butta la copia.
- Ogni segreto appartiene a un profilo o a una sessione tramite identificatore stabile. Il profilo riceve l'identificatore in `profili.json` al primo segreto salvato e lo conserva se cambia nome.
- L'app chiede il segreto indicando la destinazione. Se protocollo, host o porta non sono approvati il vault rifiuta e l'app chiede conferma.
- Il segreto passa dal vault al protocollo dentro Rust; l'interfaccia maneggia solo riferimenti, tranne quando l'utente lo digita.
- Una password può stare in un vault esterno: il vault locale ne conserva solo il collegamento, con gli host approvati. Vedi sotto.

## Vault esterni (R04)

Il modulo Rust `esterni/` legge password e chiavi SSH da altri gestori dietro l'interfaccia `VaultEsterno` (stato, ricerca, password, note con una chiave, chiave, sincronizzazione). Il primo è Dashlane, tramite la sua CLI. Regole e limiti sono in [esterni/README.md](esterni/README.md).

- Il collegamento sta nel vault locale, quindi a vault chiuso o app bloccata non si chiede nulla al vault esterno. Se il vault si chiude mentre la CLI risponde, la password si scarta.
- La password si legge a ogni connessione e resta in Rust. Nessuna cache.
- L'interfaccia riceve solo titolo, utente e URL delle voci trovate.

## Dati modificati nell'app

Host, utente e descrizione scritti nell'app stanno in `Nodo::propri`, separati dal file Xshell importato, che resta com'era. Nome e protocollo si cambiano sul nodo: l'identificatore non dipende dal nome, quindi segreti e reimport ritrovano la sessione. Un utente proprio diverso da quello del profilo sposta la password dal profilo alla sessione (`Nodo::password_propria`). Con almeno un dato proprio l'archivio è in versione 3; prima di ogni passaggio di versione resta una copia (`archivio.v1.json`, `archivio.v2.json`).

Un nodo sta nell'albero, tra gli archiviati o nel cestino (`core/src/cestino.rs`), in un posto solo, e conserva l'identificatore: ripristinandolo ritrova i suoi segreti. Archiviati e cestino sono lo stesso elenco, distinto dal campo `luogo` (formato 11); un'archiviata si cancella solo passando dal cestino. Svuotando il cestino resta l'elenco `tolti`, identificatore e percorso di ciò che arrivava da Xshell, perché un reimport non lo riporti senza chiederlo. I nodi creati nell'app hanno il prefisso `osf-`, che un import non può produrre. I segreti si tolgono dal vault prima di svuotare; a vault chiuso non si svuota.

Un host disattivato ha la proprietà ereditabile `Stato` con valore `disattivato` (0.1.55, formato 12, scritto solo se usato). `Albero::cambia_stato` cambia un nodo o una cartella in un solo passo annullabile. L'app la rilegge subito prima di ogni collegamento, anche per gli agenti AI: è un freno dell'interfaccia contro gli sbagli, non un controllo di accesso.

## Quick Commands (R07)

Gli insiemi stanno in `quick_commands.json`, accanto all'archivio (`core/src/comandi.rs`); l'albero contiene solo il nome dell'insieme, nella proprietà ereditabile `QuickCommands` (0.1.59, formato 13, scritto solo se usato). Una rinomina aggiorna file e albero insieme, e se una delle due scritture fallisce l'altra torna com'era. Destinatari, conferma ed esclusioni sono quelli di «Componi e invia», compreso il blocco di sessione nel ponte Rust.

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

Il crate `mcp/` (`osf-mcp`) espone le sessioni come server [MCP](https://modelcontextprotocol.io/specification) (Model Context Protocol). L'app resta l'unico punto che apre connessioni e risolve credenziali: l'agente vede solo finestre, testo e stato.

**Tappa 1, sola lettura (0.1.36):**

- Trasporto: l'app ascolta su una named pipe Windows (socket Unix altrove) accessibile al solo utente, con un nome casuale a ogni avvio. L'eseguibile `osf-mcp` fa da ponte stdio, così i client MCP (Claude Code, Claude Desktop) lo avviano come un normale server locale. Nessuna porta TCP aperta. Il ponte parla sia la revisione MCP 2026-07-28, senza stato, sia le precedenti con `initialize`.
- Abbinamento: al primo collegamento l'app mostra il nome dichiarato dal client e chiede conferma. Il token lo genera il ponte e resta tra i dati dell'utente; l'app ne conserva solo l'impronta SHA-256 e lo revoca dalla finestra Agenti AI.
- Strumenti: `list_sessions`, `read_screen`, `read_scrollback` con cursore. Gli id delle finestre cambiano a ogni avvio dell'app.
- Consenso: proprietà ereditabile «accesso AI» (R02), consenso globale con la password principale, scelta della singola finestra. L'interfaccia lo ricalcola a ogni richiesta; il server controlla abbinamento e blocco (R15) prima e dopo ogni lettura.
- Filtro dei segreti, prima che il testo lasci l'app: password e passphrase dell'accesso, risposte senza eco e segreti dei passi arrivano da Rust; ciò che si digita senza eco si riconosce confrontando i tasti con lo schermo. Di ogni segreto si tengono solo lunghezza e impronta con chiave casuale. Limiti in [mcp/README.md](mcp/README.md#limiti).

**Tappa 2, invio di comandi (0.1.41):**

- Strumenti: `run_command` (una riga, poi l'attesa del prompt), `send_keys` (tasti con un nome, niente testo libero), `wait_for` (testo esatto o prompt).
- Consenso per scheda e solo in memoria (dalla 0.1.49 le schede aperte da un agente partono con quello scelto dall'utente). Il consenso globale e quello dell'albero valgono per la lettura; dove l'albero dice «sola lettura» o «mai» la scheda non può permettere di scrivere.
- Il percorso di un invio sta in `mcp/src/app.rs`: consenso, blocco e impedimenti; giudizio di `rischio.rs`; conferma dell'utente se serve; di nuovo i controlli; riga nel registro, senza la quale non parte nulla; scrittura. Un client che annulla o sparisce chiude la richiesta di conferma.
- L'app scrive sul canale SSH senza passare dalla tastiera del terminale: niente diretta verso altre schede, e il testo dell'agente non si confonde con ciò che digita l'utente. Non scrive con una riga a metà, con i passi dopo il login in corso o quando il server chiede un segreto (`app/lib/mcp_invio.dart`).
- Dalla 0.1.54 l'utente può sospendere le conferme per 10 minuti in una scheda, dalla 0.1.66 anche finché la chiude. Lo stato sta nell'interfaccia, in memoria, come gli altri consensi; il server lo rilegge a ogni invio e chiede comunque ciò che `rischio.rs` segna come `sempre` (cancellazioni, dischi, spegnimenti, comandi che non si vedono).
- Dalla 0.1.70 il «controllo completo» salta ogni conferma. È un campo a parte (`completo`), non un altro valore di `Invio`: un ponte di una versione prima lo ignora. Quello di una scheda non si salva; dalla 0.1.71 si salva la scelta per le schede aperte da un agente (`aperte_completo` in `agenti.json`, scritto solo se acceso: una versione prima non legge il file e riparte senza consensi né abbinamenti). Blocco e disconnessione lo tolgono. Gruppi e aree non hanno un permesso proprio: il loro menu scrive quello delle schede aperte in quel momento.
- La fine di un comando si riconosce dal ritorno del prompt, cifre a parte. In dubbio la risposta dice `still_running`.

**Tappa 3, apertura di sessioni (0.1.49):**

- Strumenti: `list_openable_sessions` (solo percorsi) e `open_session`. Vale solo per le sessioni SSH con «accesso AI» su «può aprirle», valore della stessa proprietà ereditabile; un'app precedente lo legge come «mai».
- Nessuna conferma, per scelta dell'utente. In cambio: riga nel registro prima di aprire, 5 aperture al minuto, scheda in secondo piano senza prendere la tastiera, nessuna finestra di domanda. Dove servirebbe l'utente l'accesso si ferma con `ServeUtente`.
- Le schede aperte da un agente partono con il permesso di scrittura scelto in Agenti AI, salvato in `agenti.json`. Il valore di serie conferma i soli comandi a rischio.

**Da decidere:** chiusura di sessioni, invio per cartella, elenco dei comandi a rischio modificabile.

## Passaggio delle sessioni a mobile (R18)

Il PC genera una coppia di chiavi effimera X25519 e un codice monouso, e mostra un QR con versione, codice, chiave pubblica e indirizzo (IP locale e porta, oppure id di una casella sul server di sync). Il telefono si collega, completa lo scambio di chiavi e entrambi mostrano un codice di verifica di 6 cifre derivato dalla chiave di sessione. Solo dopo la conferma su entrambi i lati il PC invia, con cifratura autenticata, un pacchetto con id stabili delle sessioni, layout e metadati delle finestre e, se scelti, scrollback e history. Il telefono riapre le connessioni con le proprie credenziali. Il canale si chiude dopo il trasferimento e le chiavi effimere vengono cancellate. Libreria di riferimento da valutare: Noise (pattern con PSK dal QR) o un PAKE come SPAKE2, scelti con la stessa verifica di licenza e manutenzione delle altre dipendenze.

## Aggiornamenti (R19)

Il crate `aggiornamento/` controlla l'elenco firmato delle versioni e prepara quella nuova accanto all'app; un eseguibile separato, `osf-aggiorna`, scambia le cartelle mentre l'app è chiusa e torna indietro se la versione nuova non conferma l'avvio. Zip ed elenco stanno in un repo pubblico, firmati da un workflow con approvazione. L'installer Windows (`app/installer/`) mette l'app in una sottocartella tutta sua, così lo scambio funziona allo stesso modo per la versione installata e per quella portatile. Su Fedora l'app installata dal pacchetto fa ricontrollare e installare l'`.rpm` a un piccolo programma avviato da root con `pkexec`, dopo la password. Su Android e iOS gli aggiornamenti passano dai rispettivi canali.

## Sincronizzazione

Il deposito è un repo GitHub **privato** dell'utente, diverso da quello del codice, con un solo file cifrato sul dispositivo. Il motore è nel crate `sincronia/` (`osf-sincronia`), collegamento a GitHub compreso: regole, formato e limiti sono in [sincronia/README.md](sincronia/README.md). L'app decide quando sincronizzare e mostra stato e domande (`app/lib/sincronia*.dart`).

- **Cosa:** cartelle, sessioni, archiviati e cestino, profili, Quick Commands, impronte dei server e collegamenti alle voci di Dashlane. Restano locali password, host approvati, percorsi delle chiavi su file, aspetto (`ui.json`) e agenti abbinati.
- **Unione:** campo per campo, fra ultima versione comune, locale e remota. In conflitto ognuno tiene il suo valore finché l'utente non sceglie; il resto continua a passare. Alla prima unione manca una versione comune, quindi ogni differenza è una domanda.
- **Scrittura:** si pubblica indicando la versione di partenza. Se nel frattempo è cambiata si rilegge e si unisce di nuovo. Il trasporto sta dietro un'interfaccia: un server WebDAV con scritture condizionali ([If-Match](https://www.rfc-editor.org/rfc/rfc9110.html#section-13.1.1)) resta possibile.
- **Versioni:** il file dichiara i formati che servono per leggerlo, i più bassi che bastano. Un'app più vecchia si ferma senza leggere né scrivere.
- **Identità ereditata:** un profilo o un host cambiato altrove arriva senza domande, ma gli host approvati restano locali: prima di inviare una password alla nuova destinazione il vault chiede conferma.
- **Accesso:** un token per dispositivo, limitato al repo dei dati. Token e chiave del file stanno nel vault. A ogni lettura si controlla che il repo sia ancora privato.

- **Vault chiuso:** i collegamenti a Dashlane stanno nel vault. Quando è chiuso il dispositivo non sa quali ha: li lascia fuori dall'unione, senza riceverli né toglierli agli altri.
- **Ripristino:** le versioni sono i commit del repo. Tornare a una è una modifica locale come le altre, che il giro successivo pubblica: la cronologia non si riscrive.
- **Chiave:** cambiarla cifra di nuovo il file e aumenta la generazione. Gli altri dispositivi non lo aprono più finché non ricevono il codice nuovo; la loro versione comune resta, quindi non serve una nuova prima unione.

Su [iOS](https://developer.apple.com/documentation/backgroundtasks/choosing-background-strategies-for-your-app) prevedere sospensioni. Mostrare lo stato reale della connessione e offrire riconnessione esplicita senza ripetere comandi.
