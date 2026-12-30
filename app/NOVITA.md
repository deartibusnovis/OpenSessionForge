## 0.1.73 · 2026-12-30

- Terminale: quando lo schermo viene pulito (`clear`, Ctrl+L) spariscono anche i segni arancio dei comandi scritti da un agente AI. Prima restavano su righe vuote o su testo nuovo. Lo stesso vale per il testo selezionato.
- I segni arancio non compaiono più sopra i programmi a tutto schermo, come vim o htop; all'uscita tornano al loro posto.

## 0.1.72 · 2026-12-30

- Opzioni › Blocco e sicurezza, «Tieni chiuso il vault all'avvio»: è come prima finché resta la spunta. Se la togli, dal prossimo avvio il vault si apre da solo, senza password principale. Per toglierla la password serve una volta. Vale su questo PC e non passa dalla sincronizzazione.
- La chiave la protegge il tuo account di Windows, o il portachiavi del desktop su Linux. Chi usa il tuo account, o un programma malevolo che ci gira, può quindi usare le password salvate.
- Se chiudi il vault a mano, a tempo o bloccando l'app, al prossimo avvio la password serve ancora. Bloccare lo schermo del PC non cambia la scelta.

## 0.1.71 · 2026-12-29

- Strumenti › Agenti AI, «Sessioni aperte da un agente»: anche qui c'è in rosso «Controllo completo», con il secondo avviso. Le schede che un agente apre da sé non chiedono mai conferma, nemmeno per le cancellazioni. Riguarda solo le sessioni con «accesso AI» su «Può aprirle».
- Questa scelta resta anche dopo un riavvio dell'app. Si toglie scegliendone un'altra, spegnendo «Accetta agenti AI» o con «Scollega tutto». Sulla singola scheda finisce come prima: blocco, connessione caduta o «Togli il controllo completo».

## 0.1.70 · 2026-12-29

- Opzioni › Schede, «X delle schede»: a sinistra come prima, oppure a destra dopo il nome. Vale su questo PC.
- Agenti AI, nuova scelta in rosso «Controllo completo»: l'agente non chiede mai conferma, nemmeno per cancellazioni, dischi e riavvii. È pericolosa: un secondo avviso elenca le schede, e Invio annulla.
- «Lascia scrivere l'agente AI...» ora c'è anche nel tasto destro di gruppi e aree di lavoro, con tutte e tre le scelte. Vale per le sessioni SSH aperte in quel momento, non per quelle che arrivano dopo. «Non lasciare più scrivere l'agente AI» lo toglie a tutte insieme.
- Il segno sulla scheda diventa rosso pieno, «AI · controllo completo»; un pallino rosso segna il gruppo e l'area. Un clic sul segno scollega l'agente, «Togli il controllo completo» nel tasto destro torna a confermare i comandi a rischio.
- Finisce se blocchi la scheda o l'app, se la connessione cade o se chiudi la scheda, e non si salva. Le password chieste dal server le digiti sempre tu, e dove l'albero dice «sola lettura» l'agente non scrive. Ogni comando è nel registro come «controllo completo».
- Dopo l'aggiornamento riavvia il programma dell'agente, per esempio Claude Desktop.

## 0.1.69 · 2026-12-28

- Opzioni › Schede, «Premendo la X della finestra»: chiude l'app (come prima), la riduce a icona, oppure su Windows la nasconde vicino all'orologio. Con le ultime due le sessioni restano collegate.
- Nascosta vicino all'orologio: un clic sull'icona riapre la finestra, il tasto destro dà «Apri OpenSessionForge» ed «Esci». Anche rilanciando l'app torna quella già aperta. Windows 11 può mettere l'icona sotto la freccetta «^»: da lì si trascina fuori.
- Chiudono sempre davvero File › Esci, l'aggiornamento e «Chiudi l'app con l'ultima scheda».
- Sincronizzazione: la barra in basso dice a che ora è riuscita l'ultima, anche quando manca la rete.

## 0.1.68 · 2026-12-28

- Fedora: l'app avvisa quando esce una versione nuova e si aggiorna con un clic, come su Windows. Il sistema chiede la password, installa il pacchetto e l'app si riapre. Se annulli non cambia niente.
- Fedora: il titolo della finestra mostra anche la versione, come su Windows.
- Il pacchetto .rpm per Fedora ora si scarica dalla stessa pagina delle versioni Windows.

## 0.1.67 · 2026-12-28

- Sincronizzazione: le password collegate a Dashlane si ritrovano sugli altri PC. Passa solo il collegamento alla voce, mai la password: serve Dashlane attivo anche lì, e la prima volta l'app chiede l'ok per ogni server. Una password salvata nel vault di un PC resta com'è.
- Versioni precedenti (Strumenti › Sincronizzazione › Impostazioni): scegli una versione, vedi cosa torna, sparisce e cambia, e la ripristini. Prima l'app salva una copia dei dati di adesso.
- «Cambia la chiave...», se hai perso un PC o qualcuno può aver visto il codice di recupero. Gli altri PC si fermano finché non inserisci il codice nuovo.
- Se il file nel repo sparisce o torna a una versione vecchia, puoi ripartire dai dati di un PC. L'app non lo fa mai da sola.
- Aggiorna tutti i PC: appena c'è una password collegata a Dashlane, quelli con la 0.1.65 e la 0.1.66 smettono di sincronizzare e chiedono una versione più recente. I loro dati restano.
- Tasto destro su un'area di lavoro: «Chiudi tutte le schede» la svuota e lascia l'area con i suoi collegamenti. Se qualche sessione è collegata chiede conferma. Dentro «Elimina», la voce che chiude anche le schede ora si chiama «Chiudi anche le schede».
- Desktop remoto: con gli appunti del PC svuotati, l'app e il desktop remoto si scambiavano richieste di continuo.

