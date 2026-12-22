import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show AnyhowException;
import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/sessione.dart';

void main() {
  test('DNS: nome corto non risolto', () {
    final t = testoErrore(AnyhowException('Connessione("Host sconosciuto. (os error 11001)")'), host: 'srv-a');
    expect(t, startsWith('Il DNS non trova «srv-a».'));
    expect(t, contains('nome corto'));
  });
  test('DNS: nome completo', () {
    final t = testoErrore(AnyhowException('Connessione("failed to lookup address")'), host: 'srv-a.example.invalid');
    expect(t, contains('Controlla il nome'));
  });
  test('porta chiusa e timeout', () {
    expect(
      testoErrore(AnyhowException('Connessione("refused (os error 10061)")'), host: 'h'),
      contains('porta è chiusa'),
    );
    expect(testoErrore(AnyhowException('Connessione("timeout")'), host: 'h'), contains('Nessuna risposta'));
  });
  test('altri errori: solo senza involucri', () {
    expect(testoErrore(AnyhowException('Autenticazione("rifiutata")')), 'rifiutata');
  });
}
