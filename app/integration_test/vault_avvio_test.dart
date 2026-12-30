// Vault che si apre da solo all'avvio (R15), con un portachiavi finto: la scelta in Opzioni vuole la password
// principale, e un vault chiuso a mano resta chiuso anche al prossimo avvio.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/avvio.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

const _principale = 'principale-di-prova';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-vault-avvio-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));

  testWidgets('il vault si apre da solo all\'avvio, se scelto', (t) async {
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(() => custodeDiProva());
    custodeDiProva(risposta: 'funziona');
    bool aperto() => statoVault(archivio: archivio).aperto;
    final scelta = File('${tmp.path}${Platform.pathSeparator}vault-avvio.json');
    bool pronto() => scelta.existsSync() && scelta.readAsStringSync().contains('nel_file');

    Future<void> finche(bool Function() c, String cosa) async {
      for (var i = 0; i < 100 && !c(); i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(c(), isTrue, reason: cosa);
      await t.pumpAndSettle();
    }

    /// Un avvio nuovo dell'app. La chiave in memoria sparisce come chiudendola davvero.
    Future<void> riavvia() async {
      await t.pumpWidget(const SizedBox());
      bloccaVaultConLoSchermo();
      await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
      await t.pumpAndSettle();
    }

    Future<void> opzioni({required bool atteso}) async {
      for (final v in ['Strumenti', 'Opzioni...']) {
        await t.tap(k('menu:$v'));
        await t.pumpAndSettle();
      }
      await t.tap(k('opzioni:scheda:sicurezza'));
      await t.pumpAndSettle();
      expect(t.widget<CheckboxListTile>(k('opzione:vault-chiuso')).value, atteso);
    }

    Future<void> cambia({required bool da}) async {
      await opzioni(atteso: da);
      await t.tap(k('opzione:vault-chiuso'));
      await t.pumpAndSettle();
      await t.tap(k('opzioni:salva'));
      await t.pumpAndSettle();
    }

    await creaVault(archivio: archivio, principale: _principale);
    await riavvia();
    // Di serie resta chiuso.
    await t.pump(const Duration(seconds: 1));
    expect(aperto(), isFalse);

    // Senza la password principale la scelta non passa.
    await cambia(da: true);
    await t.enterText(k('vault:principale'), 'sbagliata-di-prova');
    await t.tap(k('vault:conferma'));
    await finche(() => k('vault:errore').evaluate().isNotEmpty, 'password errata');
    await t.tap(k('vault:annulla'));
    await t.pumpAndSettle();
    expect(scelta.existsSync(), isFalse);

    await cambia(da: true);
    await t.enterText(k('vault:principale'), _principale);
    await t.tap(k('vault:conferma'));
    await finche(() => aperto() && pronto() && k('vault:principale').evaluate().isEmpty, 'attivato');

    await riavvia();
    await finche(aperto, 'aperto da solo');
    expect(k('vault:principale'), findsNothing);
    expect(t.widget<IconButton>(k('lucchetto')).tooltip, contains('aperto'));

    // Chiuso con il lucchetto: al prossimo avvio serve la password, poi si riparte.
    await t.tap(k('lucchetto'));
    await t.pumpAndSettle();
    await riavvia();
    await t.pump(const Duration(seconds: 1));
    expect(aperto(), isFalse);
    await t.tap(k('lucchetto'));
    await finche(() => k('vault:principale').evaluate().isNotEmpty, 'chiede la password');
    await t.enterText(k('vault:principale'), _principale);
    await t.tap(k('vault:conferma'));
    await finche(() => aperto() && pronto(), 'di nuovo pronto');
    await riavvia();
    await finche(aperto, 'aperto da solo un\'altra volta');

    // Anche il blocco dell'app vale dopo un riavvio.
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(k('app-bloccata'), findsOneWidget);
    expect(aperto(), isFalse);
    expect(pronto(), isFalse);

    // Portachiavi muto: l'app lo dice e la scelta resta. Dati di un altro PC: si spegne.
    await attivaVaultDaSolo(archivio: archivio, principale: _principale);
    custodeDiProva(risposta: 'spento');
    await riavvia();
    await finche(() => find.textContaining('non si è aperto da solo').evaluate().isNotEmpty, 'avviso');
    expect(pronto(), isTrue);
    custodeDiProva(risposta: 'perso');
    await riavvia();
    await finche(() => find.textContaining('per un altro PC').evaluate().isNotEmpty, 'avviso dell\'altro PC');
    expect(aperto(), isFalse);
    expect(scelta.existsSync(), isFalse);

    // Spenta da Opzioni: il vault aperto resta aperto, il prossimo avvio no.
    custodeDiProva(risposta: 'funziona');
    await attivaVaultDaSolo(archivio: archivio, principale: _principale);
    await cambia(da: false);
    await finche(() => !scelta.existsSync(), 'spenta');
    expect(aperto(), isTrue);
    await riavvia();
    await t.pump(const Duration(seconds: 1));
    expect(aperto(), isFalse);
  });
}
