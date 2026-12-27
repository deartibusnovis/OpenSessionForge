# OpenSessionForge

Gestore open source di connessioni remote per Windows, Linux, Android e iOS. Il client Windows è un prototipo in uso di prova dalla versione 0.1.0: importa le sessioni di Xshell e apre SSH e RDP. Per Linux c'è un pacchetto `.rpm` di prova per Fedora. Android e iOS non sono ancora disponibili.

**In English:** OpenSessionForge is an open source (Apache-2.0) remote connection manager for Windows. It opens SSH, SFTP and RDP
sessions, organises them in a tree with inheritable profiles, imports Xshell sessions without changing them, and keeps
credentials in a local encrypted vault. [Download the latest release](https://github.com/deartibusnovis/OpenSessionForge-releases/releases/latest).

## Obiettivo

Gestire da telefono e PC le sessioni oggi organizzate in Xshell 8. L'utente deve poter cambiare il profilo di una cartella, controllare quali host erediteranno la modifica e conservare le eccezioni locali. Xshell resta in produzione durante lo sviluppo.

## Guida alla lettura

- [Requisiti e prove di accettazione](REQUIREMENTS.md)
- [Architettura proposta](ARCHITECTURE.md)
- [Sicurezza e gestione delle vulnerabilità](SECURITY.md)
- [Fasi e criteri di rilascio](ROADMAP.md)
- [Spike fase 1: stack Flutter + Rust](docs/spike/stack-flutter-rust.md)

## Codice

`core/` contiene la logica condivisa in Rust (lettura `.xsh`, albero ed ereditarietà). Test: `cd core && cargo test`.

`ssh/` contiene l'autenticazione SSH a fattori sopra russh (spike R03), vedi [ssh/README.md](ssh/README.md).

`rdp/` contiene la connessione RDP sopra IronRDP con certificato a impronta fissata (spike R06, fase A), vedi [rdp/README.md](rdp/README.md).

`vault/` contiene il vault locale cifrato delle credenziali (R04), vedi [vault/README.md](vault/README.md). `esterni/` legge password e chiavi SSH da Dashlane, vedi [esterni/README.md](esterni/README.md).

`accesso/` esegue i passi dopo il login (R10) nell'app, vedi [accesso/README.md](accesso/README.md).

`app/` contiene il guscio Flutter collegato al core con flutter_rust_bridge (spike). Vedi [app/README.md](app/README.md).

## Code signing policy

Le versioni pubblicate non sono ancora firmate. Ruoli, file da firmare e informativa sulla privacy sono in
[Code signing policy](CODE_SIGNING.md), in inglese.

## Stato delle decisioni

Confermati il modello open source, i profili ereditabili e il gestore integrato con provider esterni, a partire da Dashlane. Licenza adottata: [Apache-2.0](LICENSE). Nome del progetto: OpenSessionForge. La sincronizzazione userà un repo GitHub privato con un file cifrato ([sincronia/](sincronia/README.md)). Il precedente nome di lavoro, SessionForge, compare già [in un catalogo di strumenti remoti](https://techlosoft.com/clusters/remote-ops-workspace/). Verificare il rischio di confusione prima della pubblicazione.

Per contribuire usare solo dati sintetici. Escludere configurazioni reali, chiavi, log e indirizzi interni da repository, segnalazioni e test condivisi.