## 0.1.66 · 2026-12-27

- Agenti AI: nella finestra che chiede se un comando può partire, accanto a «Consenti per 10 minuti» c'è «Consenti sempre». Vale solo per quella scheda, finché la chiudi o chiudi l'app. Resta anche se la connessione cade e la riapri; con la scheda bloccata l'agente è fermo, poi riprende.
- Il segno sulla scheda diventa «AI attiva · senza conferme». Per tornare a confermare: tasto destro sulla scheda › «Torna a confermare i comandi dell'agente AI».
- Cancellazioni, dischi, riavvii e spegnimenti si confermano comunque, ogni volta. Nel registro i comandi partiti senza chiedere sono «consentito senza conferma e inviato», anche nei 10 minuti.
- Corretto: il segno AI nell'intestazione della sessione restava fermo quando cambiavi i permessi dell'agente, mentre quello sulla scheda era giusto. Ora dicono la stessa cosa.

## 0.1.65 · 2026-12-27

- Sincronizzazione fra i tuoi PC: cartelle, sessioni, profili, Quick Commands e impronte dei server passano da un PC all'altro attraverso un tuo repo GitHub privato, in un unico file cifrato qui. Password, chiavi e aspetto restano su ogni PC. Si attiva da Strumenti › Sincronizzazione, che guida nella creazione di repo e token.
- Parte da sola: aprendo il vault, poco dopo ogni modifica, ogni 5 minuti e chiudendo l'app. Lo stato si vede in basso a destra; Ctrl+Maiusc+Y sincronizza subito.
- Se la stessa voce cambia su due PC, l'app chiede quale versione tenere. Finché non scegli ognuno tiene la sua.
- Prima di attivarla aggiorna l'app su tutti i PC: le versioni precedenti non aprono un vault che contiene la chiave della sincronizzazione.

## 0.1.64 · 2026-12-27

- La barra dei Quick Commands mostra sempre tutti i comandi: quando la finestra si stringe vanno a capo su più righe, quando si allarga la barra torna a una riga. Prima quelli in più si raggiungevano con la rotella.

## 0.1.63 · 2026-12-27

- La griglia scorre: se le sessioni sono più di quelle che ci stanno, compare la barra a destra. Prima restavano fuori.
- Un riquadro della griglia non scende sotto 46 colonne × 11 righe del terminale. La misura si cambia in Opzioni › Schede.
- Le schede nuove entrano da sole in fondo alla griglia, anche quelle aperte da un agente AI o con «Apri tutti gli hosts», che non spostano la vista né la tastiera. Chiudendone una, le altre si ricompattano. Smette quando dividi o sposti i riquadri a mano, o con «Riquadro singolo»; scambiarne due non la ferma.
- Clic su un host nell'elenco, o su una linguetta: la griglia scorre, in su o in giù, fino al suo riquadro. Se l'host ha più sessioni, ogni clic passa alla successiva.
- Rotella: sopra un terminale scorre il terminale. La griglia scorre con Maiusc+rotella ovunque, o con la rotella sulle barre del titolo.
- Icona per lo schermo intero di tutta l'app in alto a destra, come Ctrl+Maiusc+F11.

## 0.1.62 · 2026-12-27

- I pannelli senza puntina (Sessioni, Dettagli, Proprietà) si richiudono da soli tre secondi dopo che il mouse è uscito dal pannello e dalla linguetta. Se rientri, il conto riparte da capo. Con la puntina restano aperti.
- Il conto aspetta se c'è un menu o una finestra aperti, se stai modificando un campo o ridimensionando il pannello. Aprire una sessione, un clic fuori ed Esc li chiudono subito, come prima.
- Quick Commands: anche la barra ha la puntina, in fondo a destra. Fissata sta sotto i terminali come prima; senza puntina si apre sopra, non cambia la misura dei terminali e si richiude da sola. Parte fissata.
- Con la barra non fissata, Ctrl+F1...F12 mandano i comandi anche quando si è richiusa.
- Quick Commands: «Insieme» si chiama ora «Gruppo di comandi».
- «Usa in...», nella finestra dei Quick Commands, associa un gruppo di comandi a cartelle, aree di lavoro e gruppi di schede: la barra lo mostra da sola. Se una scheda ne ha più d'uno vince quello scelto a mano, poi il gruppo di schede, la sessione o la cartella, e per ultima l'area.

## 0.1.61 · 2026-12-27

- Il gruppo scelto dal tasto destro su una scheda, o dal menu Schede, ora si salva sulla sua sessione: torna quando la riapri, dai Recenti o dall'elenco, e dopo un riavvio. Prima valeva solo per quella scheda e si perdeva chiudendola.
- «Annulla» rimette com'era. «Come la cartella» toglie il gruppo dato alla sessione. Nome e colore restano della sola scheda.
- Quick Commands: una linguetta in fondo al bordo destro, sempre visibile, apre e chiude la barra. Se non hai ancora comandi, la barra propone «Crea...» e «Importa da Xshell...»; il primo insieme creato da lì vale subito per la scheda attiva.

## 0.1.60 · 2026-12-25

