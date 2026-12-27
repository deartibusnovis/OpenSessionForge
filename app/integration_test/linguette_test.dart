// Linguette dei pannelli laterali: puntina, pannelli sopra le sessioni, dettagli da soli, riavvio.
// Nessun server: le sessioni sintetiche puntano a host inesistenti, le schede restano aperte.
// Esecuzione dalla cartella app/: flutter test integration_test/linguette_test.dart -d linux (o windows).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/linguette.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/riepilogo.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/vista.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-linguette-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  final ui = File('${tmp.path}${Platform.pathSeparator}ui.json');
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));
  Map<String, dynamic> salvato() => jsonDecode(ui.readAsStringSync()) as Map<String, dynamic>;

  Future<void> attendi(WidgetTester t) async {
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> tocca(WidgetTester t, String chiave) async {
    await t.tap(k(chiave));
    await attendi(t);
  }

  Future<void> riavvia(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await attendi(t);
  }

  const rete = 'Azienda/Rete';
  const host = '$rete/host-a';

  testWidgets('linguette, puntina, chiusura da soli e dettagli', (t) async {
    // Qui il tempo e' quello vero: su un PC lento i pannelli si chiuderebbero a meta' prova.
    Richiusura.attesa = const Duration(minutes: 5);
    await riavvia(t);
    // Senza archivio non ci sono dettagli da mostrare.
    expect(k('mostra-riepilogo'), findsNothing);
    for (final v in ['File', 'Importa', 'importa-sessioni']) {
      await tocca(t, 'menu:$v');
    }
    await tocca(t, 'conferma-import');
    for (final (cartella, figlio) in [('Azienda', rete), (rete, host)]) {
      if (k('nodo:$figlio').evaluate().isEmpty) await tocca(t, 'nodo:$cartella');
    }

    // Di serie i pannelli sono fissati: aprire una sessione non li chiude.
    await tocca(t, 'nodo:$host');
    await tocca(t, 'apri:$host');
    expect(k('nodo:$host'), findsOneWidget);
    expect(k('fissa-proprieta'), findsOneWidget);
    Size centro() => t.getSize(find.byType(VistaRiquadri));
    final affiancato = centro();

    // Il riepilogo e' alto quanto le sue righe, senza maniglia.
    double alto(Finder f) => t.getSize(f).height;
    final righe = find.descendant(
      of: k('riepilogo'),
      matching: find.byWidgetPredicate((w) => w is InkWell && '${w.key}'.contains('riepilogo:')),
    );
    double somma() => [for (final r in righe.evaluate()) r.size!.height].fold(0, (a, b) => a + b);
    final limite = t.getSize(find.byType(OsfApp)).height * 0.4;
    if (somma() < limite) expect(alto(k('riepilogo')), closeTo(somma(), 1));
    expect(alto(k('riepilogo')), lessThanOrEqualTo(limite));
    expect(k('maniglia-riepilogo'), findsNothing);

    // Tolta la puntina i pannelli stanno sopra: il centro si allarga e poi non cambia piu'.
    await tocca(t, 'fissa-albero');
    await tocca(t, 'fissa-proprieta');
    final pieno = centro();
    expect(pieno.width, greaterThan(affiancato.width));
    expect(k('nodo:$host'), findsOneWidget);

    // Aprire una sessione li chiude tutti e due; la linguetta li riapre dov'erano.
    await tocca(t, 'apri:$host');
    expect(k('scheda:host-a (2)'), findsOneWidget);
    expect(k('nodo:$host'), findsNothing);
    expect(k('riepilogo'), findsNothing);
    expect(k('fissa-proprieta'), findsNothing);
    expect(centro(), pieno);
    await tocca(t, 'mostra-albero');
    expect(k('nodo:$host'), findsOneWidget);
    expect(k('riepilogo'), findsOneWidget);
    expect(centro(), pieno, reason: 'le sessioni non cambiano misura');
    await tocca(t, 'mostra-albero');
    expect(k('nodo:$host'), findsNothing);

    // Un clic sulle schede chiude il pannello e arriva anche alla scheda.
    await tocca(t, 'mostra-proprieta');
    expect(k('fissa-proprieta'), findsOneWidget);
    await t.tapAt(t.getBottomLeft(find.byType(VistaRiquadri)) + const Offset(40, -40));
    await attendi(t);
    expect(k('fissa-proprieta'), findsNothing);

    // Lo schermo intero di una sessione non lascia pannelli aperti sotto, che si prenderebbero Esc.
    await tocca(t, 'mostra-proprieta');
    for (var i = 0; i < 2; i++) {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await attendi(t);
      expect(k('menu:File'), i == 0 ? findsNothing : findsOneWidget);
    }
    expect(k('fissa-proprieta'), findsNothing);

    // Dettagli da soli: in basso, larghi come Sessioni. Esc li chiude, ma prima chiude un campo aperto.
    await tocca(t, 'mostra-riepilogo');
    expect(k('nodo:$host'), findsNothing);
    expect(t.getRect(k('riepilogo')).bottom, closeTo(t.getRect(find.byType(VistaRiquadri)).bottom, 1));
    expect(find.byType(Riepilogo), findsOneWidget);
    await tocca(t, 'riepilogo:Descrizione');
    expect(k('riepilogo-campo'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await attendi(t);
    expect(k('riepilogo-campo'), findsNothing);
    expect(k('riepilogo'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await attendi(t);
    expect(k('riepilogo'), findsNothing);

    // Con Sessioni aperto la linguetta toglie e rimette i dettagli sotto l'elenco.
    await tocca(t, 'mostra-albero');
    await tocca(t, 'mostra-riepilogo');
    expect(k('riepilogo'), findsNothing);
    expect(k('nodo:$host'), findsOneWidget);
    await tocca(t, 'mostra-riepilogo');
    expect(k('riepilogo'), findsOneWidget);

    // Al riavvio un pannello non fissato e' chiuso, uno fissato e' aperto.
    await tocca(t, 'mostra-proprieta');
    await tocca(t, 'fissa-proprieta');
    expect(
      [
        for (final c in ['albero', 'alberoFisso', 'proprieta', 'proprietaFisso']) salvato()[c],
      ],
      [false, false, true, true],
    );
    await riavvia(t);
    expect(k('nodo:Azienda'), findsNothing);
    expect(k('fissa-proprieta'), findsOneWidget);

    // Da una versione precedente: chi era aperto e' fissato, chi era chiuso no.
    ui.writeAsStringSync(
      jsonEncode(
        {...salvato(), 'albero': true, 'proprieta': false}
          ..remove('alberoFisso')
          ..remove('proprietaFisso'),
      ),
    );
    await riavvia(t);
    await tocca(t, 'mostra-proprieta');
    expect(t.widget<Puntina>(k('fissa-albero')).fissa, isTrue);
    expect(t.widget<Puntina>(k('fissa-proprieta')).fissa, isFalse);
  });

  testWidgets('senza puntina si richiudono da soli', (t) async {
    Richiusura.attesa = const Duration(milliseconds: 600);
    addTearDown(() => Richiusura.attesa = const Duration(seconds: 3));
    ui.writeAsStringSync(jsonEncode({...salvato(), 'albero': true, 'alberoFisso': true, 'proprieta': false}));
    await riavvia(t);
    Future<void> aspetta() async {
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
    }

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: t.getCenter(k('fissa-albero')));
    Future<void> clic(Offset dove, {int pulsante = kPrimaryButton}) async {
      await mouse.moveTo(dove);
      await t.pump();
      final g = await t.createGesture(kind: PointerDeviceKind.mouse, buttons: pulsante);
      await g.down(dove);
      await g.up();
      await attendi(t);
    }

    Future<void> esci() async {
      await mouse.moveTo(t.getCenter(find.byType(OsfApp)));
      await t.pump();
    }

    await tocca(t, 'nodo:$host');

    // Fissato resta aperto; tolta la puntina si chiude, ma non col mouse sopra.
    await esci();
    await aspetta();
    expect(k('nodo:Azienda'), findsOneWidget);
    await clic(t.getCenter(k('fissa-albero')));
    await aspetta();
    expect(k('nodo:Azienda'), findsOneWidget);
    await esci();
    await aspetta();
    expect(k('nodo:Azienda'), findsNothing);

    // Riaperto dalla linguetta: aspetta finche' c'e' un menu.
    await clic(t.getCenter(k('mostra-albero')));
    await aspetta();
    expect(k('nodo:Azienda'), findsOneWidget, reason: 'il mouse e\' sulla linguetta');
    await clic(t.getCenter(k('nodo:$host')), pulsante: kSecondaryMouseButton);
    await esci();
    await aspetta();
    expect(k('nodo:Azienda'), findsOneWidget, reason: 'c\'e\' un menu aperto');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await attendi(t);
    await esci();
    await aspetta();
    expect(k('nodo:Azienda'), findsNothing);

    // Dettagli da soli: aspetta il campo aperto.
    await clic(t.getCenter(k('mostra-riepilogo')));
    await clic(t.getCenter(k('riepilogo:Descrizione')));
    expect(k('riepilogo-campo'), findsOneWidget);
    await esci();
    await aspetta();
    expect(k('riepilogo-campo'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await attendi(t);
    await aspetta();
    expect(k('riepilogo'), findsNothing);

    // Proprieta'.
    await clic(t.getCenter(k('mostra-proprieta')));
    expect(k('fissa-proprieta'), findsOneWidget);
    await esci();
    await aspetta();
    expect(k('fissa-proprieta'), findsNothing);
  });
}
