# osf_app · guscio Flutter (spike fase 1, passo 2)

Interfaccia minima per validare Flutter + [flutter_rust_bridge](https://cjycode.com/flutter_rust_bridge/) 2.12
sopra il core Rust (`../core`). Importa in sola lettura il laboratorio sintetico, mostra l'albero con i
valori risolti e la loro origine, e permette di cambiare porta, profilo, timeout o gateway con anteprima
delle variazioni prima di applicarle.

- `rust/`: crate `osf_bridge`, API sottile in `src/api/albero.rs`; tutta la logica sta in `osf-core`.
- `lib/src/rust/`: codice Dart generato, non modificare a mano.
- `rust_builder/`: cargokit, compila il crate Rust dentro la build Flutter.

## Archivio locale

All'avvio l'app carica `%APPDATA%\OpenSessionForge\archivio.json` (su Linux `~/.config/opensessionforge/`).
Senza archivio propone la cartella Sessions di Xshell 8 nei Documenti (o il laboratorio sintetico) e importa
in sola lettura: l'anteprima mostra sessioni importate, parziali ed escluse e il file si scrive solo dopo
«Salva archivio». Password, passphrase, PIN e righe inviate da Expect/Send non vengono salvati (restano
le chiavi, con valore vuoto). «Reimporta» sostituisce l'archivio: per ora le modifiche fatte nell'app
su una sessione reimportata si perdono. Le modifiche alle proprietà si salvano subito.

## Comandi (dalla cartella `app/`)

```
flutter run -d windows                          # avvia l'app sul laboratorio ../lab/xshell8-sintetico/Sessions
flutter test integration_test -d windows        # prova end-to-end R02 (anche -d linux)
./tool/prova_terminale.sh                       # terminale SSH contro sshd di laboratorio (Linux, root)
./tool/prova_rdp.sh                             # desktop RDP contro xrdp di laboratorio (Linux, root)
pwsh tool/prova_rdp.ps1                         # desktop RDP su Windows contro xrdp in Docker (127.0.0.1:3390)
flutter_rust_bridge_codegen generate            # dopo ogni modifica all'API Rust
```

Requisiti: Flutter stable 3.50, Rust stable, su Windows Visual Studio Build Tools con C++ e Modalità sviluppatore
attiva (Impostazioni › Sistema › Per sviluppatori), necessaria per i symlink dei plugin.
