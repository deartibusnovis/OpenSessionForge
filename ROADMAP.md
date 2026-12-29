# OpenSessionForge · Piano di lavoro

Le fasi descrivono risultati attesi.

Stato al 22 dicembre 2026: prototipo Windows (fase 2) in uso di prova dalla 0.1.0. Fase 3 avviata con il vault locale (R04), nell'app dalla 0.1.6, e con i passi dopo il login (R10), nell'app dalla 0.1.8. Riquadri divisi e schermo intero (R11) nell'app dalla 0.1.13, griglia che scorre dalla 0.1.63, nomi, colori e gruppi delle schede (parte di R13) dalla 0.1.15, aree di lavoro dalla 0.1.16, invio a più sessioni dalla 0.1.17, con riquadro per comporre e digitazione in diretta dalla 0.1.22. Desktop RDP alla risoluzione del riquadro dalla 0.1.23. Blocco di sessione e app, a mano o per inattività (parte di R15) dalla 0.1.18, di un'area o di un gruppo di schede dalla 0.1.26, con un tempo diverso per scheda e uno predefinito dalla 0.1.45; manca la modalità collega. Riapertura del vault con Windows Hello (parte di R15) dalla 0.1.30, provata a mano su Windows. Chiavi SSH custodite da un agente (OpenSSH o Pageant) dalla 0.1.37, da provare a mano su Windows; chiavi su token FIDO2 e PIV ancora da fare. Password lette da Dashlane (R04) su Windows dalla 0.1.28, provate con un account vero in SSH e in RDP. Esportazione in CSV verso Dashlane dalla 0.1.32: importazione provata in un account vero con dati sintetici, finestra di esportazione ancora da provare a mano. Installazione di `dcli` dall'app dalla 0.1.33. Chiavi SSH lette da note sicure di Dashlane dalla 0.1.51, provate con un account vero. Sessioni SFTP con copia nei due sensi (parte di R08) dalla 0.1.29, rinomina, eliminazione e copia dentro il server dalla 0.1.46; mancano nuova cartella, trascinamento, ripresa e SCP. Creazione, duplicazione, spostamento ed eliminazione di sessioni e cartelle, con Cestino, dalla 0.1.31; archivio per metterle da parte dalla 0.1.47, sessioni trascinabili in un'altra cartella dalla 0.1.53. Host disattivabili, apertura in sequenza di una cartella e clic che porta alla scheda aperta dalla 0.1.55. Caratteri di menu, elenco e terminali a scelta (parte di R16) dalla 0.1.38. Della fase 1 restano aperti RD Gateway e le prove su Android e iOS: evidenze in [docs/spike/stack-flutter-rust.md](docs/spike/stack-flutter-rust.md) (R02 superato sul core Rust con dati sintetici).

| Fase | Attività | Condizione per avanzare |
|---|---|---|
| 0 · Inventario | Preparare esempi sintetici Xshell 8 e censire le funzioni usate | Matrice per piattaforma con priorità, lacune e casi di test |
| 1 · Prove tecniche | Validare R03, R04 e R06 prima di scegliere le librerie | Evidenze per autenticazione combinata, Dashlane e RD Gateway sui tre sistemi, con limiti documentati |
| 2 · Prototipo 0.1.0 | Importazione locale, albero, profili, anteprima e terminale SSH di laboratorio | R01 su dati sintetici, R02 completo e R05 di base. Nessuna scrittura negli originali |
| 3 · Funzioni operative | Completare R03–R08, strumenti di terminale e funzioni aggiuntive concordate | Confronto ripetibile con Xshell e Xftp, compresi i casi di errore |
| 4 · Sincronizzazione | Implementare R09, recupero e gestione dispositivi | Conflitti, revoca, perdita del dispositivo e ripristino verificati |
| 5 · Qualifica | Audit indipendente, test di durata e importazione su copie locali delle sessioni | Rendiconto completo, nessuna perdita silenziosa e nessun rilievo critico o alto aperto |
| 6 · Migrazione facoltativa | Uso parallelo con Xshell per un periodo proposto di 60 giorni | Tutti i requisiti necessari superati, nessun blocco irrisolto e decisione esplicita del responsabile |

## Sincronizzazione (R09)

