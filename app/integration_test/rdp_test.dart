// Prova end-to-end del desktop RDP: Flutter -> flutter_rust_bridge -> osf-rdp (IronRDP) -> xrdp di laboratorio.
// Si attiva solo con i --dart-define OSF_RDP_* (vedi tool/prova_rdp.sh e .ps1); altrimenti e' saltata.

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/desktop_rdp.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

import 'copia_da_fuori.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  int fotogrammi() {
    final w = find.byKey(const Key('rdp-fotogrammi')).evaluate();
    if (w.isEmpty) return 0;
    return int.parse((w.single.widget as Text).data!.split(' ').last);
  }

  Future<void> attendi(WidgetTester t, bool Function() condizione, String cosa) async {
    for (var i = 0; i < 200; i++) {
      await t.pump(const Duration(milliseconds: 100));
      if (condizione()) return;
    }
    fail('timeout: $cosa');
  }

  testWidgets('desktop RDP: connessione, fotogrammi, tastiera, chiusura', (t) async {
    await t.pumpWidget(const OsfApp());
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('apri-rdp')));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('connetti-rdp')));
    await attendi(t, () => find.byKey(const Key('rdp-immagine')).evaluate().isNotEmpty, 'primo fotogramma');
    final img = (find.byKey(const Key('rdp-immagine')).evaluate().single.widget as RawImage).image!;
    expect((img.width, img.height), (1280, 800));

    // Puntatore sul desktop e testo da tastiera: lo schermo remoto deve cambiare.
    await t.pump(const Duration(seconds: 2));
    final prima = fotogrammi();
    final centro = t.getCenter(find.byKey(const Key('rdp-immagine')));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: centro / 4);
    await mouse.moveTo(centro / 3);
    for (final c in 'echo osf'.split('')) {
      await simulateKeyDownEvent(
        c == ' ' ? LogicalKeyboardKey.space : LogicalKeyboardKey(c.codeUnitAt(0)),
        character: c,
      );
    }
    await simulateKeyDownEvent(LogicalKeyboardKey.enter);
    await attendi(t, () => fotogrammi() > prima, 'fotogrammi dopo l\'input');

    // Appunti: il testo copiato da un altro programma arriva al server, che ne copia un altro
    // (tool/xrdp-lab/xsession), e quello arriva al PC.
    await copiaDaFuori('appunti dal pc');
    await mouse.down(centro / 3);
    await mouse.up();
    String? copiato;
    for (var i = 0; i < 100 && copiato != 'appunti dal server'; i++) {
      await t.pump(const Duration(milliseconds: 100));
      copiato = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    }
    expect(copiato, 'appunti dal server');
    await mouse.removePointer();

    await t.tap(find.text('Disconnetti'));
    await attendi(t, () => find.textContaining('Disconnesso').evaluate().isNotEmpty, 'chiusura');
  }, skip: PredefinitiRdp.impronta.isEmpty);
}