- Collegando una cartella o una sessione a un'area di lavoro, le schede già aperte di quegli host ci passano subito, senza scollegarsi. Prima valeva solo per quelle aperte dopo.
- Le schede che hai spostato a mano restano dove le hai messe. Se si sposta la scheda che stai guardando, la vista la segue; altrimenti resta dov'è.
- «Annulla» riporta le schede dov'erano. Togliendo il collegamento, invece, restano dove sono.
- Tasto destro su una scheda: «Area di lavoro» è un sottomenu con le aree che ci sono, la spunta su quella attuale e «Nuova area...». Prende il posto di «Sposta in un'altra area...».
- Lo stesso sottomenu c'è sul tasto destro di cartelle e sessioni.
- «Elimina», sul tasto destro di un'area, fa scegliere tra «Lascia schede aperte» e «Chiudi tutte le schede». Ora si elimina anche un'area collegata a una cartella: una conferma dice quale collegamento si toglie, e «Annulla» lo rimette.
- «Invia a»: l'area è un pulsante con il suo nome, per esempio «Area Casa», e sostituisce «Tutte quelle dell'area». «Solo ...» diventa «Scheda attiva: ...»; Gruppo e Colore compaiono solo se qualche scheda ne ha uno.
- Gruppi: un clic sull'etichetta nasconde linguette e riquadri del gruppo, e gli altri prendono lo spazio; il successivo rimette tutto dov'era. Prima ciò che era in vista restava fuori e il risultato cambiava ogni volta. Le sessioni restano collegate.
- Il «−» di un riquadro ora lo mette da parte: un clic sulla sua linguetta lo riporta dov'era, con le stesse misure, senza prendere il posto di un altro.
- Il clic su un host nell'elenco fa lampeggiare anche il bordo della sua sessione, non solo la linguetta.
- La riga azzurra dell'area attiva sta sopra il nome.
- Quick Commands su più righe: ogni riga parte quando il terminale è pronto. Prima, se una riga faceva una domanda e la successiva era la risposta, il comando restava fermo. Ctrl+C ferma le righe non ancora partite.

## 0.1.59 · 2026-12-24

- Quick Commands: una barra sotto i terminali con i comandi pronti da un clic, raccolti in insiemi con un nome (per esempio Linux, Rete, Web). Si creano in Strumenti › «Quick Commands...» e la barra compare con il primo insieme.
- L'insieme si imposta su una cartella e vale per tutto il contenuto, oppure su una sola sessione: è la proprietà «quick commands». La barra segue la scheda attiva; dal nome a sinistra se ne sceglie un altro solo per quella scheda.
- Ogni comando ha la sua destinazione: scheda attiva, gruppo, stesso colore o tutta l'area. Verso più schede si conferma la prima volta e quando cambia chi riceve; a richiesta, ogni volta.
- Ctrl+F1 ... Ctrl+F12 lanciano i primi dodici. Si spengono in Opzioni › Terminale, se servono al server.
- File › Importa › «Quick Commands da Xshell...» porta gli insiemi di Xshell e li imposta sulle cartelle e sessioni che li usano, con anteprima. I file di Xshell non si toccano.
- I comandi stanno in chiaro sul disco: non metterci password. Dopo il primo insieme impostato le versioni precedenti non leggono più l'archivio.

## 0.1.58 · 2026-12-24

- Menu Visualizza più corto: le voci simili stanno insieme in Pannelli, Disposizione, Area di lavoro, Schermo intero e Carattere.
- Menu Schede, allo stesso modo: Connessione, Gruppo, Duplica, Vai a e Chiudi. «Gruppo» prima mancava: porta la scheda attiva in un gruppo e ha i comandi per tutto il gruppo, gli stessi del tasto destro sulla scheda.
- Registra, Blocca sessione, «Invia a» e Archivio restano a un clic, come «Ferma la digitazione in diretta» mentre scrivi in più sessioni. Le scorciatoie da tastiera non cambiano.

## 0.1.57 · 2026-12-24

- Digitazione in diretta: per uscire c'è un pulsante bianco «Ferma invio» sulla barra rossa. Ctrl+Maiusc+I vale ancora.
- La barra dice solo quante sessioni ricevono. La freccia apre l'elenco dei nomi; Esc o un clic fuori lo chiudono. Mentre è aperto la tastiera resta al terminale, quindi ciò che scrivi continua ad andare a tutte.
- «Digita in diretta» chiude il riquadro «Scrivi o incolla qui», che non ricompare più quando fermi l'invio. Il testo che c'era non parte e non si perde: lo ritrovi riaprendo il riquadro con Ctrl+Maiusc+I, finché non chiudi l'app.

## 0.1.56 · 2026-12-24

- Proprietà: si vedono solo le righe con un valore. Quelle vuote stanno in fondo sotto «Altro», con il loro numero: la freccia le apre e le richiude, e la scelta si ricorda.
- Appena dai un valore a una riga di «Altro», esce e si mette tra quelle in vista; se lo togli, torna sotto. Un valore tolto apposta su una sessione o una cartella resta in vista.

## 0.1.55 · 2026-12-24

- «Disattiva host» dal tasto destro su una sessione o su una cartella: gli host diventano grigi e non si collegano, nemmeno da un agente AI. Le schede già aperte restano collegate, ma non si riconnettono. «Attiva host» li riporta; in una cartella disattivata se ne può riattivare uno solo.
- «Apri tutti gli hosts» dal tasto destro su una cartella: apre uno dopo l'altro tutti gli host che contiene, anche nelle sottocartelle, tranne quelli disattivati e quelli già aperti. «Ferma», in basso, interrompe. Sopra i 10 chiede conferma.
- Un clic su un host dell'elenco porta alla sua scheda aperta, che lampeggia tre volte. Se le schede sono più di una, ogni clic passa alla successiva. Il doppio clic apre sempre una scheda nuova.
- Tasto destro sulla scheda: «Nome» ora è «Rinomina». «Ordinamento» mette le schede in ordine alfabetico o dall'ultima usata; la freccia dice il verso e un secondo clic lo inverte. «Gruppo» ha un sottomenu con i gruppi, «Nuovo gruppo» e le azioni sul gruppo.
- Dopo il primo host disattivato le versioni precedenti non leggono più l'archivio.

