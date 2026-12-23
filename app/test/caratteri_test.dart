// Caratteri scelti in Opzioni: lettura di ui.json, elenco di quelli installati e sezione in Opzioni.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/caratteri.dart';
import 'package:osf_app/tema.dart';

void main() {
  tearDown(() => caratteri.value = caratteriPredefiniti);

  test('andata e ritorno da ui.json', () {
    const c = (
      menu: (famiglia: 'Segoe UI', dimensione: 12.0),
      elenco: (famiglia: 'Arial', dimensione: 15.5),
      terminale: (famiglia: 'Consolas', dimensione: 14.0),
    );
    expect(caratteriDaJson(jsonDecode(jsonEncode(caratteriInJson(c)))), c);
  });

  test('valori mancanti o rovinati tornano a quelli predefiniti, gli altri restano', () {
    expect(caratteriDaJson(null), caratteriPredefiniti);
    expect(caratteriDaJson('x'), caratteriPredefiniti);
    final c = caratteriDaJson({
      'menu': {'famiglia': 3, 'dimensione': 500},
      'elenco': {'famiglia': 'Arial'},
      'terminale': [],
    });
    expect(c.menu, (famiglia: Osf.ui, dimensione: 20.0));
    expect(c.elenco, (famiglia: 'Arial', dimensione: 13.0));
    expect(c.terminale, caratteriPredefiniti.terminale);
  });

  test('le righe sono compatte e crescono con il carattere', () {
    expect((altezzaVoceMenu(), altezzaRigaElenco()), (26.0, 22.0));
    caratteri.value = (
      menu: (famiglia: Osf.ui, dimensione: 20),
      elenco: (famiglia: Osf.ui, dimensione: 20),
      terminale: caratteriPredefiniti.terminale,
    );
    expect((altezzaVoceMenu(), altezzaRigaElenco()), (40.0, 34.0));
  });

  test('se il sistema non risponde restano i due caratteri inclusi', () async {
    final vero = leggiCaratteriDiSistema;
    addTearDown(() => leggiCaratteriDiSistema = vero);
    leggiCaratteriDiSistema = () async => throw StateError('no');
    expect([for (final c in await caratteriInstallati()) c.nome], [Osf.ui, Osf.mono]);
  });

  testWidgets('per i terminali solo caratteri a larghezza fissa, Ripristina torna a quelli di partenza', (t) async {
    final vero = leggiCaratteriDiSistema;
    addTearDown(() => leggiCaratteriDiSistema = vero);
    leggiCaratteriDiSistema = () async => [(nome: 'Arial', fisso: false), (nome: 'Consolas', fisso: true)];
    var scelta = caratteriPredefiniti;
    await t.pumpWidget(
      MaterialApp(
        theme: temaOsf(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, aggiorna) => SceltaCaratteri(valore: scelta, onCambia: (c) => aggiorna(() => scelta = c)),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    List<String> nomi(String chiave) => [
      for (final v in t.widget<DropdownMenu<String>>(find.byKey(Key('carattere:$chiave'))).dropdownMenuEntries) v.label,
    ];
    expect(nomi('menu'), ['Arial', 'Consolas', Osf.ui, Osf.mono]);
    expect(nomi('terminale'), ['Consolas', Osf.mono]);

    await t.tap(find.byKey(const Key('carattere:terminale')));
    await t.pumpAndSettle();
    await t.tap(find.text('Consolas').hitTestable().last);
    await t.pumpAndSettle();
    expect(scelta.terminale, (famiglia: 'Consolas', dimensione: 13.5));

    await t.tap(find.byKey(const ValueKey('dimensione:menu:13.0')));
    await t.pumpAndSettle();
    await t.tap(find.text('14').last);
    await t.pumpAndSettle();
    expect(scelta.menu, (famiglia: Osf.ui, dimensione: 14.0));

    await t.tap(find.byKey(const Key('caratteri:ripristina')));
    await t.pumpAndSettle();
    expect(scelta, caratteriPredefiniti);
    expect(find.byKey(const ValueKey('dimensione:menu:13.0')), findsOneWidget);
    expect(find.widgetWithText(DropdownMenu<String>, 'Consolas'), findsNothing);
  });
}
