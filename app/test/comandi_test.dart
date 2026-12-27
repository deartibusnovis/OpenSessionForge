import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/comandi.dart';
import 'package:osf_app/src/rust/api/comandi.dart';

ComandoRapido _comando(String nome, {String inviaA = 'attiva', String testo = 'uptime'}) =>
    ComandoRapido(nome: nome, testo: testo, inviaA: inviaA, invio: true, conferma: false);

void main() {
  late List<String> premuti;
  setUp(() => premuti = []);

  Future<void> barra(WidgetTester t, {List<ComandoRapido>? comandi, String? motivo, bool scorciatoie = true}) =>
      t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: BarraComandi(
                insieme: 'Linux',
                comandi: comandi,
                motivo: motivo,
                scorciatoie: scorciatoie,
                onInsieme: (_) {},
                onComando: (c) => premuti.add(c.nome),
                onMenu: (_, _) {},
                onNuovo: null,
                fissa: true,
                onFissa: () => premuti.add('fissa'),
              ),
            ),
          ),
        ),
      );

  testWidgets('i pulsanti dicono dove vanno e con quale tasto', (t) async {
    await barra(
      t,
      comandi: [
        _comando('Carico'),
        _comando('Tutti', inviaA: 'area'),
      ],
    );
    expect(find.text('Ctrl+F1'), findsOneWidget);
    expect(find.text('a tutte · Ctrl+F2'), findsOneWidget);
    await t.tap(find.text('Carico'));
    expect(premuti, ['Carico']);

    await barra(t, comandi: [_comando('Carico')], scorciatoie: false);
    expect(find.text('Ctrl+F1'), findsNothing);
  });

  testWidgets('con un motivo i comandi sono spenti', (t) async {
    await barra(t, comandi: [_comando('Carico')], motivo: 'Sessione bloccata');
    await t.tap(find.text('Carico'));
    expect(premuti, isEmpty);
    expect(find.byTooltip('Sessione bloccata'), findsOneWidget);
  });

  testWidgets('tanti comandi: tutti in vista, la barra cresce e si riabbassa con la finestra', (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    final comandi = [for (var i = 0; i < 8; i++) _comando('Comando $i', inviaA: i == 3 ? 'area' : 'attiva')];
    Future<double> alta(double larga) async {
      t.view.physicalSize = Size(larga, 800);
      await barra(t, comandi: comandi);
      for (final c in comandi) {
        expect(find.text(c.nome).hitTestable(), findsOneWidget, reason: '${c.nome} a $larga');
      }
      return t.getSize(find.byType(BarraComandi)).height;
    }

    expect(await alta(3000), BarraComandi.altezza);
    final due = await alta(1400);
    expect(due, greaterThan(BarraComandi.altezza));
    expect(await alta(700), greaterThan(due));
    expect(await alta(3000), BarraComandi.altezza);
  });

  testWidgets('in una finestra minima la barra lascia posto al terminale e scorre', (t) async {
    addTearDown(t.view.reset);
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 500);
    await barra(t, comandi: [for (var i = 0; i < 30; i++) _comando('Comando $i con un nome più largo della barra')]);
    expect(t.getSize(find.byType(BarraComandi)).height, 200);
    final ultimo = find.byKey(const Key('quick:Comando 29 con un nome più largo della barra'));
    expect(ultimo.hitTestable(), findsNothing);
    final topo = TestPointer(1, PointerDeviceKind.mouse)..hover(t.getCenter(find.byType(BarraComandi)));
    await t.sendEventToBinding(topo.scroll(const Offset(0, 5000)));
    await t.pump();
    expect(ultimo.hitTestable(), findsOneWidget);
  });

  testWidgets('un insieme che non esiste più si riconosce', (t) async {
    await barra(t);
    expect(find.textContaining('«Linux» non esiste più'), findsOneWidget);
  });

  testWidgets('senza insiemi la barra propone di crearne uno o importarli, anche stretta', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          // Stretta come sotto un terminale in una finestra piccola.
          body: SizedBox(
            width: 400,
            child: BarraComandi(
              insieme: null,
              comandi: const [],
              motivo: null,
              scorciatoie: true,
              onInsieme: (_) {},
              onComando: (_) {},
              onMenu: (_, _) {},
              onNuovo: null,
              fissa: true,
              onFissa: () => premuti.add('fissa'),
              onCrea: () => premuti.add('crea'),
              onImporta: () => premuti.add('importa'),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('quick-insieme')), findsNothing);
    await t.tap(find.byKey(const Key('quick-crea')));
    await t.tap(find.byKey(const Key('quick-importa')));
    expect(premuti, ['crea', 'importa']);
  });

  test('il suggerimento non mostra testi senza fine', () {
    expect(anteprimaComando('uptime\n'), 'uptime');
    final lungo = anteprimaComando([for (var i = 0; i < 20; i++) 'riga $i'].join('\n'));
    expect(lungo.split('\n').length, 9);
    expect(lungo, endsWith('… altre 12 righe'));
  });
}
