// Digitazione in diretta (R13): cosa si ripete, chi esce, quando si ferma.

import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/diretta.dart';
import 'package:xterm/xterm.dart';

void main() {
  late TerminaleSessione qui, la;
  late StringBuffer daQui, daLa;
  setUp(() {
    daQui = StringBuffer();
    daLa = StringBuffer();
    qui = TerminaleSessione()..onOutput = daQui.write;
    la = TerminaleSessione()..onOutput = daLa.write;
    // Come nell'app: l'altra scrive senza ripetere a sua volta.
    qui.onDigitato = la.soloQui;
    la.onDigitato = (_) => fail('ciò che arriva da un\'altra sessione non si ripete');
  });

  test('tasti e testo arrivano una volta sola', () {
    qui.textInput('ls');
    qui.keyInput(TerminalKey.enter);
    qui.charInput('c'.codeUnitAt(0), ctrl: true);
    expect(daQui.toString(), 'ls\r\x03');
    expect(daLa.toString(), 'ls\r\x03');
  });

  test('ogni terminale traduce per il suo programma', () {
    // Qui un programma a schermo intero, là una shell con l'incolla protetto.
    qui.write('\x1b[?1h\x1b=');
    la.write('\x1b[?2004h');
    qui.keyInput(TerminalKey.arrowUp);
    expect((daQui.toString(), daLa.toString()), ('\x1bOA', '\x1b[A'));
    daQui.clear();
    daLa.clear();
    qui.paste('a');
    expect((daQui.toString(), daLa.toString()), ('a', '\x1b[200~a\x1b[201~'));
  });

  test('rotella, risposte automatiche e «Invia a» restano della sessione', () {
    qui.wheelKeyInput(TerminalKey.arrowUp);
    qui.write('\x1b[6n');
    qui.soloQui((t) => t.paste('solo qui'));
    expect(daQui.toString(), contains('solo qui'));
    expect(daLa.toString(), isEmpty);
    qui.textInput('x');
    expect(daLa.toString(), 'x');
  });

  testWidgets('si toglie, non si aggiunge; si ferma dopo cinque minuti senza tasti', (t) async {
    var ora = DateTime(2026);
    var scaduta = 0;
    final d = Diretta(adesso: () => ora)..onScaduta = () => scaduta++;
    addTearDown(d.dispose);
    Future<void> passa(Duration q) {
      ora = ora.add(q);
      return t.pump(q);
    }

    expect(d.tocca(), isFalse);
    d.avvia(['a', 'b', 'c']);
    d.togli('c');
    expect((d.riceve('a'), d.riceve('c')), (true, false));
    await passa(const Duration(minutes: 4));
    expect(d.tocca(), isTrue);
    await passa(const Duration(minutes: 4));
    expect(d.attiva, isTrue);
    await passa(const Duration(minutes: 1));
    expect((d.attiva, scaduta), (false, 1));

    // Risveglio del PC: il timer non è scattato, il primo tasto non si ripete.
    d.avvia(['a', 'b']);
    ora = ora.add(const Duration(hours: 1));
    expect(d.tocca(), isFalse);
    expect((d.attiva, scaduta), (false, 2));
    d.avvia(['a', 'b']);
    d.ferma();
    await passa(const Duration(minutes: 6));
    expect(scaduta, 2);
  });
}
