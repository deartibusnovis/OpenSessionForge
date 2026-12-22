// «Duplica» in SSH: un'altra shell sulla connessione gia' autenticata, senza password. Quando il
// server la rifiuta, o su richiesta, una connessione nuova con il suo accesso.
// Si attiva con i --dart-define OSF_SSH_* (vedi tool/prova_terminale.sh, che accetta 3 shell per connessione).

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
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

  final tmp = Directory.systemTemp.createTempSync('osf-duplica-ssh-');
  final sep = Platform.pathSeparator;
  final sessioni = Directory('${tmp.path}${sep}Sessions${sep}Lab')..createSync(recursive: true);
  for (final n in ['uno']) {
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

  testWidgets('duplica una sessione SSH', (t) async {
    // Tutte le voci del menu della scheda devono starci.
    t.view
      ..physicalSize = const Size(1440, 1000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final archivio = '${tmp.path}${sep}dati${sep}archivio.json';
    await t.pumpWidget(OsfApp(percorsoIniziale: '${tmp.path}${sep}Sessions', percorsoArchivio: archivio));
    await t.pumpAndSettle();
    Finder k(String chiave) => find.byKey(Key(chiave));
    await t.tap(k('importa'));
    await t.pumpAndSettle();
    await t.tap(k('conferma-import'));
    await t.pumpAndSettle();
    await t.tap(k('nodo:Lab'));
    await calma(t);
    await t.tap(k('nodo:Lab/uno'));
    await calma(t);

    bool chiedePassword() => k('cred:password').evaluate().isNotEmpty;
    Future<void> accedi() async {
      await finche(t, chiedePassword, 'credenziali');
      await t.enterText(k('cred:password'), PredefinitiSsh.password);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await finche(t, () => !chiedePassword(), 'credenziali inviate');
    }

    List<State<PaginaTerminale>> pagine() =>
        t.stateList<State<PaginaTerminale>>(find.byType(PaginaTerminale, skipOffstage: false)).toList();

    /// La pagina nata con `azione`, quando la sua shell risponde. Se serve la password, la scrive solo
    /// con `conAccesso`.
    Future<Terminal> nuova(Future<void> Function() azione, {bool conAccesso = false}) async {
      final prima = pagine().toSet();
      await azione();
      await finche(t, () => pagine().length > prima.length, 'scheda nuova');
      final s = pagine().firstWhere((s) => !prima.contains(s));
      if (conAccesso) await accedi();
      final term = (s as dynamic).terminal as Terminal;
      await finche(t, () {
        expect(chiedePassword(), isFalse, reason: 'nessun nuovo accesso');
        return term.buffer.getText().contains('\$');
      }, 'shell');
      return term;
    }

    Future<String> chiedi(Terminal term, String comando) async {
      final n = DateTime.now().microsecondsSinceEpoch;
      term.textInput('echo "<$n:\$($comando)>"\r');
      final risposta = RegExp('<$n:([^\$>]*)>');
      await finche(t, () => risposta.hasMatch(term.buffer.getText()), comando);
      return risposta.firstMatch(term.buffer.getText())!.group(1)!;
    }

    // La porta del client distingue le connessioni, il pid le shell.
    Future<String> connessione(Terminal term) => chiedi(term, r"echo $SSH_CONNECTION | cut -d' ' -f2");
    Future<void> menu(String scheda, String voce) async {
      await t.tap(k('scheda:$scheda'), buttons: kSecondaryMouseButton);
      await t.pumpAndSettle();
      await t.tap(k('scheda-menu:$voce'));
      await t.pump();
    }

    final uno = await nuova(() async {
      await t.tap(k('apri:Lab/uno'));
      await finche(t, () => k('conferma-impronta').evaluate().isNotEmpty, 'impronta');
      await t.tap(k('conferma-impronta'));
    }, conAccesso: true);
    final porta = await connessione(uno);

    // Ctrl+D appena aperta: la chiude chi scrive, anche entro il tempo in cui si aspetta un rifiuto.
    final breve = await nuova(() => menu('uno', 'Duplica'));
    t
        .state<TerminalViewState>(find.byWidgetPredicate((w) => w is TerminalView && w.terminal == breve))
        .requestKeyboard();
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyD);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await finche(t, () => k('scheda:uno (2)').evaluate().isEmpty, 'Ctrl+D chiude la scheda');
    expect(await connessione(uno), porta, reason: 'la scheda di partenza resta');

    // Caduta la connessione la scheda resta, e «Riconnetti» la riprende li'; prima la voce non c'e'.
    final caduta = await nuova(() => menu('uno', 'duplica-nuova'), conAccesso: true);
    await t.tap(k('scheda:uno (2)'), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    expect(k('scheda-menu:riconnetti'), findsNothing);
    await t.tapAt(Offset.zero);
    await t.pumpAndSettle();
    final prima = await connessione(caduta);
    final schermo = caduta.buffer.getText();
    caduta.textInput('kill -9 \$PPID\r');
    await finche(t, () => find.textContaining('Connessione interrotta').evaluate().isNotEmpty, 'caduta');
    await menu('uno (2)', 'riconnetti');
    await accedi();
    await finche(t, () => find.textContaining('Connesso a').evaluate().isNotEmpty, 'ricollegata');
    expect(await connessione(caduta), isNot(prima));
    expect(caduta.buffer.getText(), startsWith(schermo.trimRight().split('\n').first), reason: 'stesso terminale');
    await menu('uno (2)', 'Chiudi');
    await finche(t, () => k('scheda:uno (2)').evaluate().isEmpty, 'chiusa');

    final due = await nuova(() => menu('uno', 'Duplica'));
    expect(await connessione(due), porta);
    expect(await chiedi(due, r'echo $$'), isNot(await chiedi(uno, r'echo $$')));
    // La copia di una copia: e' la terza shell, l'ultima che il server accetta.
    final tre = await nuova(() => menu('uno (2)', 'Duplica'));
    expect(await connessione(tre), porta);

    // Rifiutata dal server: si torna all'accesso normale, su un'altra connessione.
    final quattro = await nuova(() => menu('uno', 'Duplica'), conAccesso: true);
    expect(await connessione(quattro), isNot(porta));
    // Su richiesta la connessione e' sempre nuova.
    final cinque = await nuova(() => menu('uno (4)', 'duplica-nuova'), conAccesso: true);
    expect({porta, await connessione(quattro), await connessione(cinque)}, hasLength(3));

    // Chiudere la scheda di partenza non tocca le copie, e libera il suo posto sul server.
    await t.tap(k('chiudi:uno'));
    await calma(t);
    if (k('conferma-chiusura').evaluate().isNotEmpty) await t.tap(k('conferma-chiusura'));
    await finche(t, () => k('scheda:uno').evaluate().isEmpty, 'scheda chiusa');
    expect(await connessione(due), porta);
    expect(await connessione(tre), porta);
    await t.pump(const Duration(seconds: 1));
    final sei = await nuova(() => menu('uno (2)', 'Duplica'));
    expect(await connessione(sei), porta);

    // «Disconnetti» stacca solo la sua scheda.
    await menu('uno (2)', 'Chiudi');
    await finche(t, () => k('scheda:uno (2)').evaluate().isEmpty, 'copia chiusa');
    expect(await connessione(tre), porta);

    // Utente cambiato nella sessione: la copia non riusa la connessione del vecchio utente.
    final a = Archivio.caricaLocale(percorso: archivio)!;
    expect(a.voci().any((v) => v.percorso == 'Lab/uno'), isTrue);
    await t.tap(k('riepilogo:Utente'));
    await calma(t);
    await t.enterText(k('riepilogo-campo'), 'altro-utente');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await calma(t);
    await menu('uno (3)', 'Duplica');
    await finche(t, chiedePassword, 'accesso con il nuovo utente');
    await t.tap(find.text('Annulla'));
    await calma(t);
  });
}
