// Riquadri con sessioni SSH vere (R11): le connessioni restano vive cambiando disposizione, il
// server conosce la misura del riquadro, la tastiera segue quello attivo.
// Si attiva con i --dart-define OSF_SSH_* (vedi tool/prova_terminale.sh e .ps1).

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/diretta.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:xterm/xterm.dart';

/// Sessione sintetica (UTF-16 LE con BOM), nessun segreto.
Uint8List xsh() {
  final testo = [
    '[SessionInfo]',
    'Version=8.0',
    '[CONNECTION]',
    'Host=${PredefinitiSsh.host}',
    'Port=${PredefinitiSsh.porta}',
    'Protocol=SSH',
    '[CONNECTION:AUTHENTICATION]',
    'UserName=lab-user',
    'Method=0',
    'Password=',
  ].join('\r\n');
  final b = BytesBuilder()..add([0xff, 0xfe]);
  for (final u in testo.codeUnits) {
    b.add([u & 0xff, u >> 8]);
  }
  return b.toBytes();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-viste-ssh-');
  final sep = Platform.pathSeparator;
  final sessioni = Directory('${tmp.path}${sep}Sessions${sep}Lab')..createSync(recursive: true);
  for (final n in ['uno', 'due']) {
    File('${sessioni.path}$sep$n.xsh').writeAsBytesSync(xsh());
  }
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Future<void> finche(WidgetTester t, bool Function() vero, String cosa) async {
    for (var i = 0; i < 150; i++) {
      if (vero()) return;
      await t.pump(const Duration(milliseconds: 100));
    }
    fail('timeout: $cosa');
  }

  Future<void> calma(WidgetTester t) async {
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> tasti(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(k);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await calma(t);
  }

  testWidgets('due sessioni SSH affiancate', (t) async {
    // Misura fissa: in una finestra stretta la griglia mette i riquadri uno sotto l'altro.
    t.view
      ..physicalSize = const Size(1800, 1000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      OsfApp(
        percorsoIniziale: '${tmp.path}${sep}Sessions',
        percorsoArchivio: '${tmp.path}${sep}dati${sep}archivio.json',
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('importa')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('conferma-import')));
    await t.pumpAndSettle();

    final terminali = <Terminal>[];
    final viste = <State>[];
    Future<void> accedi() async {
      await finche(t, () => find.byKey(const Key('cred:password')).evaluate().isNotEmpty, 'credenziali');
      await t.enterText(find.byKey(const Key('cred:password')), PredefinitiSsh.password);
      await t.testTextInput.receiveAction(TextInputAction.done);
    }

    Future<void> apri(String nome, {bool prima = false}) async {
      final gia = viste.toSet();
      await t.tap(find.byKey(Key('nodo:Lab/$nome')));
      await calma(t);
      await t.tap(find.byKey(Key('apri:Lab/$nome')));
      await t.pump();
      if (prima) {
        await finche(t, () => find.byKey(const Key('conferma-impronta')).evaluate().isNotEmpty, 'impronta');
        await t.tap(find.byKey(const Key('conferma-impronta')));
      }
      await accedi();
      final s = t
          .stateList<State<PaginaTerminale>>(find.byType(PaginaTerminale, skipOffstage: false))
          .firstWhere((s) => !gia.contains(s));
      viste.add(s);
      terminali.add((s as dynamic).terminal as Terminal);
    }

    bool contiene(int i, String s) => terminali[i].buffer.getText().contains(s);

    /// Quello che il server risponde a un comando, senza l'eco del comando.
    Future<String> chiedi(int i, String comando) async {
      final n = DateTime.now().microsecondsSinceEpoch;
      terminali[i].textInput('echo "<$n:\$($comando)>"\r');
      final risposta = RegExp('<$n:([^\$>]*)>');
      await finche(t, () => risposta.hasMatch(terminali[i].buffer.getText()), comando);
      return risposta.firstMatch(terminali[i].buffer.getText())!.group(1)!;
    }

    String misura(int i) => '${terminali[i].viewHeight} ${terminali[i].viewWidth}';

    await apri('uno', prima: true);
    await finche(t, () => contiene(0, '\$'), 'shell uno');
    final shell = await chiedi(0, r'echo $$');
    final larga = terminali[0].viewWidth;

    // Nuovo riquadro, e li' la seconda sessione.
    await tasti(t, LogicalKeyboardKey.keyE);
    expect(terminali[0].viewWidth, lessThan(larga));
    await apri('due');
    await finche(t, () => contiene(1, '\$'), 'shell due');
    await calma(t);
    for (final i in [0, 1]) {
      expect(await chiedi(i, 'stty size'), misura(i), reason: 'il server conosce la misura del riquadro $i');
    }

    // Sessione intera, griglia, riquadro singolo: stessa shell, sempre la misura giusta.
    await tasti(t, LogicalKeyboardKey.arrowLeft);
    await tasti(t, LogicalKeyboardKey.enter);
    expect(terminali[0].viewWidth, greaterThan(larga));
    await calma(t);
    expect(await chiedi(0, 'stty size'), misura(0));
    await tasti(t, LogicalKeyboardKey.enter);
    await tasti(t, LogicalKeyboardKey.keyG);
    expect(await chiedi(0, r'echo $$'), shell);
    expect(await chiedi(0, 'stty size'), misura(0));

    // La tastiera segue il riquadro attivo e non resta alla sessione di prima in uno vuoto.
    bool scrive(int i) => t
        .state<TerminalViewState>(
          find.descendant(of: find.byWidget(viste[i].widget), matching: find.byType(TerminalView)),
        )
        .hasInputConnection;
    expect((scrive(0), scrive(1)), (true, false));
    await tasti(t, LogicalKeyboardKey.arrowRight);
    expect((scrive(0), scrive(1)), (false, true));
    await tasti(t, LogicalKeyboardKey.keyO);
    expect((scrive(0), scrive(1)), (false, false));
    await t.tap(find.byKey(const Key('togli-vuoto')));
    await calma(t);

    // «Invia a»: il comando arriva a tutte e due le sessioni solo dopo la conferma.
    await tasti(t, LogicalKeyboardKey.keyI);
    await t.enterText(find.byKey(const Key('invia:testo')), r'echo "ricevuto:$((40+2))"');
    await t.tap(find.byKey(const Key('invia:tutte')));
    await t.pumpAndSettle();
    expect(find.text('Ricevono 2: uno, due'), findsOneWidget);
    await t.tap(find.byKey(const Key('invia:continua')));
    await calma(t);
    expect(contiene(0, 'ricevuto:') || contiene(1, 'ricevuto:'), isFalse, reason: 'manca la conferma');
    await t.tap(find.byKey(const Key('conferma-invio')));
    await finche(t, () => contiene(0, 'ricevuto:42') && contiene(1, 'ricevuto:42'), 'invio a due sessioni');
    await calma(t);
    expect(find.text('Inviato a 2 sessioni.'), findsOneWidget);

    // Digitazione in diretta: i tasti veri arrivano a tutte e due, ognuna con la sua risposta.
    await t.tap(find.byKey(const Key('invia:testo')));
    await calma(t);
    await t.tap(find.byKey(const Key('invia:diretta')));
    await calma(t);
    await t.tap(find.byKey(const Key('conferma-diretta')));
    await calma(t);
    expect(find.text('Scrivi in diretta su 2 sessioni'), findsOneWidget);
    for (final nome in ['uno', 'due']) {
      expect(find.byKey(Key('in-diretta:$nome')), findsOneWidget);
    }
    // Il riquadro, che aveva la tastiera, si chiude: si scrive subito, senza toccare altro.
    expect(find.byKey(const Key('componi')), findsNothing);
    expect(scrive(0) != scrive(1), isTrue, reason: 'la tastiera è in un terminale');
    final attivo = scrive(0) ? 0 : 1;
    // L'elenco di chi riceve si apre senza togliere la tastiera al terminale; Esc lo chiude.
    await t.tap(find.byKey(const Key('diretta:elenco')));
    await calma(t);
    expect(find.byKey(const Key('diretta:riceve:1')), findsOneWidget);
    expect(scrive(attivo), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await calma(t);
    expect(find.byKey(const Key('diretta:riceve:1')), findsNothing);
    t.testTextInput.enterText(r'echo "diretta:$((40+3))"');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await finche(t, () => contiene(0, 'diretta:43') && contiene(1, 'diretta:43'), 'tasti a due sessioni');

    // A schermo intero la barra resta; Ctrl+Maiusc+I ferma, e si torna a scrivere in una sola.
    await tasti(t, LogicalKeyboardKey.enter);
    expect(find.byKey(const Key('diretta')), findsOneWidget);
    await tasti(t, LogicalKeyboardKey.enter);
    await tasti(t, LogicalKeyboardKey.keyI);
    expect(find.byKey(const Key('diretta')), findsNothing);
    terminali[attivo].textInput('echo "sola:\$((40+4))"\r');
    await finche(t, () => contiene(attivo, 'sola:44'), 'tasti a una sessione');
    await calma(t);
    expect(contiene(1 - attivo, 'sola:'), isFalse);

    // Fermata la diretta il riquadro non torna da solo; riaprendolo c'è ancora il testo.
    expect(find.byKey(const Key('componi')), findsNothing);
    expect(scrive(attivo), isTrue);
    await tasti(t, LogicalKeyboardKey.keyI);
    await calma(t);
    expect(find.text(r'echo "ricevuto:$((40+2))"'), findsOneWidget);

    // Di nuovo in diretta: se una delle due esce, si ferma.
    await t.tap(find.byKey(const Key('invia:diretta')));
    await calma(t);
    await t.tap(find.byKey(const Key('conferma-diretta')));
    await calma(t);
    expect(find.byKey(const Key('diretta')), findsOneWidget);

    // La cartella collegata a un'area porta di la' le due sessioni, con la stessa shell e la scheda che si
    // guardava ancora davanti. La diretta si ferma, e «Annulla» le riporta senza riprenderla.
    final davanti = scrive(0) ? 0 : 1;
    await t.tap(find.byKey(const Key('nodo:Lab')), buttons: kSecondaryMouseButton);
    await calma(t);
    await t.tap(find.byKey(const Key('menu:area')));
    await calma(t);
    await t.tap(find.byKey(const Key('area-albero:nuova')));
    await calma(t);
    await t.enterText(find.byKey(const Key('campo-nome')), 'Rete');
    await t.pump();
    await t.tap(find.byKey(const Key('conferma-nome')));
    await calma(t);
    await t.tap(find.byKey(const Key('applica')));
    await calma(t);
    expect(find.textContaining('2 schede spostate nell\'area «Rete»'), findsOneWidget);
    expect(find.textContaining('Digitazione in diretta fermata.'), findsOneWidget);
    expect(find.byKey(const Key('diretta')), findsNothing);
    expect(scrive(davanti), isTrue);
    expect(find.byWidget(viste[1 - davanti].widget), findsNothing, reason: 'collegata, ma dietro');
    expect(await chiedi(0, r'echo $$'), shell);
    await t.tap(find.widgetWithText(SnackBarAction, 'Annulla'));
    await calma(t);
    await t.tap(find.byKey(const Key('area:Rete')));
    await calma(t);
    expect(find.byKey(const Key('scheda:uno')), findsNothing);
    await t.tap(find.byKey(const Key('area:Principale')));
    await calma(t);
    expect(find.byKey(const Key('scheda:uno')), findsOneWidget);
    expect(find.byKey(const Key('diretta')), findsNothing);
    expect(await chiedi(0, r'echo $$'), shell);
    await tasti(t, LogicalKeyboardKey.keyI);
    await calma(t);
    await t.tap(find.byKey(const Key('invia:diretta')));
    await calma(t);
    await t.tap(find.byKey(const Key('conferma-diretta')));
    await calma(t);
    expect(find.byKey(const Key('diretta')), findsOneWidget);
    // Fine della shell: la scheda si chiude e il vicino prende lo spazio.
    (terminali[1] as TerminaleSessione).soloQui((t) => t.textInput('exit\r'));
    await finche(t, () => find.byKey(const Key('scheda:due')).evaluate().isEmpty, 'chiusura della scheda');
    await calma(t);
    expect(find.byKey(const Key('diretta')), findsNothing);
    expect(terminali[0].viewWidth, larga);
    expect(await chiedi(0, r'echo $$'), shell);

    // In un'altra area la sessione resta collegata; se cade, il selettore lo dice finche' non si guarda.
    await t.tap(find.byKey(const Key('menu:Visualizza')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('menu:aree')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('menu:nuova-area')));
    await calma(t);
    await t.enterText(find.byKey(const Key('campo-nome')), 'Casa');
    await t.pump();
    await t.tap(find.byKey(const Key('conferma-nome')));
    await calma(t);
    expect(find.byKey(const Key('scheda:uno')), findsNothing);
    expect(await chiedi(0, r'echo $$'), shell);
    expect(find.byKey(const Key('caduta:Principale')), findsNothing);
    terminali[0].textInput('kill -9 \$PPID\r');
    await finche(t, () => find.byKey(const Key('caduta:Principale')).evaluate().isNotEmpty, 'avviso di caduta');
    await t.tap(find.byKey(const Key('area:Principale')));
    await calma(t);
    expect(find.byKey(const Key('scheda:uno')), findsOneWidget);
    expect(find.byKey(const Key('caduta:Principale')), findsNothing);
  }, skip: PredefinitiSsh.impronta.isEmpty);
}
