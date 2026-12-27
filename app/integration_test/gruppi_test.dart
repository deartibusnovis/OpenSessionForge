// Nome, colore e gruppo delle schede (R13): ereditati dall'albero, propri della scheda, ricordati.
// Nessun server: le sessioni sintetiche puntano a host inesistenti, le schede restano aperte.
// Esecuzione dalla cartella app/: flutter test integration_test/gruppi_test.dart -d linux (o windows).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/aspetto.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/vista.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-gruppi-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  final ui = File('${tmp.path}${Platform.pathSeparator}ui.json');
  tearDownAll(() => tmp.deleteSync(recursive: true));

  const linux = 'Azienda/Linux/Produzione';
  const windows = 'Azienda/Windows';

  Future<void> attendi(WidgetTester t) async {
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> tocca(WidgetTester t, String chiave) async {
    final f = find.byKey(Key(chiave));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await attendi(t);
  }

  Future<void> menu(WidgetTester t, List<String> voci) async {
    for (final v in voci) {
      await tocca(t, 'menu:$v');
    }
  }

  Future<void> destro(WidgetTester t, String chiave, String voce) async {
    await t.tap(find.byKey(Key(chiave)), buttons: kSecondaryMouseButton);
    await attendi(t);
    await tocca(t, voce);
  }

  Future<void> apri(WidgetTester t, String percorso) async {
    await t.tap(find.byKey(Key('nodo:$percorso')));
    await attendi(t);
    await tocca(t, 'apri:$percorso');
  }

  /// Schede ed etichette dei gruppi, nell'ordine della barra.
  List<String> barra(WidgetTester t) => [
    for (final w in t.widgetList(
      find.descendant(
        of: find.byType(BarraSchede),
        matching: find.byWidgetPredicate((w) => RegExp("^\\[<'(scheda|gruppo):").hasMatch('${w.key}')),
      ),
    ))
      '${w.key}'.split("'")[1].replaceFirst('scheda:', ''),
  ];

  Color? bordo(WidgetTester t, String titolo) {
    final f = find.byKey(Key('bordo-colore:$titolo'));
    if (f.evaluate().isEmpty) return null;
    return ((t.widget<DecoratedBox>(f).decoration as BoxDecoration).border! as Border).top.color;
  }

  testWidgets('colori e gruppi ereditati, propri della scheda e ricordati', (t) async {
    // Sui runner Windows lo schermo e' 1024x768: due riquadri non ci stanno e la griglia ne lascia fuori uno.
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);

    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await menu(t, ['File', 'Importa', 'importa-sessioni']);
    await tocca(t, 'conferma-import');
    for (final n in ['Azienda', 'Azienda/Linux', linux, windows]) {
      if (find.byKey(Key('nodo:$n/')).evaluate().isEmpty) await t.tap(find.byKey(Key('nodo:$n')));
      await attendi(t);
    }

    // Senza colori e gruppi la barra e' quella di sempre.
    await apri(t, '$linux/host-a');
    await apri(t, '$windows/srv-ssh');
    await apri(t, '$linux/host-b');
    expect(barra(t), ['host-a', 'srv-ssh', 'host-b']);
    expect(bordo(t, 'host-b'), isNull);

    // Sulla cartella: le schede aperte seguono subito, le sessioni ereditano.
    await destro(t, 'nodo:$linux', 'menu:colore');
    await tocca(t, 'colore:rosso');
    await tocca(t, 'applica');
    await destro(t, 'nodo:$linux', 'menu:gruppo');
    await t.enterText(find.byKey(const Key('campo-nome')), 'Produzione');
    await t.pump();
    await tocca(t, 'conferma-nome');
    await tocca(t, 'applica');
    expect(barra(t), ['gruppo:Produzione', 'host-a', 'host-b', 'srv-ssh']);
    expect(find.byKey(const Key('colore-nodo:$linux/host-a')), findsOneWidget);
    expect(find.byKey(const Key('colore-nodo:$windows/srv-ssh')), findsNothing);
    expect(bordo(t, 'host-b'), tinte['rosso']);
    expect((jsonDecode(File(archivio).readAsStringSync()) as Map)['versione'], 5);

    // Il core accetta tutte le tinte dell'interfaccia.
    final a = Archivio.caricaLocale(percorso: archivio)!;
    for (final c in tinte.keys) {
      a.applica(percorso: linux, proprieta: 'colore', valore: c, portata: 'cartella');
    }

    // Un clic nasconde linguette e riquadri del gruppo, il successivo rimette tutto dov'era, qualunque scheda sia attiva.
    Map<String, Rect> riquadri() => {
      for (final n in ['host-a', 'host-b', 'srv-ssh'])
        if (find.byKey(Key('intero:$n')).evaluate().isNotEmpty) n: t.getRect(find.byKey(Key('intero:$n'))),
    };
    for (final davanti in ['host-b', 'host-a', 'srv-ssh']) {
      await tocca(t, 'scheda:$davanti');
      for (var giro = 0; giro < 2; giro++) {
        await tocca(t, 'gruppo:Produzione');
        expect(barra(t), ['gruppo:Produzione', 'srv-ssh'], reason: davanti);
        expect(riquadri().keys, ['srv-ssh']);
        await tocca(t, 'gruppo:Produzione');
        expect(barra(t), ['gruppo:Produzione', 'host-a', 'host-b', 'srv-ssh'], reason: davanti);
        expect(riquadri().keys, [davanti]);
      }
    }
    // Con i riquadri affiancati: gli altri prendono lo spazio, e riaprendo le misure sono le stesse.
    await menu(t, ['Visualizza', 'Disposizione', 'Griglia']);
    final affiancati = riquadri();
    expect(affiancati, hasLength(3));
    for (final davanti in ['host-a', 'srv-ssh']) {
      await tocca(t, 'scheda:$davanti');
      await tocca(t, 'gruppo:Produzione');
      expect(barra(t), ['gruppo:Produzione', 'srv-ssh']);
      expect(riquadri().keys, ['srv-ssh']);
      await tocca(t, 'gruppo:Produzione');
      expect(riquadri(), affiancati);
    }
    // Il «−» fa lo stesso con una scheda sola: un clic sulla linguetta la riporta al suo posto.
    await tocca(t, 'togli:host-b');
    expect(riquadri().keys, ['host-a', 'srv-ssh']);
    await tocca(t, 'scheda:host-b');
    expect(riquadri(), affiancati);
    await menu(t, ['Visualizza', 'Disposizione', 'Riquadro singolo']);
    // I tasti per cambiare scheda saltano un gruppo nascosto; il clic sull'host nell'elenco lo riapre.
    await tocca(t, 'scheda:srv-ssh');
    await tocca(t, 'gruppo:Produzione');
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await attendi(t);
    expect(barra(t), ['gruppo:Produzione', 'srv-ssh']);
    expect(riquadri().keys, ['srv-ssh']);
    await t.tap(find.byKey(const Key('nodo:$linux/host-b')));
    // Lampeggia anche il bordo della sessione, pure se è l'unica in vista. Il clic aspetta un eventuale doppio clic.
    final lampo = find.byKey(const Key('lampo-riquadro'));
    for (var i = 0; i < 20 && lampo.evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(lampo, findsOneWidget);
    await attendi(t);
    expect(barra(t), ['gruppo:Produzione', 'host-a', 'host-b', 'srv-ssh']);
    expect(riquadri().keys, ['host-b']);
    // I clic di prova hanno tutti la stessa ora: due di fila sulla stessa scheda sarebbero un doppio clic.
    await tocca(t, 'scheda:host-b');
    await tocca(t, 'scheda:srv-ssh');
    await tocca(t, 'gruppo:Produzione');
    expect(barra(t), ['gruppo:Produzione', 'srv-ssh']);

    // Trascinata davanti a un gruppo compresso, la scheda non finisce tra quelle nascoste.
    final g = await t.startGesture(
      t.getCenter(find.byKey(const Key('trascina:srv-ssh'))),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(-12, 0));
    await t.pump();
    await g.moveTo(t.getTopLeft(find.byKey(const Key('gruppo:Produzione'))) + const Offset(3, 15));
    await t.pump();
    await g.up();
    await attendi(t);
    expect(barra(t), ['srv-ssh', 'gruppo:Produzione']);
    await tocca(t, 'gruppo:Produzione');
    expect(barra(t), ['srv-ssh', 'gruppo:Produzione', 'host-a', 'host-b']);

    // Griglia del solo gruppo, partendo da una scheda che non ne fa parte.
    await destro(t, 'gruppo:Produzione', 'scheda-menu:Griglia del gruppo');
    expect(find.byKey(const Key('intero:host-a')), findsOneWidget);
    expect(find.byKey(const Key('intero:host-b')), findsOneWidget);
    expect(find.byKey(const Key('intero:srv-ssh')), findsNothing);

    // Nome e colore sono della sola scheda; il gruppo si salva sulla sessione.
    await destro(t, 'scheda:host-b', 'scheda-menu:Rinomina...');
    await t.enterText(find.byKey(const Key('campo-nome')), 'log');
    await t.pump();
    await tocca(t, 'conferma-nome');
    await destro(t, 'scheda:log', 'scheda-menu:colore');
    await tocca(t, 'colore:viola');
    await destro(t, 'scheda:log', 'scheda-menu:gruppo');
    await tocca(t, 'scheda-menu:gruppo:nessuno');
    expect(barra(t), ['srv-ssh', 'gruppo:Produzione', 'host-a', 'log']);
    expect(bordo(t, 'log'), tinte['viola']);
    expect(bordo(t, 'host-a'), tinte['rosso']);
    expect(find.textContaining('log · '), findsOneWidget);
    expect(find.byKey(const Key('nodo:$linux/host-b')), findsOneWidget);

    // Dalla barra dei menu, per la scheda attiva: stesse voci, e i comandi del gruppo solo se ne ha uno.
    await tocca(t, 'scheda:log');
    await menu(t, ['Schede', 'gruppo-scheda']);
    expect(find.byKey(const Key('menu:blocca-gruppo')), findsNothing);
    await menu(t, ['gruppo:nome:Produzione']);
    await menu(t, ['Schede', 'gruppo-scheda']);
    expect(find.byKey(const Key('menu:blocca-gruppo')), findsOneWidget);
    await menu(t, ['gruppo:nessuno']);
    await menu(t, ['Schede', 'gruppo-scheda']);
    expect(find.byKey(const Key('menu:blocca-gruppo')), findsNothing);
    await menu(t, ['Schede']);
    expect(find.byKey(const Key('menu:gruppo-scheda')), findsNothing);

    // I colori si aprono accanto alla voce, senza coprirla; un clic fuori chiude tutto.
    await destro(t, 'scheda:log', 'scheda-menu:colore');
    final voce = t.getRect(find.byKey(const Key('scheda-menu:colore')));
    final viola = t.getRect(find.byKey(const Key('colore:viola')));
    expect(voce.overlaps(viola), isFalse);
    // «Annulla» c'è solo nell'avviso del gruppo appena cambiato.
    expect(find.text('Annulla').evaluate().length, find.byType(SnackBarAction).evaluate().length);
    await t.tapAt(const Offset(5, 870));
    await attendi(t);
    expect(find.byKey(const Key('colore:viola')), findsNothing);
    expect(find.byKey(const Key('scheda-menu:colore')), findsNothing);
    expect(bordo(t, 'log'), tinte['viola']);

    // Riaperta dopo la chiusura, la disposizione riporta anche l'aspetto delle schede.
    for (final s in ['srv-ssh', 'host-a', 'log']) {
      await tocca(t, 'chiudi:$s');
    }
    expect(barra(t), isEmpty);
    await menu(t, ['Visualizza', 'Disposizione', 'Riapri ultima disposizione']);
    expect(barra(t), ['gruppo:Produzione', 'host-a', 'log']);
    expect(bordo(t, 'log'), tinte['viola']);
    expect((jsonDecode(ui.readAsStringSync()) as Map)['ultimiAspetti'], [
      <String, dynamic>{},
      {'nome': 'log', 'colore': 'viola'},
    ]);

    // Duplicata, la copia ha nome e colore dati alla sola scheda, e il gruppo della sessione.
    await destro(t, 'scheda:log', 'scheda-menu:Duplica');
    expect(barra(t), ['gruppo:Produzione', 'host-a', 'log', 'log (2)']);
    expect(bordo(t, 'log (2)'), tinte['viola']);
    await tocca(t, 'chiudi:log (2)');

    // Tornata alla sessione, la scheda riprende nome, colore e gruppo ereditati.
    await destro(t, 'scheda:log', 'scheda-menu:Rinomina...');
    await tocca(t, 'nome:eredita');
    await destro(t, 'scheda:host-b', 'scheda-menu:colore');
    await tocca(t, 'colore:eredita');
    await destro(t, 'scheda:host-b', 'scheda-menu:gruppo');
    await tocca(t, 'scheda-menu:gruppo:eredita');
    expect(barra(t), ['gruppo:Produzione', 'host-a', 'host-b']);
    expect(bordo(t, 'host-b'), tinte['rosso']);

    // «Annulla» rimette il gruppo di prima della cartella e la barra si aggiorna.
    await destro(t, 'nodo:$linux', 'menu:gruppo');
    await t.enterText(find.byKey(const Key('campo-nome')), 'Altro');
    await t.pump();
    await tocca(t, 'conferma-nome');
    await tocca(t, 'applica');
    expect(barra(t), ['gruppo:Altro', 'host-a', 'host-b']);
    await menu(t, ['Modifica', 'annulla']);
    expect(barra(t), ['gruppo:Produzione', 'host-a', 'host-b']);
  });

  testWidgets('il gruppo scelto dalla scheda resta alla sessione', (t) async {
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final f = '${tmp.path}${Platform.pathSeparator}ricordato.json';
    Archivio.importa(percorso: percorsoLab).salvaLocale(percorso: f);

    Future<void> avvia() async {
      await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: f));
      await attendi(t);
      for (final n in ['Azienda', 'Azienda/Linux', linux]) {
        if (find.byKey(Key('nodo:$n/')).evaluate().isEmpty &&
            find.byKey(Key('nodo:$linux/host-a')).evaluate().isEmpty) {
          await t.tap(find.byKey(Key('nodo:$n')));
        }
        await attendi(t);
      }
    }

    /// Doppio clic, come sui Recenti e nell'elenco.
    Future<void> doppio(String chiave) async {
      await t.tap(find.byKey(Key(chiave)));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await t.tap(find.byKey(Key(chiave)));
      await attendi(t);
    }

    await avvia();
    await apri(t, '$linux/host-a');
    await destro(t, 'scheda:host-a', 'scheda-menu:gruppo');
    await tocca(t, 'scheda-menu:gruppo:nuovo');
    await t.enterText(find.byKey(const Key('campo-nome')), 'Nodi');
    await t.pump();
    await tocca(t, 'conferma-nome');
    expect(barra(t), ['gruppo:Nodi', 'host-a']);

    // Chiusa, il gruppo torna dai Recenti, dall'elenco e dopo un riavvio.
    await tocca(t, 'chiudi:host-a');
    await doppio('recente:$linux/host-a');
    expect(barra(t), ['gruppo:Nodi', 'host-a']);
    await tocca(t, 'chiudi:host-a');
    await doppio('nodo:$linux/host-a');
    expect(barra(t), ['gruppo:Nodi', 'host-a']);
    await tocca(t, 'chiudi:host-a');
    await avvia();
    await doppio('recente:$linux/host-a');
    expect(barra(t), ['gruppo:Nodi', 'host-a']);

    // Un'altra sessione sceglie lo stesso gruppo; «Annulla» la rimette com'era, le altre restano.
    await apri(t, '$linux/host-b');
    await destro(t, 'scheda:host-b', 'scheda-menu:gruppo');
    await tocca(t, 'scheda-menu:gruppo:nome:Nodi');
    String? gruppo(String n) =>
        Archivio.caricaLocale(percorso: f)!
            .voci()
            .firstWhere((v) => v.percorso == '$linux/$n')
            .proprieta
            .firstWhere((p) => p.nome == 'gruppo')
            .valore;
    expect([gruppo('host-a'), gruppo('host-b')], ['Nodi', 'Nodi']);
    t.widget<SnackBarAction>(find.byType(SnackBarAction)).onPressed();
    await attendi(t);
    expect([gruppo('host-a'), gruppo('host-b')], ['Nodi', null]);
    expect(barra(t), ['gruppo:Nodi', 'host-a', 'host-b']);
    await destro(t, 'scheda:host-a', 'scheda-menu:gruppo');
    expect(find.text('Come la cartella: nessun gruppo'), findsOneWidget);
    await tocca(t, 'scheda-menu:gruppo:eredita');
    expect(barra(t), ['host-a', 'host-b']);
    expect(gruppo('host-a'), isNull);
  });
}
