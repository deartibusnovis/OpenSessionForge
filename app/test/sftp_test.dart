import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/sftp.dart';
import 'package:osf_app/src/rust/api/sftp.dart';

EventoCopia evento({
  int copiati = 0,
  int saltati = 0,
  int errori = 0,
  bool annullata = false,
  bool interrotta = false,
}) => EventoCopia(
  file: 0,
  fileTotali: 0,
  byte: 0,
  byteTotali: 0,
  corrente: '',
  finita: true,
  copiati: copiati,
  saltati: saltati,
  errori: List.filled(errori, const ErroreCopia(percorso: 'a', motivo: 'permesso negato')),
  annullata: annullata,
  interrotta: interrotta,
);

void main() {
  test('dimensioni', () {
    expect(dimensioneLeggibile(0), '0 B');
    expect(dimensioneLeggibile(1023), '1023 B');
    expect(dimensioneLeggibile(1536), '1,5 KB');
    expect(dimensioneLeggibile(200 * 1024), '200 KB');
    expect(dimensioneLeggibile(1024 * 1024 - 1), '1,0 MB');
    expect(dimensioneLeggibile(3 << 30), '3,0 GB');
  });

  test('tempo mancante', () {
    expect(tempoMancante(10, 100, const Duration(seconds: 1)), '');
    expect(tempoMancante(0, 100, const Duration(seconds: 9)), '');
    expect(tempoMancante(100, 100, const Duration(seconds: 9)), '');
    expect(tempoMancante(50, 100, const Duration(seconds: 10)), 'circa 10 s');
    expect(tempoMancante(1, 100, const Duration(seconds: 10)), 'circa 17 min');
    expect(tempoMancante(1, 1000, const Duration(seconds: 10)), 'circa 2,8 ore');
  });

  test('esito della copia', () {
    expect(esitoCopia(evento(copiati: 1)), 'Copiato 1 file');
    expect(esitoCopia(evento(copiati: 3, saltati: 2)), 'Copiati 3 file · 2 file già presenti saltati');
    expect(esitoCopia(evento(errori: 1)), 'Nessun file copiato · 1 file non copiato');
    expect(esitoCopia(evento(copiati: 2, annullata: true)), 'Copia annullata · Copiati 2 file');
    expect(esitoCopia(evento(interrotta: true, errori: 1)), startsWith('Connessione caduta'));
  });

  test('esito di un\'eliminazione', () {
    expect(esitoEliminazione(evento(copiati: 1)), 'Eliminato 1 elemento');
    expect(esitoEliminazione(evento(copiati: 3, errori: 2)), 'Eliminati 3 elementi · 2 non eliminati');
    expect(esitoEliminazione(evento(annullata: true)), 'Eliminazione fermata · Nessun elemento eliminato');
  });
}