## 0.1.54 · 2026-12-24

- Agenti AI: nella finestra che chiede se un comando può partire c'è «Consenti per 10 minuti». Parte quello e poi, solo in quella scheda, anche i prossimi, senza chiedere. Vale per tutti i client abbinati.
- Cancellazioni, dischi, riavvii e spegnimenti si confermano comunque, ogni volta. Lo stesso per i comandi richiamati dalla cronologia e per Invio da solo, perché non si vede cosa eseguono.
- Il segno sulla scheda dice fino a che ora vale. Finisce prima se blocchi la scheda o l'app, se cade la connessione, se togli all'agente il permesso di scrivere, o dal tasto destro › «Torna a confermare i comandi dell'agente AI». Nel registro questi comandi sono «consentito per 10 minuti e inviato».
- Il segno sulle schede è più corto: «AI» se l'agente legge soltanto, «AI attiva» se può scrivere. Passandoci sopra dice cosa può fare.
- L'avviso su `pct exec`, `docker exec` e simili ora dice «esegue un comando dentro un container», e non più che ferma o cambia servizi. Se il comando dentro il container è a rischio, dice perché.

## 0.1.53 · 2026-12-23

- Una sessione si sposta trascinandola su un'altra cartella dell'elenco. La cartella d'arrivo si evidenzia; se è chiusa e ti fermi un attimo sopra, si apre. Vicino ai bordi l'elenco scorre, ed Esc lascia tutto com'era.
- Se profilo, porta o altri valori ereditati cambiano con la cartella nuova, prima vedi cosa cambia e confermi. Altrimenti si sposta subito, e per qualche secondo «Annulla» la riporta.
- Se nella cartella c'è già una sessione con quel nome, non si sposta e l'app lo dice. «Sposta in...» resta nel tasto destro.

## 0.1.52 · 2026-12-23

- Corretto: dopo un aggiornamento Claude Desktop o Claude Code potevano ripartire con il componente vecchio di OpenSessionForge, senza le funzioni nuove. Ora si rinnova a ogni avvio dell'app con gli agenti accesi, anche se qualche programma tiene ancora aperti quelli di prima. Il programma AI va comunque chiuso e riaperto.

## 0.1.51 · 2026-12-23

- Profili: nuovo metodo «Chiave da Dashlane». La chiave SSH sta in una nota sicura di Dashlane: OSF la legge quando ti connetti e la usa solo in memoria, senza scriverla su disco. Vale per SSH e SFTP.
- Nel profilo scegli la nota da un elenco che mostra solo quelle con una chiave privata, e solo il titolo. Se l'hai appena creata, premi «Aggiorna». Nella nota va tutto il testo del file, comprese le righe BEGIN ed END.
- Serve il vault di OSF aperto, come per le password da Dashlane. Se la chiave ha una passphrase, la chiede e può ricordarla nel vault.
- Dopo il primo profilo con questo metodo le versioni precedenti non leggono più i profili.

## 0.1.50 · 2026-12-23

- Linguette sui bordi della finestra, come in Xshell: Sessioni a sinistra, Proprietà a destra. Prendono il posto dei pulsanti Albero e Proprietà in alto.
- La puntina in cima al pannello lo fissa: resta aperto accanto alle sessioni, come prima. Senza puntina si apre sopra le sessioni, che non cambiano misura, e si richiude quando apri una sessione, con un clic fuori o con Esc.
- I dettagli sotto l'elenco hanno la loro linguetta, Dettagli, in basso a sinistra. Il riquadro è alto quanto le informazioni che mostra e non si ridimensiona più in altezza. Si apre anche da solo, con Sessioni chiuso.
- Nel menu Visualizza le voci Albero e Riepilogo ora si chiamano Sessioni e Dettagli. Ctrl+Maiusc+B apre e chiude Sessioni.
- Dopo l'aggiornamento i pannelli che avevi aperti sono già fissati.

## 0.1.49 · 2026-12-23

- Agenti AI: un programma come Claude può aprire da sé le sessioni SSH salvate, senza chiederti conferma, ma solo dove lo permetti: Proprietà di una cartella o di una sessione › accesso AI › «Può aprirle». Nell'elenco vede solo i nomi e le cartelle; le password non le vede mai.
- L'accesso lo fa OpenSessionForge. Se il vault è chiuso, manca la password, l'host è nuovo o il server chiede un codice, l'accesso si ferma e l'agente te lo riferisce: lo completi tu con «Riconnetti».
- La scheda si apre in secondo piano e non ti porta via la tastiera. Un avviso dice quale sessione è stata aperta, e il registro la riporta. Al massimo 5 aperture al minuto.
- In Strumenti › Agenti AI scegli come partono le schede aperte da un agente: sola lettura, scrittura con conferma di ogni comando, o scrittura con conferma dei soli comandi a rischio, che è il valore di serie.
- Agenti AI: Claude Desktop compare con il suo nome nell'abbinamento, nelle conferme, tra i client abbinati e nel registro, al posto di «local-agent-mode-...». Vale anche per le voci già registrate e non serve abbinarlo di nuovo.

## 0.1.48 · 2026-12-23

- Terminale SSH: Maiusc+Ins incolla e Ctrl+Ins copia la selezione. L'incolla è lo stesso di Ctrl+V: chiede conferma se il testo ha più righe e non parte se la sessione è bloccata.
- Prima questi tasti arrivavano al server come sequenze di controllo. Senza una selezione, Ctrl+Ins non fa nulla.

## 0.1.47 · 2026-12-23