Anticipata il 27 dicembre 2026, ora che l'app gira su Windows e Fedora. Deposito: un repo GitHub privato con un file cifrato.

- Tappa 1, motore: unione a tre versioni, conflitti e file cifrato, provati con dati sintetici. Crate `sincronia/`.
- Tappa 2, GitHub e interfaccia: configurazione guidata, stato, pulsante e finestra dei conflitti. Dalla 0.1.65, provata con il servizio vero fra Windows e Fedora il 28 dicembre 2026.
- Tappa 3: collegamenti a Dashlane, cambio della chiave, ripristino di una versione precedente, ripartenza da un dispositivo. Dalla 0.1.67, provata con un server finto; manca la prova con il servizio vero.

## Agenti AI (R17)

- Tappa 1, sola lettura: dalla 0.1.36.
- Tappa 2, invio di comandi: dalla 0.1.41. Consenso per scheda, conferma di tutto o dei soli comandi a rischio, registro. Dalla 0.1.54 le conferme si possono sospendere per 10 minuti in una scheda, dalla 0.1.66 anche finché la si chiude, salvo cancellazioni, dischi e spegnimenti. Dalla 0.1.70 «controllo completo» senza conferme, e permesso dato insieme alle schede di un gruppo o di un'area; dalla 0.1.71 anche per le schede aperte da un agente.
- Tappa 3, apertura di sessioni: dalla 0.1.49. Solo dove «accesso AI» lo permette, senza conferma.
- Da decidere: chiusura di sessioni da parte dell'agente, invio permesso per cartella, elenco dei comandi a rischio modificabile ed ereditabile.

## Installer Windows e firma del codice

Installer (R20) dalla 0.1.34, con Inno Setup: installazione, aggiornamento e rimozione si provano in CI. **La firma manca ancora**, quindi SmartScreen, browser e antivirus possono segnalare o bloccare zip e installer.

Opzioni verificate il 22 dicembre 2026:

