import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/blocco.dart';

const s = Duration(seconds: 1);
const m = Duration(minutes: 1);

void main() {
  test('la sospensione del PC conta, l\'orologio spostato indietro no', () {
    var sistema = DateTime(2026);
    var cronometro = Duration.zero;
    final o = Orologio(sistema: () => sistema, cronometro: () => cronometro);
    expect(o.adesso(), Duration.zero);
    sistema = sistema.add(s);
    cronometro += s;
    expect(o.adesso(), s);
    // PC sospeso: il cronometro si ferma, l'orologio no.
    sistema = sistema.add(m * 10);
    expect(o.adesso(), s + m * 10);
    // Ora legale o correzione all'indietro: resta il cronometro.
    sistema = sistema.subtract(m * 60);
    cronometro += s;
    expect(o.adesso(), s * 2 + m * 10);
  });

  test('ogni scheda ha il suo tempo', () {
    final i = Inattivita();
    expect(i.scaduta('a', m, m * 100), isFalse, reason: 'mai vista: conta da adesso');
    i.tocca('b', m * 100 + s * 30);
    expect(i.scaduta('a', m, m * 101), isTrue);
    expect(i.scaduta('b', m, m * 101), isFalse);
    expect(i.scaduta('b', m, m * 101 + s * 30), isTrue);
    i.toccaTutte(m * 200);
    expect(i.scaduta('a', m, m * 200 + s * 59), isFalse);
    i.togli('a');
    expect(i.scaduta('a', m, m * 900), isFalse);
  });

  test('il cronometro in comune parte dall\'ultima attività di una qualsiasi', () {
    final i = Inattivita()
      ..tocca('a', m * 10)
      ..tocca('b', m * 12);
    expect(i.scaduteInsieme(['a', 'b'], m * 5, m * 16), isFalse);
    expect(i.scaduteInsieme(['a', 'b'], m * 5, m * 17), isTrue);
    expect(i.scaduteInsieme(['a'], m * 5, m * 15), isTrue);
    expect(i.scaduteInsieme(['a', 'nuova'], m * 5, m * 17), isFalse, reason: 'mai vista: conta da adesso');
  });
}
