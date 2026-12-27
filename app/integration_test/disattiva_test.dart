// Host disattivati, «Apri tutti gli hosts», clic che porta alla scheda, ordine delle schede e sottomenu Gruppo.
// Nessun server: le sessioni sintetiche puntano a host inesistenti, le schede restano aperte.
// Esecuzione dalla cartella app/: flutter test integration_test/disattiva_test.dart -d linux (o windows).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/lampo.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/vista.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  late Directory tmp;
  late String archivio;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('osf-disattiva-');
    archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  const linux = 'Azienda/Linux/Produzione';
  const a = '$linux/host-a';
  const b = '$linux/host-b';
  const windows = 'Azienda/Windows';

  Finder k(String chiave) => find.byKey(Key(chiave));

  Future<void> attendi(WidgetTester t) async {
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> tocca(WidgetTester t, String chiave) async {
    await t.ensureVisible(k(chiave));
    await t.pumpAndSettle();
    await t.tap(k(chiave));
    await attendi(t);
  }

  Future<void> apriMenu(WidgetTester t, String chiave) async {
    await t.ensureVisible(k(chiave));
    await t.pumpAndSettle();
    await t.tap(k(chiave), buttons: kSecondaryMouseButton);
    await attendi(t);
  }

  Future<void> destro(WidgetTester t, String chiave, String voce) async {
    await apriMenu(t, chiave);
    await tocca(t, voce);
  }

  Future<void> doppio(WidgetTester t, String nodo) async {
    // Nessun fotogramma tra i due clic: su una macchina lenta passerebbe il tempo del doppio clic.
    await t.tap(k('nodo:$nodo'));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await t.tap(k('nodo:$nodo'));
    await attendi(t);
  }

  Future<void> finche(WidgetTester t, bool Function() vero) async {
    for (var i = 0; i < 150 && !vero(); i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(vero(), isTrue);
    await t.pumpAndSettle();
  }

  bool possibile(WidgetTester t, String voce) => t.widget<PopupMenuItem<Object>>(k(voce)).enabled;

  Future<void> chiudiMenu(WidgetTester t) async {
    await t.tapAt(const Offset(1270, 890));
    await attendi(t);
  }

  List<String> barra(WidgetTester t) => [
    for (final s in t.widget<BarraSchede>(find.byType(BarraSchede)).schede)
      if (s.vista.key case ValueKey<String>(:final value)) value.replaceFirst('scheda:', ''),
  ];

  /// La scheda evidenziata dal clic nell'elenco.
  String? evidenziata(WidgetTester t) {
    for (final s in t.widgetList<SfondoScheda>(find.byType(SfondoScheda))) {
      if (s.lampo.value?.chiave == s.chiave) return (s.key! as ValueKey<String>).value.replaceFirst('scheda:', '');
    }
    return null;
  }

  int versione() => (jsonDecode(File(archivio).readAsStringSync()) as Map)['versione'] as int;

  Future<void> avvia(WidgetTester t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Archivio.importa(percorso: percorsoLab).salvaLocale(percorso: archivio);
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    for (final p in ['Azienda', 'Azienda/Linux', linux, windows]) {
      await tocca(t, 'nodo:$p');
    }
  }

  testWidgets('un host o una cartella disattivati non si collegano', (t) async {
    await avvia(t);
    await doppio(t, a);
    expect(barra(t), ['host-a']);

    // Un host solo: in grigio, senza pulsante, e nessuna strada lo apre.
    await destro(t, 'nodo:$b', 'menu:disattiva');
    expect(versione(), 12);
    expect(k('disattivato:$b'), findsOneWidget);
    expect(k('disattivato:$a'), findsNothing);
    expect(k('apri:$b'), findsNothing);
    await doppio(t, b);
    expect(barra(t), ['host-a']);
    expect(find.textContaining('host-b è disattivato'), findsOneWidget);
    await apriMenu(t, 'nodo:$b');
    for (final v in ['connetti', 'altre', 'sftp']) {
      expect(possibile(t, 'menu:$v'), isFalse, reason: v);
    }
    await chiudiMenu(t);

    // Tutta la cartella: la scheda aperta resta, ma non si duplica e non si ricollega.
    await destro(t, 'nodo:$linux', 'menu:disattiva');
    expect(k('disattivato:$linux'), findsOneWidget);
    expect(k('disattivato:$a'), findsOneWidget);
    expect(barra(t), ['host-a']);
    await apriMenu(t, 'scheda:host-a');
    expect(k('scheda-menu:riconnetti'), findsNothing);
    for (final v in ['Duplica', 'duplica-nuova', 'sftp']) {
      expect(t.widget<PopupMenuItem<Object>>(k('scheda-menu:$v')).enabled, isFalse, reason: v);
    }
    await chiudiMenu(t);
    await t.tap(find.text('Connetti'));
    await attendi(t);
    expect(find.textContaining('Host disattivato: per collegarti'), findsWidgets);

    // Un'eccezione nella cartella spenta; riaccesa la cartella, tutto torna attivo.
    await destro(t, 'nodo:$b', 'menu:attiva');
    expect(k('disattivato:$b'), findsNothing);
    expect(k('disattivato:$a'), findsOneWidget);
    await destro(t, 'nodo:$linux', 'menu:attiva');
    expect(k('disattivato:$a'), findsNothing);
    await doppio(t, b);
    expect(barra(t), ['host-a', 'host-b']);
  });

  testWidgets('«Apri tutti» salta aperti e disattivati e si ferma', (t) async {
    await avvia(t);
    await doppio(t, a);
    await destro(t, 'nodo:$windows/srv-ssh', 'menu:disattiva');
    await apriMenu(t, 'nodo:Azienda');
    // host-b, Rete/host-a e srv-rdp: host-a è aperto, srv-ssh è spento.
    expect(find.text('Apri tutti gli hosts (3)'), findsOneWidget);
    await t.tap(k('menu:apri-tutti'));
    await finche(t, () => find.textContaining('host aperti').evaluate().isNotEmpty);
    expect(barra(t).toSet(), {'host-a', 'host-b', 'host-a (2)', 'srv-rdp'});
    expect(k('stato-apertura'), findsNothing);
    await apriMenu(t, 'nodo:Azienda');
    expect(possibile(t, 'menu:apri-tutti'), isFalse);
    await chiudiMenu(t);

    for (final s in ['host-a', 'host-b', 'host-a (2)', 'srv-rdp']) {
      await tocca(t, 'chiudi:$s');
    }
    await apriMenu(t, 'nodo:Azienda');
    await t.tap(k('menu:apri-tutti'));
    // Gli host inesistenti falliscono subito: si ferma appena il pulsante compare.
    for (var i = 0; i < 200 && k('ferma-apertura').evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 10));
    }
    t.widget<TextButton>(k('ferma-apertura')).onPressed!();
    await finche(t, () => k('stato-apertura').evaluate().isEmpty);
    await t.pump(const Duration(seconds: 1));
    expect(barra(t).length, lessThan(4));
  });

  testWidgets('il clic su un host porta alle sue schede, una dopo l\'altra', (t) async {
    await avvia(t);
    await doppio(t, a);
    await doppio(t, b);
    await doppio(t, a);
    expect(barra(t), ['host-a', 'host-b', 'host-a (2)']);
    await tocca(t, 'scheda:host-b');
    expect(evidenziata(t), isNull);
    for (final attesa in ['host-a', 'host-a (2)', 'host-a']) {
      await tocca(t, 'nodo:$a');
      expect(evidenziata(t), attesa);
    }
    await tocca(t, 'nodo:$b');
    expect(evidenziata(t), 'host-b');
    // Senza schede il clic seleziona e basta. Su una macchina lenta il lampo di prima puo' essere gia' finito.
    await tocca(t, 'nodo:$windows/srv-ssh');
    expect(evidenziata(t), anyOf('host-b', isNull));
    await t.pump(const Duration(seconds: 3));
    expect(evidenziata(t), isNull);
  });

  testWidgets('ordine e gruppo dal tasto destro sulla scheda', (t) async {
    await avvia(t);
    await doppio(t, b);
    await doppio(t, '$windows/srv-ssh');
    await doppio(t, a);
    expect(barra(t), ['host-b', 'srv-ssh', 'host-a']);

    Future<void> ordina(String criterio) async {
      await destro(t, 'scheda:srv-ssh', 'scheda-menu:ordinamento');
      await tocca(t, 'ordina:$criterio');
    }

    await ordina('alfabetico');
    expect(barra(t), ['host-a', 'host-b', 'srv-ssh']);
    await destro(t, 'scheda:srv-ssh', 'scheda-menu:ordinamento');
    expect(k('verso:alfabetico:diretto'), findsOneWidget);
    await tocca(t, 'ordina:alfabetico');
    expect(barra(t), ['srv-ssh', 'host-b', 'host-a']);
    await tocca(t, 'scheda:host-b');
    await ordina('recente');
    expect(barra(t), ['host-b', 'host-a', 'srv-ssh']);
    await ordina('recente');
    expect(barra(t), ['srv-ssh', 'host-a', 'host-b']);

    // Un gruppo nuovo, poi un'altra scheda nello stesso, poi fuori.
    await destro(t, 'scheda:host-a', 'scheda-menu:gruppo');
    await tocca(t, 'scheda-menu:gruppo:nuovo');
    await t.enterText(k('campo-nome'), 'Prove');
    await t.pump();
    await tocca(t, 'conferma-nome');
    expect(barra(t), ['srv-ssh', 'gruppo:Prove', 'host-a', 'host-b']);
    await destro(t, 'scheda:srv-ssh', 'scheda-menu:gruppo');
    expect(k('scheda-menu:Chiudi il gruppo'), findsNothing);
    await tocca(t, 'scheda-menu:gruppo:nome:Prove');
    expect(barra(t), ['gruppo:Prove', 'srv-ssh', 'host-a', 'host-b']);
    await destro(t, 'scheda:srv-ssh', 'scheda-menu:gruppo');
    expect(k('scheda-menu:blocca-gruppo'), findsOneWidget);
    await tocca(t, 'scheda-menu:gruppo:eredita');
    expect(barra(t), ['srv-ssh', 'gruppo:Prove', 'host-a', 'host-b']);
    await destro(t, 'scheda:host-a', 'scheda-menu:gruppo');
    await tocca(t, 'scheda-menu:Chiudi il gruppo');
    expect(barra(t), ['srv-ssh', 'host-b']);
  });
}
