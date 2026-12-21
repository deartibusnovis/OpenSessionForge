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
| 2 | Guscio Flutter + flutter_rust_bridge che mostra l'albero risolto | PC Windows, poi Android e iOS | da eseguire |
| 3 | SSH con russh: i cinque metodi di R03 su OpenSSH di laboratorio; terminale Flutter e tastiera mobile | laboratorio | da eseguire |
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

## Criterio di decisione

Adottare lo stack se i passi 2–4 non trovano blocchi su RD Gateway, tastiera mobile,
accessibilità e gestori di credenziali. Ogni blocco va documentato con piattaforma, versione
ed evidenza anonimizzata, poi si valuta l'alternativa (es. UI nativa per piattaforma).
