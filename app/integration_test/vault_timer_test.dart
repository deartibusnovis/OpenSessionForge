// Chiusura del vault dopo il tempo scelto dall'ultimo uso (Opzioni), senza server: l'app resta
// aperta, tastiera e mouse non allungano il tempo, un uso del vault sì.

import 'dart:convert';
import 'dart:io';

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

  final tmp = Directory.systemTemp.createTempSync('osf-vault-timer-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));

  testWidgets('il vault si chiude dopo l\'ultimo uso', (t) async {
    // Misura fissa: lo schermo dei runner Windows e' stretto (vedi gruppi_test).
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);

    var avanti = Duration.zero;
    creaOrologio = () => Orologio(sistema: () => DateTime.now().add(avanti));
    addTearDown(() => creaOrologio = Orologio.new);
    bool aperto() => statoVault(archivio: archivio).aperto;

    /// Fa passare il tempo e lascia scattare il controllo, che gira ogni secondo.
    Future<void> passano(Duration d) async {
      avanti += d;
      for (var i = 0; i < 25; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> opzioni() async {
      for (final v in ['Strumenti', 'Opzioni...']) {
        await t.tap(k('menu:$v'));
        await t.pumpAndSettle();
      }
      await t.ensureVisible(k('opzione:vault-dopo'));
      await t.pumpAndSettle();
    }

    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();

    // Senza vault non si può scegliere. Di serie è spento: il vault resta aperto.
    await opzioni();
    expect(t.widget<DropdownButtonFormField<int>>(k('opzione:vault-dopo')).onChanged, isNull);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    await creaVault(archivio: archivio, principale: 'principale-di-prova');
    await passano(const Duration(hours: 1));
    expect(aperto(), isTrue);

    await sbloccaVault(archivio: archivio, principale: 'principale-di-prova');
    await opzioni();
    await t.tap(k('opzione:vault-dopo'));
    await t.pumpAndSettle();
    await t.tap(find.text('Dopo 5 minuti').last);
    await t.pumpAndSettle();
    await t.tap(k('opzioni:salva'));
    await t.pumpAndSettle();
    final ui = File('${tmp.path}${Platform.pathSeparator}ui.json');
    expect((jsonDecode(ui.readAsStringSync()) as Map)['vaultDopo'], 5);

    // Un uso fa ripartire il tempo.
    await passano(const Duration(minutes: 4));
    vociVault(archivio: archivio);
    await passano(Duration.zero);
    await passano(const Duration(minutes: 4));
    expect(aperto(), isTrue);

    // Lavorare nell'app no: si chiude lo stesso, e l'app non si blocca.
    await t.tap(k('menu:File'));
    await t.pumpAndSettle();
    await t.tap(k('menu:File'));
    await t.pumpAndSettle();
    await passano(const Duration(minutes: 1));
    expect(aperto(), isFalse);
    expect(k('app-bloccata'), findsNothing);
    expect(t.widget<IconButton>(k('lucchetto')).tooltip, contains('sblocca'));

    // Riaperto, conta da capo.
    await sbloccaVault(archivio: archivio, principale: 'principale-di-prova');
    await passano(Duration.zero);
    await passano(const Duration(minutes: 4));
    expect(aperto(), isTrue);
    await passano(const Duration(minutes: 1));
    expect(aperto(), isFalse);
  });
}
