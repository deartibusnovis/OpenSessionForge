// Quick Commands (R07) verso sessioni SSH vere: una scheda, il gruppo, la digitazione in diretta, il blocco
// e Ctrl+F1. Si attiva con i --dart-define OSF_SSH_* (vedi tool/prova_terminale.sh e .ps1).

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/comandi.dart';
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

  final tmp = Directory.systemTemp.createTempSync('osf-comandi-ssh-');
  final sep = Platform.pathSeparator;
  final archivio = '${tmp.path}${sep}archivio.json';
  final lab = Directory('${tmp.path}${sep}Sessions${sep}Lab')..createSync(recursive: true);
  const nomi = ['uno', 'due', 'tre'];
  for (final n in nomi) {
    File('${lab.path}$sep$n.xsh').writeAsBytesSync(xsh());
  }
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));

  testWidgets('comandi a una scheda, al gruppo, in diretta e con il blocco', (t) async {
    ricordaImpronta(
      archivio: archivio,
      tipo: 'ssh',
      host: PredefinitiSsh.host,
      porta: int.parse(PredefinitiSsh.porta),
      impronta: PredefinitiSsh.impronta,
    );
    ComandoRapido comando(String nome, String testo, {String inviaA = 'attiva', bool conferma = false}) =>
        ComandoRapido(nome: nome, testo: testo, inviaA: inviaA, invio: true, conferma: conferma);
    final a = Archivio.importa(percorso: '${tmp.path}${sep}Sessions');
    a.salvaInsiemiComandi(
      archivio: archivio,
      insiemi: [
        InsiemeDaSalvare(
          nome: 'Lab',
          impostatoSu: const [],
          gruppi: const [],
          aree: const [],
          comandi: [
            comando('Primo', r'echo "f1-$((40+2))"'),
            // Arriva come dalla tastiera: `read` prende la seconda riga, non quello che si batte dopo.
            comando('Righe', "read -p 'n: ' v\nciao\necho \"letto-\$v-\$((1+1))\""),
            // Un server lento a fare la domanda, e una riga che non mostra nessun prompt.
            comando('Lenta', "sleep 1; read -p 'n: ' v\nciao\ncat > /dev/null; echo \"lenta-\$v-\$((3+3))\"\nx\ny"),
            comando('Tutti', r'echo "gruppo-$((50+5))"', inviaA: 'gruppo'),
            comando('Chiede', r'echo "chiede-$((60+6))"', conferma: true),
          ],
        ),
      ],
    );
    a
      ..applica(percorso: 'Lab', proprieta: 'gruppo', valore: 'Lab', portata: 'cartella')
      ..applica(percorso: 'Lab', proprieta: 'quick commands', valore: 'Lab', portata: 'cartella')
      ..salvaLocale(percorso: archivio);
    await t.pumpWidget(OsfApp(percorsoIniziale: tmp.path, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    if (k('nodo:Lab/uno').evaluate().isEmpty) {
      await t.tap(k('nodo:Lab'));
      await t.pumpAndSettle();
    }

    Future<void> finche(bool Function() vero, String cosa) async {
      for (var i = 0; i < 150; i++) {
        if (vero()) return;
        await t.pump(const Duration(milliseconds: 100));
      }
      fail('timeout: $cosa');
    }

    Future<void> tocca(String chiave) async {
      // La barra dei comandi scorre: gli ultimi possono stare fuori.
      if (chiave.startsWith('quick:')) await t.ensureVisible(k(chiave));
      await t.tap(k(chiave));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    final terminali = <Terminal>[];
    for (final n in nomi) {
      await tocca('nodo:Lab/$n');
      await t.tap(k('apri:Lab/$n'));
      await finche(() => k('cred:password').evaluate().isNotEmpty, 'credenziali');
      await t.enterText(k('cred:password'), PredefinitiSsh.password);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump(const Duration(milliseconds: 100));
      terminali.add(
        (t.state<State<PaginaTerminale>>(find.byType(PaginaTerminale).last) as dynamic).terminal as Terminal,
      );
      await finche(() => terminali.last.buffer.getText().contains('\$'), 'shell $n');
    }
    int volte(int i, String s) => s.allMatches(terminali[i].buffer.getText()).length;
    Future<void> arriva(List<int> chi, String s, {int n = 1}) =>
        finche(() => chi.every((i) => volte(i, s) == n), '$s su $chi');

    // Solo la scheda attiva, che è l'ultima aperta; poi la tastiera torna al terminale.
    await tocca('quick:Primo');
    await arriva([2], 'f1-42');
    expect([volte(0, 'f1-42'), volte(1, 'f1-42')], [0, 0]);
    Future<void> ctrl(LogicalKeyboardKey tasto) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(tasto);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump(const Duration(milliseconds: 200));
    }

    await ctrl(LogicalKeyboardKey.f1);
    await arriva([2], 'f1-42', n: 2);
    await tocca('quick:Righe');
    await arriva([2], 'letto-ciao-2');

    // Ciò che si scrive intanto aspetta; Ctrl+C lascia perdere le righe non ancora partite.
    await tocca('quick:Lenta');
    terminali[2].textInput('z');
    await t.pump(const Duration(seconds: 6));
    terminali[2].textInput('\r');
    await t.pump(const Duration(milliseconds: 300));
    terminali[2].textInput('\x04');
    await arriva([2], 'lenta-ciao-6');
    expect(terminali[2].buffer.getText(), contains('\ny\nz\n'));
    await tocca('quick:Lenta');
    terminali[2].textInput('\x03');
    await t.pump(const Duration(seconds: 3));
    expect(volte(2, 'lenta-ciao-6'), 1);

    // Conferma ogni volta, anche per una scheda sola.
    for (var n = 1; n <= 2; n++) {
      await tocca('quick:Chiede');
      expect(find.textContaining('Inviare «Chiede» a 1 sessione'), findsOneWidget);
      await tocca('conferma-invio');
      await arriva([2], 'chiede-66', n: n);
    }

    // Al gruppo: conferma la prima volta, poi solo quando cambia chi riceve.
    await tocca('quick:Tutti');
    expect(find.textContaining('Inviare «Tutti» a 3 sessioni'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    await tocca('quick:Tutti');
    await tocca('conferma-invio');
    await arriva([0, 1, 2], 'gruppo-55');
    await tocca('quick:Tutti');
    expect(k('conferma-invio'), findsNothing);
    await arriva([0, 1, 2], 'gruppo-55', n: 2);

    // Con la digitazione in diretta un comando per la scheda attiva va a chi è in diretta, che si vede già.
    Future<void> maiusc(LogicalKeyboardKey tasto) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await ctrl(tasto);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pumpAndSettle();
    }

    // L'esito dell'invio al gruppo sta davanti al riquadro: si aspetta che sparisca.
    await finche(() => find.byType(SnackBar).evaluate().isEmpty, 'avviso sparito');
    await maiusc(LogicalKeyboardKey.keyI);
    await tocca('invia:tutte');
    await tocca('invia:diretta');
    await tocca('conferma-diretta');
    await tocca('quick:Primo');
    await arriva([0, 1], 'f1-42');
    await arriva([2], 'f1-42', n: 3);
    await maiusc(LogicalKeyboardKey.keyI);
    expect(k('diretta'), findsNothing);

    // Bloccata: barra spenta e tasti fermi; dalle altre schede il gruppo la salta e lo dice.
    await maiusc(LogicalKeyboardKey.keyL);
    await finche(() => k('blocco:password').evaluate().isNotEmpty, 'richiesta della password');
    await t.enterText(k('blocco:password'), 'temp-1');
    await t.enterText(k('blocco:ripeti'), 'temp-1');
    await t.tap(k('vault:conferma'));
    await finche(() => k('bloccata:tre').evaluate().isNotEmpty, 'scheda bloccata');
    expect(t.widget<TextButton>(k('quick:Primo')).onPressed, isNull);
    await ctrl(LogicalKeyboardKey.f1);
    await tocca('scheda:due');
    await tocca('quick:Tutti');
    expect(find.textContaining('Inviare «Tutti» a 2 sessioni'), findsOneWidget);
    expect(find.textContaining('bloccata'), findsWidgets);
    await tocca('conferma-invio');
    await arriva([0, 1], 'gruppo-55', n: 3);
    expect([volte(2, 'gruppo-55'), volte(2, 'f1-42')], [2, 3]);
  });
}
