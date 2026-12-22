// «Riconnetti» su una scheda SSH o RDP che non si e' collegata: stessa scheda, stesso nome. Il
// server accetta e chiude subito. Esecuzione dalla cartella app/: flutter test integration_test/riconnetti_test.dart -d linux.

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-riconnetti-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));

  Future<void> finche(WidgetTester t, bool Function() vero, String cosa) async {
    for (var i = 0; i < 300; i++) {
      if (vero()) return;
      await t.pump(const Duration(milliseconds: 100));
    }
    fail('timeout: $cosa');
  }

  testWidgets('riconnetti nella stessa scheda, SSH e RDP', (t) async {
    // Tutte le voci del menu della scheda devono starci.
    t.view
      ..physicalSize = const Size(1440, 1000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // Conta i tentativi: il rifiuto e' troppo veloce per vederlo dallo stato della scheda.
    var tentativi = 0;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((s) {
      tentativi++;
      s.destroy();
    });
    final a = Archivio.importa(percorso: percorsoLab);
    for (final p in ['Azienda/Linux/Produzione/host-a', 'Azienda/Windows/srv-rdp']) {
      a.modificaDato(percorso: p, campo: 'host', valore: '127.0.0.1', archivio: archivio);
      a.modificaDato(percorso: p, campo: 'porta', valore: '${server.port}', archivio: archivio);
    }
    a.salvaLocale(percorso: archivio);
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();

    Future<void> seleziona(String percorso) async {
      await t.ensureVisible(k('nodo:$percorso'));
      await t.tap(k('nodo:$percorso'));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    for (final p in ['Azienda', 'Azienda/Linux', 'Azienda/Linux/Produzione', 'Azienda/Windows']) {
      await seleziona(p);
    }
    for (final (percorso, scheda, stato) in [
      ('Azienda/Linux/Produzione/host-a', 'host-a', 'stato-ssh'),
      ('Azienda/Windows/srv-rdp', 'srv-rdp', 'stato-rdp'),
    ]) {
      bool errore() => k(stato).evaluate().isNotEmpty && t.widget<Text>(k(stato)).data!.contains('Errore');
      await seleziona(percorso);
      await t.tap(k('apri:$percorso'));
      await finche(t, errore, '$scheda non collegata');
      final prima = tentativi;
      expect(prima, greaterThan(0));
      await t.tap(k('scheda:$scheda'), buttons: kSecondaryMouseButton);
      await t.pumpAndSettle();
      await t.tap(k('scheda-menu:riconnetti'));
      await finche(t, () => tentativi > prima && errore(), 'nuovo tentativo');
      expect(k('scheda:$scheda'), findsOneWidget);
      expect(k('scheda:$scheda (2)'), findsNothing);
    }
  });
}
