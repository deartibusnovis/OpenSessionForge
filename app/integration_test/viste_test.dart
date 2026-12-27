// Riquadri divisi, griglia, trascinamento delle schede, schermo intero, disposizione ricordata (R11).
// Nessun server: le sessioni sintetiche puntano a host inesistenti, le schede restano aperte.
// Esecuzione dalla cartella app/: flutter test integration_test/viste_test.dart -d linux (o windows).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/desktop_rdp.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:osf_app/vista.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-viste-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  final ui = File('${tmp.path}${Platform.pathSeparator}ui.json');
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Map<String, dynamic> salvato() => jsonDecode(ui.readAsStringSync()) as Map<String, dynamic>;

  Future<void> attendi(WidgetTester t) async {
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> menu(WidgetTester t, List<String> voci) async {
    for (final v in voci) {
      await t.ensureVisible(find.byKey(Key('menu:$v')));
      await t.tap(find.byKey(Key('menu:$v')));
      await t.pumpAndSettle();
    }
    await attendi(t);
  }

  Future<void> tasti(WidgetTester t, LogicalKeyboardKey tasto, {bool alt = false}) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    if (alt) await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyDownEvent(tasto);
    await t.sendKeyRepeatEvent(tasto);
    await t.sendKeyUpEvent(tasto);
    if (alt) await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await attendi(t);
  }

  /// Schede nell'ordine della barra.
  List<String> barra(WidgetTester t) => [
    for (final s in t.widgetList(find.byWidgetPredicate((w) => '${w.key}'.contains("'trascina:"))))
      '${s.key}'.split(':').last.split("'").first,
  ];

  /// Rettangolo del riquadro con la scheda; `null` se non si vede.
  Rect? riquadro(WidgetTester t, String titolo) {
    final f = find.ancestor(of: find.byKey(Key('intero:$titolo')), matching: find.byType(TestataRiquadro));
    return f.evaluate().isEmpty ? null : t.getRect(f);
  }

  Future<void> trascina(
    WidgetTester t,
    String titolo,
    Offset a, {
    bool controlla = false,
    String da = 'trascina',
  }) async {
    final g = await t.startGesture(t.getCenter(find.byKey(Key('$da:$titolo'))), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(12, 0));
    await t.pump();
    await g.moveTo(a);
    await t.pump();
    if (controlla) expect(find.byKey(const Key('zona-rilascio')), findsOneWidget);
    await g.up();
    await attendi(t);
  }

  Future<void> apri(WidgetTester t, String percorso) async {
    final parti = percorso.split('/');
    for (var i = 1; i < parti.length; i++) {
      final figlio = find.byKey(Key('nodo:${parti.take(i + 1).join('/')}'));
      if (figlio.evaluate().isNotEmpty) continue;
      await t.tap(find.byKey(Key('nodo:${parti.take(i).join('/')}')));
      await attendi(t);
    }
    await t.tap(find.byKey(Key('nodo:$percorso')));
    await attendi(t);
    await t.tap(find.byKey(Key('apri:$percorso')));
    await attendi(t);
  }

  testWidgets('riquadri, trascinamento, schermo intero e disposizione ricordata', (t) async {
    // Misura fissa: sui runner Windows lo schermo e' basso e la griglia scorrerebbe.
    t.view
      ..physicalSize = const Size(1440, 1000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await menu(t, ['File', 'Importa', 'importa-sessioni']);
    await t.tap(find.byKey(const Key('conferma-import')));
    await attendi(t);
    // Piu' spazio ai riquadri.
    await menu(t, ['Visualizza', 'Pannelli', 'Proprietà']);

    const a = 'Azienda/Linux/Produzione/host-a';
    const b = 'Azienda/Linux/Produzione/host-b';
    const rdp = 'Azienda/Windows/srv-rdp';
    await apri(t, a);
    await apri(t, b);
    await apri(t, rdp);
    expect(barra(t), ['host-a', 'host-b', 'srv-rdp']);
    final stati = {
      for (final e in find.byType(PaginaTerminale, skipOffstage: false).evaluate()) (e as StatefulElement).state,
      (find.byType(PaginaDesktopRdp).evaluate().single as StatefulElement).state,
    };
    expect(stati, hasLength(3));

    // Divisione: il riquadro nuovo e' vuoto, si riempie con una scheda gia' aperta.
    await t.tap(find.byKey(const Key('scheda:host-a')));
    await attendi(t);
    final intero = riquadro(t, 'host-a') ?? t.getRect(find.byType(VistaRiquadri));
    await tasti(t, LogicalKeyboardKey.keyE);
    expect(find.byKey(const Key('qui:host-b')), findsOneWidget);
    expect(find.byKey(const Key('qui:host-a')), findsNothing);
    await t.tap(find.byKey(const Key('qui:host-b')));
    await attendi(t);
    var ra = riquadro(t, 'host-a')!;
    var rb = riquadro(t, 'host-b')!;
    expect(ra.width, closeTo(rb.width, 1));
    expect(ra.top, rb.top);

    // Divisore: proporzioni asimmetriche, doppio clic per tornare a meta'.
    final d = await t.startGesture(t.getCenter(find.byKey(const Key('divisore:0'))), kind: PointerDeviceKind.mouse);
    await d.moveBy(const Offset(30, 0));
    await d.moveBy(const Offset(40, 0));
    await t.pump();
    expect(find.byKey(const Key('proporzioni')), findsOneWidget);
    await d.up();
    await attendi(t);
    expect(riquadro(t, 'host-a')!.width, greaterThan(ra.width + 30));
    final proporzioni = (salvato()['ultimaDisposizione'] as Map)['pesi'] as List;
    expect(proporzioni.first, greaterThan(proporzioni.last));
    await t.tap(find.byKey(const Key('divisore:0')));
    await t.pump(const Duration(milliseconds: 80));
    await t.tap(find.byKey(const Key('divisore:0')));
    await attendi(t);
    expect(riquadro(t, 'host-a')!.width, closeTo(ra.width, 1));

    // Tastiera: riquadro accanto e divisore; un clic nel riquadro lo rende attivo.
    bool attiva(String titolo) => t
        .widget<TestataRiquadro>(
          find.ancestor(of: find.byKey(Key('intero:$titolo')), matching: find.byType(TestataRiquadro)),
        )
        .attiva;
    expect(attiva('host-b'), isTrue);
    await tasti(t, LogicalKeyboardKey.arrowLeft);
    expect(attiva('host-a'), isTrue);
    await tasti(t, LogicalKeyboardKey.arrowRight, alt: true);
    expect(riquadro(t, 'host-a')!.width, greaterThan(ra.width));
    await t.tapAt(riquadro(t, 'host-b')!.center);
    await attendi(t);
    expect(attiva('host-b'), isTrue);

    // Trascinamento sul bordo in basso di un riquadro: divisione annidata.
    rb = riquadro(t, 'host-b')!;
    await trascina(t, 'srv-rdp', Offset(rb.center.dx, rb.bottom - 8), controlla: true);
    final rr = riquadro(t, 'srv-rdp')!;
    expect(rr.left, rb.left);
    expect(rr.top, greaterThan(riquadro(t, 'host-b')!.bottom));
    expect(riquadro(t, 'host-a')!.height, rb.height);

    // Dalla barra del titolo: al centro di un altro riquadro i due si scambiano, su un bordo lo dividono.
    const daTitolo = 'trascina-riquadro';
    final iniziali = {
      for (final s in ['host-a', 'host-b', 'srv-rdp']) s: riquadro(t, s)!,
    };
    await trascina(t, 'host-a', iniziali['srv-rdp']!.center, controlla: true, da: daTitolo);
    expect(riquadro(t, 'host-a'), iniziali['srv-rdp']);
    expect(riquadro(t, 'srv-rdp'), iniziali['host-a']);
    expect(attiva('host-a'), isTrue);
    await trascina(t, 'host-a', iniziali['host-a']!.center, da: daTitolo);
    expect({for (final s in iniziali.keys) s: riquadro(t, s)}, iniziali);
    final sotto = Offset(iniziali['host-a']!.center.dx, iniziali['host-a']!.bottom - 8);
    await trascina(t, 'srv-rdp', sotto, controlla: true, da: daTitolo);
    expect(riquadro(t, 'srv-rdp')!.top, greaterThan(riquadro(t, 'host-a')!.bottom));
    expect(riquadro(t, 'host-b')!.height, iniziali['host-a']!.height);
    await trascina(
      t,
      'srv-rdp',
      Offset(riquadro(t, 'host-b')!.center.dx, riquadro(t, 'host-b')!.bottom - 8),
      da: daTitolo,
    );
    // Lasciato su se stesso non cambia nulla.
    final ferma = riquadro(t, 'host-b');
    await trascina(t, 'host-b', ferma!.center, da: daTitolo);
    expect(riquadro(t, 'host-b'), ferma);

    // Riordino nella barra, poi con le schede bloccate niente trascinamento.
    await trascina(t, 'srv-rdp', t.getTopLeft(find.byKey(const Key('scheda:host-a'))) + const Offset(3, 15));
    expect(barra(t), ['srv-rdp', 'host-a', 'host-b']);
    await menu(t, ['Visualizza', 'Disposizione', 'Blocca schede']);
    expect(barra(t), isEmpty);
    expect(find.byKey(const Key('trascina-riquadro:host-a')), findsNothing);
    expect(salvato()['schedeBloccate'], isTrue);
    await menu(t, ['Visualizza', 'Disposizione', 'Blocca schede']);

    // Schermo intero della sessione: resta solo quella. Si esce dalla barra e dalla tastiera.
    await t.tap(find.byKey(const Key('intero:host-b')));
    await attendi(t);
    expect(find.byKey(const Key('barra-uscita')), findsOneWidget);
    expect(find.byKey(const Key('menu:File')), findsNothing);
    expect(find.byKey(const Key('scheda:host-a')), findsNothing);
    expect(t.getRect(find.byType(VistaRiquadri)), Offset.zero & t.view.physicalSize / t.view.devicePixelRatio);
    await t.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('barra-uscita')), findsNothing);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.moveTo(t.getCenter(find.byKey(const Key('bordo-uscita'))));
    await attendi(t);
    await mouse.moveTo(t.getCenter(find.byKey(const Key('esci-schermo-intero'))));
    await mouse.down(t.getCenter(find.byKey(const Key('esci-schermo-intero'))));
    await mouse.up();
    await mouse.removePointer();
    await attendi(t);
    expect(riquadro(t, 'srv-rdp'), rr);
    await tasti(t, LogicalKeyboardKey.enter);
    expect(find.byKey(const Key('menu:File')), findsNothing);
    await tasti(t, LogicalKeyboardKey.enter);
    expect(riquadro(t, 'srv-rdp'), rr);

    // In una scheda RDP con la tastiera funzionano solo le due scorciatoie dello schermo intero.
    await t.tap(find.byKey(const Key('scheda:srv-rdp')));
    await attendi(t);
    await tasti(t, LogicalKeyboardKey.keyE);
    expect(find.byKey(const Key('togli-vuoto')), findsNothing);
    await tasti(t, LogicalKeyboardKey.enter);
    expect(find.byKey(const Key('menu:File')), findsNothing);
    await tasti(t, LogicalKeyboardKey.enter);
    expect(riquadro(t, 'srv-rdp'), rr);
    await t.tap(find.byKey(const Key('scheda:host-b')));
    await attendi(t);

    // Schermo intero dell'app: riquadri e schede restano, i pannelli tornano all'uscita.
    await tasti(t, LogicalKeyboardKey.f11);
    expect(find.byKey(const Key('nodo:Azienda')), findsNothing);
    expect(find.byKey(const Key('scheda:host-a')), findsOneWidget);
    expect(salvato()['albero'], isTrue);
    await tasti(t, LogicalKeyboardKey.f11);
    expect(find.byKey(const Key('nodo:Azienda')), findsOneWidget);

    // Riquadro singolo, griglia, chiusura: il vicino prende lo spazio.
    await menu(t, ['Visualizza', 'Disposizione', 'Riquadro singolo']);
    expect(riquadro(t, 'host-b')!.size, intero.size);
    expect(riquadro(t, 'host-a'), isNull);
    await tasti(t, LogicalKeyboardKey.keyG);
    expect([for (final s in barra(t)) riquadro(t, s)], everyElement(isNotNull));
    ra = riquadro(t, 'host-b')!;
    await t.tap(find.byKey(const Key('togli:srv-rdp')));
    await attendi(t);
    expect(riquadro(t, 'srv-rdp'), isNull);
    expect(barra(t), contains('srv-rdp'));

    // Nessuna pagina e' stata ricreata: connessioni e cronologia sono le stesse.
    expect({
      for (final e in find.byType(PaginaTerminale, skipOffstage: false).evaluate()) (e as StatefulElement).state,
      (find.byType(PaginaDesktopRdp, skipOffstage: false).evaluate().single as StatefulElement).state,
    }, stati);

    // Tasto destro su una scheda, poi chiusura di tutte: la disposizione si riapre a richiesta.
    await t.tap(find.byKey(const Key('scheda:srv-rdp')), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('scheda-menu:Affianca sotto')));
    await attendi(t);
    final prima = {for (final s in barra(t)) s: riquadro(t, s)};
    expect(prima.values, everyElement(isNotNull));
    // La X c'e' anche nella barra del titolo, con altri riquadri e da sola.
    for (final x in ['chiudi-riquadro:host-a', 'chiudi:host-b', 'chiudi-riquadro:srv-rdp']) {
      await t.tap(find.byKey(Key(x)));
      await attendi(t);
      expect(barra(t), isNot(contains(x.split(':').last)));
    }
    expect(barra(t), isEmpty);
    await menu(t, ['Visualizza', 'Disposizione', 'Riapri ultima disposizione']);
    expect({for (final s in barra(t)) s: riquadro(t, s)}, prima);
  });
}
