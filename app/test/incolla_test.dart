import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/incolla.dart';

void main() {
  test('un a capo vale un solo Invio e i controlli spariscono', () {
    expect(testoDaIncollare('uno\r\ndue\ntre\r'), 'uno\rdue\rtre\r');
    expect(testoDaIncollare('a\tb perché 你'), 'a\tb perché 你');
    // Fine dell'incolla protetto nascosta nel testo: senza ESC resta testo innocuo.
    expect(testoDaIncollare('x\x1b[201~\ny\x9b201~\x00\x7f'), 'x[201~\ry201~');
  });

  /// Appunti finti, come se il testo arrivasse da un altro programma. `occupati`: quante letture
  /// falliscono prima di riuscire.
  void appunti(WidgetTester t, String? testo, {int occupati = 0}) {
    var falliti = 0;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method != 'Clipboard.getData') return null;
      if (falliti++ < occupati) throw PlatformException(code: 'Clipboard error', message: 'Unable to open clipboard');
      return testo == null ? null : {'text': testo};
    });
  }

  Future<List<String>> prepara(WidgetTester t) async {
    final inviati = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => incollaDagliAppunti(ctx, invia: inviati.add),
              child: const Text('prova'),
            ),
          ),
        ),
      ),
    );
    return inviati;
  }

  Future<void> incolla(WidgetTester t) async {
    await t.tap(find.text('prova'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  testWidgets('una riga copiata da un altro programma parte subito', (t) async {
    final inviati = await prepara(t);
    appunti(t, 'ls -l');
    await incolla(t);
    expect(find.byKey(const Key('incolla:conferma')), findsNothing);
    expect(inviati, ['ls -l']);
  });

  testWidgets('più righe di Windows partono solo dopo la conferma, con un Invio per riga', (t) async {
    final inviati = await prepara(t);
    appunti(t, 'uno\r\ndue\r\n');
    await incolla(t);
    expect(find.text('Incollare 2 righe?'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(inviati, isEmpty);
    await incolla(t);
    await t.tap(find.byKey(const Key('incolla:conferma')));
    await t.pumpAndSettle();
    expect(inviati, ['uno\rdue\r']);
  });

  testWidgets('immagini e file negli appunti non mandano nulla', (t) async {
    final inviati = await prepara(t);
    appunti(t, null);
    await incolla(t);
    expect(inviati, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('appunti occupati: riprova, poi lo dice', (t) async {
    final inviati = await prepara(t);
    appunti(t, 'pwd', occupati: 2);
    await incolla(t);
    expect(inviati, ['pwd']);
    appunti(t, 'pwd', occupati: 99);
    await incolla(t);
    expect(inviati, ['pwd']);
    expect(find.textContaining('Appunti occupati'), findsOneWidget);
  });
}
