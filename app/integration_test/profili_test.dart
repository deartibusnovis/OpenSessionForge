// Profili di autenticazione sul laboratorio sintetico: completamento dall'albero, modifica,
// rinomina propagata all'albero, eliminazione e dati di connessione precompilati.
// Esecuzione dalla cartella app/: flutter test integration_test/profili_test.dart -d linux (o windows).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

/// USERNAME cifrato sintetico di lab/.../Cifrato.xcrf: non deve finire nei profili.
const utenteCifrato = 'AAcOFRwjKjE4P0ZNVFtiaXB3foWMk5qhqK';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-profili-');
  final sep = Platform.pathSeparator;
  final archivio = '${tmp.path}${sep}archivio.json';
  final fileProfili = File('${tmp.path}${sep}profili.json');
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Future<void> scrivi(WidgetTester t, String chiave, String testo) async {
    await t.enterText(find.byKey(Key(chiave)), testo);
    await t.pump();
  }

  testWidgets('profili: elenco, modifica, rinomina, eliminazione, connessione', (t) async {
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('importa')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('conferma-import')));
    await t.pumpAndSettle();

    // L'import ha letto i profili sintetici di Common/Credential (P usato, Q no), senza password.
    expect(fileProfili.existsSync(), isTrue);
    expect(fileProfili.readAsStringSync(), isNot(contains('SEGRETO-SINTETICO')));
    await t.tap(find.byKey(const Key('apri-profili')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('profilo:P')), findsOneWidget);
    expect(find.byKey(const Key('profilo:Q')), findsOneWidget);
    expect(find.textContaining('lab-user · Password'), findsOneWidget);
    // Il profilo con USERNAME cifrato è presente ma senza utente (da compilare).
    expect(find.byKey(const Key('profilo:Cifrato')), findsOneWidget);
    expect(fileProfili.readAsStringSync(), isNot(contains(utenteCifrato)));

    // Reimport dal pulsante: nessun cambiamento, nota sulla chiave da esportare.
    await t.tap(find.byKey(const Key('importa-profili')));
    await t.pumpAndSettle();
    expect(find.textContaining('0 aggiunti'), findsOneWidget);
    expect(find.textContaining('lab-chiave'), findsOneWidget);
    // Una cartella senza profili si dice, e non si può confermare.
    await t.enterText(find.byKey(const Key('cartella-sessions')), tmp.path);
    await t.tap(find.byKey(const Key('leggi-cartella')));
    await t.pumpAndSettle();
    expect(find.textContaining('nessun profilo di Xshell'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('conferma-import-profili'))).onPressed, isNull);
    // La cartella dei profili va bene anche scelta direttamente.
    await t.enterText(find.byKey(const Key('cartella-sessions')), '$percorsoLab/../Common/Credential');
    await t.tap(find.byKey(const Key('leggi-cartella')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('conferma-import-profili')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('elimina-profilo:P')), findsOneWidget);
    expect(t.widget<IconButton>(find.byKey(const Key('elimina-profilo:P'))).onPressed, isNull);

    // Modifica e rinomina di P.
    await t.tap(find.byKey(const Key('modifica-profilo:P')));
    await t.pumpAndSettle();
    await scrivi(t, 'profilo:nome', 'Lab P');
    await scrivi(t, 'profilo:utente', 'lab-admin');
    await t.tap(find.byKey(const Key('profilo:metodo')));
    await t.pumpAndSettle();
    await t.tap(find.text('Chiave privata').last);
    await t.pumpAndSettle();
    await scrivi(t, 'profilo:chiave', '/chiavi/lab.example.invalid');
    await t.tap(find.byKey(const Key('profilo:salva')));
    await t.pumpAndSettle();
    // Il file non esiste: avviso, e il secondo clic salva comunque.
    expect(find.textContaining('non esiste'), findsOneWidget);
    await t.tap(find.text('Salva comunque'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('profilo:Lab P')), findsOneWidget);
    expect(find.byKey(const Key('profilo:P')), findsNothing);

    // Nuovo profilo non usato: si elimina.
    await t.tap(find.byKey(const Key('nuovo-profilo')));
    await t.pumpAndSettle();
    await scrivi(t, 'profilo:nome', 'Vuoto');
    await t.tap(find.byKey(const Key('profilo:salva')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('profilo:Vuoto')), findsOneWidget);
    await t.tap(find.byKey(const Key('elimina-profilo:Vuoto')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('profilo:Vuoto')), findsNothing);
    await t.tap(find.byKey(const Key('chiudi-profili')));
    await t.pumpAndSettle();

    // Nessun segreto nel file dei profili.
    final json = fileProfili.readAsStringSync();
    expect(json, contains('lab-admin'));
    // Nessun valore segreto (password marcata, chiave base64 cifrata): solo utente e metodo.
    expect(json.toLowerCase(), isNot(contains("segreto")));
    expect(json, isNot(contains(utenteCifrato)));
    expect(json.toLowerCase(), isNot(contains('passphrase')));

    // Scelta del profilo: utente e tipo di accesso di ognuno, cosa si eredita, ricerca.
    String? testo(String chiave) => t.widget<Text>(find.byKey(Key(chiave))).data;
    String nota(String chiave) => (t.widget<ListTile>(find.byKey(Key(chiave))).subtitle! as Text).data!;
    const host = 'Azienda/Linux/Produzione/host-b';
    for (final p in ['Azienda', 'Azienda/Linux', 'Azienda/Linux/Produzione', host]) {
      if (find.byKey(const Key('nodo:$host')).evaluate().isNotEmpty && p != host) continue;
      await t.ensureVisible(find.byKey(Key('nodo:$p')));
      await t.tap(find.byKey(Key('nodo:$p')));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }
    expect(testo('valore:$host:profilo'), 'Lab P');
    expect(testo('accesso:$host'), 'lab-admin · Chiave privata');
    await t.tap(find.byKey(const Key('modifica:profilo')));
    await t.pumpAndSettle();
    expect(nota('scelta-profilo-eredita'), 'Lab P (lab-admin · Chiave privata), da Azienda');
    expect(nota('scelta-profilo:Lab P'), 'lab-admin · Chiave privata');
    expect(nota('scelta-profilo:Cifrato'), contains("manca l'utente"));
    await scrivi(t, 'cerca-profilo', 'chiave');
    expect(find.byKey(const Key('scelta-profilo:Lab P')), findsOneWidget);
    expect(find.byKey(const Key('scelta-profilo-eredita')), findsNothing);
    await scrivi(t, 'cerca-profilo', 'inesistente');
    expect(find.text('Nessun profilo trovato.'), findsOneWidget);
    await scrivi(t, 'cerca-profilo', '');

    // Un profilo creato da qui diventa la scelta, e nelle proprietà si legge come si accede.
    await t.tap(find.byKey(const Key('scelta-profilo-nuovo')));
    await t.pumpAndSettle();
    await scrivi(t, 'profilo:nome', 'Con password');
    await scrivi(t, 'profilo:utente', 'lab-user');
    await t.tap(find.byKey(const Key('profilo:salva')));
    await t.pumpAndSettle();
    expect(t.widget<ListTile>(find.byKey(const Key('scelta-profilo:Con password'))).selected, isTrue);
    await t.tap(find.byKey(const Key('vai-anteprima')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('applica')));
    await t.pumpAndSettle();
    expect(testo('valore:$host:profilo'), 'Con password');
    expect(testo('accesso:$host'), 'lab-user · Password');

    // A vault aperto si vede quali password sono salvate; a vault bloccato si dice che non si sa.
    await creaVault(archivio: archivio, principale: 'principale sintetica di prova');
    await salvaNelVault(
      rif: RiferimentoVault(archivio: archivio, profilo: 'Con password', sessione: ''),
      passphrase: false,
      segreto: 'segreto sintetico',
      approvati: const [],
    );
    for (final aperto in [true, false]) {
      if (!aperto) bloccaVault();
      await t.tap(find.byKey(const Key('modifica:profilo')));
      await t.pumpAndSettle();
      final riga = nota('scelta-profilo:Con password');
      expect(riga, aperto ? 'lab-user · Password · password nel vault' : 'lab-user · Password');
      expect(find.textContaining('Vault bloccato'), aperto ? findsNothing : findsOneWidget);
      await t.tap(find.text('Annulla'));
      await t.pumpAndSettle();
    }

    // «Nessun profilo» disattiva anche quello ereditato; «Eredita» lo riporta.
    for (final (scelta, valore) in [('scelta-profilo-nessuno', '—'), ('scelta-profilo-eredita', 'Lab P')]) {
      await t.tap(find.byKey(const Key('modifica:profilo')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(Key(scelta)));
      await t.tap(find.byKey(Key(scelta)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('vai-anteprima')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('applica')));
      await t.pumpAndSettle();
      expect(testo('valore:$host:profilo'), valore);
    }

    // La rinomina e' salvata nell'archivio e i dati di connessione arrivano dal profilo.
    final a = Archivio.caricaLocale(percorso: archivio)!;
    final d = a.connessione(percorso: 'Azienda/Linux/Produzione/host-b', archivio: archivio);
    expect(d.profilo, 'Lab P');
    expect(d.utente, 'lab-admin');
    expect(d.metodo, 'chiave');
    expect(d.chiave, '/chiavi/lab.example.invalid');
    expect(d.profiloManca, isEmpty);

    // Profilo a chiave senza utente, ereditato dalla cartella: metodo e chiave valgono lo stesso,
    // l'utente resta quello della sessione e si sa cosa manca.
    compilaProfilo(
      archivio: archivio,
      nome: 'Senza utente',
      utente: '',
      metodo: 'chiave',
      chiave: '/chiavi/lab.example.invalid',
    );
    a.applica(percorso: 'Azienda/Linux/Produzione', proprieta: 'profilo', valore: 'Senza utente', portata: 'cartella');
    a.applica(percorso: 'Azienda/Linux/Produzione/host-b', proprieta: 'profilo', valore: null, portata: 'cartella');
    final e = a.connessione(percorso: 'Azienda/Linux/Produzione/host-b', archivio: archivio);
    expect(e.profilo, 'Senza utente');
    expect((e.utente, e.metodo, e.chiave), ('lab-user', 'chiave', '/chiavi/lab.example.invalid'));
    expect(e.profiloManca, "l'utente");
  });
}
