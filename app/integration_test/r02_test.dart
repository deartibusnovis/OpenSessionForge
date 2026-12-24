// Prova end-to-end Flutter -> flutter_rust_bridge -> osf-core sul laboratorio sintetico.
// Esecuzione dalla cartella app/: flutter test integration_test -d windows (o linux).

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/tema.dart';

import 'riga_proprieta.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  /// Seleziona un nodo aprendo le cartelle antenate (un clic su una cartella chiusa la apre).
  Future<void> seleziona(WidgetTester t, String percorso) async {
    final parti = percorso.split('/');
    for (var i = 1; i < parti.length; i++) {
      await t.tap(find.byKey(Key('nodo:${parti.sublist(0, i).join('/')}')));
      await t.pumpAndSettle();
    }
    await t.tap(find.byKey(Key('nodo:$percorso')));
    // Sulle sessioni il clic singolo attende lo scadere del doppio clic.
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<String> testoProp(WidgetTester t, String percorso, String prop) async {
    await inVistaProprieta(t, 'origine:$percorso:$prop');
    final valore = t.widget<Text>(find.byKey(Key('valore:$percorso:$prop'))).data!;
    final origine = t.widget<Etichetta>(find.byKey(Key('origine:$percorso:$prop'))).testo;
    return '$prop: $valore | $origine';
  }

  final tmp = Directory.systemTemp.createTempSync('osf-r02-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  testWidgets('R02: import con anteprima, valori risolti e modifica salvata', (t) async {
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    expect(find.textContaining('Nessun archivio'), findsOneWidget);

    // Import: anteprima con conteggi, poi salvataggio dell'archivio.
    await t.tap(find.byKey(const Key('importa')));
    await t.pumpAndSettle();
    expect(find.textContaining('escluse 0'), findsOneWidget);
    expect(File(archivio).existsSync(), isFalse, reason: 'niente scrittura prima della conferma');
    await t.tap(find.byKey(const Key('conferma-import')));
    await t.pumpAndSettle();
    expect(File(archivio).existsSync(), isTrue);

    const b = 'Azienda/Linux/Produzione/host-b';
    const a = 'Azienda/Linux/Produzione/host-a';

    await seleziona(t, b);
    expect(await testoProp(t, b, 'porta'), 'porta: 2222 | locale');
    expect(await testoProp(t, b, 'profilo'), 'profilo: P | da Azienda');
    // Riepilogo sotto l'albero: valori effettivi, tasto destro per copiare.
    String riepilogo(String nome) => t.widget<Text>(find.byKey(Key('riepilogo-valore:$nome'))).data!;
    expect(riepilogo('Nome'), 'host-b');
    expect(riepilogo('Host'), endsWith('.example.invalid'));
    expect(riepilogo('Porta'), '2222');
    expect(riepilogo('Utente'), 'lab-user');
    expect(riepilogo('Accesso'), 'P · Password chiesta a ogni connessione');
    String? copiato;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copiato = (c.arguments as Map)['text'] as String;
      return null;
    });
    await t.tap(find.byKey(const Key('riepilogo:Porta')), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('riepilogo-copia')));
    await t.pumpAndSettle();
    expect(copiato, '2222');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);

    // Su Azienda: porta 2200, con anteprima e conferma.
    await seleziona(t, 'Azienda');
    await inVistaProprieta(t, 'modifica:porta');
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
    expect(await testoProp(t, a, 'porta'), 'porta: 2200 | da Azienda');
    await seleziona(t, b);
    expect(await testoProp(t, b, 'porta'), 'porta: 2222 | locale');

    // Propagazione: di serie solo la cartella; su tutto il ramo B torna a ereditare.
    await seleziona(t, 'Azienda');
    expect(riepilogo('Sessioni'), '5');
    // Dal riepilogo, con un doppio clic, si arriva alla stessa finestra.
    await t.tap(find.byKey(const Key('riepilogo:porta')));
    await t.pump(const Duration(milliseconds: 60));
    await t.tap(find.byKey(const Key('riepilogo:porta')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('campo-valore')), '2201');
    await t.tap(find.byKey(const Key('vai-anteprima')));
    await t.pumpAndSettle();
    expect(find.textContaining('$b: porta'), findsNothing);
    expect(find.text('nessuna ha un valore proprio'), findsWidgets);
    await t.tap(find.byKey(const Key('portata:ramo')));
    await t.pumpAndSettle();
    expect(find.textContaining('$b: porta 2222 → 2201'), findsOneWidget);
    await t.tap(find.byKey(const Key('applica')));
    await t.pumpAndSettle();
    await seleziona(t, b);
    expect(await testoProp(t, b, 'porta'), 'porta: 2201 | da Azienda');

    // Annulla riporta sia la cartella sia il valore proprio di B, anche su disco.
    await t.tap(find.byKey(const Key('annulla-modifica')));
    await t.pumpAndSettle();
    expect(await testoProp(t, b, 'porta'), 'porta: 2222 | locale');
    expect(find.byKey(const Key('annulla-modifica')), findsNothing);
    expect(File(archivio).readAsStringSync(), isNot(contains('2201')));

    // Gateway: non modificabile su una sessione SSH.
    expect(find.byKey(const Key('modifica:gateway')), findsNothing);

    // Suffisso DNS impostato sulla cartella Windows ed ereditato dalle sessioni sotto.
    const w = 'Azienda/Windows';
    await seleziona(t, w);
    await inVistaProprieta(t, 'modifica:suffisso DNS');
    await t.tap(find.byKey(const Key('modifica:suffisso DNS')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('campo-valore')), 'lab.example.invalid');
    await t.tap(find.byKey(const Key('vai-anteprima')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('applica')));
    await t.pumpAndSettle();
    await seleziona(t, '$w/srv-rdp');
    expect(await testoProp(t, '$w/srv-rdp', 'suffisso DNS'), 'suffisso DNS: lab.example.invalid | da $w');

    // Appunti: due versi di partenza per RDP, spenti dalla cartella; non riguardano SSH.
    expect(await testoProp(t, '$w/srv-rdp', 'appunti'), 'appunti: due versi | predefinito');
    await seleziona(t, w);
    await inVistaProprieta(t, 'modifica:appunti');
    await t.tap(find.byKey(const Key('modifica:appunti')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('appunti:spenti')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('applica')));
    await t.pumpAndSettle();
    await seleziona(t, '$w/srv-rdp');
    expect(await testoProp(t, '$w/srv-rdp', 'appunti'), 'appunti: — | da $w');
    expect(File(archivio).readAsStringSync(), contains('"versione": 4'));
    await seleziona(t, '$w/srv-ssh');
    expect(find.byKey(const Key('modifica:appunti')), findsNothing);
  });

  testWidgets('proprietà: le righe senza un valore stanno sotto «Altro»', (t) async {
    final suo = '${(Directory('${tmp.path}/altro')..createSync()).path}${Platform.pathSeparator}archivio.json';
    Future<void> apri() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: suo));
      await t.pumpAndSettle();
    }

    await apri();
    await t.tap(find.byKey(const Key('importa')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('conferma-import')));
    await t.pumpAndSettle();

    const a = 'Azienda/Linux/Produzione/host-a';
    Finder riga(String nome) => find.byKey(Key('prop:$a:$nome'));
    String quante() => t.widget<Text>(find.byKey(const Key('altro-quante'))).data!;
    Future<void> tocca(String chiave) async {
      await inVistaProprieta(t, chiave);
      await t.tap(find.byKey(Key(chiave)));
      await t.pumpAndSettle();
    }

    // Chiuso di serie: il pannello finisce con «Altro», dopo le righe con un valore.
    await seleziona(t, a);
    await t.scrollUntilVisible(
      find.byKey(const Key('altro')),
      80,
      scrollable: find
          .descendant(of: find.byKey(const Key('pannello-proprieta')), matching: find.byType(Scrollable))
          .first,
    );
    await t.pumpAndSettle();
    expect(riga('timeout'), findsOneWidget);
    for (final nome in ['gateway', 'suffisso DNS', 'passi', 'colore']) {
      expect(riga(nome), findsNothing, reason: nome);
    }
    final prima = quante();

    // Una riga che riceve un valore esce subito da «Altro», che resta aperto.
    await tocca('modifica:suffisso DNS');
    await t.enterText(find.byKey(const Key('campo-valore')), 'lab.example.invalid');
    await t.tap(find.byKey(const Key('vai-anteprima')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('applica')));
    await t.pumpAndSettle();
    await inVistaProprieta(t, 'prop:$a:suffisso DNS');
    await inVistaProprieta(t, 'altro');
    expect(
      find.descendant(of: find.byKey(const Key('altro')), matching: find.byIcon(Icons.expand_less)),
      findsOneWidget,
    );
    int numero(String s) => int.parse(s.split(' ').first);
    expect(numero(quante()), numero(prima) - 1);
    await inVistaProprieta(t, 'prop:$a:suffisso DNS');
    expect(t.getTopLeft(riga('suffisso DNS')).dy, lessThan(t.getTopLeft(find.byKey(const Key('altro'))).dy));

    // Aperto o chiuso si ricorda.
    await apri();
    await seleziona(t, a);
    await inVistaProprieta(t, 'altro');
    expect(
      find.descendant(of: find.byKey(const Key('altro')), matching: find.byIcon(Icons.expand_less)),
      findsOneWidget,
    );

    // Tolto il valore, la riga torna sotto; un nuovo clic richiude.
    await t.tap(find.byKey(const Key('altro')));
    await t.pumpAndSettle();
    expect(riga('gateway'), findsNothing);
    expect(File('${File(suo).parent.path}/ui.json').readAsStringSync(), contains('"altroAperto":false'));
  });

  testWidgets('archivio locale: riapertura con la modifica conservata', (t) async {
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    expect(find.textContaining('Nessun archivio'), findsNothing);
    expect(find.byKey(const Key('importa')), findsNothing, reason: 'con un archivio si importa dal menu File');
    const a = 'Azienda/Linux/Produzione/host-a';
    // Le cartelle aperte nella prova precedente restano aperte.
    expect(find.byKey(const Key('nodo:$a')), findsOneWidget);
    // Chiudendo Azienda spariscono i discendenti, e lo stato si salva.
    await t.tap(find.byKey(const Key('espandi:Azienda')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('nodo:$a')), findsNothing);
    expect(find.byKey(const Key('nodo:Azienda')), findsOneWidget);
    await seleziona(t, a);
    expect(await testoProp(t, a, 'porta'), 'porta: 2200 | da Azienda');

    // Il pannello proprieta' segue il clic subito, senza attendere lo scadere del doppio clic.
    await seleziona(t, 'Azienda');
    await t.tap(find.byKey(const Key('nodo:$a')));
    await t.pump(const Duration(milliseconds: 20));
    expect(find.byKey(const Key('valore:$a:porta')), findsOneWidget);
    await t.pump(const Duration(milliseconds: 400));

    // Pannelli richiudibili: nascosto il pannello proprieta', la scelta si ricorda.
    await t.tap(find.byKey(const Key('mostra-proprieta')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('prop:$a:porta')), findsNothing);
    // Anche il riepilogo si nasconde, dal menu.
    for (final v in ['Visualizza', 'Pannelli', 'Dettagli']) {
      await t.tap(find.byKey(Key('menu:$v')));
      await t.pumpAndSettle();
    }
    expect(find.byKey(const Key('riepilogo')), findsNothing);
    expect(File('${File(archivio).parent.path}/ui.json').readAsStringSync(), contains('"riepilogo":false'));
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('fissa-proprieta')), findsNothing);
    await t.tap(find.byKey(const Key('mostra-proprieta')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('fissa-proprieta')), findsOneWidget);
  });
}
