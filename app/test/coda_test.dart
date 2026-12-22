import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/coda.dart';

void main() {
  test('una scrittura parte solo quando la precedente è finita, anche se fallisce', () async {
    final partite = <String>[];
    final attese = {
      for (final d in ['comando', 'invio', 'dopo']) d: Completer<void>(),
    };
    final coda = CodaScritture<String>((d) {
      partite.add(d);
      return attese[d]!.future;
    });
    attese.keys.forEach(coda.aggiungi);
    await pumpEventQueue();
    expect(partite, ['comando']);
    attese['comando']!.complete();
    await pumpEventQueue();
    expect(partite, ['comando', 'invio']);
    attese['invio']!.completeError(StateError('canale chiuso'));
    await pumpEventQueue();
    expect(partite, ['comando', 'invio', 'dopo']);
  });
}
