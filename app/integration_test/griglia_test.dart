// Griglia che scorre (R11): misura minima dei riquadri, schede nuove in fondo, rotella, clic sull'host nell'elenco.
// Nessun server: le sessioni sintetiche puntano a host inesistenti, le schede restano aperte.
// Esecuzione dalla cartella app/: flutter test integration_test/griglia_test.dart -d linux (o windows).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:osf_app/vista.dart';
import 'package:xterm/xterm.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-griglia-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  final ui = File('${tmp.path}${Platform.pathSeparator}ui.json');
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Future<void> attendi(WidgetTester t) async {
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> tocca(WidgetTester t, String chiave) async {
    await t.tap(find.byKey(Key(chiave)));
    await attendi(t);
  }

  Future<void> menu(WidgetTester t, List<String> voci) async {
    for (final v in voci) {
      await tocca(t, 'menu:$v');
    }
  }

  Rect riquadro(WidgetTester t, String titolo) =>
      t.getRect(find.ancestor(of: find.byKey(Key('intero:$titolo')), matching: find.byType(TestataRiquadro)));

  /// Tutto il riquadro si vede, senza scorrere.
  bool inVista(WidgetTester t, String titolo) {
    final v = t.getRect(find.byType(VistaRiquadri)).inflate(0.5);
    final r = riquadro(t, titolo);
    return v.contains(r.topLeft) && v.contains(r.bottomRight);
  }

  double scorsa(WidgetTester t) => t.widget<Scrollbar>(find.byKey(const Key('barra-griglia'))).controller!.offset;

  Future<void> rotella(WidgetTester t, Offset dove, double dy, {bool maiusc = false}) async {
    if (maiusc) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final m = TestPointer(9, PointerDeviceKind.mouse)..hover(dove);
    await t.sendEventToBinding(m.scroll(Offset(0, dy)));
    if (maiusc) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await attendi(t);
  }

  testWidgets('la griglia scorre, accoglie le schede nuove e segue il clic sull\'host', (t) async {
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await menu(t, ['File', 'Importa', 'importa-sessioni']);
    await tocca(t, 'conferma-import');
    await menu(t, ['Visualizza', 'Pannelli', 'Proprietà']);

    const cartella = 'Azienda/Linux/Produzione';
    for (final n in ['Azienda/Linux', cartella]) {
      if (find.byKey(Key('nodo:$n')).evaluate().isEmpty) await tocca(t, 'nodo:${n.substring(0, n.lastIndexOf('/'))}');
    }
    if (find.byKey(const Key('nodo:$cartella/host-a')).evaluate().isEmpty) await tocca(t, 'nodo:$cartella');
    Future<void> apri(String nome) async {
      await tocca(t, 'nodo:$cartella/$nome');
      await tocca(t, 'apri:$cartella/$nome');
    }

    await apri('host-a');
    await apri('host-b');
    Future<void> duplica() async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyD);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await attendi(t);
    }

    // Due riquadri riempiono la vista, senza barra.
    await menu(t, ['Visualizza', 'Disposizione', 'Griglia']);
    final vista = t.getRect(find.byType(VistaRiquadri));
    expect(riquadro(t, 'host-a').height, vista.height);
    expect(riquadro(t, 'host-b').right, vista.right);
    final pagine = t.stateList(find.byType(PaginaTerminale)).toSet();

    // Le schede nuove entrano in fondo, in vista e attive, fino a dover scorrere.
    for (var i = 2; i <= 9; i++) {
      await duplica();
      expect(inVista(t, 'host-b ($i)'), isTrue, reason: 'host-b ($i)');
    }
    expect(find.byType(TestataRiquadro), findsNWidgets(10));
    expect(scorsa(t), greaterThan(0));
    expect(inVista(t, 'host-a'), isFalse);
    expect(riquadro(t, 'host-b').right, lessThanOrEqualTo(vista.right - 12), reason: 'la barra non copre i pulsanti');
    expect(t.stateList(find.byType(PaginaTerminale)).toSet().containsAll(pagine), isTrue, reason: 'pagine ricreate');
    for (final v in t.widgetList<TerminalView>(find.byType(TerminalView))) {
      expect(v.terminal.viewWidth, greaterThanOrEqualTo(46));
      expect(v.terminal.viewHeight, greaterThanOrEqualTo(11));
    }

    // Un clic sull'host riporta su la griglia; il successivo passa all'altra sua scheda.
    await tocca(t, 'nodo:$cartella/host-a');
    expect(inVista(t, 'host-a'), isTrue);
    expect(scorsa(t), 0);
    await tocca(t, 'scheda:host-b (9)');
    final fondo = scorsa(t);
    expect(fondo, greaterThan(0));
    await tocca(t, 'nodo:$cartella/host-b');
    expect(inVista(t, 'host-b'), isTrue);
    expect(scorsa(t), 0);

    // La rotella sopra un terminale non muove la griglia; con Maiusc o sulla barra del titolo si'.
    final sopra = riquadro(t, 'host-a').center;
    await rotella(t, sopra, 60);
    expect(scorsa(t), 0);
    await rotella(t, sopra, 60, maiusc: true);
    expect(scorsa(t), 60);
    await rotella(t, sopra, -60, maiusc: true);
    expect(scorsa(t), 0);
    await rotella(t, riquadro(t, 'host-a').topLeft + const Offset(60, 15), 60);
    expect(scorsa(t), 60);

    // Un clic in un riquadro lo attiva senza far scorrere.
    await t.tapAt(sopra);
    await attendi(t);
    expect(scorsa(t), 60);

    // Schermo intero dell'app dall'icona; con la sola sessione, uscendo la griglia e' dov'era.
    await tocca(t, 'intero-app');
    expect(find.byKey(const Key('intero-app')), findsNothing);
    expect(find.byKey(const Key('barra-uscita')), findsOneWidget);
    await tocca(t, 'esci-schermo-intero');
    // I clic di prova hanno tutti la stessa ora: due sulla stessa scheda sarebbero un doppio clic.
    await tocca(t, 'scheda:host-a');
    await tocca(t, 'scheda:host-b (9)');
    await tocca(t, 'intero:host-b (9)');
    expect(find.byType(TestataRiquadro), findsOneWidget);
    expect(t.getSize(find.byType(TestataRiquadro)), t.getSize(find.byType(VistaRiquadri)));
    await tocca(t, 'esci-schermo-intero');
    expect(scorsa(t), closeTo(fondo, 1));

    // Misura minima piu' piccola in Opzioni: ci stanno tutti e la barra sparisce.
    await menu(t, ['Strumenti', 'Opzioni...']);
    for (final (k, n) in [('colonne', '30'), ('righe', '6')]) {
      await tocca(t, 'opzione:riquadro-$k');
      await t.tap(find.text(n).last);
      await attendi(t);
    }
    await tocca(t, 'opzioni:salva');
    expect((jsonDecode(ui.readAsStringSync()) as Map)['riquadroMinimo'], {'colonne': 30, 'righe': 6});
    expect(scorsa(t), 0);
    for (final s in ['host-a', 'host-b', 'host-b (9)']) {
      expect(inVista(t, s), isTrue, reason: s);
    }

    // Riquadro singolo: la scheda nuova non divide piu' la vista.
    await menu(t, ['Visualizza', 'Disposizione', 'Riquadro singolo']);
    await duplica();
    expect(find.byType(TestataRiquadro), findsOneWidget);
  });
}
