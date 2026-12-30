// Quando un agente AI può scrivere e quando il suo comando è finito.
// Esecuzione: flutter test test/mcp_invio_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/mcp_invio.dart';
import 'package:xterm/xterm.dart';

void main() {
  late Terminal t;
  late TerminalController c;
  late InvioAgente a;
  late List<String> mandati;

  setUp(() {
    t = Terminal(maxLines: 200)..resize(40, 10);
    c = TerminalController();
    a = InvioAgente(t, controller: c);
    mandati = [];
  });

  void arriva(String s) {
    t.write(s);
    a.ricevuto(s);
  }

  void dopo(int ms, String s) => Future<void>.delayed(Duration(milliseconds: ms), () => arriva(s));

  Future<bool> comando(String testo, {int ms = 3000}) =>
      a.comando('$testo\r', mandati.add, Duration(milliseconds: ms), () => true);

  group('fine di un comando', () {
    test('il prompt torna, anche se contiene l\'ora', () async {
      arriva('-09:31:19-[lab@host] ;> ');
      dopo(50, 'uptime\r\n');
      dopo(300, 'su da 3 giorni\r\n-09:31:22-[lab@host] ;> ');
      final inizio = DateTime.now();
      expect(await comando('uptime'), isTrue);
      expect(DateTime.now().difference(inizio).inMilliseconds, inInclusiveRange(300, 1500));
      expect(mandati, ['uptime\r']);
      final r = c.highlights.single.range!;
      expect(t.buffer.getText(BufferRangeLine(r.begin, r.end)), 'uptime');
    });

    test('il prompt cambia dopo cd', () async {
      arriva('lab@host:~\$ ');
      dopo(50, 'cd /tmp\r\nlab@host:/tmp\$ ');
      expect(await comando('cd /tmp'), isTrue);
    });

    test('la sola eco non basta, e un comando lungo resta in corso', () async {
      arriva('\$ ');
      expect(await comando('sleep 9', ms: 500), isFalse);
      dopo(10, 'sleep 9\r\n');
      dopo(500, '\$ ');
      expect(await a.attendi(const Duration(seconds: 3), () => true), isTrue);
    });

    test('una barra di avanzamento non è il prompt di root', () async {
      arriva('host:~# ');
      dopo(20, 'scarica\r\n####');
      expect(await comando('scarica', ms: 1500), isFalse);
    });

    test('una richiesta di password non fa aspettare', () async {
      arriva('\$ ');
      dopo(20, 'sudo x\r\n[sudo] password for lab-user: ');
      final inizio = DateTime.now();
      expect(await comando('sudo x', ms: 5000), isFalse);
      expect(DateTime.now().difference(inizio).inMilliseconds, lessThan(1500));
      expect(a.chiedeSegreto, isTrue);
    });

    test('aspetta un testo', () async {
      arriva('\$ ');
      dopo(200, 'pronto\r\n');
      expect(
        await a.attendi(const Duration(seconds: 2), () => true, compare: () => t.buffer.getText().contains('pronto')),
        isTrue,
      );
      expect(await a.attendi(const Duration(milliseconds: 300), () => true, compare: () => false), isFalse);
    });

    test('se la finestra sparisce si smette subito', () async {
      arriva('\$ ');
      expect(await a.comando('x\r', mandati.add, const Duration(seconds: 30), () => false), isFalse);
    });
  });

  group('riga a metà', () {
    test('chi scrive la occupa finché non invia o annulla', () {
      expect(a.riga, RigaAperta.nessuno);
      a.scritto('rm -rf x', agente: false);
      expect(a.riga, RigaAperta.utente);
      a.scritto('\x1b[A', agente: true);
      expect(a.riga, RigaAperta.utente);
      a.scritto('\r', agente: false);
      expect(a.riga, RigaAperta.nessuno);
      a.scritto('\x1b[A', agente: true);
      expect(a.riga, RigaAperta.agente);
      a.scritto('\x03', agente: true);
      expect(a.riga, RigaAperta.nessuno);
    });

    test('focus e mouse non sono testo', () {
      a.scritto('\x1b[I\x1b[O\x1b[<0;3;4M\x1b[<0;3;4m', agente: false);
      expect(a.riga, RigaAperta.nessuno);
    });

    test('un incolla resta sulla riga', () {
      a.scritto('\x1b[200~ls\rpwd\x1b[201~', agente: false);
      expect(a.riga, RigaAperta.utente);
    });

    test('cancellato tutto, la riga è libera', () async {
      arriva('\$ ');
      a.scritto('l', agente: false);
      arriva('l');
      a.scritto('\x7f', agente: false);
      expect(a.riga, RigaAperta.utente);
      arriva('\b \b');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(a.riga, RigaAperta.nessuno);
    });
  });

  test('un tasto letto da un programma non occupa il prompt dopo', () async {
    arriva('\$ altro\r\nPremi un tasto ');
    a.scritto('q', agente: false);
    arriva('\r\n\$ ');
    expect(a.riga, RigaAperta.utente);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(a.riga, RigaAperta.nessuno);
    // Dopo Tab la shell ripete ciò che si è scritto.
    a.scritto('echo \$\t', agente: false);
    arriva('echo \$\r\nx y\r\n\$ echo \$');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(a.riga, RigaAperta.utente);
  });

  test('richieste di segreti', () {
    for (final s in ['Password: ', 'Enter passphrase for key \'/x/y\': ', 'Verification code (OTP): ', 'PIN: ']) {
      t.write('\r\n$s');
      expect(a.chiedeSegreto, isTrue, reason: s);
    }
    for (final s in ['\$ ', 'passwd: tutto bene', 'Continue? [y/N] ', 'spin: x']) {
      t.write('\r\n$s');
      expect(a.chiedeSegreto, isFalse, reason: s);
    }
  });

  test('le frecce seguono la modalità del programma', () async {
    t.write('\x1b[?1h');
    await a.tasti('\x1b[A\x1b[5~', mandati.add, () => true);
    expect(mandati, ['\x1bOA\x1b[5~']);
  });

  group('schermo pulito', () {
    Iterable<BufferRange> visibili() => c.highlights.map((h) => h.range).nonNulls;

    for (final pulisci in ['\x1b[H\x1b[2J\x1b[3J', '\x1b[H\x1b[J', '\x1b[2J\x1b[H', '\x1b[10;40H\x1b[1J\x1b[H']) {
      test('l\'evidenza se ne va con il testo: ${pulisci.replaceAll('\x1b', 'ESC')}', () async {
        arriva('\$ ');
        dopo(10, 'echo uno due tre quattro cinque sei sette otto\r\nx\r\n\$ ');
        await comando('echo uno due tre quattro cinque sei sette otto');
        expect(visibili(), hasLength(1));
        // Nemmeno il comando che pulisce lascia un segno.
        dopo(10, 'clear\r\n$pulisci\$ ');
        await comando('clear');
        expect(visibili(), isEmpty);
        dopo(10, 'ls\r\nbin\r\n\$ ');
        await comando('ls');
        expect(t.buffer.getText(visibili().single), 'ls');
      });
    }

    test('la shell che ridisegna la riga non toglie l\'evidenza', () async {
      arriva('\$ ');
      dopo(10, '\x1b[J\x1b[Kls\x1b[K\r\nbin\r\n\$ ');
      await comando('ls');
      expect(t.buffer.getText(visibili().single), 'ls');
    });
  });

  testWidgets('i programmi a tutto schermo non mostrano l\'evidenza', (tester) async {
    t.write('\$ ls\r\n');
    c.highlight(p1: t.buffer.createAnchor(2, 0), p2: t.buffer.createAnchor(4, 0), color: a.colore);
    await tester.pumpWidget(MaterialApp(home: TerminalView(t, controller: c)));
    // Il primo rettangolo è il cursore.
    final conEvidenza = paints
      ..rect()
      ..rect(color: a.colore);
    final schermo = tester.state<TerminalViewState>(find.byType(TerminalView)).renderTerminal;
    expect(schermo, conEvidenza);
    t.write('\x1b[?1049h');
    await tester.pump();
    expect(schermo, isNot(conEvidenza));
    t.write('\x1b[?1049l');
    await tester.pump();
    expect(schermo, conEvidenza);
  });

  test('restano evidenziati solo gli ultimi comandi', () async {
    t.write('\$ ');
    a.chiudi();
    dopo(10, 'a\r\n\$ ');
    await comando('a');
    expect(c.highlights, hasLength(1));
    a.chiudi();
    expect(c.highlights, isEmpty);
  });
}
