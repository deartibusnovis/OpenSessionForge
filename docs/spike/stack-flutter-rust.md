# Spike fase 1 · Stack Flutter + Rust

Obiettivo: decidere se adottare Flutter per l'interfaccia e Rust per la logica condivisa
(ARCHITECTURE.md), raccogliendo evidenze sui punti a rischio prima di scegliere le librerie.
Stato iniziale di ogni prova: «da eseguire». Solo dati sintetici.

## Candidati (versioni verificate il 2026-12-21)

| Ruolo | Candidato | Licenza | Note |
|---|---|---|---|
| Ponte UI ↔ logica | [flutter_rust_bridge](https://docs.rs/crate/flutter_rust_bridge/latest) 2.12 | MIT | Windows, Android, iOS |
| SSH (R03, R05) | [russh](https://docs.rs/crate/russh/0.66.0) 0.66 | Apache-2.0 | password, keyboard-interactive, chiavi, certificati OpenSSH |
| RDP (R06) | [IronRDP](https://github.com/Devolutions/IronRDP) | MIT o Apache-2.0 | NLA via CredSSP, trasporto RD Gateway (MS-TSGU) |
| UI | Flutter stable | BSD-3 | serie 3.4x/3.50 da fissare al passo 2 |

## Passi

| # | Prova | Dove | Stato |
|---|---|---|---|
| 1 | Core Rust: lettore `.xsh`, albero, ereditarietà R02 | container / CI | **superata** (vedi sotto) |
| 2 | Guscio Flutter + flutter_rust_bridge che mostra l'albero risolto | Linux (container), PC Windows, poi Android e iOS | **superato su Linux e Windows** |
| 3a | SSH con russh: i cinque metodi di R03 su OpenSSH di laboratorio | container / CI Ubuntu; build e unit test sul PC Windows | **superato** |
| 3b | Terminale Flutter collegato a russh, tastiera fisica e mobile | Linux (container), PC Windows | **superato su Linux e Windows**; mobile da eseguire |
| 4 | RDP con IronRDP diretto e via RD Gateway (R06); CLI Dashlane su Windows (R04) | xrdp di laboratorio (fase A); VM Windows Server (fase B) | **fase A superata su Linux e Windows**; fase B (NLA, RD Gateway) da eseguire; Dashlane nell'app dalla 0.1.28, da provare con un account vero |

## Passo 1 · Core Rust (`core/`)

Crate `osf-core`, nessuna dipendenza a runtime (solo `serde_json` nei test).

- `xsh`: lettura UTF-16 LE con BOM, limite 1 MiB, ordine originale conservato, avvisi per righe
  non interpretabili. Rifiuta file senza BOM.
- `albero`: id stabile, genitore e revisione per nodo; impostazioni `Eredita` / `Fissa` / `Disattiva`;
  risoluzione con valore e origine; predefinito per protocollo (porta 22 SSH, 3389 RDP);
  gateway applicabile solo a RDP; anteprima delle variazioni (identità, destinazione, valore)
  e applicazione transazionale tutto-o-niente; cicli, orfani e duplicati rifiutati.
- `import`: import in sola lettura di una cartella `Sessions` o di un singolo file;
  esito per file (importata, parziale con motivi, esclusa con motivo); promozione del valore più
  frequente sulla cartella di primo livello; verifica finale che ogni sessione risolva esattamente
  il valore letto dal file (nessuna perdita silenziosa); id derivato dal percorso, quindi
  reimport senza duplicati.

Evidenze (`cargo test` in `core/`, rustc 1.97, Linux; CI su Ubuntu e Windows):

| Test | Esito |
|---|---|
| R02 passi 0–5 confrontati con `tests/fixtures/r02-atteso.json` | superato |
| Import ripetuto identico, originali byte per byte invariati, omonimi distinti | superato |
| Campi e sezioni sconosciuti conservati e segnalati; file malformato escluso con motivo | superato |
| Chiavi segrete vuote nel laboratorio | superato |
| Unit test albero e lettore (9) | superati |

Limiti noti del passo 1:

- Gli host di Produzione si chiamano `A` e `B` nel JSON e `host-a`/`host-b` nel laboratorio:
  il test traduce i nomi.
- Il registro dei profili non esiste ancora: «profilo mancante blocca la connessione» resta da provare.
- L'elenco delle chiavi note è completo solo per `CONNECTION`; le altre sezioni sono verificate
  solo per nome.
- La promozione avviene solo sulla cartella di primo livello. Promuovere anche sulle
  sottocartelle è una scelta da discutere.
- Lettura di password ed Expect/Send (R01, R10) esclusa: i segreti arriveranno con il vault.

## Passo 2 · Guscio Flutter (`app/`)

App `osf_app` creata con Flutter 3.50.3 (Dart 3.14.3) e integrata con `flutter_rust_bridge_codegen integrate`
2.12.0. Il crate `osf_bridge` espone un handle opaco `Archivio` (importa, voci, rapporto, anteprima, applica)
con chiamate sincrone; Flutter non duplica logica.

Evidenze:

| Piattaforma | Prova | Esito |
|---|---|---|
| Linux x64 (container, Xvfb) | `flutter analyze` | nessun problema |
| Linux x64 (container, Xvfb) | `flutter test integration_test -d linux`: import, B porta 2222 locale, profilo da Azienda, porta 2200 su Azienda con anteprima e conferma, gateway non modificabile su SSH | superato |
| Windows 11 26H2 (PC di prova, Flutter 3.50.3, Rust 1.100.1 MSVC, VS Build Tools 2022 17.14) | `cargo test` del core (13 test) | superato |
| Windows 11 26H2 (stesso PC) | `flutter test integration_test -d windows`, stessa prova di Linux | superato |
| Android, iOS | build e avvio | da eseguire (Android: licenze SDK da accettare; iOS: serve un Mac) |

Osservazioni:

- Flutter 3.50 usa il pacchetto `material_ui` al posto di `package:flutter/material.dart` nei progetti nuovi.
- Il codegen richiede `flutter` nel PATH anche quando genera solo il lato Rust.
- Su Windows la build con plugin richiede la Modalità sviluppatore (symlink): attivata sul PC di prova
  con `AllowDevelopmentWithoutDevLicense=1`. Da documentare per chi compila; l'app installata non ne ha bisogno.
- Le chiamate sono sincrone perché l'albero del laboratorio è piccolo; con archivi grandi misurare i tempi
  e passare ad API asincrone se servono più di pochi millisecondi.

## Passo 3a · SSH con russh (`ssh/`)

Crate `osf-ssh`, separato dal core. Il profilo è una sequenza di fattori (`Password`, `TastieraInterattiva`,
`Chiave` con passphrase, `Certificato`); i segreti sono `Segreto` (azzerati alla distruzione, mai stampati) e
vengono passati al momento dell'uso. Le risposte keyboard-interactive arrivano da un `Risponditore`
fornito dall'interfaccia, che riceve anche il flag di eco.

Prova `tests/laboratorio.rs` (`OSF_SSH_LAB=1`): un `sshd` OpenSSH 9.6 per scenario su `127.0.0.1`,
utente `lab-user`; password, passphrase, chiavi ed25519, CA e segreto TOTP generati a ogni esecuzione.

| Metodo R03 | Configurazione sshd | Prova | Esito |
|---|---|---|---|
| Password | `AuthenticationMethods password` | accesso; password errata rifiutata come fattore 0 | superato |
| Richiesta interattiva | `keyboard-interactive` via PAM | accesso; prompt senza eco; annullamento dall'utente | superato |
| Chiave con passphrase | `publickey` | accesso; senza passphrase errore chiave, nessun tentativo | superato |
| Certificato | `publickey`, `TrustedUserCAKeys`, nessuna authorized_keys | accesso col certificato; stessa chiave senza certificato rifiutata | superato |
| Chiave seguita da MFA | `publickey,keyboard-interactive`, TOTP con `pam_oath` | accesso con OTP; profilo senza secondo fattore interrotto con `FattoreMancante`; OTP errato rifiutato | superato |
| Host non attendibile | impronta attesa diversa | rifiuto prima di qualunque fattore | superato |

Osservazioni:

- **Backend crittografico: `ring`** (deciso il 2026-12-21, criterio richiesto: minore esposizione a CVE).
  russh 0.66 usa per impostazione predefinita `aws-lc-rs`; con `ring` si attivano solo le feature necessarie.
  Confronto sugli advisory OSV/RustSec al 2026-12-21:

  | | ring 0.17 | aws-lc-sys (AWS-LC) |
  |---|---|---|
  | Advisory | 1: CVE-2025-4432 / RUSTSEC-2025-0009, panic in AES con overflow-checks, solo QUIC; corretto in 0.17.12 (in uso 0.17.14) | 6 nel 2026: CVE-2026-3336/3337/3338/4428 (PKCS7, CRL, AES-CCM timing), RUSTSEC-2026-0044 (name constraints X.509); più il bollettino AWS 2026-196 su una scrittura fuori limiti nella decifratura a blocchi con padding |
  | Superficie | sole primitive usate da TLS/SSH, poco C/asm | libcrypto completa (X.509, PKCS7, CRL, CBC...) |
  | Build | nessun requisito extra su Windows, Android, iOS | NASM su Windows (la build sul PC falliva), CMake per alcuni target |
  | A favore di AWS-LC | | modulo validato FIPS 140-3, parti con verifica formale |

  Quasi tutti gli advisory AWS-LC toccano funzioni che SSH non usa, ma restano codice compilato nell'app.
  Con `ring` la superficie è minore e lo storico più pulito; se servirà la conformità FIPS si potrà
  rivalutare. Disattivati anche `cipher-aes-cbc` (modalità CBC, deprecata in SSH) e le chiavi ML-DSA.
  La CI esegue `cargo audit` sui lockfile. Le prove di laboratorio passano identiche con `ring`.
- Il servizio PAM del secondo fattore si sceglie con `PAMServiceName` dove esiste (OpenSSH recenti, runner
  Ubuntu 26.04); con OpenSSH 9.6 si usa il nome dell'eseguibile (collegamento simbolico). Solo nel laboratorio.
- Non provati: agent forwarding, chiavi RSA e hardware (PKCS#11), jump host. Restano lacune aperte.

## Passo 3b · Terminale Flutter (`app/lib/terminale.dart`)

`osf-ssh` apre una shell con PTY `xterm-256color` e separa lettura e scrittura (`LetturaShell`, `ScritturaShell`).
Il bridge espone un `Terminale` opaco: `connetti`, `uscita()` come `Stream` Dart, `scrivi`, `ridimensiona`,
`chiudi`. Il widget è [xterm.dart](https://pub.dev/packages/xterm) 4.0.0; l'output è decodificato UTF-8 a blocchi
per non spezzare i caratteri multibyte tra pacchetti.

| Piattaforma | Prova | Esito |
|---|---|---|
| Linux x64 (Xvfb) | `tool/prova_terminale.sh`: login a password su sshd di laboratorio, comando, `stty size` uguale alla vista, colore ANSI e UTF-8 (`perché`), resize 100×30 visto dal PTY remoto, `exit 3` e disconnessione | superato |
| Linux, unit di laboratorio `osf-ssh` | PTY 80×24, resize 132×40, stato di uscita | superato |
| Windows 11 (PC di prova) | `tool/prova_terminale.ps1`: stessa prova contro sshd Alpine in Docker su 127.0.0.1:2222, container rimosso a fine prova | superato |

Osservazioni:

- **Rischio manutenzione**: xterm.dart 4.0.0 è del febbraio 2024, nessun rilascio da allora. Funziona con
  Flutter 3.50 ma va valutato un fork o un'alternativa prima della fase 2.
- xterm.dart 4.0.0 non passa `viewId` al client di input: su Windows con Flutter 3.50 la tastiera non arrivava
  al terminale («Could not set client, view ID is null»). Corretto in una copia locale
  (`app/third_party/xterm`, MIT, vedi `OSF-PATCH.md`).
- Dopo la chiusura del canale l'interfaccia deve staccare input e resize: un resize tardivo produceva
  «Channel send error» (corretto).
- Ancora da provare: tastiera mobile (Ctrl, Esc, frecce, Alt/Meta), copia e incolla, accessibilità,
  prestazioni con output abbondante, apparati di rete (R05).

## Passo 4 fase A · RDP diretto con IronRDP (`rdp/`, `app/lib/desktop_rdp.dart`)

Nessun RD Gateway di prova disponibile: la fase A verifica IronRDP contro **xrdp 0.9.24** (TLS, senza NLA),
in locale sul container e in Docker sul PC Windows (solo 127.0.0.1, utente `lab-user`, password e
certificato generati a ogni esecuzione, container rimosso a fine prova). NLA, certificati Windows e
RD Gateway restano alla fase B (VM Windows Server 2025 di valutazione).

Scelte:

- IronRDP 0.19 in modalità bloccante (`ironrdp-blocking`), un thread per sessione; i fotogrammi RGBA
  interi arrivano a Dart al massimo ~15 al secondo e vengono disegnati con `decodeImageFromPixels`.
- TLS con rustls e backend **ring** (come osf-ssh, niente AWS-LC né NASM); il certificato del server è
  accettato solo se la sua impronta SHA256 coincide con quella attesa, come la chiave host SSH.
  rustls 0.23.48 segna `ring::default_provider` come deprecato solo per l'assenza di scambio chiavi
  post-quantistico, che i server RDP oggi non negoziano.
- CredSSP senza accesso di rete (niente KDC Kerberos): basta NTLM; da rivedere in fase B con il dominio.

| Piattaforma | Prova | Esito |
|---|---|---|
| Linux (container), `rdp/tool/laboratorio.sh` | cattura del desktop 1024×768; impronta sbagliata rifiutata con l'impronta ricevuta nell'errore; sessione con mouse e testo Unicode + Invio in un xterm remoto, chiusura pulita | superato |
| Linux x64 (Xvfb), `app/tool/prova_rdp.sh` | Flutter: connessione, primo fotogramma 1280×800, tastiera e mouse dalla vista, fotogrammi aggiornati, disconnessione | superato |
| Windows 11 (PC di prova) | build di osf-rdp in 40 s senza NASM; test Rust di laboratorio contro xrdp in Docker | superato |
| Windows 11 (PC di prova), `app/tool/prova_rdp.ps1` | stessa prova Flutter contro xrdp in Docker su 127.0.0.1:3390 | superato |

Osservazioni:

- **Incompatibilità IronRDP 0.19 con xrdp**: dalla 0.12.0 `ironrdp-pdu` rifiuta le chiavi di licenza con
  meno di 512 bit significativi, e xrdp invia una chiave fissa da 64 byte con modulo a 511 bit
  («RSA public key modulus is shorter than 512 bits»). Corretto in una copia locale
  (`rdp/third_party/ironrdp-pdu`, vedi `OSF-PATCH.md`) che controlla la larghezza dichiarata. Da
  proporre upstream; con server Windows il problema non dovrebbe presentarsi (da verificare in fase B).
- Fotogrammi interi a ogni aggiornamento: semplici ma pesanti (4 MB a 1280×800). Per la fase 2 vanno
  inviati solo i rettangoli cambiati e valutato il canale grafico RDPGFX/H.264.
- Ancora da provare: NLA, certificati non attendibili di Windows, RD Gateway, ridimensionamento
  dinamico, appunti, tastiera mobile, layout di tastiera non US per gli scancode.

## Criterio di decisione

Adottare lo stack se i passi 2–4 non trovano blocchi su RD Gateway, tastiera mobile,
accessibilità e gestori di credenziali. Ogni blocco va documentato con piattaforma, versione
ed evidenza anonimizzata, poi si valuta l'alternativa (es. UI nativa per piattaforma).
