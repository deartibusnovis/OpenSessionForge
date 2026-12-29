// Barra dei menu, scorciatoie delle schede, opzione di chiusura con l'ultima scheda.
// Nessun server: le sessioni sintetiche puntano a host inesistenti, le schede restano aperte.
// Esecuzione dalla cartella app/: flutter test integration_test/menu_test.dart -d linux (o windows).

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/alla_x.dart';
import 'package:osf_app/caratteri.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/menu.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vista.dart';
import 'package:xterm/xterm.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-menu-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Future<void> menu(WidgetTester t, List<String> voci) async {
    for (final v in voci) {
      await t.tap(find.byKey(Key('menu:$v')));
      await t.pumpAndSettle();
    }
  }

  Future<void> tasti(WidgetTester t, LogicalKeyboardKey tasto, {bool maiusc = false}) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (maiusc) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(tasto);
    if (maiusc) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
  }

  testWidgets('menu, schede da tastiera, chiusura con l\'ultima scheda', (t) async {
    expect(File('pubspec.yaml').readAsStringSync(), contains('version: $versioneApp+'));
    var uscite = 0;
    esciApp = () async => uscite++;

    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await menu(t, ['File', 'Importa', 'importa-sessioni']);
    await t.tap(find.byKey(const Key('conferma-import')));
    await t.pumpAndSettle();

    // Visualizza: i pannelli si commutano da menu e da tastiera.
    expect(find.byKey(const Key('fissa-proprieta')), findsOneWidget);
    await menu(t, ['Visualizza', 'Pannelli', 'Proprietà']);
    expect(find.byKey(const Key('fissa-proprieta')), findsNothing);
    await menu(t, ['Visualizza', 'Pannelli', 'Proprietà']);
    await tasti(t, LogicalKeyboardKey.keyB, maiusc: true);
    expect(find.byKey(const Key('nodo:Azienda')), findsNothing);
    await tasti(t, LogicalKeyboardKey.keyB, maiusc: true);
    expect(find.byKey(const Key('nodo:Azienda')), findsOneWidget);

    // Una sessione aperta e duplicata; si passa da una all'altra.
    for (final p in ['Azienda', 'Azienda/Rete']) {
      if (find.byKey(const Key('nodo:Azienda/Rete/host-a')).evaluate().isNotEmpty) break;
      if (p == 'Azienda' && find.byKey(const Key('nodo:Azienda/Rete')).evaluate().isNotEmpty) continue;
      await t.tap(find.byKey(Key('nodo:$p')));
      await t.pumpAndSettle();
    }
    await t.tap(find.byKey(const Key('nodo:Azienda/Rete/host-a')));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('apri:Azienda/Rete/host-a')));
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    await tasti(t, LogicalKeyboardKey.keyD, maiusc: true);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('scheda:host-a (2)')), findsOneWidget);
    int attiva() => t
        .widgetList<TestataRiquadro>(find.byType(TestataRiquadro, skipOffstage: false))
        .toList()
        .indexWhere((r) => r.attiva);
    expect(attiva(), 1);
    await tasti(t, LogicalKeyboardKey.tab);
    expect(attiva(), 0);
    await tasti(t, LogicalKeyboardKey.tab, maiusc: true);
    expect(attiva(), 1);
    await menu(t, ['Finestra', 'vai:host-a']);
    expect(attiva(), 0);

    // Doppio clic su una scheda: chiede se duplicarla o chiuderla. Due clic lenti non bastano.
    // Conta quando si e' premuto, non quando l'app risponde: qui l'app resta ferma tra i due clic.
    var orario = const Duration(seconds: 1);
    Future<void> clic(String scheda, {int volte = 2}) async {
      orario += const Duration(seconds: 1);
      for (var n = 0; n < volte; n++) {
        final g = await t.createGesture();
        final dove = t.getCenter(find.descendant(of: find.byKey(Key('scheda:$scheda')), matching: find.text(scheda)));
        await g.down(dove, timeStamp: orario);
        await g.up(timeStamp: orario + const Duration(milliseconds: 40));
        orario += const Duration(milliseconds: 150);
        await t.pump(const Duration(milliseconds: 50));
        if (n == 0) sleep(const Duration(milliseconds: 400));
      }
      await t.pump(const Duration(seconds: 1));
    }

    Future<void> doppioClic(String testo) async {
      await menu(t, ['Strumenti', 'Opzioni...']);
      await t.tap(find.byKey(const Key('opzione:doppio-clic')));
      await t.pumpAndSettle();
      await t.tap(find.text(testo).last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('opzioni:salva')));
      await t.pumpAndSettle();
    }

    final duplica = find.byKey(const Key('scheda-menu:Duplica'));
    await clic('host-a (2)', volte: 1);
    expect(attiva(), 1);
    await clic('host-a (2)', volte: 1);
    expect(duplica, findsNothing);
    await clic('host-a (2)');
    await t.tap(duplica);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('scheda:host-a (3)')), findsOneWidget);
    await clic('host-a (3)');
    await t.tap(find.byKey(const Key('scheda-menu:Chiudi')));
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('scheda:host-a (3)')), findsNothing);
    // Scelta fissa in Opzioni: nessun popup.
    await doppioClic('Duplica la scheda');
    await clic('host-a');
    expect(duplica, findsNothing);
    expect(find.byKey(const Key('scheda:host-a (3)')), findsOneWidget);
    await doppioClic('Chiudi la scheda');
    await clic('host-a (3)');
    expect(find.byKey(const Key('scheda:host-a (3)')), findsNothing);
    expect(File('${tmp.path}${Platform.pathSeparator}ui.json').readAsStringSync(), contains('"doppioClic":"chiudi"'));
    await menu(t, ['Finestra', 'vai:host-a']);

    // La x passa a destra del nome, subito e su ogni scheda; il riquadro tiene la sua.
    Rect x(String s) => t.getRect(find.byKey(Key('chiudi:$s')));
    Rect nome(String s) => t.getRect(find.descendant(of: find.byKey(Key('scheda:$s')), matching: find.text(s)));
    expect(x('host-a').right, lessThan(nome('host-a').left));
    final riquadro = t.getRect(find.byKey(const Key('chiudi-riquadro:host-a')));
    await menu(t, ['Strumenti', 'Opzioni...']);
    await t.tap(find.byKey(const Key('opzione:lato-x')));
    await t.pumpAndSettle();
    await t.tap(find.text(LatoX.destra.testo).last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('opzioni:salva')));
    await t.pumpAndSettle();
    for (final s in ['host-a', 'host-a (2)']) {
      expect(x(s).left, greaterThan(nome(s).right));
      expect(x(s).right, lessThanOrEqualTo(t.getRect(find.byKey(Key('scheda:$s'))).right));
    }
    expect(t.getRect(find.byKey(const Key('chiudi-riquadro:host-a'))), riquadro);
    expect(File('${tmp.path}${Platform.pathSeparator}ui.json').readAsStringSync(), contains('"latoX":"destra"'));

    // Opzione spenta: chiudere l'ultima scheda lascia aperta l'app.
    await menu(t, ['Schede', 'chiudi-schede', 'chiudi-altre']);
    expect(find.byKey(const Key('scheda:host-a (2)')), findsNothing);
    await tasti(t, LogicalKeyboardKey.keyW, maiusc: true);
    expect(find.byKey(const Key('scheda:host-a')), findsNothing);
    expect(uscite, 0);

    // Chiudi tutte: nessuna connessione attiva, quindi nessuna conferma.
    for (var n = 0; n < 2; n++) {
      await menu(t, ['File', 'Riapri recente', 'recente:Azienda/Rete/host-a']);
      await t.pump(const Duration(seconds: 1));
    }
    expect(find.byKey(const Key('scheda:host-a (2)')), findsOneWidget);
    await menu(t, ['Schede', 'chiudi-schede', 'chiudi-tutte']);
    expect(find.byKey(const Key('conferma-chiudi-schede')), findsNothing);
    expect(find.byKey(const Key('scheda:host-a')), findsNothing);
    expect(uscite, 0);

    // Accesa: l'app si chiude con l'ultima, e la scelta e' salvata.
    await menu(t, ['Strumenti', 'Opzioni...']);
    await t.tap(find.byKey(const Key('opzione:chiudi-con-ultima')));
    await t.tap(find.byKey(const Key('opzioni:scheda:terminale')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('opzione:copia-selezione')));
    await t.tap(find.byKey(const Key('opzione:incolla-destro')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('opzioni:salva')));
    await t.pumpAndSettle();
    final salvate = File('${tmp.path}${Platform.pathSeparator}ui.json').readAsStringSync();
    expect(salvate, contains('"chiudiConUltima":true'));
    expect(salvate, contains('"copiaSelezione":false'));
    expect(salvate, contains('"incollaDestro":false'));
    await menu(t, ['File', 'Riapri recente', 'recente:Azienda/Rete/host-a']);
    await t.pump(const Duration(seconds: 1));
    // Con una finestra di dialogo aperta le scorciatoie non toccano le schede.
    await menu(t, ['Aiuto', 'Informazioni...']);
    expect(find.text('Versione $versioneApp'), findsOneWidget);
    // Nella barra in alto niente nome ne' versione: sono nel titolo della finestra.
    expect(find.text('OpenSessionForge'), findsOneWidget);
    expect(find.byKey(const Key('versione')), findsNothing);
    expect(find.text('Created, designed and built by Roberto Agria, with some outside help'), findsOneWidget);
    await tasti(t, LogicalKeyboardKey.keyW, maiusc: true);
    expect(uscite, 0);
    await t.tap(find.text('Chiudi').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chiudi:host-a')));
    await t.pumpAndSettle();
    expect(uscite, 1);

    // Finestra stretta: nessun elemento fuori dallo spazio (un overflow fa fallire la prova).
    await t.binding.setSurfaceSize(const Size(520, 600));
    await t.pumpAndSettle();
    await t.binding.setSurfaceSize(null);
    await t.pumpAndSettle();
  });

  testWidgets('la x della finestra: chiude, riduce a icona, nasconde', (t) async {
    final cartella = Directory.systemTemp.createTempSync('osf-alla-x-');
    addTearDown(() => cartella.deleteSync(recursive: true));
    final ui = File('${cartella.path}${Platform.pathSeparator}ui.json');
    final chiamate = <(String, Object?)>[];
    const canale = MethodChannel('osf/finestra');
    final messaggi = t.binding.defaultBinaryMessenger;
    messaggi.setMockMethodCallHandler(canale, (c) async {
      chiamate.add((c.method, c.arguments));
      return null;
    });
    addTearDown(() => messaggi.setMockMethodCallHandler(canale, null));
    var uscite = 0;
    final vera = esciApp;
    esciApp = () async => uscite++;
    addTearDown(() => esciApp = vera);

    Future<AppExitResponse> premiX() => WidgetsBinding.instance.handleRequestAppExit();
    Future<void> riapri() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(OsfApp(percorsoArchivio: '${cartella.path}${Platform.pathSeparator}archivio.json'));
      await t.pumpAndSettle();
      chiamate.clear();
    }

    await riapri();
    expect(await premiX(), AppExitResponse.exit);
    expect(chiamate, isEmpty);

    await menu(t, ['Strumenti', 'Opzioni...']);
    await t.tap(find.byKey(const Key('opzione:alla-x')));
    await t.pumpAndSettle();
    await t.tap(find.text(AllaX.riduci.testo).last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('opzioni:salva')));
    await t.pumpAndSettle();
    expect(await premiX(), AppExitResponse.cancel);
    await riapri();
    expect(await premiX(), AppExitResponse.cancel);
    expect(chiamate, [('riduci', null)]);

    // Dove l'orologio non c'è, la stessa scelta riduce a icona.
    ui.writeAsStringSync(jsonEncode({...jsonDecode(ui.readAsStringSync()) as Map, 'allaX': 'orologio'}));
    await riapri();
    expect(await premiX(), AppExitResponse.cancel);
    expect(await premiX(), AppExitResponse.cancel);
    expect(
      chiamate,
      Platform.isWindows ? [('nascondi', true), ('nascondi', false)] : [('riduci', null), ('riduci', null)],
    );

    // «Esci» dal menu dell'icona chiude davvero, qualunque sia la scelta.
    await messaggi.handlePlatformMessage(canale.name, canale.codec.encodeMethodCall(const MethodCall('esci')), (_) {});
    expect(uscite, 1);
  });

  testWidgets('menu compatti, caratteri scelti in Opzioni, Recenti svuotati e ripresi', (t) async {
    addTearDown(() => caratteri.value = caratteriPredefiniti);
    final cartella = Directory.systemTemp.createTempSync('osf-caratteri-');
    addTearDown(() => cartella.deleteSync(recursive: true));
    final sep = Platform.pathSeparator;
    String salvate() => File('${cartella.path}${sep}ui.json').readAsStringSync();
    final host = find.byKey(const Key('nodo:Azienda/Rete/host-a'));
    final recente = find.byKey(const Key('recente:Azienda/Rete/host-a'));

    // I caratteri del sistema arrivano davvero, con la larghezza fissa riconosciuta.
    final sistema = {for (final c in await leggiCaratteriDiSistema()) c.nome: c.fisso};
    expect(sistema, isNotEmpty);
    if (Platform.isWindows) {
      expect(sistema['Consolas'], isTrue);
      expect(sistema['Arial'], isFalse);
    }
    final fisso = sistema.entries.firstWhere((c) => c.value && c.key != Osf.mono).key;

    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: '${cartella.path}${sep}archivio.json'));
    await t.pumpAndSettle();
    await menu(t, ['File', 'Importa', 'importa-sessioni']);
    await t.tap(find.byKey(const Key('conferma-import')));
    await t.pumpAndSettle();

    await menu(t, ['Visualizza', 'Pannelli']);
    double alta(String voce) => t.getSize(find.byKey(Key('menu:$voce'))).height;
    expect((alta('Sessioni'), alta('Proprietà')), (26, 26));
    await menu(t, ['Sessioni']);
    await menu(t, ['Visualizza', 'Pannelli', 'Sessioni']);

    for (final p in ['Azienda', 'Azienda/Rete']) {
      if (host.evaluate().isNotEmpty) break;
      if (p == 'Azienda' && find.byKey(const Key('nodo:Azienda/Rete')).evaluate().isNotEmpty) continue;
      await t.tap(find.byKey(Key('nodo:$p')));
      await t.pumpAndSettle();
    }
    expect(t.getSize(host).height, 22);
    await t.tap(host);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('apri:Azienda/Rete/host-a')));
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();

    // I recenti si svuotano senza chiedere, e «Annulla» li riporta.
    expect(recente, findsOneWidget);
    await t.tap(find.byKey(const Key('svuota-recenti')));
    await t.pumpAndSettle();
    expect(recente, findsNothing);
    expect(host, findsOneWidget);
    expect(salvate(), contains('"recenti":[]'));
    await t.tap(find.descendant(of: find.byType(SnackBar), matching: find.text('Annulla')));
    await t.pumpAndSettle();
    expect(recente, findsOneWidget);
    expect(salvate(), contains('"recenti":["Azienda/Rete/host-a"]'));

    // Scelti in Opzioni, i caratteri valgono subito, anche nella scheda gia' aperta.
    await menu(t, ['Strumenti', 'Opzioni...']);
    await t.tap(find.byKey(const Key('opzioni:scheda:caratteri')));
    await t.pumpAndSettle();
    Future<void> scegli(Finder campo, String testo) async {
      await t.ensureVisible(campo);
      await t.pumpAndSettle();
      await t.tap(campo);
      await t.pumpAndSettle();
      final voce = find.text(testo).last;
      await t.ensureVisible(voce);
      await t.pumpAndSettle();
      await t.tap(voce);
      await t.pumpAndSettle();
    }

    await scegli(find.byKey(const ValueKey('dimensione:menu:13.0')), '16');
    await scegli(find.byKey(const ValueKey('dimensione:elenco:13.0')), '16');
    final campo = find.byKey(const Key('carattere:terminale'));
    await t.ensureVisible(campo);
    await t.enterText(find.descendant(of: campo, matching: find.byType(TextField)), fisso);
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(MenuItemButton, fisso).hitTestable().first);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('opzioni:salva')));
    await t.pumpAndSettle();
    expect(t.widget<TerminalView>(find.byType(TerminalView)).textStyle.fontFamily, fisso);
    expect(t.getSize(host).height, 27);
    expect(caratteriDaJson((jsonDecode(salvate()) as Map)['caratteri']).terminale.famiglia, fisso);
    await menu(t, ['Visualizza', 'Pannelli']);
    expect(alta('Proprietà'), 32);

    // Lo zoom resta della scheda; la dimensione normale e' quella di Opzioni.
    double terminale() => t.widget<TerminalView>(find.byType(TerminalView)).textStyle.fontSize;
    await menu(t, ['Carattere', 'Ingrandisci']);
    expect(terminale(), 14.5);
    await menu(t, ['Visualizza', 'Carattere', 'Dimensione normale']);
    expect(terminale(), 13.5);
  });
}
