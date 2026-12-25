import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/righe.dart';

void main() {
  late List<String> inviate;
  late int finiti;
  late bool subito;
  late InvioRighe invio;
  setUp(() {
    inviate = [];
    finiti = 0;
    subito = false;
    invio = InvioRighe(scrivi: inviate.add, subito: () => subito, finito: () => finiti++);
  });

  const prompt = '\x1b[?2004l\r\nciao\r\n\x1b]0;lab\x07\x1b[1mlab-user\$\x1b[0m ';

  testWidgets('la riga dopo aspetta il prompt, a pezzi e in ritardo', (t) async {
    invio.aggiungi('uno\rdue\rtre\r');
    expect(inviate, ['uno\r']);
    // L'eco della riga, l'a capo e le sequenze che non si vedono non sono un prompt.
    invio.uscita('uno');
    await t.pump(const Duration(milliseconds: 500));
    invio.uscita('\r\n\x1b[?2004h');
    await t.pump(const Duration(milliseconds: 1000));
    expect(inviate, ['uno\r']);
    invio.uscita('n: ');
    await t.pump(InvioRighe.quiete);
    expect(inviate, ['uno\r', 'due\r']);
    expect(finiti, 0);
    invio.uscita(prompt);
    await t.pump(InvioRighe.quiete);
    expect(inviate, ['uno\r', 'due\r', 'tre\r']);
    expect((finiti, invio.attivo), (1, false));
  });

  testWidgets('senza prompt prosegue: la prima volta con calma, poi svelto', (t) async {
    invio.aggiungi('cat > f\ra\rb\rc');
    await t.pump(InvioRighe.attesa);
    expect(inviate.length, 2);
    invio.uscita('a\r\n');
    await t.pump(InvioRighe.attesaBreve);
    await t.pump(InvioRighe.attesaBreve);
    expect(inviate.last, 'c', reason: 'senza Invio alla fine');
  });

  testWidgets('un comando che scrive di continuo non blocca il resto', (t) async {
    invio.aggiungi('uno\rdue');
    for (var i = 0; i < 49; i++) {
      invio.uscita('riga\r\n');
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(inviate.length, 1);
    await t.pump(const Duration(milliseconds: 100));
    expect(inviate.length, 2);
  });

  testWidgets('una riga sola e i programmi a schermo intero non aspettano', (t) async {
    invio.aggiungi('uptime\r');
    expect((inviate.length, finiti), (1, 1));
    subito = true;
    invio.aggiungi('a\rb\r');
    expect((inviate.length, finiti), (3, 2));
  });

  testWidgets('un secondo comando si mette in fondo; fermato, il resto non parte', (t) async {
    invio
      ..aggiungi('uno\rdue\r')
      ..aggiungi('tre\r');
    invio.uscita(prompt);
    await t.pump(InvioRighe.quiete);
    invio.ferma();
    await t.pump(const Duration(seconds: 10));
    expect(inviate, ['uno\r', 'due\r']);
    expect((finiti, invio.attivo), (0, false));
  });
}
