// Date delle versioni della sincronizzazione.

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
}
