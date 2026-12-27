// Quando si richiude da solo un pannello non fissato.
// Esecuzione dalla cartella app/: flutter test test/richiusura_test.dart

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/linguette.dart';

void main() {
  testWidgets('tre secondi dopo che il mouse se ne va', (t) async {
    var aperto = true, occupata = false, chiusure = 0;
    late StateSetter rifai;
    final richiusura = Richiusura(
      occupata: () => occupata,
      chiudi: () {
        chiusure++;
        rifai(() => aperto = false);
      },
    );
    addTearDown(richiusura.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Material(
          child: StatefulBuilder(
            builder: (_, set) {
              rifai = set;
              return Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    child: BordoLinguette(
                      sinistra: true,
                      richiusura: richiusura,
                      alto: [(chiave: const Key('linguetta'), testo: 'Prova', aperta: aperto, premi: () {})],
                    ),
                  ),
                  if (aperto)
                    Positioned(
                      left: 100,
                      top: 0,
                      width: 200,
                      height: 200,
                      child: PannelloSopra(
                        richiusura: richiusura,
                        child: const ColoredBox(color: Color(0xff000000)),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
    Future<void> passano(double secondi) async {
      for (var i = 0; i < (secondi * 10).round(); i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    const dentro = Offset(150, 100), fuori = Offset(600, 400);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: dentro);
    await passano(10);
    expect(aperto, isTrue, reason: 'il mouse è sul pannello');

    // Rientrare azzera il conto.
    await mouse.moveTo(fuori);
    await passano(2.5);
    await mouse.moveTo(dentro);
    await passano(1);
    await mouse.moveTo(fuori);
    await passano(2.5);
    expect(aperto, isTrue);

    // Anche la linguetta lo tiene aperto.
    await mouse.moveTo(t.getCenter(find.byKey(const Key('linguetta'))));
    await passano(5);
    expect(aperto, isTrue);

    // Trascinando il bordo il mouse esce, ma il pulsante è ancora giù.
    await mouse.moveTo(dentro);
    await mouse.down(dentro);
    await mouse.moveTo(fuori);
    await passano(5);
    expect(aperto, isTrue);
    await mouse.up();
    await passano(2);

    // Un menu o un campo aperto lo fa aspettare, poi si riparte da tre secondi.
    occupata = true;
    await passano(5);
    expect(aperto, isTrue);
    occupata = false;
    await passano(2.5);
    expect(aperto, isTrue);
    await passano(1);
    expect(aperto, isFalse);

    // Sparito sotto il mouse, il pannello non lascia niente in sospeso.
    rifai(() => aperto = true);
    await passano(0.1);
    await mouse.moveTo(dentro);
    await passano(0.1);
    rifai(() => aperto = false);
    await mouse.moveTo(fuori);
    await passano(5);
    expect(chiusure, 1);
    rifai(() => aperto = true);
    await passano(3.5);
    expect(chiusure, 2);
  });
}
