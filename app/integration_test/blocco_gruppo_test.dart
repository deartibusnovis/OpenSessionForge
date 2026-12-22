// «Blocca gruppo» e «Sblocca gruppo» (R15): una password per tutte le schede, chi era già bloccato
// tiene la sua. Senza server: le schede restano alla richiesta di connessione.

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-blocco-gruppo-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  const linux = 'Azienda/Linux/Produzione';
  const windows = 'Azienda/Windows';

  Finder k(String chiave) => find.byKey(Key(chiave));

  testWidgets('una password per tutto il gruppo', (t) async {
    // Misura fissa: lo schermo dei runner Windows e' stretto (vedi gruppi_test).
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);

    Future<void> calma() async {
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    Future<void> tocca(String chiave) async {
      await t.ensureVisible(k(chiave));
      await t.pumpAndSettle();
      await t.tap(k(chiave));
      await calma();
    }

    Future<void> attendi(bool Function() vero, String cosa) async {
      for (var i = 0; i < 200; i++) {
        if (vero()) return calma();
        await t.pump(const Duration(milliseconds: 100));
      }
      fail('timeout: $cosa');
    }

    Future<void> destro(String chiave, String voce) async {
      await t.tap(k(chiave), buttons: kSecondaryMouseButton);
      await calma();
      await tocca('scheda-menu:$voce');
    }

    List<String> bloccate() => [
      for (final n in ['host-a', 'host-b', 'srv-ssh'])
        if (k('bloccata:$n').evaluate().isNotEmpty) n,
    ];
    bool finestra() => k('vault:conferma').evaluate().isNotEmpty;

    Future<void> bloccaGruppo(String password) async {
      await destro('gruppo:Produzione', 'blocca-gruppo');
      await t.enterText(k('blocco:password'), password);
      await t.enterText(k('blocco:ripeti'), password);
      await t.tap(k('vault:conferma'));
      await attendi(() => !finestra(), 'blocco del gruppo');
    }

    /// Scrive la password nella finestra «Sblocca gruppo», già aperta.
    Future<void> prova(String password) async {
      // Dopo un errore la tastiera e' sul pulsante.
      await t.tap(k('sblocco:insieme'));
      await t.pump();
      await t.enterText(k('sblocco:insieme'), password);
      await t.tap(k('vault:conferma'));
      await t.pump();
      await attendi(() => find.text('Attendi...').evaluate().isEmpty, 'verifica');
    }

    /// Sblocca una scheda dalla sua copertura.
    Future<void> sbloccaUna(String titolo, String password) async {
      await tocca('scheda:$titolo');
      final campo = find.byWidgetPredicate((w) => w is TextField && '${w.key}'.contains('sblocco:')).hitTestable();
      await t.enterText(campo, password);
      await t.tap(find.widgetWithText(FilledButton, 'Sblocca').hitTestable());
      await t.pump();
      await attendi(() => find.text('Attendi...').evaluate().isEmpty, 'verifica');
    }

    Archivio.importa(percorso: percorsoLab)
      ..applica(percorso: linux, proprieta: 'gruppo', valore: 'Produzione', portata: 'cartella')
      ..applica(percorso: '$windows/srv-ssh', proprieta: 'gruppo', valore: 'Produzione', portata: 'cartella')
      ..salvaLocale(percorso: archivio);
    File('${tmp.path}${Platform.pathSeparator}ui.json')
        .writeAsStringSync('{"aperte":["Azienda","Azienda/Linux","$linux","$windows"]}');
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    for (final p in ['$linux/host-a', '$linux/host-b', '$windows/srv-ssh']) {
      await t.tap(k('nodo:$p'));
      await calma();
      await tocca('apri:$p');
    }

    // Tutte insieme, con il lucchetto anche sull'etichetta. Senza schede bloccate «Sblocca» non c'è.
    await t.tap(k('gruppo:Produzione'), buttons: kSecondaryMouseButton);
    await calma();
    expect(k('scheda-menu:sblocca-gruppo'), findsNothing);
    await t.tapAt(const Offset(5, 870));
    await calma();
    await bloccaGruppo('temp-1');
    expect(bloccate(), ['host-a', 'host-b', 'srv-ssh']);
    expect(k('gruppo-bloccato:Produzione'), findsOneWidget);

    // Una sola, dalla sua scheda: le altre restano bloccate.
    await sbloccaUna('host-a', 'temp-1');
    expect(bloccate(), ['host-b', 'srv-ssh']);
    expect(k('gruppo-bloccato:Produzione'), findsNothing);

    // Le altre insieme, dopo una password sbagliata.
    await destro('gruppo:Produzione', 'sblocca-gruppo');
    await prova('sbagliata');
    expect(find.textContaining('Password errata'), findsOneWidget);
    await prova('temp-1');
    expect(finestra(), isFalse);
    expect(bloccate(), isEmpty);

    // Chi ha già una password sua la tiene.
    await bloccaGruppo('temp-1');
    await sbloccaUna('srv-ssh', 'temp-1');
    await bloccaGruppo('temp-2');
    expect(bloccate(), ['host-a', 'host-b', 'srv-ssh']);
    await destro('gruppo:Produzione', 'sblocca-gruppo');
    await prova('temp-1');
    expect(bloccate(), ['srv-ssh']);
    expect(find.textContaining('Restano bloccate con la loro password: srv-ssh'), findsOneWidget);

    // La password principale apre tutto, qualunque sia la temporanea.
    await creaVault(archivio: archivio, principale: 'principale-di-prova');
    await bloccaGruppo('temp-3');
    await destro('gruppo:Produzione', 'sblocca-gruppo');
    await prova('principale-di-prova');
    expect(bloccate(), isEmpty);

    // Un'area intera, anche mentre se ne guarda un'altra. Un'area vuota non ha nulla da bloccare.
    for (final v in ['Visualizza', 'aree', 'nuova-area']) {
      await tocca('menu:$v');
    }
    await t.enterText(k('campo-nome'), 'Casa');
    await t.pump();
    await tocca('conferma-nome');
    Future<void> area(String nome, String voce) async {
      await t.tap(k('area:$nome'), buttons: kSecondaryMouseButton);
      await calma();
      await tocca('area-menu:$voce');
    }

    await t.tap(k('area:Casa'), buttons: kSecondaryMouseButton);
    await calma();
    expect(t.widget<PopupMenuItem<VoidCallback>>(k('area-menu:blocca')).enabled, isFalse);
    expect(k('area-menu:sblocca'), findsNothing);
    await t.tapAt(const Offset(5, 870));
    await calma();
    await area('Principale', 'blocca');
    await t.enterText(k('blocco:password'), 'temp-4');
    await t.enterText(k('blocco:ripeti'), 'temp-4');
    await t.tap(k('vault:conferma'));
    await attendi(() => !finestra(), 'blocco dell\'area');
    expect(k('area-bloccata:Principale'), findsOneWidget);
    await tocca('area:Principale');
    expect(bloccate(), ['host-a', 'host-b', 'srv-ssh']);
    await sbloccaUna('host-a', 'temp-4');
    expect(k('area-bloccata:Principale'), findsNothing);
    await tocca('area:Casa');
    await area('Principale', 'sblocca');
    await prova('temp-4');
    await tocca('area:Principale');
    expect(bloccate(), isEmpty);
  });
}
