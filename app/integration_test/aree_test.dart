// Aree di lavoro (R13): selettore, schede nascoste ma vive, cartelle collegate, disposizioni ricordate.
// Nessun server: le sessioni sintetiche puntano a host inesistenti, le schede restano aperte.
// Esecuzione dalla cartella app/: flutter test integration_test/aree_test.dart -d linux (o windows).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-aree-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  final ui = File('${tmp.path}${Platform.pathSeparator}ui.json');
  tearDownAll(() => tmp.deleteSync(recursive: true));

  const linux = 'Azienda/Linux/Produzione';
  const windows = 'Azienda/Windows';

  Future<void> attendi(WidgetTester t) async {
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> tocca(WidgetTester t, String chiave) async {
    final f = find.byKey(Key(chiave));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await attendi(t);
  }

  Future<void> menu(WidgetTester t, List<String> voci) async {
    for (final v in voci) {
      await tocca(t, 'menu:$v');
    }
  }

  Future<void> destro(WidgetTester t, String chiave, String voce) async {
    await t.tap(find.byKey(Key(chiave)), buttons: kSecondaryMouseButton);
    await attendi(t);
    await tocca(t, voce);
  }

  Future<void> scrivi(WidgetTester t, String nome) async {
    await t.enterText(find.byKey(const Key('campo-nome')), nome);
    await t.pump();
    await tocca(t, 'conferma-nome');
  }

  Future<void> apri(WidgetTester t, String percorso) async {
    // Dal menu: il clic singolo su un host gia' aperto porta alla sua scheda, anche in un'altra area.
    await destro(t, 'nodo:$percorso', 'menu:connetti');
  }

  /// Collega una cartella o una sessione a un'area dal sottomenu del tasto destro.
  Future<void> collega(WidgetTester t, String percorso, String riga, {String? nome}) async {
    await destro(t, 'nodo:$percorso', 'menu:area');
    await tocca(t, 'area-albero:$riga');
    if (nome != null) await scrivi(t, nome);
    await tocca(t, 'applica');
  }

  List<String> conPrefisso(WidgetTester t, String prefisso) => [
    for (final w in t.widgetList(find.byWidgetPredicate((w) => '${w.key}'.startsWith("[<'$prefisso:"))))
      '${w.key}'.split("'")[1].substring(prefisso.length + 1),
  ];
  List<String> schede(WidgetTester t) => conPrefisso(t, 'scheda');
  List<String> aree(WidgetTester t) => conPrefisso(t, 'area');

  /// Titoli delle sessioni che si vedono in un riquadro.
  Set<String> visibili(WidgetTester t) => conPrefisso(t, 'intero').toSet();

  Set<State> pagine(WidgetTester t) =>
      t.stateList<State<PaginaTerminale>>(find.byType(PaginaTerminale, skipOffstage: false)).toSet();

  Map<String, dynamic> salvato() => jsonDecode(ui.readAsStringSync()) as Map<String, dynamic>;

  testWidgets('aree di lavoro: schede, cartelle collegate e disposizioni', (t) async {
    // Misura fissa: sui runner Windows la finestra e' troppo stretta per la griglia (vedi gruppi_test).
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);

    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await menu(t, ['File', 'Importa', 'importa-sessioni']);
    await tocca(t, 'conferma-import');
    for (final n in ['Azienda', 'Azienda/Linux', linux, windows]) {
      await t.tap(find.byKey(Key('nodo:$n')));
      await attendi(t);
    }

    // Senza aree il selettore non c'e'.
    await apri(t, '$linux/host-a');
    await apri(t, '$linux/host-b');
    expect(aree(t), isEmpty);
    await menu(t, ['Visualizza', 'Disposizione', 'Griglia']);
    expect(visibili(t), {'host-a', 'host-b'});
    final aperte = pagine(t);

    // Un'area nuova parte vuota; le sessioni dell'altra restano vive ma senza tastiera.
    await menu(t, ['Visualizza', 'aree', 'nuova-area']);
    await scrivi(t, 'Casa');
    expect(aree(t), ['Principale', 'Casa']);
    expect(schede(t), isEmpty);
    expect(visibili(t), isEmpty);
    expect(find.byKey(const Key('togli-vuoto')), findsNothing);
    expect(pagine(t), aperte);
    for (final p in aperte) {
      expect(FocusScope.of(p.context).hasFocus, isFalse, reason: 'i tasti non devono finire in una sessione nascosta');
    }

    // Una cartella collegata a un'area: le sue sessioni si aprono li', le altre dove ci si trova.
    await apri(t, '$linux/host-a');
    expect(schede(t), ['host-a (2)']);
    await collega(t, windows, 'nuova', nome: 'Lavoro');
    expect(aree(t), ['Principale', 'Casa', 'Lavoro']);
    expect((jsonDecode(File(archivio).readAsStringSync()) as Map)['versione'], 6);
    await apri(t, '$windows/srv-ssh');
    expect(schede(t), ['srv-ssh']);
    expect(salvato()['areaAttiva'], 'Lavoro');

    // Ogni area ritrova i suoi riquadri.
    await tocca(t, 'area:Principale');
    expect(schede(t), ['host-a', 'host-b']);
    expect(visibili(t), {'host-a', 'host-b'});
    await tocca(t, 'area:Casa');
    expect(visibili(t), {'host-a (2)'});

    // Spostare una scheda, dal menu e trascinandola, non tocca la sua sessione.
    final tutte = pagine(t);
    await tocca(t, 'area:Principale');
    await destro(t, 'scheda:host-b', 'scheda-menu:area');
    // Il sottomenu dice dove sta la scheda e dove puo' andare.
    expect(find.text('Sposta in un\'altra area...'), findsNothing);
    for (final (chiave, qui) in [('Principale', true), ('Casa', false), ('Lavoro', false)]) {
      final riga = find.byKey(Key('scheda-menu:area:nome:$chiave'));
      expect(find.descendant(of: riga, matching: find.byIcon(Icons.check)), qui ? findsOneWidget : findsNothing);
    }
    await tocca(t, 'scheda-menu:area:nome:Casa');
    expect(schede(t), ['host-a']);
    final g = await t.startGesture(
      t.getCenter(find.byKey(const Key('trascina:host-a'))),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(12, 0));
    await t.pump();
    await g.moveTo(t.getCenter(find.byKey(const Key('area:Casa'))));
    await t.pump();
    await g.up();
    await attendi(t);
    expect(schede(t), isEmpty);
    await tocca(t, 'area:Casa');
    expect(schede(t), ['host-a (2)', 'host-b', 'host-a']);
    expect(pagine(t), tutte);

    // «Invia a» si ferma all'area che si vede; qui nessuna e' collegata, quindi nessuna riceve.
    await menu(t, ['Schede', 'invia']);
    await tocca(t, 'invia:tutte');
    expect(find.text('Nessuna sessione riceve'), findsOneWidget);
    final escluse = t.widget<Text>(find.byKey(const Key('invia:escluse'))).data!;
    expect(escluse, startsWith('Escluse 3: '));
    for (final nome in schede(t)) {
      expect(escluse, contains('$nome (non collegata)'));
    }
    // L'area è un pulsante con il suo nome; gruppo e colore ci sono solo se qualche scheda ne ha.
    String pulsante(String nome) => (t.widget<ChoiceChip>(find.byKey(Key('invia:$nome'))).label as Text).data!;
    expect(pulsante('tutte'), 'Area Casa');
    expect(find.byKey(const Key('invia:gruppo')), findsNothing);
    expect(find.byKey(const Key('invia:colore')), findsNothing);
    // Il primo segue la scheda che si sceglie, anche con il riquadro già aperto.
    await tocca(t, 'invia:una');
    for (final nome in schede(t)) {
      await tocca(t, 'scheda:$nome');
      expect(pulsante('una'), 'Scheda attiva: $nome');
      expect(t.widget<Text>(find.byKey(const Key('invia:escluse'))).data, contains(nome));
    }

    // Il testo resta chiudendo e riaprendo il riquadro, e non finisce su disco.
    await t.enterText(find.byKey(const Key('invia:testo')), 'testo-in-corso');
    await tocca(t, 'componi:chiudi');
    expect(find.byKey(const Key('componi')), findsNothing);
    await menu(t, ['Visualizza', 'Pannelli', 'componi']);
    expect(find.text('testo-in-corso'), findsOneWidget);
    await tocca(t, 'componi:chiudi');
    for (final f in Directory(File(archivio).parent.path).listSync(recursive: true).whereType<File>()) {
      expect(String.fromCharCodes(f.readAsBytesSync()), isNot(contains('testo-in-corso')), reason: f.path);
    }

    // Rinominata, l'area resta collegata alla cartella; collegata, si elimina solo dopo una conferma.
    await destro(t, 'area:Lavoro', 'area-menu:rinomina');
    await scrivi(t, 'Casa');
    expect(aree(t), ['Principale', 'Casa', 'Lavoro'], reason: 'nome gia\' preso');
    await destro(t, 'area:Lavoro', 'area-menu:rinomina');
    await scrivi(t, 'Ufficio');
    expect(aree(t), ['Principale', 'Casa', 'Ufficio']);
    final json = File(archivio).readAsStringSync();
    expect((json.contains('"Ufficio"'), json.contains('"Lavoro"')), (true, false));
    await destro(t, 'area:Ufficio', 'area-menu:elimina');
    await tocca(t, 'area-menu:lascia');
    expect(t.widget<Text>(find.byKey(const Key('elimina-area:testo'))).data, startsWith('È collegata a Windows: '));
    await t.tap(find.widgetWithText(TextButton, 'Annulla').last);
    await attendi(t);
    expect(aree(t), contains('Ufficio'));

    // Eliminata, le sue schede passano alla prima che resta.
    await destro(t, 'area:Principale', 'area-menu:elimina');
    expect(aree(t), ['Casa', 'Ufficio']);
    await menu(t, ['Visualizza', 'Disposizione', 'Griglia']);
    expect(visibili(t), {'host-a (2)', 'host-b', 'host-a'});
    await tocca(t, 'area:Ufficio');
    await menu(t, ['Visualizza', 'aree', 'area:Casa']);
    expect(schede(t), hasLength(3));

    // Al riavvio tornano le aree, l'ultima vista e la disposizione di ognuna.
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await attendi(t);
    expect(aree(t), ['Casa', 'Ufficio']);
    expect(schede(t), isEmpty);
    await menu(t, ['Visualizza', 'Disposizione', 'Riapri ultima disposizione']);
    expect(visibili(t), hasLength(3));
    expect(salvato()['areaAttiva'], 'Casa');
  });

  testWidgets('eliminata un\'area, l\'ultima resta in vista anche vuota', (t) async {
    t.view.physicalSize = const Size(1440, 880);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final cartella = Directory('${tmp.path}${Platform.pathSeparator}sola')..createSync();
    final file = '${cartella.path}${Platform.pathSeparator}archivio.json';
    Future<void> avvia() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: file));
      await attendi(t);
    }

    await avvia();
    expect(aree(t), isEmpty, reason: 'senza aree il selettore non compare');
    await menu(t, ['Visualizza', 'aree', 'nuova-area']);
    await scrivi(t, 'Casa');
    expect(aree(t), ['Principale', 'Casa']);
    await destro(t, 'area:Principale', 'area-menu:elimina');
    expect(aree(t), ['Casa']);
    await avvia();
    expect(aree(t), ['Casa']);
    await destro(t, 'area:Casa', 'area-menu:nascondi');
    expect(aree(t), isEmpty);
    await avvia();
    expect(aree(t), isEmpty);
  });

  testWidgets('collegando una cartella a un\'area le schede aperte ci passano', (t) async {
    t.view.physicalSize = const Size(1440, 880);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final cartella = Directory('${tmp.path}${Platform.pathSeparator}segue')..createSync();
    final file = '${cartella.path}${Platform.pathSeparator}archivio.json';
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: file));
    await attendi(t);
    await menu(t, ['File', 'Importa', 'importa-sessioni']);
    await tocca(t, 'conferma-import');
    for (final n in ['Azienda', 'Azienda/Linux', linux, windows]) {
      await t.tap(find.byKey(Key('nodo:$n')));
      await attendi(t);
    }

    Set<String> davanti() => visibili(t);
    Future<void> vai(String titolo) => tocca(t, 'scheda:$titolo');
    // Dall'avviso, che copre il pulsante in fondo alle proprieta'.
    Future<void> annulla() async {
      await t.tap(find.widgetWithText(SnackBarAction, 'Annulla'));
      await attendi(t);
    }

    await apri(t, '$linux/host-a');
    await apri(t, '$linux/host-b');
    await apri(t, '$windows/srv-ssh');
    final aperte = pagine(t);

    // Davanti c'e' una scheda che non c'entra: la vista resta li', le altre passano di la' ancora vive.
    await collega(t, linux, 'nuova', nome: 'Casa');
    expect(aree(t), ['Principale', 'Casa']);
    expect(
      [schede(t), davanti()],
      [
        ['srv-ssh'],
        {'srv-ssh'},
      ],
    );
    expect(find.text('2 schede spostate nell\'area «Casa», senza scollegare nulla.'), findsOneWidget);
    await tocca(t, 'area:Casa');
    expect(schede(t), ['host-a', 'host-b']);
    expect(pagine(t), aperte);

    // «Annulla» le riporta dov'erano; chi si guardava resta davanti.
    await vai('host-b');
    await annulla();
    expect(
      [schede(t), davanti()],
      [
        ['srv-ssh', 'host-a', 'host-b'],
        {'host-b'},
      ],
    );
    expect(pagine(t), aperte);

    // Davanti c'e' una scheda che si sposta: la vista la segue.
    await collega(t, linux, 'nome:Casa');
    expect(
      [schede(t), davanti()],
      [
        ['host-a', 'host-b'],
        {'host-b'},
      ],
    );

    // Tolto il collegamento restano dove sono; rimesso altrove, lo seguono.
    await collega(t, linux, 'eredita');
    expect(schede(t), ['host-a', 'host-b']);
    await collega(t, linux, 'nuova', nome: 'Lab');
    expect(schede(t), ['host-a', 'host-b']);
    await tocca(t, 'area:Casa');
    expect(schede(t), isEmpty);
    await annulla();
    expect(schede(t), ['host-a', 'host-b']);

    // Spostata a mano, una scheda resta dove l'utente l'ha messa.
    await destro(t, 'scheda:host-a', 'scheda-menu:area');
    await tocca(t, 'scheda-menu:area:nuova');
    await scrivi(t, 'Mia');
    expect(schede(t), ['host-b']);
    await collega(t, linux, 'nome:Lab');
    expect(schede(t), ['host-b']);
    await tocca(t, 'area:Mia');
    expect(schede(t), ['host-a']);
    // Riportata nell'area della sua sessione, torna a seguirla.
    await destro(t, 'scheda:host-a', 'scheda-menu:area');
    await tocca(t, 'scheda-menu:area:nome:Lab');
    await collega(t, linux, 'nome:Casa');
    await tocca(t, 'area:Casa');
    expect(schede(t).toSet(), {'host-a', 'host-b'});

    // Vale anche per una sola sessione.
    await collega(t, '$linux/host-a', 'nome:Mia');
    expect(schede(t), isNot(contains(davanti().contains('host-a') ? 'host-b' : 'host-a')));
    await tocca(t, 'area:Mia');
    expect(schede(t), ['host-a']);

    // Eliminata, un'area collegata perde il collegamento; le sue schede restano aperte e «Annulla» rimette tutto.
    String su(String nome) =>
        [for (final MapEntry(:key, :value) in (jsonDecode(File(file).readAsStringSync()) as Map).entries) '$key$value']
            .join()
            .contains(nome)
        ? 'collegata'
        : 'libera';
    expect(su('Mia'), 'collegata');
    await destro(t, 'area:Mia', 'area-menu:elimina');
    await tocca(t, 'area-menu:lascia');
    await tocca(t, 'conferma-elimina-area');
    expect(aree(t), isNot(contains('Mia')));
    expect(su('Mia'), 'libera');
    expect(pagine(t), aperte);
    // La cartella sopra porta in Casa: la scheda va li', non nella prima area che resta.
    await tocca(t, 'area:Casa');
    expect(schede(t).toSet(), {'host-a', 'host-b'});
    await annulla();
    expect(su('Mia'), 'collegata');
    await tocca(t, 'area:Mia');
    expect(schede(t), ['host-a']);

    // Rinominare un'area non sposta nulla.
    await destro(t, 'area:Mia', 'area-menu:rinomina');
    await scrivi(t, 'Sua');
    expect(schede(t), ['host-a']);
    expect(pagine(t), aperte);

    // «Chiudi tutte le schede» svuota un'area che non si vede: l'area e il collegamento della cartella restano.
    await tocca(t, 'area:Principale');
    final prima = pagine(t);
    await destro(t, 'area:Sua', 'area-menu:chiudi-schede');
    expect(find.byKey(const Key('conferma-chiudi-schede')), findsNothing, reason: 'nessuna connessione attiva');
    expect(schede(t), ['srv-ssh']);
    expect(aree(t), contains('Sua'));
    expect(su('Sua'), 'collegata');
    expect(pagine(t), hasLength(prima.length - 1));
    // Vuota: la voce c'è ma è spenta.
    await t.tap(find.byKey(const Key('area:Sua')), buttons: kSecondaryMouseButton);
    await attendi(t);
    expect(t.widget<PopupMenuItem<VoidCallback>>(find.byKey(const Key('area-menu:chiudi-schede'))).enabled, isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await attendi(t);
    // La cartella collegata apre ancora lì.
    await apri(t, '$linux/host-a');
    expect(schede(t), ['host-a']);
    expect(pagine(t), hasLength(prima.length));

    // «Elimina», «Chiudi anche le schede» toglie solo quelle dell'area, anche se se ne guarda un'altra.
    await tocca(t, 'area:Principale');
    await destro(t, 'area:Casa', 'area-menu:elimina');
    await tocca(t, 'area-menu:chiudi');
    await tocca(t, 'conferma-elimina-area');
    expect(aree(t), isNot(contains('Casa')));
    expect(schede(t), ['srv-ssh']);
    expect(pagine(t), hasLength(2));
    // Dal menu in alto, l'area che si vede.
    await tocca(t, 'area:Sua');
    await menu(t, ['Visualizza', 'aree', 'elimina-area', 'chiudi']);
    await tocca(t, 'conferma-elimina-area');
    expect(schede(t), ['srv-ssh']);
    expect(pagine(t), hasLength(1));
  });
}
