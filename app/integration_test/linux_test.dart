// Runner Linux: schermo intero, riduzione a icona e chiusura del vault quando si blocca lo schermo. Servono un bus di
// sessione senza un salvaschermo vero, un gestore di finestre e python3-gi.
// Esecuzione dalla cartella app/: ./tool/prova_linux.sh integration_test/linux_test.dart

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:osf_app/alla_x.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/schermo_intero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-linux-');
  final archivio = '${tmp.path}/archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Future<void> attendi(WidgetTester t, bool Function() vero, String cosa) async {
    final limite = DateTime.now().add(const Duration(seconds: 20));
    while (!vero()) {
      if (DateTime.now().isAfter(limite)) fail('$cosa: non arrivato in 20 secondi');
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('schermo intero: la finestra prende tutto lo schermo e torna com\'era', (t) async {
    await t.pumpWidget(OsfApp(percorsoArchivio: archivio));
    await t.pumpAndSettle();
    final schermo = t.view.display.size;
    final prima = t.view.physicalSize;
    expect(prima, isNot(schermo));

    await finestraASchermoIntero(true);
    await attendi(t, () => t.view.physicalSize == schermo, 'schermo intero');
    await finestraASchermoIntero(false);
    await attendi(t, () => t.view.physicalSize == prima, 'finestra di prima');
  });

  testWidgets('la x può ridurre la finestra a icona', (t) async {
    await t.pumpWidget(OsfApp(percorsoArchivio: archivio));
    await t.pumpAndSettle();
    // Ridotta a icona l'app non disegna: qui si aspetta senza pump.
    Future<void> visibile(bool si) async {
      final limite = DateTime.now().add(const Duration(seconds: 20));
      bool ora() => WidgetsBinding.instance.lifecycleState != AppLifecycleState.hidden;
      while (ora() != si) {
        if (DateTime.now().isAfter(limite)) fail('finestra ${si ? 'riaperta' : 'ridotta'}: non arrivata in 20 secondi');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    expect(await togliFinestra(AllaX.riduci), isTrue);
    await visibile(false);
    final r = await Process.run('/usr/bin/python3', ['tool/riporta_finestre.py']);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    await visibile(true);
  });

  for (final (nome, percorso) in [
    ('org.gnome.ScreenSaver', '/org/gnome/ScreenSaver'),
    ('org.freedesktop.ScreenSaver', '/ScreenSaver'),
  ]) {
    testWidgets('$nome: il blocco dello schermo chiude il vault', (t) async {
      await t.pumpWidget(OsfApp(percorsoArchivio: archivio));
      await t.pumpAndSettle();
      const principale = 'principale di prova';
      if (statoVault(archivio: archivio).esiste) {
        await sbloccaVault(archivio: archivio, principale: principale);
      } else {
        await creaVault(archivio: archivio, principale: principale);
      }
      expect(statoVault(archivio: archivio).aperto, isTrue);

      final r = await Process.run('/usr/bin/python3', ['tool/finto_salvaschermo.py', nome, percorso]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      await attendi(t, () => !statoVault(archivio: archivio).aperto, 'chiusura del vault');
    });
  }

  test('un metodo sconosciuto non passa in silenzio', () async {
    await expectLater(
      const MethodChannel('osf/finestra').invokeMethod<void>('altro'),
      throwsA(isA<MissingPluginException>()),
    );
  });
}
