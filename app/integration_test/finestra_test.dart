// Le finestre di dialogo si ridimensionano trascinando bordi e angoli, con un minimo, e ricordano
// l'ultima dimensione. Esecuzione: flutter test integration_test/finestra_test.dart -d linux (o windows).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  Future<void> apri(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (_) => const FinestraRidimensionabile(
                    chiave: 'prova',
                    titolo: Text('Prova'),
                    larghezza: 400,
                    altezza: 300,
                    larghezzaMin: 320,
                    altezzaMin: 220,
                    contenuto: Text('contenuto'),
                  ),
                ),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('apri'));
    await t.pumpAndSettle();
  }

  Size dim(WidgetTester t) => t.getSize(find.byKey(const Key('finestra-corpo')));

  testWidgets('trascinamento, minimo e dimensione ricordata', (t) async {
    // Un percorso temporaneo per finestre.json, così la dimensione si ricorda tra le aperture.
    final tmp = Directory.systemTemp.createTempSync('osf-finestra-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    MemoriaFinestre.istanza.inizializza('${tmp.path}${Platform.pathSeparator}archivio.json');

    await apri(t);
    final iniziale = dim(t);
    expect(iniziale.width, 400);
    expect(iniziale.height, 300);

    // Trascina l'angolo in basso a destra: la finestra si allarga.
    await t.drag(find.byKey(const Key('ridim:angolo-basso-destra')), const Offset(120, 80));
    await t.pumpAndSettle();
    final grande = dim(t);
    expect(grande.width, greaterThan(iniziale.width + 80));
    expect(grande.height, greaterThan(iniziale.height + 40));

    // Il bordo trascinato segue il mouse e quello opposto resta fermo.
    final prima = t.getRect(find.byKey(const Key('finestra-corpo')));
    await t.timedDrag(find.byKey(const Key('ridim:destra')), const Offset(-60, 0), const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    final dopo = t.getRect(find.byKey(const Key('finestra-corpo')));
    expect(dopo.left, moreOrLessEquals(prima.left, epsilon: 1));
    expect(prima.right - dopo.right, inInclusiveRange(35, 61));

    // Trascina il bordo sinistro oltre il minimo: si ferma al minimo.
    await t.drag(find.byKey(const Key('ridim:sinistra')), const Offset(1000, 0));
    await t.pumpAndSettle();
    expect(dim(t).width, 320);

    // Chiudi e riapri: la dimensione (larghezza grande, minimo in larghezza dopo l'ultimo drag) è ricordata.
    final salvata = dim(t);
    await t.tapAt(const Offset(10, 10)); // fuori dal dialogo: lo chiude (barrierDismissible)
    await t.pumpAndSettle();
    await t.tap(find.text('apri'));
    await t.pumpAndSettle();
    expect(dim(t).width, salvata.width);
    expect(dim(t).height, salvata.height);
  });
}