- Archivio per le sessioni che non usi ma vuoi tenere: tasto destro su una sessione o una cartella › «Archivia». Spariscono dall'elenco con tutto il contenuto, e per qualche secondo «Annulla» le riporta. Le password restano nel vault e una scheda aperta resta collegata.
- Schede › Archivio le elenca con la cartella d'origine e la data, e le cerca anche dentro le cartelle archiviate. «Ripristina» le riporta dov'erano, anche se la cartella ha cambiato nome o non c'è più. «Elimina» le sposta nel Cestino: da lì spariscono per sempre solo quando lo svuoti.
- Reimportando da Xshell, le sessioni archiviate non tornano da sole: sono nell'elenco da cui scegli, come quelle eliminate.
- Dopo la prima archiviazione le versioni precedenti non aprono più l'archivio delle sessioni. Prima l'app ne salva una copia.

## 0.1.46 · 2026-12-23

- Schede SFTP: tasto destro sui file del server con Rinomina, Copia, Incolla ed Elimina. Da tastiera F2, Ctrl+C, Ctrl+V e Canc.
- Elimina chiede sempre conferma e dice quanti file e cartelle toglie. Sul server non c'è un cestino. Di un collegamento si toglie solo il collegamento.
- Incolla copia nella cartella aperta: in un'altra cartella del server, dal server al PC o dal PC al server. Nella stessa cartella la copia prende un altro nome, come «nota (2).txt». Le copie dentro il server passano dal PC, quindi un file grande richiede tempo.
- Sul pannello del PC il menu ha solo Copia e Incolla.

## 0.1.45 · 2026-12-23

- Tasto destro su una scheda › «Blocco per inattività»: scegli al volo 1, 5, 15 minuti o Mai solo per quella scheda. Vince su sessione e cartella finché la scheda resta aperta. Il menu mostra anche il tempo della sessione e da dove arriva, per esempio «5 minuti, da Home».
- «Salva sulla sessione», nello stesso menu, rende fisso il tempo scelto: è lo stesso valore che vedi in Proprietà.
- Opzioni › Blocco e sicurezza › «Blocca le sessioni»: il tempo per le sessioni che non ne hanno uno loro né della cartella. Di serie è «Mai». Queste sessioni hanno il cronometro in comune.

## 0.1.44 · 2026-12-23

- Opzioni è più bassa e larga, divisa in schede per tipologia: Schede, Terminale, Blocco e sicurezza, Caratteri, Aggiornamenti. I campi stanno affiancati e non serve scorrere. «Salva» vale per tutte le schede insieme.
- Ogni carattere sta su una riga con la sua dimensione e l'anteprima. Le scelte già salvate restano.

## 0.1.43 · 2026-12-23

- «Segreti salvati» ora si chiama «Segreti e collegamenti». Per le password lette da Dashlane la riga dice che la password resta lì: nel vault ci sono solo il collegamento alla voce e gli host approvati.
- Il suggerimento sul cestino dice cosa sparisce: con Dashlane il collegamento e gli host approvati, non la voce.

## 0.1.42 · 2026-12-23

- Schede SFTP: invertite le frecce sui pulsanti. «Copia sul server» ora punta in basso, «Copia sul PC» in alto. La copia funziona come prima.

## 0.1.41 · 2026-12-23

- Agenti AI: un programma come Claude Code ora può anche eseguire comandi, dove glielo permetti. Tasto destro sulla scheda › «Lascia scrivere l'agente AI...»: vale solo per quella scheda e finisce quando la chiudi. Tutto il resto resta in sola lettura.
- Scegli se confermare ogni comando, come consigliato, o solo quelli a rischio: cancellazioni, riavvii, servizi, pacchetti, permessi, dischi, scritture su file, script. L'app non può riconoscere tutto, per esempio un alias: sui server che contano conferma ogni comando.
- L'agente non scrive se la scheda è bloccata, se hai una riga a metà o se il server chiede una password: quella la digiti sempre tu.
- I comandi dell'agente sono evidenziati nel terminale, il segno «AI · scrive» diventa arancione, e ogni invio o rifiuto finisce nel registro in Strumenti › Agenti AI.

## 0.1.40 · 2026-12-23

- Una sessione scollegata si vede subito: scheda, barra del titolo, bordo e contenuto del terminale diventano grigi, e sulla scheda compare una catena spezzata. Vale anche se la connessione è caduta mentre era bloccata. Il testo resta leggibile e si può copiare; i colori tornano quando la sessione è di nuovo collegata.
- Corretto: accendendo «Accetta agenti AI» la finestra restava bassa e tagliava il comando da copiare.
- Agenti AI: messaggi più chiari al programma quando una finestra non ha ancora l'accesso o dopo «Scollega tutto».

## 0.1.39 · 2026-12-23

- Blocco per inattività: le sessioni che ereditano il tempo dalla stessa cartella hanno il cronometro in comune. Finché lavori in una restano aperte tutte, e quando ti fermi si bloccano insieme. Una sessione con un tempo suo conta da sola.

## 0.1.38 · 2026-12-23

- Menu più compatti: le righe sono alte 26 pixel invece di 40, nei menu in alto, nei sottomenu e nel tasto destro.
- Scegli i caratteri di menu, elenco delle sessioni e terminali in Strumenti › Opzioni, in fondo: famiglia tra quelle installate, dimensione e anteprima. Per i terminali l'elenco mostra solo i caratteri a larghezza fissa. La scelta vale subito, anche nelle schede aperte, e «Ripristina» torna ai caratteri di partenza.
- Ctrl+rotella cambia ancora la singola scheda; Ctrl+0 torna alla dimensione scelta in Opzioni.
- La X accanto a «Recenti» svuota l'elenco, e quello di File › Riapri recente. Non chiede conferma: per qualche secondo «Annulla» lo riporta. Le sessioni non si toccano.

