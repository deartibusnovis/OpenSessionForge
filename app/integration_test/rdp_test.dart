// Prova end-to-end del desktop RDP: Flutter -> flutter_rust_bridge -> osf-rdp (IronRDP) -> xrdp di laboratorio.
// Si attiva solo con i --dart-define OSF_RDP_* (vedi tool/prova_rdp.sh e .ps1); altrimenti e' saltata.

import 'dart:io';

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
    final stato = find.byKey(const Key('stato-rdp')).evaluate();
    fail('timeout: $cosa (${stato.isEmpty ? '' : (stato.single.widget as Text).data})');
  }

  /// Pixel del desktop remoto mostrato.
  (int, int) remoto(WidgetTester t) {
    final img = t.widget<RawImage>(find.byKey(const Key('rdp-immagine'))).image!;
    return (img.width, img.height);
  }

  // Il protocollo vuole una larghezza pari.
  (int, int) attesa(Size fisica) => (fisica.width.floor() & ~1, fisica.height.floor());

  testWidgets('desktop RDP: connessione, fotogrammi, tastiera, chiusura', (t) async {
    await t.pumpWidget(const OsfApp());
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('apri-rdp')));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('connetti-rdp')));
    await attendi(t, () => find.byKey(const Key('rdp-immagine')).evaluate().isNotEmpty, 'primo fotogramma');
    // Il desktop nasce grande quanto lo spazio della pagina, senza la barra del titolo.
    expect(remoto(t), attesa(t.getSize(find.byKey(const Key('rdp-area'))) * t.view.devicePixelRatio));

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

  testWidgets('la risoluzione segue il riquadro a sessione aperta', (t) async {
    final misura = ValueNotifier(const Size(900, 600));
    await t.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: ValueListenableBuilder(
            valueListenable: misura,
            builder: (_, m, pagina) => SizedBox.fromSize(size: m, child: pagina),
            child: const PaginaDesktopRdp(),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('connetti-rdp')));
    await attendi(t, () => find.byKey(const Key('rdp-immagine')).evaluate().isNotEmpty, 'primo fotogramma');
    final area = find.byKey(const Key('rdp-area'));
    expect(remoto(t), attesa(t.getSize(area) * t.view.devicePixelRatio));

    // Trascinando si passa da molte misure: il server riceve l'ultima. La larghezza e' dispari.
    for (final m in const [Size(850, 560), Size(780, 500), Size(701, 480)]) {
      misura.value = m;
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pump();
    final finale = t.getSize(area) * t.view.devicePixelRatio;
    await attendi(t, () => remoto(t) == attesa(finale), 'risoluzione nuova');
    // Un pixel remoto per ogni pixel dello schermo, anche dove cadono i clic.
    final disegnata = t.getRect(find.byKey(const Key('rdp-immagine')));
    final (l, a) = remoto(t);
    expect(disegnata.width * t.view.devicePixelRatio, closeTo(l, 0.01));
    expect(disegnata.height * t.view.devicePixelRatio, closeTo(a, 0.01));
    expect(disegnata.topLeft, t.getTopLeft(area));

    // Una finestra ridotta a icona non rimpicciolisce il desktop.
    misura.value = Size.zero;
    await t.pump(const Duration(seconds: 2));
    misura.value = const Size(701, 480);
    await t.pump(const Duration(milliseconds: 100));
    expect(remoto(t), (l, a));

    await t.tap(find.text('Disconnetti'));
    await attendi(t, () => find.textContaining('Disconnesso').evaluate().isNotEmpty, 'chiusura');
  }, skip: PredefinitiRdp.impronta.isEmpty);

  // La pagina senza la copertura che nell'app la nasconde: anche scavalcandola l'input si ferma.
  testWidgets('desktop RDP bloccato: tastiera, mouse e appunti non arrivano', (t) async {
    final chiusa = ValueNotifier(false);
    await t.pumpWidget(MaterialApp(home: PaginaDesktopRdp(chiusa: chiusa)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('connetti-rdp')));
    await attendi(t, () => find.byKey(const Key('rdp-immagine')).evaluate().isNotEmpty, 'primo fotogramma');
    await t.pump(const Duration(seconds: 3));

    Future<void> clic() async {
      // Dentro l'xterm di tool/xrdp-lab/xsession, che riceve i tasti solo sotto il puntatore.
      final r = t.getRect(find.byKey(const Key('rdp-immagine')));
      final (l, a) = remoto(t);
      await t.tapAt(r.topLeft + Offset(r.width * 200 / l, r.height * 200 / a), kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 300));
    }

    // Tasti fisici con la tastiera americana del server di laboratorio.
    Future<void> comando(String testo) async {
      final tasti = [
        for (final c in testo.split(''))
          switch (c) {
            ' ' => LogicalKeyboardKey.space,
            '-' => LogicalKeyboardKey.minus,
            '/' => LogicalKeyboardKey.slash,
            _ => LogicalKeyboardKey(c.codeUnitAt(0)),
          },
        LogicalKeyboardKey.enter,
      ];
      for (final tasto in tasti) {
        await simulateKeyDownEvent(tasto);
        await simulateKeyUpEvent(tasto);
      }
    }

    Future<String?> appunti() async => (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    Future<void> appuntiDalServer(String attesi) async {
      for (var i = 0; i < 100; i++) {
        await t.pump(const Duration(milliseconds: 100));
        if (await appunti() == attesi) return;
      }
      fail('appunti: ${await appunti()} invece di $attesi');
    }

    const copiaTasti = 'xclip -selection clipboard /etc/passwd';
    final tastiArrivati = File('/etc/passwd').readAsStringSync();
    chiusa.value = true;
    await copiaDaFuori('appunti dal pc');
    await clic();
    await comando(copiaTasti);
    for (var i = 0; i < 50; i++) {
      await t.pump(const Duration(milliseconds: 100));
      expect(await appunti(), 'appunti dal pc');
    }

    chiusa.value = false;
    await t.pump(const Duration(milliseconds: 300));
    await clic();
    await appuntiDalServer('appunti dal server');
    // Gli stessi tasti, a scheda sbloccata, arrivano.
    await comando(copiaTasti);
    await appuntiDalServer(tastiArrivati);
    await t.tap(find.text('Disconnetti'));
    await attendi(t, () => find.textContaining('Disconnesso').evaluate().isNotEmpty, 'chiusura');
  }, skip: PredefinitiRdp.impronta.isEmpty);
}
