import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/alla_x.dart';
import 'package:osf_app/caratteri.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/menu.dart';
import 'package:osf_app/tema.dart';

const _partenza = (
  allaX: AllaX.chiudi,
  latoX: LatoX.sinistra,
  chiudiConUltima: false,
  doppioClic: DoppioClic.chiedi,
  copiaSelezione: true,
  incollaDestro: true,
  tastiComandi: true,
  avvisaVersioni: true,
  bloccoDopo: 0,
  sessioniDopo: 0,
  vaultDopo: 0,
  vaultChiuso: true,
  caratteri: caratteriPredefiniti,
  riquadroMinimo: riquadroMinimoPredefinito,
);

const _schede = ['schede', 'terminale', 'sicurezza', 'caratteri', 'aggiornamenti'];

void main() {
  setUpAll(() async {
    for (final (nome, file) in [(Osf.ui, 'Inter-Regular'), (Osf.mono, 'JetBrainsMono-Regular')]) {
      await (FontLoader(nome)..addFont(rootBundle.load('assets/fonts/$file.ttf'))).load();
    }
  });

  Finder k(String chiave) => find.byKey(Key(chiave));

  /// Apre la finestra; la scelta finale arriva in `esito`.
  Future<List<Opzioni?>> apri(WidgetTester t, {bool vault = true, Size schermo = const Size(1280, 720)}) async {
    final vero = leggiCaratteriDiSistema;
    leggiCaratteriDiSistema = () async => [];
    addTearDown(() => leggiCaratteriDiSistema = vero);
    addTearDown(MemoriaFinestre.istanza.ripristina);
    await t.binding.setSurfaceSize(schermo);
    addTearDown(() => t.binding.setSurfaceSize(null));
    final esito = <Opzioni?>[];
    await t.pumpWidget(
      MaterialApp(
        theme: temaOsf(),
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => esito.add(await chiediOpzioni(c, _partenza, vault: vault)),
            child: const Text('apri'),
          ),
        ),
      ),
    );
    await t.tap(find.text('apri'));
    await t.pumpAndSettle();
    return esito;
  }

  Future<void> vai(WidgetTester t, String scheda) async {
    await t.ensureVisible(k('opzioni:scheda:$scheda'));
    await t.pumpAndSettle();
    await t.tap(k('opzioni:scheda:$scheda'));
    await t.pumpAndSettle();
  }

  testWidgets('più larga che alta, e nessuna scheda ha bisogno di scorrere', (t) async {
    await apri(t);
    final finestra = t.getSize(k('finestra-corpo'));
    expect(finestra.width, greaterThan(finestra.height * 1.5));
    for (final s in _schede) {
      await vai(t, s);
      final corpo = find.descendant(
        of: find.byType(SingleChildScrollView).hitTestable(),
        matching: find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical),
      );
      expect(t.state<ScrollableState>(corpo.first).position.maxScrollExtent, 0, reason: s);
    }
  });

  testWidgets('Salva raccoglie le modifiche fatte in schede diverse', (t) async {
    final esito = await apri(t);
    await t.tap(k('opzione:alla-x'));
    await t.pumpAndSettle();
    // L'orologio solo dove c'è.
    expect(find.text(AllaX.orologio.testo), Platform.isWindows ? findsOneWidget : findsNothing);
    await t.tap(find.text(AllaX.riduci.testo).last);
    await t.pumpAndSettle();
    await t.tap(k('opzione:lato-x'));
    await t.pumpAndSettle();
    await t.tap(find.text(LatoX.destra.testo).last);
    await t.pumpAndSettle();
    await t.tap(k('opzione:chiudi-con-ultima'));
    await vai(t, 'terminale');
    await t.tap(k('opzione:incolla-destro'));
    await t.tap(k('opzione:tasti-comandi'));
    await vai(t, 'sicurezza');
    await t.tap(k('opzione:sessioni-dopo'));
    await t.pumpAndSettle();
    await t.tap(find.text('Dopo 15 minuti').last);
    await t.pumpAndSettle();
    await t.tap(k('opzione:vault-dopo'));
    await t.pumpAndSettle();
    await t.tap(find.text('Dopo 5 minuti').last);
    await t.pumpAndSettle();
    await t.tap(k('opzione:vault-chiuso'));
    await vai(t, 'aggiornamenti');
    await t.tap(k('opzione:avvisa-versioni'));
    // Tornando indietro la scelta fatta prima è ancora lì.
    await vai(t, 'schede');
    expect(t.widget<CheckboxListTile>(k('opzione:chiudi-con-ultima')).value, isTrue);
    await t.tap(k('opzioni:salva'));
    await t.pumpAndSettle();
    expect(esito.single, (
      allaX: AllaX.riduci,
      latoX: LatoX.destra,
      chiudiConUltima: true,
      doppioClic: DoppioClic.chiedi,
      copiaSelezione: true,
      incollaDestro: false,
      tastiComandi: false,
      avvisaVersioni: false,
      bloccoDopo: 0,
      sessioniDopo: 15,
      vaultDopo: 5,
      vaultChiuso: false,
      caratteri: caratteriPredefiniti,
      riquadroMinimo: riquadroMinimoPredefinito,
    ));
  });

  testWidgets('senza vault i tempi non si scelgono e la nota dice cosa fare', (t) async {
    await apri(t, vault: false);
    await vai(t, 'sicurezza');
    for (final c in ['opzione:blocco-dopo', 'opzione:sessioni-dopo', 'opzione:vault-dopo']) {
      expect(t.widget<DropdownButtonFormField<int>>(k(c)).onChanged, isNull);
    }
    expect(t.widget<CheckboxListTile>(k('opzione:vault-chiuso')).onChanged, isNull);
    expect(find.textContaining('crea prima il vault'), findsOneWidget);
  });

  testWidgets('in una finestra stretta i campi vanno uno sotto l\'altro', (t) async {
    await apri(t, schermo: const Size(380, 600));
    await vai(t, 'sicurezza');
    final (app, vault) = (t.getRect(k('opzione:blocco-dopo')), t.getRect(k('opzione:vault-dopo')));
    expect(vault.top, greaterThan(app.bottom));
    await vai(t, 'caratteri');
    expect(t.getRect(k('anteprima:menu')).top, greaterThan(t.getRect(k('carattere:menu')).bottom));
  });
}
