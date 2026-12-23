import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';

void main() {
  Future<void> mostra(WidgetTester t, double altezza) => t.pumpWidget(
    MaterialApp(
      home: FinestraRidimensionabile(
        chiave: 'prova',
        altezza: altezza,
        titolo: const Text('Prova'),
        contenuto: const SizedBox.expand(),
      ),
    ),
  );
  Size dimensione(WidgetTester t) => t.getSize(find.byKey(const Key('finestra-corpo')));

  testWidgets('cresce con il contenuto e non si restringe da sola', (t) async {
    await mostra(t, 260);
    expect(dimensione(t).height, 260);
    await mostra(t, 500);
    expect(dimensione(t).height, 500);
    await mostra(t, 260);
    expect(dimensione(t).height, 500);
  });

  testWidgets('crescendo non esce dallo schermo', (t) async {
    await mostra(t, 260);
    await t.drag(find.byKey(const Key('ridim:basso')), const Offset(0, 100));
    await t.pump();
    await mostra(t, 590);
    final r = t.getRect(find.byKey(const Key('finestra-corpo')));
    expect(r.top, greaterThanOrEqualTo(0));
    expect(r.bottom, lessThanOrEqualTo(600));
    MemoriaFinestre.istanza.ripristina();
  });
}
