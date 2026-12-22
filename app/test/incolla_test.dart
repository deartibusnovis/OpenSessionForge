import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/incolla.dart';

void main() {
  test('un a capo vale un solo Invio e i controlli spariscono', () {
    expect(testoDaIncollare('uno\r\ndue\ntre\r'), 'uno\rdue\rtre\r');
    expect(testoDaIncollare('a\tb perché 你'), 'a\tb perché 你');
    // Fine dell'incolla protetto nascosta nel testo: senza ESC resta testo innocuo.
    expect(testoDaIncollare('x\x1b[201~\ny\x9b201~\x00\x7f'), 'x[201~\ry201~');
  });
}
