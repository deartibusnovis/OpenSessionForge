// Blocco dell'app e tempo di inattività (R15), senza server: password temporanea, password
// principale, finestre di dialogo coperte, attesa dopo gli errori, proprietà ereditabile.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/blocco.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-blocco-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));

  Future<void> menu(WidgetTester t, List<String> voci) async {
    for (final v in voci) {
      await t.tap(k('menu:$v'));
      await t.pumpAndSettle();
    }
  }

  Future<void> attendi(WidgetTester t, bool Function() vero, String cosa) async {
    for (var i = 0; i < 200; i++) {
      if (vero()) return;
      await t.pump(const Duration(milliseconds: 100));
    }
    fail('timeout: $cosa');
  }

  bool bloccata() => k('app-bloccata').evaluate().isNotEmpty;

  /// Prova una password sulla copertura e attende la risposta.
  Future<void> prova(WidgetTester t, String password) async {
    await t.enterText(k('sblocco:app'), password);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    await attendi(t, () => find.text('Attendi...').evaluate().isEmpty, 'verifica');
    await t.pump();
  }

  testWidgets('blocco dell\'app, a mano e per inattività', (t) async {
    // Misura fissa: lo schermo dei runner Windows e' stretto (vedi gruppi_test).
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);

    var avanti = Duration.zero;
    creaOrologio = () => Orologio(sistema: () => DateTime.now().add(avanti));
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await menu(t, ['File', 'Importa', 'importa-sessioni']);
    await t.tap(k('conferma-import'));
    await t.pumpAndSettle();

    // Senza vault il blocco automatico non si può scegliere, quello a mano chiede una password.
    await menu(t, ['Strumenti', 'Opzioni...']);
    await t.tap(k('opzioni:scheda:sicurezza'));
    await t.pumpAndSettle();
    expect(t.widget<DropdownButtonFormField<int>>(k('opzione:blocco-dopo')).onChanged, isNull);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    await menu(t, ['Strumenti', 'Blocca app']);
    await t.enterText(k('blocco:password'), 'temp-1');
    await t.enterText(k('blocco:ripeti'), 'temp-2');
    await t.tap(k('vault:conferma'));
    await t.pumpAndSettle();
    expect(find.text('Le due password non coincidono.'), findsOneWidget);
    // Un campo che aveva già la tastiera non la riprende: si passa dall'altro.
    await t.enterText(k('blocco:password'), 'temp-1');
    await t.enterText(k('blocco:ripeti'), 'temp-1');
    await t.tap(k('vault:conferma'));
    await attendi(t, bloccata, 'blocco con la temporanea');
    await t.pumpAndSettle();

    // Le scorciatoie e i clic non arrivano sotto.
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyP);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.tapAt(t.getCenter(k('menu:File')));
    await t.pumpAndSettle();
    expect(k('menu:Importa'), findsNothing);
    expect(find.text('Profili di autenticazione'), findsNothing);
    expect(k('menu:File').hitTestable(), findsNothing);

    for (var i = 0; i < 3; i++) {
      await prova(t, 'sbagliata');
      expect(bloccata(), isTrue);
    }
    expect(find.textContaining('Riprova tra'), findsOneWidget);
    expect(t.widget<FilledButton>(k('sblocca:app')).onPressed, isNull);
    await attendi(t, () => t.widget<FilledButton>(k('sblocca:app')).onPressed != null, 'fine dell\'attesa');
    await prova(t, 'temp-1');
    await t.pumpAndSettle();
    expect(bloccata(), isFalse);

    // Con il vault: blocco immediato, vault chiuso, si riapre con la principale.
    await creaVault(archivio: archivio, principale: 'principale-di-prova');
    await menu(t, ['Strumenti', 'Opzioni...']);
    await t.tap(k('opzioni:scheda:sicurezza'));
    await t.pumpAndSettle();
    await t.tap(k('opzione:blocco-dopo'));
    await t.pumpAndSettle();
    await t.tap(find.text('Dopo 5 minuti').last);
    await t.pumpAndSettle();
    await t.tap(k('opzioni:salva'));
    await t.pumpAndSettle();

    // Scade con una finestra di dialogo aperta: anche quella si copre, e poi si ritrova.
    await menu(t, ['Aiuto', 'Informazioni...']);
    avanti += const Duration(minutes: 4);
    await t.pump(const Duration(seconds: 2));
    expect(bloccata(), isFalse);
    avanti += const Duration(minutes: 1);
    await attendi(t, bloccata, 'blocco per inattività');
    await t.pumpAndSettle();
    expect(statoVault(archivio: archivio).aperto, isFalse);
    expect(find.text('Licenze dei componenti').hitTestable(), findsNothing);
    await prova(t, 'temp-1');
    expect(bloccata(), isTrue, reason: 'la temporanea di prima non vale più');
    await prova(t, 'principale-di-prova');
    await t.pumpAndSettle();
    expect(bloccata(), isFalse);
    expect(statoVault(archivio: archivio).aperto, isTrue);
    expect(find.text('Licenze dei componenti').hitTestable(), findsOneWidget);
    await t.tap(find.text('Chiudi'));
    await t.pumpAndSettle();

    // Il tempo di una sessione si imposta sulla cartella e si eredita; «Mai» ferma l'eredità.
    Future<void> minuti(String dove, String voce) async {
      await t.tap(k('nodo:$dove'));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      await t.dragUntilVisible(k('modifica:$proprietaBlocco'), k('pannello-proprieta'), const Offset(0, -60));
      await t.pumpAndSettle();
      await t.tap(k('modifica:$proprietaBlocco'));
      await t.pumpAndSettle();
      await t.tap(k('blocco:minuti'));
      await t.pumpAndSettle();
      await t.tap(find.text(voce).last);
      await t.pumpAndSettle();
      await t.tap(k('vai-anteprima'));
      await t.pumpAndSettle();
      await t.tap(k('applica'));
      await t.pumpAndSettle();
    }

    String valore(String dove) => t.widget<Text>(k('valore:$dove:$proprietaBlocco')).data!;
    await minuti('Azienda', '15 minuti');
    expect(valore('Azienda'), '15 minuti');
    await t.tap(k('nodo:Azienda/Rete'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(valore('Azienda/Rete'), '15 minuti');
    await minuti('Azienda/Rete', 'Mai');
    expect(valore('Azienda/Rete'), 'mai');
    final dati = File(archivio).readAsStringSync();
    expect(dati, contains('"versione": 7'));

    // Le password non finiscono in nessun file.
    for (final f in tmp.listSync(recursive: true).whereType<File>()) {
      final testo = String.fromCharCodes(f.readAsBytesSync());
      for (final p in ['temp-1', 'principale-di-prova']) {
        expect(testo, isNot(contains(p)), reason: f.path);
      }
    }
  });
}