## 0.1.37 · 2026-12-22

- Nuovo metodo di accesso «Agente SSH», accanto a password, chiave privata e interattiva: la chiave resta nell'agente (OpenSSH per Windows o Pageant) e l'app gli chiede solo la firma. Vale per SSH e SFTP.
- La chiave si sceglie da un elenco nel profilo, che ne ricorda soltanto l'impronta. Le sessioni la ereditano come sempre. Se il server chiede anche un codice OTP, arriva dopo la chiave.
- Se l'agente è spento o la chiave non è caricata l'app lo dice e si ferma: non ripiega sulla password.
- Dopo aver salvato un profilo con l'agente, le versioni precedenti non aprono più il file dei profili.

## 0.1.36 · 2026-12-23

- Agenti AI: un programma come Claude Code o Claude Desktop può leggere le finestre SSH che scegli tu, al posto di una connessione sua. Solo lettura: non scrive e non apre sessioni. Si accende da Strumenti › Agenti AI, dove trovi il comando da copiare; al primo collegamento l'app chiede se accettare il programma.
- Il consenso si dà per finestra (tasto destro sulla scheda), per cartella o sessione (Proprietà › accesso AI) o per tutte le sessioni SSH, con la password principale. «Mai» su una cartella vince su tutto.
- Una finestra collegata mostra «AI collegata»: un clic e la lettura finisce. «Scollega tutto» spegne l'accesso.
- L'agente non riceve le password con cui entri, le risposte dei passi dopo il login e ciò che digiti dove il server non lo mostra. Le finestre bloccate non si leggono. Il resto dello schermo arriva com'è: prima di collegare una finestra guarda cosa c'è nello scrollback.
- Se usi «accesso AI» su una cartella o una sessione, l'archivio passa a un formato che le versioni precedenti non aprono.
- Corretto: dopo `clear`, cambiare la larghezza del terminale poteva far ricomparire righe vecchie al posto di quelle nuove.

## 0.1.35 · 2026-12-23

- La X per chiudere è anche nella barra del titolo di ogni sessione, accanto a schermo intero e riduci. Fa le stesse cose della X sulla scheda: se la sessione è bloccata e collegata, o sta copiando file, chiede conferma.

## 0.1.34 · 2026-12-22

- Installer per Windows: installa l'app per il tuo utente, senza diritti di amministratore, con la voce nel menu Start e, se vuoi, l'icona sul Desktop. Lo zip resta come versione portatile.
- Si toglie da Impostazioni di Windows › App: alla disinstallazione scegli se tenere sessioni e vault.
- L'aggiornamento con un clic funziona anche con l'app installata.
- Installer e programma non hanno ancora una firma digitale: Windows può mostrare un avviso all'apertura.

## 0.1.33 · 2026-12-22

- «Installa dcli»: il programma di Dashlane non va più scaricato a mano. Lo trovi in Strumenti › Vault › Dashlane, o quando colleghi una password e manca. OSF lo scarica dalle release di Dashlane solo se lo chiedi, e lo usa solo se impronta, firma e versione tornano.
- Se avevi già indicato un dcli tuo, «Installa dcli in OSF» passa a quello nuovo: accesso a Dashlane e collegamenti restano. Il file di prima non viene toccato, puoi eliminarlo tu.
- Quando esce un dcli nuovo OSF avvisa, e lo aggiorni dalla stessa finestra. L'avviso vale solo per quello installato da OSF e segue l'opzione degli avvisi di versione.
- Una voce di Dashlane senza titolo si riconosce dal sito o dall'utente, invece di comparire come «». In un collegamento già fatto si legge «senza titolo»: riscegli la voce per vederne il nome.

## 0.1.32 · 2026-12-22

- «Esporta per Dashlane...» in Strumenti › Vault scrive un file CSV con le password che scegli, da importare dal sito di Dashlane. Serve sempre la password principale di OSF. Restano fuori passphrase, risposte dei passi dopo il login e ciò che è già in Dashlane.
- Il file è in chiaro: dopo l'importazione eliminalo con il pulsante. Finché esiste, «Segreti salvati» lo ricorda. Il vault non cambia.
- Riepilogo e Proprietà dicono da dove arriva la password: Dashlane, vault di OSF o chiesta a ogni connessione. A vault chiuso dicono che va aperto per saperlo.

## 0.1.31 · 2026-12-22

- Dall'elenco si creano, duplicano, rinominano, spostano ed eliminano le sessioni, con il tasto destro. Anche le cartelle si creano, rinominano ed eliminano. Si può cominciare senza importare nulla, da File › Nuova cartella.
- «Elimina» chiede conferma e manda nel Cestino (in File), da dove si ripristina con i suoi valori. Una scheda aperta resta collegata.
- Svuotando il Cestino spariscono anche le password del vault che erano solo di quelle sessioni: per questo chiede il vault aperto. Quelle dei profili restano.
- Reimportando da Xshell le sessioni eliminate non tornano da sole: l'anteprima le elenca e scegli tu quali riportare. I file di Xshell non cambiano.
- «Sposta in» mostra prima quali valori ereditati cambiano. Una copia non ha le password salvate per l'originale.
- Dopo la prima eliminazione l'archivio passa a un formato che le versioni precedenti non aprono.

## 0.1.30 · 2026-12-22

- Windows Hello riapre il vault con volto, impronta o PIN. Spunta «Poi riapri con Windows Hello» quando scrivi la password principale: Hello chiede subito una conferma, poi basta lui finché non chiudi l'app. A ogni avvio la password principale serve ancora una volta.
- Vale anche per i blocchi di app, aree, gruppi e schede: accanto alla password c'è «Windows Hello», che apre tutto come la password principale.
- Se annulli Hello, o se il PIN di Windows è stato azzerato, si usa la password principale. Dopo averla cambiata Hello si prepara da capo.
- La chiave protetta da Hello sta solo in memoria: il file del vault non cambia. Hello non protegge da un programma malevolo già attivo con il tuo utente.

