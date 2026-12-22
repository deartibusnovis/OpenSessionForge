// Raggruppamento delle schede nella barra (R13). Esecuzione dalla cartella app/: flutter test test/aspetto_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/aspetto.dart';

void main() {
  /// Le schede sono scritte `nome:gruppo`; senza i due punti non hanno gruppo.
  String? gruppo(String s) => s.contains(':') ? s.split(':').last : null;
  List<String> affianca(List<String> s) => affiancaGruppi(s, gruppo);

  test('le schede di un gruppo stanno vicine, dove si trova la prima', () {
    expect(affianca(['a', 'b:X', 'c', 'd:X', 'e:Y', 'f:X']), ['a', 'b:X', 'd:X', 'f:X', 'c', 'e:Y']);
  });

  test('senza gruppi, o gia\' vicine, l\'ordine non cambia', () {
    for (final s in [
      <String>[],
      ['a', 'c', 'b'],
      ['a:X', 'b:X', 'c', 'd:Y'],
    ]) {
      expect(affianca(s), s);
    }
  });

  test('due schede uguali senza gruppo restano entrambe', () {
    expect(affianca(['a', 'b:X', 'a', 'c:X']), ['a', 'b:X', 'c:X', 'a']);
  });
}
