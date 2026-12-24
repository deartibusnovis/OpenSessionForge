// Raggiunge una riga del pannello proprietà, anche se sta sotto «Altro» o oltre il bordo.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> inVistaProprieta(WidgetTester t, String chiave) async {
  final riga = find.byKey(Key(chiave));
  final pannello = find.byKey(const Key('pannello-proprieta'));
  final altro = find.byKey(const Key('altro'));
  t.state<ScrollableState>(find.descendant(of: pannello, matching: find.byType(Scrollable)).first).position.jumpTo(0);
  await t.pump();
  for (var i = 0; i < 60 && riga.evaluate().isEmpty; i++) {
    if (find.descendant(of: altro, matching: find.byIcon(Icons.expand_more)).evaluate().isNotEmpty) {
      await t.ensureVisible(altro);
      await t.pumpAndSettle();
      await t.tap(altro);
    } else {
      await t.drag(pannello, const Offset(0, -60));
    }
    await t.pumpAndSettle();
  }
  await t.ensureVisible(riga);
  await t.pumpAndSettle();
}