## 0.1.29 · 2026-12-22

- Nuovo tipo di sessione SFTP, accanto a SSH e RDP: a sinistra i file del PC, a destra quelli del server. Si copiano file e cartelle nei due sensi, con avanzamento, tempo mancante e «Annulla».
- «Apri SFTP» nel tasto destro su una scheda SSH apre i file di quel server sulla connessione già aperta, senza un altro accesso. C'è anche nell'albero, sulle sessioni SSH. Per fare di una sessione una SFTP, cambia Protocollo nel riepilogo: profilo, chiavi e password salvate restano quelli di SSH.
- Se un file esiste già scegli tu, per ognuno o per tutti: sovrascrivere, saltare o copiare con un altro nome. Ogni file arriva con un nome provvisorio e prende il posto di quello vecchio solo quando è completo.
- A scheda bloccata i file sono coperti e non parte nessuna copia nuova; quella già avviata finisce.
- Mancano ancora rinomina, eliminazione, nuova cartella, trascinamento e ripresa di una copia interrotta. Con almeno una sessione SFTP l'archivio passa a un formato che le versioni precedenti non aprono.

## 0.1.28 · 2026-12-22

- La password di un profilo o di una sessione si può leggere da Dashlane: «Leggi la password da Dashlane...» nella finestra di connessione, o la nuvola nell'elenco dei profili. OSF ricorda solo quale voce usare, cifrata nel vault, e rilegge la password a ogni connessione.
- Serve dcli, il programma da riga di comando di Dashlane, che si scarica a parte. La password principale di Dashlane si scrive solo lì. Se dcli manca o Dashlane è bloccato, OSF lo dice e puoi scrivere la password a mano.
- A vault chiuso o app bloccata non si legge nulla da Dashlane, e la password parte solo verso gli host approvati. Per ora solo lettura, e solo password.
- Dopo il primo collegamento il vault passa a un formato che la 0.1.27 non apre. Togliendo i collegamenti torna leggibile.

## 0.1.27 · 2026-12-22

- «Chiudi il vault dopo l'ultimo uso» in Opzioni: dopo 1, 5 o 15 minuti senza che serva una password salvata il vault si chiude da solo, anche mentre lavori. App e sessioni restano aperte.
- Corretto: la password di una connessione RDP restava in memoria finché il desktop era aperto. Ora serve solo all'accesso.

## 0.1.26 · 2026-12-22

- «Blocca area» nel tasto destro sulla linguetta di un'area (Principale, Casa...): una sola password temporanea copre tutte le sue schede. «Sblocca area» le riapre insieme, oppure ne sblocchi una sola dalla sua scheda. Lo stesso per un gruppo, dal tasto destro sulla sua etichetta.
- Una scheda già bloccata tiene la sua password. Quella principale apre sempre tutto.
- Eliminando un'area, l'ultima che resta si vede ancora, anche vuota. Se non ti serve, il suo tasto destro nasconde il selettore.
- Digitazione in diretta: all'avvio il riquadro in basso si riduce e scrivi subito nel terminale. Quando la fermi il riquadro torna, con il testo che avevi composto.

## 0.1.25 · 2026-12-22

- Nome e versione non sono più nella barra in alto: restano nel titolo della finestra e in Aiuto › Informazioni. Quando esce una versione nuova, lì compare «Disponibile la...».
- «Riconnetti», nel tasto destro sulla scheda e nel menu Schede: rifà una connessione SSH o RDP non riuscita o caduta nella stessa scheda, che conserva posizione, nome, colore e gruppo.
- Corretto: chiudendo la shell con Ctrl+D o exit nei primi due secondi, la scheda restava aperta con «Sessione terminata».

## 0.1.24 · 2026-12-22

- Un riquadro si sposta trascinandone la barra del titolo, come una scheda: al centro di un altro riquadro i due si scambiano, su un bordo lo divide. «Blocca schede» ferma anche questo.

## 0.1.23 · 2026-12-22

- Il desktop RDP ha la risoluzione del suo riquadro, non più 1280×800 ingrandito. La segue quando ridimensioni la finestra, sposti un divisore o passi a schermo intero, senza riconnettersi.
- La scala di Windows (125%, 150%...) arriva al server: testi e icone restano leggibili sugli schermi ad alta densità.
- Durante una registrazione video la risoluzione resta ferma e si adegua alla fine. Se il server non permette il cambio, l'immagine si scala come prima.
- Corretto: ricollegandosi a un desktop xrdp già aperto, una richiesta degli appunti arrivata troppo presto chiudeva la sessione.
- Corretto: su Windows una sessione RDP poteva cadere con «Overlapped I/O operation is in progress», e durante l'accesso restare indietro rispetto al server.

## 0.1.22 · 2026-12-22

- Riquadro «Componi e invia» sotto i terminali (Ctrl+Maiusc+I o menu Visualizza): incolli o scrivi più righe, le modifichi e le mandi con Ctrl+Invio alla scheda attiva, a un gruppo, a un colore, per nome o a tutte. Se selezioni una parte, parte solo quella. Prende il posto della finestra «Invia a».
- La conferma arriva al primo invio verso più sessioni e ogni volta che cambia chi riceve; verso la sola scheda attiva non serve più.
- Digitazione in diretta: ogni tasto e ogni incolla va a tutte le sessioni scelte. Chi riceve è sempre in vista e segnato in rosso; si ferma con Ctrl+Maiusc+I, cambiando area, bloccando l'app o dopo 5 minuti senza tasti.

