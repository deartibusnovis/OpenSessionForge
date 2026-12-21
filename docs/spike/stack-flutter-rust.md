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
| 3b | Terminale Flutter collegato a russh, tastiera fisica e mobile | PC Windows, poi mobile | da eseguire |
| 4 | RDP con IronRDP diretto e via RD Gateway (R06); CLI Dashlane su Windows (R04) | laboratorio Windows | da eseguire |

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

- russh 0.66 usa per impostazione predefinita `aws-lc-rs`, che su Windows richiede NASM: la build sul PC di prova
  falliva con «NASM command not found». Scelto il backend `ring` (feature esplicite, stessi algoritmi, ML-KEM
  incluso): nessuna dipendenza da NASM/CMake e toolchain più semplice per Android e iOS. Le prove di laboratorio
  passano identiche con `ring`.
- Con OpenSSH 9.6 non esiste `PAMServiceName`: il servizio PAM del secondo fattore si sceglie col nome
  dell'eseguibile (collegamento simbolico), solo nel laboratorio.
- Non provati: agent forwarding, chiavi RSA e hardware (PKCS#11), jump host. Restano lacune aperte.

## Criterio di decisione

Adottare lo stack se i passi 2–4 non trovano blocchi su RD Gateway, tastiera mobile,
accessibilità e gestori di credenziali. Ogni blocco va documentato con piattaforma, versione
ed evidenza anonimizzata, poi si valuta l'alternativa (es. UI nativa per piattaforma).
