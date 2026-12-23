// Riapertura del vault con Windows Hello (R15), con una firma finta: i runner non hanno Hello.
// La password principale serve una volta, poi Hello riapre vault e blocchi.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/hello.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/vault.dart';

const _principale = 'principale-di-prova';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-hello-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));

  testWidgets('Hello riapre il vault dopo la password principale', (t) async {
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(() => helloDiProva());
    bool aperto() => statoVault(archivio: archivio).aperto;
    bool pronto() => helloPronto(archivio: archivio);

    /// Argon2id e Hello lavorano fuori dall'interfaccia: si aspetta che la condizione si avveri.
    Future<void> finche(bool Function() c, String cosa) async {
      for (var i = 0; i < 100 && !c(); i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(c(), isTrue, reason: cosa);
      await t.pumpAndSettle();
    }

    /// Prima si ridisegna: il pulsante dipende dallo stato del vault, che la prova cambia da sola.
    Future<void> lucchetto() async {
      await t.pumpAndSettle();
      await t.tap(k('lucchetto'));
      await t.pump();
    }

    bool finestra() => k('vault:principale').evaluate().isNotEmpty;

    helloDiProva(risposta: 'conferma');
    await creaVault(archivio: archivio, principale: _principale);
    bloccaVault();
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();

    // All'avvio Hello non basta: serve la password principale. Di serie è spento.
    await lucchetto();
    await finche(finestra, 'chiede la password principale');
    expect(k('vault:hello'), findsNothing);
    expect(t.widget<CheckboxListTile>(k('vault:hello-scelta')).value, isFalse);
    await t.tap(k('vault:hello-scelta'));
    await t.pumpAndSettle();
    await t.enterText(k('vault:principale'), _principale);
    await t.tap(k('vault:conferma'));
    await finche(() => aperto() && pronto() && !finestra(), 'aperto, con Hello pronto');
    final ui = File('${tmp.path}${Platform.pathSeparator}ui.json');
    expect((jsonDecode(ui.readAsStringSync()) as Map)['hello'], isTrue);

    // Chiuso e riaperto senza finestre.
    await lucchetto();
    await finche(() => !aperto(), 'chiuso');
    await lucchetto();
    await finche(aperto, 'riaperto con Hello');
    expect(finestra(), isFalse);

    // Se l'utente annulla Hello resta la password, e Hello si può riprovare.
    chiudiVault();
    helloDiProva(risposta: 'annulla');
    await lucchetto();
    await finche(finestra, 'annullato: password');
    expect(aperto(), isFalse);
    await t.tap(k('vault:hello'));
    await t.pumpAndSettle();
    expect(aperto(), isFalse);
    helloDiProva(risposta: 'conferma');
    await t.tap(k('vault:hello'));
    await finche(() => aperto() && !finestra(), 'riaperto dal pulsante');

    // Hello toglie anche il blocco dell'app, come la password principale, e riapre il vault.
    await t.tap(k('menu:Strumenti'));
    await t.pumpAndSettle();
    await t.tap(k('menu:Blocca app'));
    await finche(() => k('app-bloccata').evaluate().isNotEmpty, 'app bloccata');
    expect(aperto(), isFalse);
    await t.tap(k('sblocca-hello:app'));
    await finche(() => k('app-bloccata').evaluate().isEmpty, 'app sbloccata');
    expect(aperto(), isTrue);

    // Chiave di Hello persa (PIN azzerato): si torna alla password e se ne prepara una nuova.
    chiudiVault();
    helloDiProva(risposta: 'persa');
    await lucchetto();
    await finche(finestra, 'persa: password');
    expect(find.textContaining('serve la password principale'), findsOneWidget);
    expect(k('vault:hello'), findsNothing);
    expect(pronto(), isFalse);
    helloDiProva(risposta: 'conferma');
    await t.enterText(k('vault:principale'), _principale);
    await t.tap(k('vault:conferma'));
    await finche(() => aperto() && pronto() && !finestra(), 'pronto di nuovo');

    // Cambiata la password principale, quella vecchia protetta da Hello non vale più.
    await cambiaPrincipaleVault(archivio: archivio, vecchia: _principale, nuova: 'principale-cambiata');
    expect(pronto(), isFalse);
    chiudiVault();

    // Tolta la spunta, Hello non si prepara più.
    await lucchetto();
    await finche(finestra, 'cambiata: password');
    await t.tap(k('vault:hello-scelta'));
    await t.pumpAndSettle();
    await t.enterText(k('vault:principale'), 'principale-cambiata');
    await t.tap(k('vault:conferma'));
    await finche(() => aperto() && !finestra(), 'aperto senza Hello');
    expect(pronto(), isFalse);

    // Senza Hello sul PC la casella non c'è.
    helloDiProva();
    chiudiVault();
    await lucchetto();
    await finche(finestra, 'senza Hello');
    if (!await helloDisponibile()) expect(k('vault:hello-scelta'), findsNothing);
  });
}
