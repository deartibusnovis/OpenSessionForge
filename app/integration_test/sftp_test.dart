// Scheda SFTP senza un server: una sessione diventa SFTP dal riepilogo, il pannello del PC si usa
// anche se non si e' collegati, «Riconnetti» riprova nella stessa scheda. Le copie sono in
// sftp_ssh_test.dart. Dalla cartella app/: flutter test integration_test/sftp_test.dart -d linux.

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final sep = Platform.pathSeparator;
  final tmp = Directory.systemTemp.createTempSync('osf-sftp-');
  final archivio = '${tmp.path}${sep}archivio.json';
  final pc = Directory('${tmp.path}${sep}pc${sep}interna')..createSync(recursive: true);
  File('${pc.path}${sep}perché.txt').writeAsStringSync('x' * 1536);
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));
  bool c(String chiave) => k(chiave).evaluate().isNotEmpty;

  testWidgets('sessione SFTP e pannello del PC', (t) async {
    t.view
      ..physicalSize = const Size(1440, 1000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Future<void> finche(bool Function() vero, String cosa) async {
      for (var i = 0; i < 300; i++) {
        if (vero()) return;
        await t.pump(const Duration(milliseconds: 100));
      }
      fail('timeout: $cosa');
    }

    var tentativi = 0;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((s) {
      tentativi++;
      s.destroy();
    });
    const sessione = 'Azienda/Linux/Produzione/host-a';
    final a = Archivio.importa(percorso: percorsoLab);
    a.modificaDato(percorso: sessione, campo: 'host', valore: '127.0.0.1', archivio: archivio);
    a.modificaDato(percorso: sessione, campo: 'porta', valore: '${server.port}', archivio: archivio);
    a.salvaLocale(percorso: archivio);
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    for (final p in ['Azienda', 'Azienda/Linux', 'Azienda/Linux/Produzione', sessione]) {
      await t.ensureVisible(k('nodo:$p'));
      await t.tap(k('nodo:$p'));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    // Il tipo si sceglie dal riepilogo; la porta resta quella della sessione.
    await t.tap(k('riepilogo:Protocollo'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    await t.tap(k('riepilogo-protocollo:SFTP'));
    await t.pumpAndSettle();
    final voce = Archivio.caricaLocale(percorso: archivio)!.voci().firstWhere((v) => v.percorso == sessione);
    expect(voce.protocollo, 'SFTP');

    await t.tap(k('apri:$sessione'));
    bool errore() => c('stato-sftp') && t.widget<Text>(k('stato-sftp')).data!.contains('Errore');
    await finche(errore, 'non collegata');

    // Il PC si sfoglia lo stesso, con tastiera e percorso; non c'e' dove copiare.
    await t.tap(k('PC:percorso'));
    await t.pump();
    await t.enterText(k('PC:percorso'), pc.parent.path);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await finche(() => c('PC:interna'), 'cartella del PC');
    await t.tap(k('PC:interna'));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await finche(() => c('PC:perché.txt'), 'cartella interna');
    expect(find.text('1,5 KB'), findsOneWidget);
    await t.tap(k('PC:perché.txt'));
    await t.pump();
    expect(t.widget<ButtonStyleButton>(k('PC:copia')).onPressed, isNull);
    await t.sendKeyEvent(LogicalKeyboardKey.backspace);
    await finche(() => c('PC:interna'), 'cartella superiore');
    if (Platform.isWindows) {
      // Senza percorso, i dischi.
      await t.tap(k('PC:percorso'));
      await t.pump();
      await t.enterText(k('PC:percorso'), '');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await finche(() => c(r'PC:C:\'), 'dischi');
    }

    final prima = tentativi;
    await t.tap(k('scheda:host-a'), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    await t.tap(k('scheda-menu:riconnetti'));
    await finche(() => tentativi > prima && errore(), 'nuovo tentativo');
    expect(c('scheda:host-a (2)'), isFalse);
  });
}
