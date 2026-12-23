// Chiave di un agente SSH vero verso l'sshd di laboratorio: si sceglie nel profilo, poi la sessione si
// apre senza finestre. Il file privato non esiste più: la firma può farla solo l'agente.
// Si attiva con i --dart-define OSF_SSH_* e con SSH_AUTH_SOCK (vedi tool/prova_terminale.sh).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:xterm/xterm.dart';

import 'albero_ssh_test.dart' show xsh;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-agente-ssh-');
  tearDownAll(() => tmp.deleteSync(recursive: true));

  testWidgets('chiave dell\'agente scelta nel profilo', (t) async {
    final sessioni = Directory('${tmp.path}/Sessions/Lab')..createSync(recursive: true);
    File('${sessioni.path}/sshd.xsh')
        .writeAsBytesSync(xsh(PredefinitiSsh.host, PredefinitiSsh.porta, profilo: 'LabAgente'));
    final archivio = '${tmp.path}/dati/archivio.json';
    Archivio.importa(percorso: sessioni.parent.path).salvaLocale(percorso: archivio);
    compilaProfilo(archivio: archivio, nome: 'LabAgente', utente: 'lab-user', metodo: 'password', chiave: '');
    ricordaImpronta(
      archivio: archivio,
      tipo: 'ssh',
      host: PredefinitiSsh.host,
      porta: int.parse(PredefinitiSsh.porta),
      impronta: PredefinitiSsh.impronta,
    );
    final profili = File('${tmp.path}/dati/profili.json');
    expect(profili.readAsStringSync(), isNot(contains('"agente"')));

    await t.pumpWidget(OsfApp(percorsoIniziale: tmp.path, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('apri-profili')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('modifica-profilo:LabAgente')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('profilo:metodo')));
    await t.pumpAndSettle();
    await t.tap(find.text('Agente SSH').last);
    await t.pump();
    // L'elenco arriva dall'agente vero.
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await t.pumpAndSettle();
    await t.tap(find.text('Chiave dell\'agente'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('chiave-agente · Ed25519').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('profilo:salva')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chiudi-profili')));
    await t.pumpAndSettle();
    expect(profili.readAsStringSync(), allOf(contains('"agente"'), contains('SHA256:')));

    await t.tap(find.byKey(const Key('nodo:Lab/sshd')));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('apri:Lab/sshd')));
    for (var i = 0; i < 100 && find.byType(PaginaTerminale).evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    final stato = t.state<State<PaginaTerminale>>(find.byType(PaginaTerminale));
    final terminal = (stato as dynamic).terminal as Terminal;
    for (var i = 0; i < 150 && !terminal.buffer.getText().contains('\$'); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('cred:connetti')), findsNothing);
    terminal.textInput('echo agente-\$((6*7))\r');
    for (var i = 0; i < 100 && !terminal.buffer.getText().contains('agente-42'); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(terminal.buffer.getText(), contains('agente-42'));
  });
}