| Opzione | Costo | Limiti |
|---|---|---|
| [SignPath Foundation](https://signpath.org/terms) | Gratis | Valuta reputazione e controllo del progetto: uno appena nato può essere respinto. Chiede un rilascio già pubblicato nella forma da firmare, build automatiche dal repo, MFA e approvazione a mano di ogni firma. L'editore mostrato è SignPath Foundation |
| [Certum Open Source](https://shop.certum.eu/open-source-code-signing-on-simplysign.html) | Circa 49 € | Intestato a una persona, il cui nome diventa pubblico nella firma. Ogni firma passa da un'app sul telefono: l'uso in CI è da verificare. Disponibilità da ricontrollare |
| Certificato OV | 150–300 dollari l'anno | Secondo [Microsoft](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options) anche gli EV non evitano più gli avvisi iniziali |
| Azure Artifact Signing | Circa 10 dollari al mese | Per i privati solo USA e Canada |

Nessuna firma toglie subito gli avvisi: la reputazione di SmartScreen si costruisce nel tempo. Ordine di lavoro: pubblicare una versione con l'installer, chiedere a SignPath, valutare Certum se rifiuta. La firma va inserita tra `rilascio.ps1` e `installer.ps1`, poi su installer e disinstallatore.

Stato al 24 dicembre 2026: dalla 0.1.40 le versioni pubblicate hanno l'installer, quindi la domanda a SignPath si può inviare. La [Code signing policy](CODE_SIGNING.md) è pronta. Restano da fare, se la domanda è accettata:

- compilare e firmare in questo repo: SignPath [confronta il repository della build](https://docs.signpath.io/origin-verification) con quello del progetto, mentre oggi la versione si compila nel repo delle release;
- nome e versione del prodotto anche in `osf-aggiorna.exe` e `osf-mcp.exe`, perché le condizioni li chiedono in ogni file firmato.

Un altro progetto racconta che SignPath gli ha chiesto [citazioni esterne indipendenti](https://zenn.dev/shm_7ec/articles/signpath-oss-code-signing?locale=en) e poi ha rifiutato: è il rischio principale anche qui.

## Versione Linux

Avviata il 27 dicembre 2026, su richiesta, per Fedora x86_64: prima il pacchetto `.rpm`, poi il `.deb`. Non cambia le condizioni delle fasi.

**Prima versione**, di prova: SSH, SFTP e RDP, senza registrazione video RDP. Dalla 0.1.68 anche avviso di nuova versione e aggiornamento con un clic. Il pacchetto si crea con `app/tool/rilascio.sh`. Il workflow `app-linux` esegue le prove dell'interfaccia, poi installa, avvia, aggiorna e rimuove il pacchetto su Fedora pulita.

| Attività | Situazione attuale | Condizione per avanzare |
|---|---|---|
| Pacchetto installabile | `.rpm` con icona e voce di menu, non firmato | Installazione, avvio dal menu e rimozione sul PC di chi lo usa, senza toccare i dati |
| Pubblicazione e aggiornamento (R19) | `.rpm` insieme alle versioni Windows, installato dall'app dopo la password | Un aggiornamento vero su un PC con Fedora |
| Schermo intero (R11) | Provato su X11 virtuale | Entrata e uscita su Wayland |
| Blocco insieme al sistema (R04, R15) | Il vault si chiude al segnale di GNOME e KDE Plasma, provato con un segnale simulato | Prova con il blocco vero del desktop |
| Prove su un desktop vero | Su Fedora 45 con GNOME e Wayland: installazione, avvio, dati copiati da Windows, vault, SSH con Dashlane | Scorciatoie, appunti, tastiera italiana e scala dello schermo verificati su Wayland |

I dati si portano da Windows copiando la cartella `%APPDATA%\OpenSessionForge` in `~/.config/opensessionforge`: i passi sono in [LEGGIMI-linux.txt](app/tool/LEGGIMI-linux.txt). Le due copie restano indipendenti fino alla sincronizzazione (R09).

**In seguito:**

- Pubblicazione del pacchetto con le versioni Windows, e firma dell'`.rpm`.
- Pacchetto `.deb`.
- Avviso di nuova versione (R19): su Linux è spento, perché il catalogo firmato contiene solo i pacchetti Windows. La sostituzione della cartella dell'app non vale per un pacchetto installato dal sistema: l'avviso può rimandare al pacchetto nuovo, oppure si crea un repository dnf.
- Registrazione video RDP (R14): oggi usa il codificatore H.264 di Windows (Media Foundation), e su Linux il menu indica «solo Windows». Per Linux ne va scelto uno, verificando licenza e disponibilità.

## Opzioni come in Xshell

Da fare (R21), non ancora pianificato in una versione. La finestra Opzioni è già a schede dalla 0.1.44: le voci qui sotto entrano lì. Riferimento: finestra delle opzioni di Xshell 8, una scheda per volta. Stato verificato nel codice il 22 dicembre 2026. «In uso» indica le scelte attive in Xshell, da cui partire per i valori proposti.

### Generali e avvio (scheda «General»)

| Opzione di Xshell | Oggi nell'app | Da fare |
|---|---|---|
| Cartella delle sessioni, con ripristino | Un solo archivio, in un percorso fisso del profilo utente | Scegliere la cartella dell'archivio, spostarlo o aprirne uno esistente, tornare al percorso predefinito |
| Sessioni di avvio | Manca | Elenco con aggiungi, togli e riordina |
| All'avvio: scheda nuova | L'app si apre senza schede: è il comportamento attuale | Diventa una delle scelte, quella predefinita |
| All'avvio: sessioni di avvio | Manca | Aprirle nell'ordine dell'elenco |
| All'avvio: ultima disposizione | Solo a mano, con Visualizza › «Riapri ultima disposizione», per l'area attiva | Farlo da sé all'avvio, se scelto |
| All'avvio: sessioni di avvio sull'ultima disposizione | Manca | Mettere le sessioni di avvio nei riquadri dell'ultima disposizione |
| All'avvio: un gruppo di sessioni | I gruppi raccolgono schede già aperte | Scegliere che cosa si apre: una cartella dell'albero, un gruppo salvato o un'area di lavoro |
| Protocollo predefinito della barra indirizzi | La barra indirizzi non c'è | Decidere prima se aggiungerla, poi il protocollo predefinito |
| Richiesta delle credenziali SSH con più sessioni insieme | Una finestra per ogni sessione a cui mancano | Scegliere tra finestra e richiesta dentro il terminale, almeno quando se ne aprono più insieme |

### Terminale (scheda «Terminal»)

| Opzione di Xshell | In uso | Oggi nell'app | Da fare |
|---|---|---|---|
| Tasto centrale | Incolla | Manca | Scegliere tra niente e incolla |
| Tasto destro | Apre il menu | Incolla, si può spegnere | Aggiungere il menu nel terminale e la scelta tra menu e incolla |
| Ctrl+clic sposta il cursore del terminale | Sì | Manca | Opzione. Da conciliare con Ctrl+clic sui link |
| Link cliccabili, con elenco dei prefissi | Sì, con Ctrl+clic | Manca | Riconoscere gli indirizzi, aprirli con Ctrl+clic e mostrare la destinazione prima di aprire |
| Delimitatori del doppio clic, con ripristino | Elenco esteso | Elenco fisso e più corto | Elenco modificabile |
| Maiusc+doppio clic seleziona per delimitatori invece che per spazi | Sì | Il doppio clic usa sempre i delimitatori | Doppio clic per spazi e Maiusc+doppio clic per delimitatori, a scelta |
| Copia automatica della selezione | Sì | C'è, si può spegnere | — |
| Tabulazioni convertite in spazi | Sì | Manca come opzione | Verificare che cosa si copia oggi, poi decidere |
| A capo finale incluso nella copia | No | Manca come opzione | Opzione |
| Spazi finali tolti dalla copia | No | Manca come opzione | Opzione |
| Solo caratteri, senza spazi vuoti | No | Manca come opzione | Opzione |
| Incolla di più righe | Diretto | Mostra il testo e chiede conferma, sempre | Scegliere tra conferma e incolla diretto. La conferma resta il valore predefinito: ogni a capo può eseguire un comando |

### Avanzate (scheda «Advanced»)

| Opzione di Xshell | In uso | Oggi nell'app | Da fare |
|---|---|---|---|
| Passa alla tastiera inglese con Esc | No | Manca | Valutare se serve |
| Pulsante di selezione rapida per copiare e scaricare file | Sì | Manca | Definire che cosa offre, poi decidere |
| Non aggiornare subito le evidenziazioni | No | Le evidenziazioni non ci sono | Dipende dalle evidenziazioni |
| Colori a 24 bit | No | Sempre attivi | — |
| Disattiva lo zoom con Ctrl+rotella | No | Lo zoom c'è, non si può spegnere | Opzione per spegnerlo |
| Apri in un editor il testo della stampa da terminale | No | Manca | Valutare se serve |
| Scheda nuova come shell locale | No | Manca la shell locale | Decidere prima se aggiungerla |
| Icona nell'area di notifica riducendo a icona o all'avvio | No | Sì con la X della finestra, su Windows (0.1.69) | Riducendo a icona o all'avvio: opzione |
| Schede visibili a schermo intero | Sì | Sì a schermo intero dell'app, no per la sola sessione | — |
| Barra di scorrimento nascosta a schermo intero | Sì | Il terminale non ha una barra di scorrimento | Se si aggiunge, nasconderla a schermo intero |
| Barra del titolo a schermo intero | Sì | Una barra per uscire, che compare in alto con il mouse | — |
| Finestre sovrapposte adattate alla finestra | Sì | Non ci sono finestre sovrapposte: riquadri e griglia (R11) | — |
| Avvio insieme a Windows | No | Manca | Opzione, da collegare all'installer (R20) |
| Finestra delle sessioni all'avvio | No | L'elenco delle sessioni è un pannello, e la scelta si ricorda | — |
| Menu con il tasto Alt | No | Alt arriva al server | Opzione, spenta in partenza |
| Nome della sessione disconnessa nella scheda | Sì | La scheda resta con il suo nome se cade la connessione | — |
| Più sessioni in una sola finestra | Sì | Sempre così | — |
| Conferma uscendo dall'app | Sì | Manca: «Esci» chiude senza chiedere | Chiedere conferma se c'è una connessione attiva |
| Conferma chiudendo una sessione | Sì | Solo chiudendo più schede insieme, una bloccata o una che copia file | Opzione anche per la singola scheda collegata |
| Torna alla shell locale a connessione chiusa | Sì | Manca la shell locale. La scheda si chiude con la shell, resta se cade la connessione | Decidere insieme alla shell locale |
| Svuota la cronologia a connessione chiusa | No | Manca | Opzione |
| Salvataggio automatico delle modifiche alla sessione | Sì | Sempre, con «Annulla» | — |
| Processo unico | No | Sempre un solo processo | — |
| Trasferimento file in una scheda SFTP | No | Sempre in una scheda dell'app (R08) | — |
| Esci quando si chiudono tutte le schede insieme, o l'ultima | No | C'è una sola opzione, spenta in partenza | — |
| Doppio clic sulla scheda duplica il canale SSH | Sì | C'è: si sceglie in Opzioni, in partenza chiede ogni volta | — |
| Non usare il Python incluso | No | Gli script non ci sono | Dipende dagli script |

## Sessione persistente con tmux

Molto dopo: serve quando ci sarà l'app Android, insieme al passaggio con QR (R18). Requisito R22. Niente di avviato, nemmeno la prova.

**Perché.** Oggi R18 prevede che il telefono apra una connessione nuova, quindi un comando in corso resta indietro. Con tmux sul server il telefono si riaggancia alla stessa shell, che sopravvive anche alle cadute di rete.

**Come.** Opzione «Sessione persistente» nel profilo, ereditabile e spenta di serie, con la modalità di controllo di tmux (`tmux -CC`): tmux passa l'output all'app senza disegnare lo schermo, così scroll, selezione e ricerca restano all'app. Il tmux normale li cambierebbe, e per questo non è il valore predefinito. Se tmux manca, per esempio su un apparato di rete, si apre la sessione normale con un avviso.

**Primo passo: prova tecnica**, contro un server di laboratorio. Si va avanti solo se passano tutte:

| Prova | Risultato atteso |
|---|---|
| Scroll, selezione e copia | Come in una sessione normale, anche con vim e htop |
| Ricerca e registrazione (R14) | Comprendono tutto l'output, non solo la schermata |
| Ridimensionamento | Il contenuto segue il riquadro, anche con due dispositivi di misura diversa |
| Riaggancio dopo una caduta | Stessa shell, comando ancora in corso, nessun output perso o ripetuto |
| Riaggancio da un secondo dispositivo | Stessa shell, e si vede chi è collegato |
| Pulizia | Chiudendo la scheda si sceglie se terminare la shell o lasciarla. Le shell rimaste si elencano e si chiudono |

## Esportazione verso Xshell

A priorità bassissima: niente di avviato e nessuna voce nel menu File. Porterebbe le sessioni da OpenSessionForge a Xshell 8, con File › Esporta › «Sessioni per Xshell».

**Come.** Per ogni sessione importata l'app conserva il contenuto originale del file `.xsh`: si riparte da lì e si riscrivono solo i campi cambiati, così colori, font e opzioni di Xshell non si perdono. Si scrive sempre in una cartella nuova, mai sopra le sessioni di Xshell in uso, dopo un'anteprima di ciò che si perde.

| Cosa | Nell'esportazione |
|---|---|
| Cartelle, nome, host, porta, protocollo, utente, descrizione, riferimento al profilo | Passano. I valori ereditati si scrivono in ogni sessione, perché Xshell non ha profili ereditabili |
| Password e risposte segrete dei passi | Non passano: si reinseriscono in Xshell |
| Passi dopo il login senza segreti | Da provare |
| Chiave da Dashlane, agente SSH, gateway RDP, aree di lavoro, accesso degli agenti AI | Non passano: nessun equivalente noto in Xshell |

**Prova decisiva:** aprire in Xshell 8 alcuni file esportati dal laboratorio sintetico.

## Primo esperimento ripetibile

Preparare una cartella di laboratorio con due sessioni fittizie, un override di porta e un profilo senza segreti. Eseguire il caso R02, ripetere l'importazione, confrontare i file sorgente e registrare il risultato. Estendere poi a nomi duplicati in cartelle diverse e a campi sconosciuti.

## Ritorno a Xshell

Conservare gli originali e una copia verificata. Durante il pilota registrare le modifiche apportate solo in OpenSessionForge. In caso di errore sospendere la sincronizzazione, tornare a Xshell e riconciliare manualmente le differenze. L'esportazione inversa resta da validare: vedi «Esportazione verso Xshell».
