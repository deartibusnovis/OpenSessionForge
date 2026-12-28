// Date che la sincronizzazione mostra.

import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/sincronia.dart';

void main() {
  test('giorno e ora di una versione', () {
    final adesso = DateTime(2027, 3, 28, 0, 30);
    expect(giornoEOra(DateTime(2027, 3, 28, 0, 5), adesso), 'Oggi, 00:05');
    expect(giornoEOra(DateTime(2027, 3, 27, 23, 59), adesso), 'Ieri, 23:59');
    expect(giornoEOra(DateTime(2027, 3, 26, 9), adesso), '26/03, 09:00');
    expect(giornoEOra(DateTime(2026, 12, 26, 22, 5), adesso), '26/12/2026, 22:05');
  });

  test('ultima sincronizzazione', () {
    final adesso = DateTime(2027, 1, 2, 19, 30);
    expect(ultimaSincronizzazione(DateTime(2027, 1, 2, 19, 1), adesso), '19:01');
    expect(ultimaSincronizzazione(DateTime(2027, 1, 1, 19, 1), adesso), 'ieri, 19:01');
    expect(ultimaSincronizzazione(DateTime(2026, 12, 24, 19, 1), adesso), '24/12/2026, 19:01');
  });
}
