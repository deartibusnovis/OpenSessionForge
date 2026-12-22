import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/selezione.dart';
import 'package:xterm/xterm.dart';

void main() {
  testWidgets('la selezione va negli appunti al rilascio del mouse', (t) async {
    final copiati = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copiati.add((c.arguments as Map)['text'] as String);
      return null;
    });
    final terminal = Terminal();
    final selezione = TerminalController();
    final vista = GlobalKey<TerminalViewState>();
    var attiva = true;
    await t.pumpWidget(
      MaterialApp(
        home: CopiaSelezione(
          terminal: terminal,
          selezione: selezione,
          vista: vista,
          attiva: () => attiva,
          child: TerminalView(terminal, key: vista, controller: selezione),
        ),
      ),
    );
    await t.pumpAndSettle();
    final lunga = List.filled(terminal.viewWidth + 20, 'x').join();
    terminal.write('alfa beta gamma\r\n$lunga\r\nfine');
    await t.pumpAndSettle();

    final r = vista.currentState!.renderTerminal;
    Offset cella(int x, int y) =>
        r.localToGlobal(r.getOffset(CellOffset(x, y))) + Offset(r.cellSize.width / 4, r.cellSize.height / 2);
    var ora = Duration.zero;
    Future<void> clic(Offset p, {int volte = 1, Offset trema = Offset.zero}) async {
      ora += const Duration(seconds: 1);
      await t.pump(const Duration(seconds: 1));
      for (var i = 0; i < volte; i++) {
        final g = await t.createGesture(kind: PointerDeviceKind.mouse);
        await g.down(p, timeStamp: ora);
        if (trema != Offset.zero) await g.moveTo(p + trema, timeStamp: ora);
        await g.up(timeStamp: ora += const Duration(milliseconds: 50));
        ora += const Duration(milliseconds: 50);
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> trascina(Offset a, Offset b) async {
      ora += const Duration(seconds: 1);
      await t.pump(const Duration(seconds: 1));
      final g = await t.createGesture(kind: PointerDeviceKind.mouse);
      await g.down(a, timeStamp: ora);
      await g.moveTo(Offset.lerp(a, b, 0.5)!, timeStamp: ora);
      await g.moveTo(b, timeStamp: ora);
      expect(copiati, isEmpty, reason: 'si copia solo al rilascio');
      await g.up(timeStamp: ora);
      await t.pump();
    }

    String preso() {
      final p = copiati.single;
      copiati.clear();
      return p;
    }

    await trascina(cella(5, 0), cella(8, 0));
    expect(preso(), 'beta');
    expect(selezione.selection, isNotNull, reason: 'la selezione resta visibile');

    // Un clic, anche con la mano che trema, non tocca gli appunti.
    await clic(cella(2, 0));
    await clic(cella(2, 0), trema: const Offset(3, 0));
    await clic(cella(40, 10), volte: 2);
    expect(copiati, isEmpty);

    await clic(cella(12, 0), volte: 2);
    expect(preso(), 'gamma');

    // Triplo clic: prima la parola, poi la riga, senza gli a capo dovuti alla larghezza.
    await clic(cella(3, 2), volte: 3);
    expect(copiati.last, lunga);
    copiati.clear();
    await trascina(cella(0, 1), cella(3, 3));
    expect(preso(), '$lunga\nfine');

    attiva = false;
    await trascina(cella(5, 0), cella(8, 0));
    expect(copiati, isEmpty);
    expect(selezione.selection, isNotNull);
    await t.pump(const Duration(seconds: 1));
  });
}
