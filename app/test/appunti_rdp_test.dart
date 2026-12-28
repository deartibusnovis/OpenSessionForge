import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/appunti_rdp.dart';

void main() {
  final b = TestWidgetsFlutterBinding.ensureInitialized();

  /// Appunti finti: `numero` cambia a ogni copia come in Windows, 0 imita gli altri sistemi.
  String? testo;
  var numero = 0;
  var letture = 0;
  var occupati = 0;
  late List<String> eventi;
  late AppuntiCondivisi a;

  void copia(String? t) {
    testo = t;
    if (numero != 0) numero++;
  }

  void prepara({required bool windows}) {
    testo = null;
    numero = windows ? 1 : 0;
    letture = 0;
    occupati = 0;
    eventi = [];
    b.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (occupati > 0) {
        occupati--;
        throw PlatformException(code: 'Clipboard error', message: 'Unable to open clipboard');
      }
      switch (c.method) {
        case 'Clipboard.hasStrings':
          return {'value': testo != null};
        case 'Clipboard.getData':
          letture++;
          return testo == null ? null : {'text': testo};
        case 'Clipboard.setData':
          copia((c.arguments as Map)['text'] as String);
      }
      return null;
    });
    a = AppuntiCondivisi(
      sequenza: () => numero,
      attiva: (si) => eventi.add(si ? 'attiva' : 'non attiva'),
      offri: () => eventi.add('offerta'),
      rispondi: (t) => eventi.add('risposta: $t'),
    );
  }

  for (final windows in [true, false]) {
    group(windows ? 'appunti numerati' : 'appunti senza numero', () {
      setUp(() => prepara(windows: windows));

      test('si annuncia una volta sola, e solo dalla scheda attiva', () async {
        copia('uno');
        await a.controlla();
        expect(eventi, isEmpty);
        a.attiva(true);
        await pumpEventQueue();
        await a.controlla();
        expect(eventi, ['attiva', 'offerta']);
        if (windows) expect(letture, 0, reason: 'il contenuto si legge solo su richiesta');
        await a.richiesti();
        expect(eventi.last, 'risposta: uno');
      });

      test('se nel frattempo si copia altro il server non lo riceve', () async {
        copia('uno');
        a.attiva(true);
        await pumpEventQueue();
        a.attiva(false);
        copia('password-sintetica');
        await a.richiesti();
        expect(eventi.last, 'risposta: null');
      });

      test('ciò che arriva dal server non gli viene riannunciato', () async {
        a.attiva(true);
        await a.ricevuti('dal server');
        expect(testo, 'dal server');
        await a.controlla();
        expect(eventi, ['attiva']);
        copia('nuovo');
        await a.controlla();
        expect(eventi, ['attiva', 'offerta']);
      });

      test('immagini e file non si annunciano', () async {
        copia(null);
        a.attiva(true);
        await pumpEventQueue();
        expect(eventi, ['attiva']);
      });
    });
  }

  test('un programma che occupa o rilegge gli appunti non fa fallire l\'incolla', () async {
    prepara(windows: true);
    copia('uno');
    occupati = 2;
    a.attiva(true);
    await a.controlla();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(eventi, contains('offerta'));
    occupati = 2;
    numero++;
    await a.richiesti();
    expect(eventi.last, 'risposta: uno');
    // Occupati piu' a lungo dei tentativi: il server riceve un rifiuto e subito un annuncio nuovo.
    occupati = 5;
    await a.richiesti();
    expect(eventi.sublist(eventi.length - 2), ['risposta: null', 'offerta']);
  });

  test('un testo vuoto si rifiuta una volta, senza riannunciarlo', () async {
    // Windows dice che c'e' del testo anche quando e' vuoto, per esempio dopo aver svuotato gli appunti.
    prepara(windows: true);
    copia('');
    a.attiva(true);
    await pumpEventQueue();
    eventi.clear();
    await a.richiesti();
    await a.controlla();
    expect(eventi, ['risposta: null']);
    copia('uno');
    await a.controlla();
    await a.richiesti();
    expect(eventi, ['risposta: null', 'offerta', 'risposta: uno']);
  });

  test('a scheda bloccata il server riceve un rifiuto, dopo lo sblocco un annuncio nuovo', () async {
    prepara(windows: true);
    copia('uno');
    a.attiva(true);
    await a.controlla();
    a.attiva(false);
    letture = 0;
    a.rifiuta();
    expect((eventi.last, letture), ('risposta: null', 0));
    a.attiva(true);
    await a.controlla();
    expect(eventi.last, 'offerta');
  });

  test('lo stesso testo ricopiato torna a valere', () async {
    prepara(windows: true);
    copia('uno');
    a.attiva(true);
    await pumpEventQueue();
    copia('uno');
    await a.controlla();
    expect(eventi, ['attiva', 'offerta', 'offerta']);
  });
}
