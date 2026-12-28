# osf-aggiornamento · nuove versioni e aggiornamento con un clic

L'app controlla all'avvio, ogni ora e a richiesta se esiste una versione più recente, e su «Aggiorna» si
sostituisce da sola. Il codice resta in questo repo; pacchetti (zip e, dalla 0.1.68, `.rpm`), novità ed elenco delle versioni stanno nel repo
pubblico `deartibusnovis/OpenSessionForge-releases`, che si legge senza credenziali.

## Elenco firmato (`versioni.json`)

Allegato di ogni release. È una busta con `formato`, `dati` (il catalogo come testo) e `firme` (Ed25519, con
l'identificativo della chiave). Il catalogo contiene versione, data, novità e, per ogni pacchetto, nome,
dimensione e SHA-256: la firma del catalogo copre quindi anche i pacchetti. Gli indirizzi non ci sono: li
costruisce l'app, così un catalogo non può portare altrove. I campi sconosciuti in `dati` si ignorano; un
cambio incompatibile alza `formato`.

Le chiavi pubbliche accettate sono in `CHIAVI` (`src/lib.rs`). Per cambiare chiave: una versione che accetta
vecchia e nuova, poi si firma con la nuova. Con `CHIAVI` o `REPO` vuoti il controllo resta spento.

## Sostituzione dell'app su Windows (`src/installa.rs`)

1. L'app scarica lo zip, ne controlla dimensione e impronta e lo estrae in `X-aggiornamento`, accanto alla sua
   cartella `X`. Se in `X` c'è un file che non è suo (`contenuto.txt`) si ferma e lo dice.
2. Avvia `osf-aggiorna` e si chiude. La fine del processo chiude un canale: è il segnale per procedere.
3. `osf-aggiorna` copia i dati in `copie\prima-di-<versione>` (ultime 3), rinomina `X` in `X-precedente` e la
   versione nuova in `X`, poi la avvia.
4. La versione nuova conferma quando la finestra è visibile. Se si chiude o non conferma entro 90 secondi,
   tornano app e dati di prima e l'app spiega il motivo.

`X-precedente` resta fino all'aggiornamento successivo e si può avviare a mano. Se la cartella dell'app ha la
versione nel nome, il nome non cambia: i collegamenti continuano a funzionare.

Limiti: un'interruzione di corrente tra le due rinomine lascia l'app in `X-precedente`, da rinominare a mano.
Chi controlla la rete può nascondere una versione nuova, non farne accettare una falsa. Un programma che gira
con lo stesso utente può modificare i file dell'app, con o senza aggiornamenti. I file .exe non hanno una
firma Authenticode.

Con l'installer `X` è `%LOCALAPPDATA%\Programs\OpenSessionForge\app`: il disinstallatore sta fuori, e toglie anche
`X-precedente` e `X-aggiornamento`.

## Aggiornamento su Fedora (`src/rpm.rs`)

Vale solo per l'app installata dal pacchetto, in `/usr/lib/opensessionforge`, che è di root:

1. L'app scarica l'.rpm e il catalogo, li controlla e li mette in `~/.cache/opensessionforge/aggiornamento`.
2. Con l'app ancora aperta copia i dati in `copie/prima-di-<versione>` e avvia `osf-installa-rpm` con `pkexec`: il sistema
   chiede la password con il testo di `dev.opensessionforge.aggiorna.policy`. Chi annulla resta dov'era.
3. `osf-installa-rpm` gira da root e non si fida di chi lo chiama: rilegge i due file, ricontrolla firma, impronta e che la
   versione sia più recente, poi passa a `dnf install` una copia che solo root può scrivere.
4. L'app si chiude e `osf-aggiorna riapri` avvia la versione nuova.

Non c'è il ritorno automatico: se la versione nuova non parte, `sudo dnf history undo last` o l'.rpm precedente, con
`sudo dnf downgrade ./file.rpm`; i dati di prima sono nella copia. L'.rpm non ha una firma GPG: lo protegge quella del catalogo,
che vale solo per l'aggiornamento dall'app e non per chi lo scarica a mano.

## Pubblicare una versione

1. Aggiornare `version` in `app/pubspec.yaml`, `versioneApp` in `app/lib/menu.dart` e aggiungere in cima ad
   `app/NOVITA.md` le novità: diventano pubbliche, quindi niente host, percorsi o nomi.
2. Unire su `main` e aspettare che le prove passino.
3. Nel repo delle release avviare il workflow `pubblica` con la versione, poi approvarlo. Il workflow ricostruisce
   zip e .rpm dal `main` del codice, prova l'aggiornamento, chiede l'approvazione, firma e pubblica.

La chiave privata esiste solo come segreto `OSF_CHIAVE_FIRMA` dell'environment `pubblicazione` del repo
pubblico: serve l'approvazione a ogni uso. `osf-pubblica` rifiuta una chiave che l'app non conosce, novità
mancanti e testi con indirizzi IP, percorsi o e-mail.

## Prove

`cargo test --all-features` copre firma, rete e l'aggiornamento completo con un'app finta, compresi avvio
fallito e versione bloccata. `app/tool/prova_aggiornamento.ps1` (in CI) sostituisce l'app Windows vera; `app/tool/prova_rpm.sh`, su
Fedora pulita, aggiorna il pacchetto con `pkexec`, `dnf` e una versione finta. La feature `prova` fa accettare la chiave di quella
versione, nota a tutti: mai in una build da distribuire.
