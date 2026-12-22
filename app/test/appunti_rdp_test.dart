import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/appunti_rdp.dart';

void main() {
  final b = TestWidgetsFlutterBinding.ensureInitialized();

  /// Appunti finti: `numero` cambia a ogni copia come in Windows, 0 imita gli altri sistemi.
  String? testo;
  var numero = 0;
  var letture = 0;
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
    eventi = [];
    b.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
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
