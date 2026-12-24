// Ordine delle schede e lampo di quella raggiunta dall'elenco.

import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/aspetto.dart';
import 'package:osf_app/lampo.dart';
import 'package:osf_app/ordina.dart';

void main() {
  test('i nomi si ordinano come li leggerebbe una persona', () {
    final nomi = ['web-10', 'Web-2', 'db (10)', 'db (2)', 'db', 'zeta', '10.0.0.9', '10.0.0.10']..sort(confrontaNomi);
    expect(nomi, ['10.0.0.9', '10.0.0.10', 'db', 'db (2)', 'db (10)', 'Web-2', 'web-10', 'zeta']);
  });

  test('ordine per nome e per uso, con i gruppi vicini', () {
    const gruppi = {'c': 'g', 'a': 'g'};
    const usi = {'a': 1, 'b': 4, 'c': 3, 'd': 2};
    String ordina(CriterioSchede c, {required bool diretto}) => ordinaSchede(
      ['d', 'c', 'b', 'a'],
      c,
      diretto: diretto,
      titolo: (s) => s,
      usata: (s) => usi[s]!,
      affianca: (l) => affiancaGruppi(l, (s) => gruppi[s]),
    ).join();
    expect(ordina(CriterioSchede.alfabetico, diretto: true), 'acbd');
    expect(ordina(CriterioSchede.alfabetico, diretto: false), 'dcab');
    expect(ordina(CriterioSchede.recente, diretto: true), 'bcad');
    expect(ordina(CriterioSchede.recente, diretto: false), 'acdb');
  });

  testWidgets('tre lampi, poi la scheda resta segnata e torna normale', (t) async {
    final lampo = Lampo();
    addTearDown(lampo.dispose);
    final visti = <String>[];
    lampo.addListener(() => visti.add(lampo.value == null ? 'fine' : '${lampo.value!.acceso}'));
    lampo.avvia('a');
    await t.pump(const Duration(seconds: 5));
    expect(visti, ['true', 'false', 'true', 'false', 'true', 'false', 'fine']);

    // Un altro clic riparte sulla scheda nuova; con le animazioni spente resta solo segnata.
    visti.clear();
    lampo.avvia('a');
    lampo.avvia('b', lampeggia: false);
    expect(lampo.value!.chiave, 'b');
    await t.pump(const Duration(seconds: 5));
    expect(visti, ['true', 'false', 'fine']);
  });
}
