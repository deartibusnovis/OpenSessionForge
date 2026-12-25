import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/riquadri.dart';

const area = Size(1005, 805);

/// Rettangoli per scheda, arrotondati al pixel.
Map<String?, List<int>> misure(Disposizione d, [Size a = area]) => {
  for (final MapEntry(key: r, value: m) in d.geometria(a).riquadri.entries)
    r.scheda: [m.left.round(), m.top.round(), m.width.round(), m.height.round()],
};

Disposizione con(List<String> schede) {
  final d = Disposizione()..mostra(schede.first);
  for (final s in schede.skip(1)) {
    d.dividi(d.attivo, Lato.destra, s);
  }
  return d;
}

void main() {
  test('una scheda gia\' visibile non si duplica, le altre vanno nel riquadro attivo', () {
    final d = con(['a', 'b']);
    d.mostra('a');
    expect(d.attivo.scheda, 'a');
    d.mostra('c');
    expect(d.visibili, {'c', 'b'});
    expect(d.riquadri, hasLength(2));
  });

  test('divisione asimmetrica: il divisore si trascina, rispetta il minimo, torna a meta\'', () {
    final d = con(['a', 'b']);
    expect(misure(d), {
      'a': [0, 0, 500, 805],
      'b': [505, 0, 500, 805],
    });
    d.trascina(d.geometria(area).divisori.single, 180);
    expect(misure(d)['a'], [0, 0, 680, 805]);
    expect(misure(d)['b'], [685, 0, 320, 805]);
    d.trascina(d.geometria(area).divisori.single, 5000);
    expect(misure(d)['b']![2], Disposizione.minimo.width);
    d.pareggia(d.geometria(area).divisori.single);
    expect(misure(d)['a']![2], 500);
  });

  test('divisioni annidate: ogni divisore muove solo i suoi vicini', () {
    final d = con(['a', 'b']);
    d.dividi(d.riquadroDi('b')!, Lato.sotto, 'c');
    expect(misure(d)['b'], [505, 0, 500, 400]);
    expect(misure(d)['c'], [505, 405, 500, 400]);
    final g = d.geometria(area).divisori;
    expect(g, hasLength(2));
    d.trascina(g.singleWhere((x) => !x.divisione.inRiga), -100);
    expect(misure(d)['a'], [0, 0, 500, 805]);
    expect(misure(d)['b']![3], 300);
  });

  test('dividere nello stesso verso dimezza solo il riquadro diviso', () {
    final d = con(['a', 'b', 'c']);
    final m = misure(d);
    expect(m['a']![2], greaterThan(m['b']![2]));
    expect(m['b']![2], m['c']![2]);
    d.dividi(d.riquadroDi('a')!, Lato.sinistra, 'z');
    expect(d.riquadri.map((r) => r.scheda), ['z', 'a', 'b', 'c']);
  });

  test('chiudendo una scheda il vicino prende lo spazio; la nascosta non cambia nulla', () {
    final d = con(['a', 'b']);
    d.dividi(d.riquadroDi('b')!, Lato.sotto, 'c');
    d.chiusa('nascosta');
    expect(d.riquadri, hasLength(3));
    d.chiusa('c');
    expect(d.attivo.scheda, 'b');
    expect(misure(d)['b'], [505, 0, 500, 805]);
    d.chiusa('b');
    expect(misure(d), {
      'a': [0, 0, 1005, 805],
    });
    d.chiusa('a');
    expect(d.divisa, isFalse);
    expect(d.attivo.scheda, isNull);
  });

  test('una divisione rimasta con un solo figlio si scioglie nel genitore dello stesso verso', () {
    final d = con(['a', 'b']);
    d.dividi(d.riquadroDi('b')!, Lato.sotto, 'c');
    d.dividi(d.riquadroDi('c')!, Lato.destra, 'e');
    d.chiusa('b');
    expect(d.riquadri.map((r) => r.scheda), ['a', 'c', 'e']);
    final g = d.geometria(area);
    expect(g.divisori.map((x) => x.divisione).toSet(), hasLength(1));
    expect(g.divisori.first.divisione.pesi.reduce((x, y) => x + y), closeTo(1, 1e-9));
  });

  test('trascinamento: bordo divide, centro scambia, riquadro vuoto si riempie', () {
    final d = con(['a', 'b']);
    d.sposta('a', d.riquadroDi('b')!, Lato.sotto);
    expect(misure(d), {
      'b': [0, 0, 1005, 400],
      'a': [0, 405, 1005, 400],
    });
    d.sposta('a', d.riquadroDi('b')!, Lato.centro);
    expect(d.riquadri.map((r) => r.scheda), ['a', 'b']);
    d.sposta('a', d.riquadroDi('a')!, Lato.destra);
    expect(d.riquadri, hasLength(2));
    final vuoto = d.dividi(d.attivo, Lato.destra);
    d.sposta('n', vuoto, Lato.destra);
    expect(d.riquadri, hasLength(3));
    expect(vuoto.scheda, 'n');
    // Spostando una visibile su un vuoto non resta un buco.
    final altro = d.dividi(d.attivo, Lato.destra);
    d.sposta('b', altro, Lato.centro);
    expect(d.riquadri, hasLength(3));
    expect(d.visibili, {'a', 'b', 'n'});
  });

  test('griglia: righe quasi quadrate, ultima riga allargata, attiva sempre presente', () {
    final d = Disposizione()..mostra('5');
    final schede = [for (var i = 1; i <= 5; i++) '$i'];
    d.griglia(schede, area);
    expect(d.riquadri.map((r) => r.scheda), schede);
    expect(d.attivo.scheda, '5');
    expect(misure(d)['1']![2], 332);
    expect(misure(d)['5']![2], 500);
    // Dove non c'e' posto per tutte resta comunque l'attiva.
    d.griglia(schede, const Size(420, 130));
    expect(d.riquadri.map((r) => r.scheda), ['1', '5']);
    d.griglia(schede, const Size(100, 100));
    expect(d.riquadri.single.scheda, '5');
    d.griglia(schede, area);
    d.singolo();
    expect(d.riquadri.single.scheda, '5');
  });

  test('una scheda nascosta torna dov\'era con le stesse misure, in qualunque ordine', () {
    final d = Disposizione()..mostra('a');
    d.griglia(['a', 'b', 'c'], area);
    d.trascina(d.geometria(area).divisori.firstWhere((x) => !x.divisione.inRiga), 137);
    d.trascina(d.geometria(area).divisori.firstWhere((x) => x.divisione.inRiga), -60);
    final prima = misure(d);
    // Gli altri prendono lo spazio.
    d.mostra('c');
    d.nascondi('c');
    expect(misure(d).keys, ['a', 'b']);
    expect(misure(d)['a']![3], area.height);
    expect(d.attivo.scheda, 'b');
    d.mostra('c');
    expect(misure(d), prima);
    expect(d.attivo.scheda, 'c');
    for (final ordine in [
      ['a', 'b', 'c'],
      ['c', 'a', 'b'],
      ['b', 'c', 'a'],
    ]) {
      ordine.forEach(d.nascondi);
      expect((d.visibili.length, d.riquadri.length, d.divisa), (0, 1, false));
      // Nel frattempo si guarda un'altra scheda: al ritorno delle altre lascia il posto.
      d.mostra('altra');
      for (final s in ordine) {
        expect(d.riporta(s), isTrue);
      }
      expect(misure(d), prima, reason: '$ordine');
    }
  });

  test('nascoste: chiusure, divisori e disposizione salvata contano solo cio\' che si vede', () {
    final d = con(['a', 'b', 'c']);
    d.nascondi('b');
    final m = misure(d);
    // Un divisore solo, tra a e c, e la proporzione tra loro resta quando b si chiude.
    final x = d.geometria(area).divisori.single;
    expect((x.indice, x.altro), (0, 2));
    d.trascina(x, 40);
    expect(misure(d)['a']![2], m['a']![2] + 40);
    final spostato = misure(d);
    expect(Disposizione.sessioni(d.toJson((s) => s)), ['a', 'c']);
    expect(misure(Disposizione.daJson(d.toJson((s) => s), (s) => s)!), spostato);
    d.attivo = d.riquadroDi('a')!;
    expect(d.ridimensiona(Lato.destra, area, passo: 10), isTrue);
    d.ridimensiona(Lato.sinistra, area, passo: 10);
    d.chiusa('b');
    expect(misure(d), spostato);
    // Chiuso l'ultimo che si vede, resta un riquadro vuoto finche' l'altra non torna.
    d.nascondi('a');
    d.chiusa('c');
    expect((d.visibili.length, d.attivo.scheda), (0, null));
    d.mostra('a');
    expect(misure(d), {
      'a': [0, 0, 1005, 805],
    });
  });

  test('rifatta la disposizione, una nascosta torna di fianco a quello attivo se ci sta', () {
    final d = con(['a', 'b', 'c']);
    d.nascondi('c');
    d.griglia(['a', 'b'], area);
    d.mostra('a');
    d.mostra('c', area);
    expect(d.visibili, {'a', 'b', 'c'});
    d.nascondi('c');
    d.griglia(['a', 'b'], area);
    d.mostra('c', const Size(405, 125));
    expect(d.visibili, hasLength(2), reason: 'non ci sta: prende il posto di quello attivo');
    // Riquadro singolo e' la vista a schede: i posti si dimenticano.
    d.mostra(d.visibili.contains('a') ? 'a' : 'b');
    d.griglia(['a', 'b'], area);
    d.nascondi('b');
    d.singolo();
    d.mostra('b', area);
    expect(d.riquadri.single.scheda, 'b');
    // Trascinata altrove, sta dove l'utente la mette.
    d.mostra('a');
    d.griglia(['a', 'b'], area);
    d.nascondi('b');
    d.sposta('b', d.riquadroDi('a')!, Lato.sotto);
    expect(misure(d)['b'], [0, 405, 1005, 400]);
    expect(d.riquadri, hasLength(2));
  });

  test('da tastiera: riquadro accanto e divisore', () {
    final d = con(['a', 'b']);
    d.dividi(d.riquadroDi('b')!, Lato.sotto, 'c');
    expect(d.accanto(Lato.destra, area), isNull);
    expect(d.accanto(Lato.sopra, area)?.scheda, 'b');
    expect(d.accanto(Lato.sinistra, area)?.scheda, 'a');
    expect(d.ridimensiona(Lato.sinistra, area, passo: 50), isTrue);
    expect(misure(d)['a']![2], 450);
    expect(d.ridimensiona(Lato.sotto, area, passo: 50), isTrue);
    expect(misure(d)['b']![3], 450);
    d.singolo();
    expect(d.ridimensiona(Lato.sotto, area), isFalse);
  });

  test('bersaglio del trascinamento: bordi e centro; troppo piccolo per dividere vale il centro', () {
    final d = con(['a', 'b']);
    expect(d.bersaglio(const Offset(20, 400), area)!.lato, Lato.sinistra);
    expect(d.bersaglio(const Offset(250, 790), area)!.lato, Lato.sotto);
    final c = d.bersaglio(const Offset(750, 400), area)!;
    expect((c.riquadro.scheda, c.lato), ('b', Lato.centro));
    expect(d.bersaglio(const Offset(2000, 0), area), isNull);
    expect(d.bersaglio(const Offset(5, 50), const Size(500, 100))!.lato, Lato.centro);
  });

  test('salvataggio e riapertura: proporzioni conservate, sessioni sparite omesse', () {
    final d = con(['a', 'b']);
    d.dividi(d.riquadroDi('b')!, Lato.sotto, 'c');
    d.trascina(d.geometria(area).divisori.firstWhere((x) => x.divisione.inRiga), 180);
    final j = jsonDecode(jsonEncode(d.toJson((s) => 'Azienda/$s'))) as Map<String, dynamic>;
    expect(Disposizione.sessioni(j), ['Azienda/a', 'Azienda/b', 'Azienda/c']);
    final r = Disposizione.daJson(j, (s) => s.split('/').last)!;
    expect(misure(r), misure(d));
    final rinominata = Disposizione.rinomina(j, (p) => p == 'Azienda/b' ? 'Azienda/z' : p)!;
    expect(Disposizione.sessioni(rinominata), ['Azienda/a', 'Azienda/z', 'Azienda/c']);
    expect(rinominata['pesi'], j['pesi']);
    expect(Disposizione.rinomina({'figli': 3, 'sessione': 4}, (p) => p), isNull);
    final senza = Disposizione.daJson(j, (s) => s.endsWith('b') ? null : s)!;
    expect(senza.riquadri.map((x) => x.scheda), ['Azienda/a', 'Azienda/c']);
    expect(Disposizione.daJson(j, (_) => null), isNull);
    expect(
      () => Disposizione.daJson({
        'inRiga': true,
        'pesi': [1],
        'figli': [<String, dynamic>{}, <String, dynamic>{}],
      }, (s) => s),
      throwsFormatException,
    );
  });

  test('riordino nella barra, anche tra le righe', () {
    final schede = [
      const Rect.fromLTWH(0, 0, 100, 34),
      const Rect.fromLTWH(100, 0, 100, 34),
      const Rect.fromLTWH(0, 34, 100, 34),
      const Rect.fromLTWH(100, 34, 100, 34),
    ];
    expect(postoNellaBarra(const Offset(10, 10), schede), 0);
    expect(postoNellaBarra(const Offset(60, 10), schede), 1);
    expect(postoNellaBarra(const Offset(400, 10), schede), 2);
    expect(postoNellaBarra(const Offset(10, 50), schede), 2);
    expect(postoNellaBarra(const Offset(400, 50), schede), 4);
    expect(postoNellaBarra(const Offset(400, 90), schede), 4);
    expect(postoNellaBarra(Offset.zero, const []), 0);
  });
}
