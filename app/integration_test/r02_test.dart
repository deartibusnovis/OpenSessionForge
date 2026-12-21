// Prova end-to-end Flutter -> flutter_rust_bridge -> osf-core sul laboratorio sintetico.
// Esecuzione dalla cartella app/: flutter test integration_test -d windows (o linux).

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  Future<void> seleziona(WidgetTester t, String percorso) async {
    await t.tap(find.byKey(Key('nodo:$percorso')));
    await t.pumpAndSettle();
  }

  String testoProp(WidgetTester t, String percorso, String prop) {
    final tile = t.widget<ListTile>(find.byKey(Key('prop:$percorso:$prop')));
    final titolo = (tile.title as Text).data!;
    final sotto = (tile.subtitle as Text).data!;
    return '$titolo | $sotto';
  }

  testWidgets('R02: import, valori risolti e modifica con anteprima', (t) async {
    await t.pumpWidget(const OsfApp());
    await t.pumpAndSettle();

    const b = 'Azienda/Linux/Produzione/host-b';
    const a = 'Azienda/Linux/Produzione/host-a';

    await seleziona(t, b);
    expect(testoProp(t, b, 'porta'), 'porta: 2222 | locale');
    expect(testoProp(t, b, 'profilo'), 'profilo: P | da Azienda');

    // Su Azienda: porta 2200, con anteprima e conferma.
    await seleziona(t, 'Azienda');
    await t.tap(find.byKey(const Key('modifica:porta')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('campo-valore')), '2200');
    await t.tap(find.byKey(const Key('vai-anteprima')));
    await t.pumpAndSettle();
    expect(find.textContaining('$a: porta 22 → 2200'), findsOneWidget);
    expect(find.textContaining('$b: porta'), findsNothing, reason: 'B ha la porta locale');
    await t.tap(find.byKey(const Key('applica')));
    await t.pumpAndSettle();

    await seleziona(t, a);
    expect(testoProp(t, a, 'porta'), 'porta: 2200 | da Azienda');
    await seleziona(t, b);
    expect(testoProp(t, b, 'porta'), 'porta: 2222 | locale');

    // Gateway: non modificabile su una sessione SSH.
    expect(find.byKey(const Key('modifica:gateway')), findsNothing);
  });
}
