// Profili di autenticazione sul laboratorio sintetico: completamento dall'albero, modifica,
// rinomina propagata all'albero, eliminazione e dati di connessione precompilati.
// Esecuzione dalla cartella app/: flutter test integration_test/profili_test.dart -d linux (o windows).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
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
