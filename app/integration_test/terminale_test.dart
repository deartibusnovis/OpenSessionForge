// Prova end-to-end del terminale: Flutter -> flutter_rust_bridge -> osf-ssh -> sshd di laboratorio.
// Si attiva solo con i --dart-define OSF_SSH_* (vedi tool/prova_terminale.sh); altrimenti e' saltata.

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:xterm/xterm.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  Future<String> attendiTesto(WidgetTester t, Terminal term, String atteso) async {
    for (var i = 0; i < 100; i++) {
      await t.pump(const Duration(milliseconds: 100));
      final testo = term.buffer.getText();
      if (testo.contains(atteso)) return testo;
    }
    fail('non arrivato "$atteso"; schermo:\n${term.buffer.getText()}');
  }

  testWidgets('terminale SSH: login, comando, resize, uscita', (t) async {
    await t.pumpWidget(const OsfApp());
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('apri-terminale')));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('connetti')));
    final term = t.state<State<PaginaTerminale>>(find.byType(PaginaTerminale));
    final terminal = (term as dynamic).terminal as Terminal;
    await attendiTesto(t, terminal, '\$');

    // La misura arriva al server 120 ms dopo l'ultimo cambio.
    await t.pump(const Duration(milliseconds: 300));
    // Input come da tastiera: passa da Terminal.onOutput -> Rust -> PTY remoto.
    terminal.textInput('echo fine-\$((6*7)); stty size\r');
    final testo = await attendiTesto(t, terminal, 'fine-42');
    expect(testo, contains('${terminal.viewHeight} ${terminal.viewWidth}'));

    // UTF-8 e sequenze di controllo (colore).
    terminal.textInput("printf '\\033[31mrosso\\033[0m perché\\n'\r");
    await attendiTesto(t, terminal, 'rosso perché');

    // Resize della finestra: il PTY remoto riceve le nuove dimensioni.
    terminal.resize(100, 30);
    await t.pump(const Duration(milliseconds: 300));
    terminal.textInput('stty size\r');
    await attendiTesto(t, terminal, '30 100');

    terminal.textInput('exit 3\r');
    for (var i = 0; i < 100; i++) {
      await t.pump(const Duration(milliseconds: 100));
      if (find.textContaining('Sessione terminata').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('Sessione terminata'), findsOneWidget);
  }, skip: PredefinitiSsh.impronta.isEmpty);
}