## 0.1.21 · 2026-12-22

- «Colore» nel tasto destro, su cartelle, sessioni e schede: la freccia a destra apre subito i colori lì accanto, senza un'altra finestra.
- Una scheda duplicata tiene anche il nome, il colore e il gruppo dati alla sola scheda di partenza.

## 0.1.20 · 2026-12-22

- «Duplica» in SSH non chiede più la password: la nuova scheda apre un'altra shell sulla connessione già autenticata, anche con MFA. La password non viene conservata.
- Se il server non accetta altre shell, o la connessione è caduta, si torna all'accesso normale. Lo stesso se nel frattempo host, porta o utente della sessione sono cambiati.
- «Duplica con nuova connessione»: una scheda indipendente. Le schede che condividono la connessione, invece, cadono insieme.

## 0.1.19 · 2026-12-22

- Host, utente e descrizione compaiono in cima alle proprietà della sessione con la loro origine: da Xshell, dal profilo o «modificato a mano». In questo caso vedi anche il valore sostituito e puoi ripristinarlo.
- Nel riepilogo sotto l'albero un pallino segna i valori modificati a mano.
- La finestra della password dice con quale utente entri, separato dal nome del profilo. Se il profilo non ha un utente, dice che usa quello del file di Xshell.

## 0.1.18 · 2026-12-22

- Blocca sessione (Ctrl+Maiusc+L, tasto destro sulla scheda o lucchetto nel riquadro): il contenuto si copre e tastiera, mouse e incolla non arrivano al server. La sessione resta collegata e i comandi in corso continuano.
- Si sblocca con una password temporanea, scelta al momento e mai salvata, oppure sempre con la password principale del vault.
- Blocca app (Ctrl+Maiusc+Alt+L) copre tutto, finestre di dialogo comprese, e chiude il vault.
- Blocco dopo 1, 5 o 15 minuti senza attività: per tutta l'app in Opzioni, per sessione o cartella nel pannello proprietà. Richiede la password principale.
- Dopo tre password errate l'attesa cresce fino a un minuto, anche per aprire il vault.

## 0.1.17 · 2026-12-22

- «Invia a» (Ctrl+Maiusc+I): lo stesso comando a una sessione, a un gruppo, a un colore, alle schede con un certo nome o a tutte quelle dell'area. Vedi sempre chi riceve e confermi prima dell'invio.
- Restano fuori, con il motivo accanto, i desktop RDP, le sessioni non collegate e quelle con i passi dopo il login in corso.
- Corretto: nel terminale SSH due scritture molto ravvicinate, per esempio un testo e il suo Invio, potevano arrivare al server in ordine scambiato.

## 0.1.16 · 2026-12-22

- Aree di lavoro, per esempio Casa e Lavoro: ognuna ha le sue schede, i suoi riquadri e la sua ultima disposizione. Si creano da Visualizza › Area di lavoro e si cambiano dal selettore sopra le schede.
- Le sessioni delle aree nascoste restano collegate. Se una connessione cade, il selettore lo segnala.
- Una cartella o una sessione si può collegare a un'area: si aprirà sempre lì. Le schede si spostano anche a mano, trascinandole sull'area.

## 0.1.15 · 2026-12-22

- Colore e gruppo per cartelle, sessioni e singole schede: tasto destro nell'albero o sulla scheda. Le sessioni li ereditano, per esempio produzione rossa e test verde.
- Le schede dello stesso gruppo stanno vicine, con un'etichetta: un clic comprime il gruppo, il tasto destro lo mette in griglia o lo chiude.
- Il colore si vede sulla scheda, nell'albero e sul bordo del riquadro. Ogni scheda può avere anche un nome suo.

## 0.1.14 · 2026-12-22

- Appunti condivisi con i desktop RDP, solo testo: copi sul PC e incolli nel desktop remoto, e viceversa. Vale per la sola scheda attiva.
- Proprietà «appunti», ereditabile dalla cartella: due versi, solo dal PC al server, oppure spenti. Da spegnere per i server di cui non ti fidi: possono leggere ciò che copi mentre la scheda è attiva.
- Ctrl+V nel terminale SSH si comporta come il tasto destro: un solo Invio per riga e conferma se le righe sono più di una.

## 0.1.13 · 2026-12-22

- Sessioni affiancate: dividi a destra o sotto, anche più volte, e trascini il divisore per le proporzioni. «Griglia» dispone tutte le schede aperte.
- Schermo intero di tutta l'app (Ctrl+Maiusc+F11) o della sola sessione (Ctrl+Maiusc+Invio), anche dentro RDP.
- Le schede si trascinano per riordinarle, anche tra le righe, o su un riquadro. «Blocca schede» le tiene ferme.
- «Riapri ultima disposizione» riporta riquadri e sessioni dell'ultima volta. Tutto nel menu Visualizza.

## 0.1.12 · 2026-12-22

- Registrazione video delle schede RDP in un file MP4. Il video non contiene audio né puntatore del mouse.

## 0.1.11 · 2026-12-22

- Riepilogo sotto l'albero: un clic su nome, host, utente, protocollo, porta o descrizione li modifica sul posto. Accesso apre la scelta del profilo.
- Un host nuovo chiede conferma prima di ricevere una password dal vault. Un utente diverso da quello del profilo ha una password sua.
- Profili di autenticazione: un clic su «n sessioni» mostra quali sono, con ricerca e salto nell'albero.

## 0.1.10 · 2026-12-22

- Aggiornamento con un clic: il numero di versione si colora quando ne esce una nuova, e «Aggiorna» scarica, verifica e riavvia.
- Controllo all'avvio, ogni ora e a richiesta da Aiuto. Si spegne in Opzioni.
