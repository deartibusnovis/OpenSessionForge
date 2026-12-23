// Chiave SSH letta da una nota di Dashlane (finta dcli) verso l'sshd di laboratorio: passphrase sbagliata e
// giusta, ricordata nel vault, poi una sessione SFTP senza finestre. La chiave non resta su disco.
// Si attiva con i --dart-define OSF_SSH_* (vedi tool/prova_terminale.sh).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/esterni.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:xterm/xterm.dart';

import 'albero_ssh_test.dart' show xsh;

const chiaveLab = String.fromEnvironment('OSF_SSH_CHIAVE');
const idNota = '11111111-1111-1111-1111-11111111111c';
const passphrase = 'passphrase di prova';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-dashlane-ssh-');
  final dcli = Directory('${tmp.path}/dcli')..createSync();
  final dati = Directory('${tmp.path}/dati')..createSync();
  final archivio = '${dati.path}/archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));

  testWidgets('chiave cifrata in una nota: SSH e SFTP', (t) async {
    t.view
      ..physicalSize = const Size(1440, 1000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);

    Future<void> finche(bool Function() vero, String cosa) async {
      for (var i = 0; i < 300; i++) {
        if (vero()) return;
        await t.pump(const Duration(milliseconds: 100));
      }
      fail('timeout: $cosa');
    }

    Future<void> scrivi(String testo) async {
      await finche(() => k('cred:passphrase').evaluate().isNotEmpty, 'richiesta della passphrase');
      await t.pumpAndSettle();
      await t.enterText(find.descendant(of: k('cred:passphrase'), matching: find.byType(EditableText)), testo);
      if (t.widget<CheckboxListTile>(k('cred:ricorda')).value == false) {
        await t.ensureVisible(k('cred:ricorda'));
        await t.tap(k('cred:ricorda'));
      }
      await t.pumpAndSettle();
      await t.tap(k('cred:connetti'));
      await t.pumpAndSettle();
    }

    // Una copia cifrata della chiave di laboratorio finisce nella nota, poi il file sparisce.
    final copia = '${tmp.path}/copia';
    File(chiaveLab).copySync(copia);
    Process.runSync('chmod', ['600', copia]);
    final cifra = Process.runSync('ssh-keygen', ['-q', '-p', '-P', '', '-N', passphrase, '-f', copia]);
    expect(cifra.exitCode, 0, reason: '${cifra.stderr}');
    final compila = await Process.run('cargo', ['build', '--bin', 'dcli-finto'], workingDirectory: '../esterni');
    expect(compila.exitCode, 0, reason: '${compila.stderr}');
    File('../esterni/target/debug/dcli-finto').copySync('${dcli.path}/dcli');
    File('${dcli.path}/finto.json').writeAsStringSync(
      jsonEncode({
        'note': [
          {'id': '{$idNota}', 'title': 'Chiave lab', 'content': File(copia).readAsStringSync()},
        ],
      }),
    );
    File(copia).deleteSync();

    final sessioni = Directory('${tmp.path}/Sessions/Lab')..createSync(recursive: true);
    for (final (nome, protocollo) in [('shell', 'SSH'), ('file', 'SFTP')]) {
      File('${sessioni.path}/$nome.xsh')
          .writeAsBytesSync(xsh(PredefinitiSsh.host, PredefinitiSsh.porta, protocollo: protocollo, profilo: 'LabNota'));
    }
    Archivio.importa(percorso: sessioni.parent.path).salvaLocale(percorso: archivio);
    compilaProfilo(
      archivio: archivio,
      nome: 'LabNota',
      utente: 'lab-user',
      metodo: 'dashlane',
      chiave: '$idNota Chiave lab',
    );
    ricordaImpronta(
      archivio: archivio,
      tipo: 'ssh',
      host: PredefinitiSsh.host,
      porta: int.parse(PredefinitiSsh.porta),
      impronta: PredefinitiSsh.impronta,
    );
    await scegliDcli(archivio: archivio, percorso: '${dcli.path}/dcli');
    await creaVault(archivio: archivio, principale: 'principale di prova');

    await t.pumpWidget(OsfApp(percorsoIniziale: tmp.path, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    Future<void> apri(String nome) async {
      await t.tap(k('nodo:Lab/$nome'));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      await t.tap(k('apri:Lab/$nome'));
      await t.pump(const Duration(milliseconds: 400));
    }

    await apri('shell');
    await scrivi('sbagliata');
    await finche(() => k('cred:motivo').evaluate().isNotEmpty, 'passphrase sbagliata');
    expect(t.widget<Text>(k('cred:nota')).data, 'Chiave lab');
    await scrivi(passphrase);
    final stato = t.state<State<PaginaTerminale>>(find.byType(PaginaTerminale));
    final terminal = (stato as dynamic).terminal as Terminal;
    await finche(() => terminal.buffer.getText().contains('\$'), 'prompt');
    terminal.textInput('echo nota-\$((6*7))\r');
    await finche(() => terminal.buffer.getText().contains('nota-42'), 'risposta della shell');
    await finche(() => vociVault(archivio: archivio).any((v) => v.passphrase), 'passphrase nel vault');

    // SFTP: chiave da Dashlane e passphrase dal vault, nessuna finestra.
    await apri('file');
    await finche(
      () => k('stato-sftp').evaluate().isNotEmpty && t.widget<Text>(k('stato-sftp')).data!.contains('Connesso'),
      'sessione SFTP',
    );
    expect(k('cred:connetti'), findsNothing);

    for (final f in dati.listSync().whereType<File>()) {
      final testo = utf8.decode(f.readAsBytesSync(), allowMalformed: true);
      expect(testo, isNot(contains('PRIVATE KEY')), reason: f.path);
      expect(testo, isNot(contains(passphrase)), reason: f.path);
    }
  });
}
