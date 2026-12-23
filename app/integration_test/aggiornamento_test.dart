// Avviso di nuova versione dentro l'app, con un motore finto: barra, menu Aiuto, Opzioni e ui.json.
// Esecuzione dalla cartella app/: flutter test integration_test/aggiornamento_test.dart -d linux (o windows).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/aggiornamento.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

class MotoreFinto implements Motore {
  int ricerche = 0;
  int installazioni = 0;

  @override
  Future<NuovaVersione?> cerca() async {
    ricerche++;
    return (
      versione: '9.9.9',
      note: const [
        (versione: '9.9.9', data: '2026-01-31', voci: ['Novità finta']),
      ],
    );
  }

  @override
  Stream<double> scarica() => Stream.fromIterable([0.5, 1.0]);

  @override
  void annulla() {}

  @override
  Future<void> installaAllaChiusura() async => installazioni++;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-aggiornamento-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  final popup = find.byKey(const Key('novita'));
  final colorato = find.byKey(const Key('versione:nuova'));

  Future<void> tocca(WidgetTester t, List<String> chiavi) async {
    for (final c in chiavi) {
      await t.tap(find.byKey(Key(c)));
      await t.pumpAndSettle();
    }
  }

  testWidgets('avviso, salto ricordato, controllo a richiesta, opzione, aggiornamento', (t) async {
    final motore = MotoreFinto();
    creaMotore = (_, _) => motore;
    var uscite = 0;
    esciApp = () async => uscite++;
    Map<String, dynamic> ui() =>
        jsonDecode(File('${tmp.path}${Platform.pathSeparator}ui.json').readAsStringSync()) as Map<String, dynamic>;

    Future<void> avvia() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
      await t.pumpAndSettle();
    }

    await avvia();
    expect(popup, findsOneWidget);
    expect(colorato, findsOneWidget);
    await tocca(t, ['novita:salta']);
    expect(colorato, findsNothing);
    expect(ui()['versioneSaltata'], '9.9.9');

    // Riavvio: la versione saltata tace, il controllo a richiesta la mostra.
    await avvia();
    expect(popup, findsNothing);
    await tocca(t, ['menu:Aiuto', 'menu:Controlla nuova versione']);
    expect(popup, findsOneWidget);
    await tocca(t, ['novita:posponi']);

    // Opzione spenta: al riavvio nessuna richiesta.
    await tocca(t, [
      'menu:Strumenti',
      'menu:Opzioni...',
      'opzioni:scheda:aggiornamenti',
      'opzione:avvisa-versioni',
      'opzioni:salva',
    ]);
    expect(ui()['avvisaVersioni'], false);
    final prima = motore.ricerche;
    await avvia();
    expect(motore.ricerche, prima);

    // Nessuna sessione collegata: Aggiorna installa ed esce.
    await tocca(t, ['menu:Aiuto', 'menu:Controlla nuova versione']);
    await t.tap(find.byKey(const Key('novita:aggiorna')));
    // Niente pumpAndSettle: l'indicatore di avanzamento gira finché l'app non si chiude davvero.
    for (var i = 0; i < 20 && uscite == 0; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect((motore.installazioni, uscite), (1, 1));
    await t.pumpWidget(const SizedBox());
  });
}
