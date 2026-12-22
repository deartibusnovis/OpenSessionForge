// Barra dei menu, scorciatoie delle schede, opzione di chiusura con l'ultima scheda.
// Nessun server: le sessioni sintetiche puntano a host inesistenti, le schede restano aperte.
// Esecuzione dalla cartella app/: flutter test integration_test/menu_test.dart -d linux (o windows).

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/menu.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/vista.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-menu-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Future<void> menu(WidgetTester t, List<String> voci) async {
    for (final v in voci) {
      await t.tap(find.byKey(Key('menu:$v')));
      await t.pumpAndSettle();
    }
  }

  Future<void> tasti(WidgetTester t, LogicalKeyboardKey tasto, {bool maiusc = false}) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (maiusc) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(tasto);
    if (maiusc) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
  }

  testWidgets('menu, schede da tastiera, chiusura con l\'ultima scheda', (t) async {
    expect(File('pubspec.yaml').readAsStringSync(), contains('version: $versioneApp+'));
    var uscite = 0;
    esciApp = () async => uscite++;

    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await menu(t, ['File', 'Importa', 'importa-sessioni']);
    await t.tap(find.byKey(const Key('conferma-import')));
    await t.pumpAndSettle();

    // Visualizza: i pannelli si commutano da menu e da tastiera.
    expect(find.byKey(const Key('nascondi-proprieta')), findsOneWidget);
    await menu(t, ['Visualizza', 'Proprietà']);
    expect(find.byKey(const Key('nascondi-proprieta')), findsNothing);
    await menu(t, ['Visualizza', 'Proprietà']);
    await tasti(t, LogicalKeyboardKey.keyB, maiusc: true);
    expect(find.byKey(const Key('nodo:Azienda')), findsNothing);
    await tasti(t, LogicalKeyboardKey.keyB, maiusc: true);
    expect(find.byKey(const Key('nodo:Azienda')), findsOneWidget);

    // Una sessione aperta e duplicata; si passa da una all'altra.
    for (final p in ['Azienda', 'Azienda/Rete']) {
      if (find.byKey(const Key('nodo:Azienda/Rete/host-a')).evaluate().isNotEmpty) break;
      if (p == 'Azienda' && find.byKey(const Key('nodo:Azienda/Rete')).evaluate().isNotEmpty) continue;
      await t.tap(find.byKey(Key('nodo:$p')));
      await t.pumpAndSettle();
    }
    await t.tap(find.byKey(const Key('nodo:Azienda/Rete/host-a')));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('apri:Azienda/Rete/host-a')));
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    await tasti(t, LogicalKeyboardKey.keyD, maiusc: true);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('scheda:host-a (2)')), findsOneWidget);
    int attiva() => t
        .widgetList<TestataRiquadro>(find.byType(TestataRiquadro, skipOffstage: false))
        .toList()
        .indexWhere((r) => r.attiva);
    expect(attiva(), 1);
    await tasti(t, LogicalKeyboardKey.tab);
    expect(attiva(), 0);
    await tasti(t, LogicalKeyboardKey.tab, maiusc: true);
    expect(attiva(), 1);
    await menu(t, ['Finestra', 'vai:host-a']);
    expect(attiva(), 0);

    // Doppio clic su una scheda: chiede se duplicarla o chiuderla. Due clic lenti non bastano.
    // Conta quando si e' premuto, non quando l'app risponde: qui l'app resta ferma tra i due clic.
    var orario = const Duration(seconds: 1);
    Future<void> clic(String scheda, {int volte = 2}) async {
      orario += const Duration(seconds: 1);
      for (var n = 0; n < volte; n++) {
        final g = await t.createGesture();
        final dove = t.getCenter(find.descendant(of: find.byKey(Key('scheda:$scheda')), matching: find.text(scheda)));
        await g.down(dove, timeStamp: orario);
        await g.up(timeStamp: orario + const Duration(milliseconds: 40));
        orario += const Duration(milliseconds: 150);
        await t.pump(const Duration(milliseconds: 50));
        if (n == 0) sleep(const Duration(milliseconds: 400));
      }
      await t.pump(const Duration(seconds: 1));
    }

    Future<void> doppioClic(String testo) async {
      await menu(t, ['Strumenti', 'Opzioni...']);
      await t.tap(find.byKey(const Key('opzione:doppio-clic')));
      await t.pumpAndSettle();
      await t.tap(find.text(testo).last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('opzioni:salva')));
      await t.pumpAndSettle();
    }

    final duplica = find.byKey(const Key('scheda-menu:Duplica'));
    await clic('host-a (2)', volte: 1);
    expect(attiva(), 1);
    await clic('host-a (2)', volte: 1);
    expect(duplica, findsNothing);
    await clic('host-a (2)');
    await t.tap(duplica);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('scheda:host-a (3)')), findsOneWidget);
    await clic('host-a (3)');
    await t.tap(find.byKey(const Key('scheda-menu:Chiudi')));
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('scheda:host-a (3)')), findsNothing);
    // Scelta fissa in Opzioni: nessun popup.
    await doppioClic('Duplica la scheda');
    await clic('host-a');
    expect(duplica, findsNothing);
    expect(find.byKey(const Key('scheda:host-a (3)')), findsOneWidget);
    await doppioClic('Chiudi la scheda');
    await clic('host-a (3)');
    expect(find.byKey(const Key('scheda:host-a (3)')), findsNothing);
    expect(File('${tmp.path}${Platform.pathSeparator}ui.json').readAsStringSync(), contains('"doppioClic":"chiudi"'));
    await menu(t, ['Finestra', 'vai:host-a']);

    // Opzione spenta: chiudere l'ultima scheda lascia aperta l'app.
    await menu(t, ['Schede', 'Chiudi le altre']);
    expect(find.byKey(const Key('scheda:host-a (2)')), findsNothing);
    await tasti(t, LogicalKeyboardKey.keyW, maiusc: true);
    expect(find.byKey(const Key('scheda:host-a')), findsNothing);
    expect(uscite, 0);

    // Chiudi tutte: nessuna connessione attiva, quindi nessuna conferma.
    for (var n = 0; n < 2; n++) {
      await menu(t, ['File', 'Riapri recente', 'recente:Azienda/Rete/host-a']);
      await t.pump(const Duration(seconds: 1));
    }
    expect(find.byKey(const Key('scheda:host-a (2)')), findsOneWidget);
    await menu(t, ['Schede', 'Chiudi tutte']);
    expect(find.byKey(const Key('conferma-chiudi-schede')), findsNothing);
    expect(find.byKey(const Key('scheda:host-a')), findsNothing);
    expect(uscite, 0);

    // Accesa: l'app si chiude con l'ultima, e la scelta e' salvata.
    await menu(t, ['Strumenti', 'Opzioni...']);
    await t.tap(find.byKey(const Key('opzione:chiudi-con-ultima')));
    await t.tap(find.byKey(const Key('opzione:copia-selezione')));
    await t.tap(find.byKey(const Key('opzione:incolla-destro')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('opzioni:salva')));
    await t.pumpAndSettle();
    final salvate = File('${tmp.path}${Platform.pathSeparator}ui.json').readAsStringSync();
    expect(salvate, contains('"chiudiConUltima":true'));
    expect(salvate, contains('"copiaSelezione":false'));
    expect(salvate, contains('"incollaDestro":false'));
    await menu(t, ['File', 'Riapri recente', 'recente:Azienda/Rete/host-a']);
    await t.pump(const Duration(seconds: 1));
    // Con una finestra di dialogo aperta le scorciatoie non toccano le schede.
    await menu(t, ['Aiuto', 'Informazioni...']);
    expect(find.text('Versione $versioneApp'), findsOneWidget);
    // Nella barra in alto niente nome ne' versione: sono nel titolo della finestra.
    expect(find.text('OpenSessionForge'), findsOneWidget);
    expect(find.byKey(const Key('versione')), findsNothing);
    expect(find.text('Created, designed and built by Roberto Agria, with some outside help'), findsOneWidget);
    await tasti(t, LogicalKeyboardKey.keyW, maiusc: true);
    expect(uscite, 0);
    await t.tap(find.text('Chiudi').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chiudi:host-a')));
    await t.pumpAndSettle();
    expect(uscite, 1);

    // Finestra stretta: nessun elemento fuori dallo spazio (un overflow fa fallire la prova).
    await t.binding.setSurfaceSize(const Size(520, 600));
    await t.pumpAndSettle();
    await t.binding.setSurfaceSize(null);
    await t.pumpAndSettle();
  });
}
