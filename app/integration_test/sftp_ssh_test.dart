// Scheda SFTP (R08) contro un sshd vero: file nei due sensi sulla connessione gia' aperta da una scheda
// SSH e da una sessione di tipo SFTP, file gia' presenti, annullamento, blocco (R15).
// Si attiva con i --dart-define OSF_SSH_* (vedi tool/prova_terminale.sh): il server e' su questa
// macchina, e le cartelle si controllano direttamente sul disco.

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/sftp.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';

import 'albero_ssh_test.dart' show xsh;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-sftp-ssh-');
  final sessioni = Directory('${tmp.path}/Sessions/Lab')..createSync(recursive: true);
  for (final n in ['uno', 'file']) {
    File('${sessioni.path}/$n.xsh').writeAsBytesSync(xsh(PredefinitiSsh.host, PredefinitiSsh.porta));
  }
  final archivio = '${tmp.path}/dati/archivio.json';
  final pc = Directory('${tmp.path}/pc')..createSync();
  final server = Directory('${tmp.path}/server')..createSync();
  // lab-user deve poterci scrivere.
  for (final d in [tmp.path, server.path]) {
    Process.runSync('chmod', ['777', d]);
  }
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));
  bool c(String chiave) => k(chiave).evaluate().isNotEmpty;

  testWidgets('file nei due sensi', (t) async {
    t.view
      ..physicalSize = const Size(1440, 1000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);

    Future<void> finche(bool Function() vero, String cosa) async {
      for (var i = 0; i < 200; i++) {
        if (vero()) return;
        await t.pump(const Duration(milliseconds: 100));
      }
      fail('timeout: $cosa');
    }

    Future<void> calma() async {
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    String stato() => t.widget<Text>(k('stato-sftp')).data!;
    Future<void> vai(String pannello, String dove) async {
      await t.tap(k('$pannello:percorso'));
      await t.pump();
      await t.enterText(k('$pannello:percorso'), dove);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await calma();
    }

    Future<void> accedi() async {
      await finche(() => c('cred:password'), 'credenziali');
      await t.enterText(k('cred:password'), PredefinitiSsh.password);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await finche(() => !c('cred:password'), 'credenziali inviate');
    }

    String esito() => t.widget<Text>(k('sftp:esito')).data!;
    Future<void> copia(String pannello, List<String> nomi) async {
      for (final (i, n) in nomi.indexed) {
        if (i > 0) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.tap(k('$pannello:$n'));
        if (i > 0) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pump();
      }
      await t.tap(k('$pannello:copia'));
      await t.pump();
    }

    Archivio.importa(percorso: '${tmp.path}/Sessions')
      ..modificaDato(percorso: 'Lab/file', campo: 'protocollo', valore: 'SFTP')
      ..salvaLocale(percorso: archivio);
    ricordaImpronta(
      archivio: archivio,
      tipo: 'ssh',
      host: PredefinitiSsh.host,
      porta: int.parse(PredefinitiSsh.porta),
      impronta: PredefinitiSsh.impronta,
    );
    await t.pumpWidget(OsfApp(percorsoIniziale: tmp.path, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    if (!c('nodo:Lab/uno')) {
      await t.tap(k('nodo:Lab'));
      await calma();
    }

    // Una scheda SSH, poi i suoi file: nessun secondo accesso.
    await t.tap(k('nodo:Lab/uno'));
    await calma();
    await t.tap(k('apri:Lab/uno'));
    await accedi();
    await finche(() => t.widget<Text>(k('stato-ssh')).data!.contains('Connesso'), 'SSH connesso');
    await t.tap(k('scheda:uno'), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    await t.tap(k('scheda-menu:sftp'));
    await finche(() {
      expect(c('cred:password'), isFalse, reason: 'nessun nuovo accesso');
      return c('stato-sftp') && stato().contains('Connesso');
    }, 'SFTP sulla stessa connessione');
    expect(c('scheda:uno · SFTP'), isTrue);

    // Dal PC al server: un file e una cartella con dentro altro.
    File('${pc.path}/nota.txt').writeAsStringSync('dal PC');
    File('${pc.path}/cartella/sotto/è.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('annidato');
    await vai('PC', pc.path);
    await vai('Server', server.path);
    expect(c('PC:nota.txt') && c('PC:cartella'), isTrue);
    await copia('PC', ['cartella', 'nota.txt']);
    await finche(() => c('sftp:esito'), 'copia sul server');
    expect(esito(), 'Copiati 2 file');
    expect(File('${server.path}/nota.txt').readAsStringSync(), 'dal PC');
    expect(File('${server.path}/cartella/sotto/è.txt').readAsStringSync(), 'annidato');
    await finche(() => c('Server:nota.txt') && c('Server:cartella'), 'pannello aggiornato');

    // Gia' presente: di partenza si salta, e la scelta si cambia per file.
    File('${pc.path}/nota.txt').writeAsStringSync('dal PC, nuovo');
    await copia('PC', ['nota.txt']);
    await finche(() => c('conflitti:procedi'), 'conflitto');
    await t.tap(k('conflitti:procedi'));
    await finche(() => c('sftp:esito'), 'saltato');
    expect(esito(), contains('1 file già presente saltato'));
    expect(File('${server.path}/nota.txt').readAsStringSync(), 'dal PC');
    await copia('PC', ['nota.txt']);
    await finche(() => c('conflitti:procedi'), 'conflitto');
    await t.tap(k('conflitto:nota.txt'));
    await t.pumpAndSettle();
    await t.tap(find.text('Sovrascrivi').last);
    await t.pumpAndSettle();
    await t.tap(k('conflitti:procedi'));
    await finche(() => c('sftp:esito'), 'sovrascritto');
    expect(File('${server.path}/nota.txt').readAsStringSync(), 'dal PC, nuovo');

    // Dal server al PC, entrando in una cartella con la tastiera e tornando su.
    File('${server.path}/cartella/log.txt').writeAsStringSync('dal server');
    await t.tap(k('Server:cartella'));
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await finche(() => c('Server:log.txt'), 'cartella aperta');
    await copia('Server', ['log.txt']);
    await finche(() => File('${pc.path}/log.txt').existsSync() && c('sftp:esito'), 'copia sul PC');
    expect(File('${pc.path}/log.txt').readAsStringSync(), 'dal server');
    await finche(() => c('PC:log.txt'), 'pannello del PC aggiornato');
    await t.tap(k('Server:log.txt'));
    await t.sendKeyEvent(LogicalKeyboardKey.backspace);
    await finche(() => c('Server:nota.txt'), 'cartella superiore');

    // Tasto destro sui file del server.
    Future<void> menu(String chiave, String azione) async {
      await t.tap(k(chiave), buttons: kSecondaryMouseButton);
      await calma();
      await t.tap(k('sftp-menu:$azione'));
      await calma();
    }

    // Rinomina: un nome gia' preso resta nella finestra con il motivo.
    await menu('Server:nota.txt', 'rinomina');
    await t.enterText(k('rinomina:nome'), 'cartella');
    await t.tap(k('rinomina:conferma'));
    await finche(() => c('rinomina:errore'), 'nome preso');
    await t.enterText(k('rinomina:nome'), 'appunti.txt');
    await t.tap(k('rinomina:conferma'));
    await finche(() => c('Server:appunti.txt'), 'rinominato');
    expect(File('${server.path}/appunti.txt').readAsStringSync(), 'dal PC, nuovo');
    expect(File('${server.path}/nota.txt').existsSync(), isFalse);

    // Copia e incolla: nella stessa cartella con un altro nome, poi in un'altra, poi sul PC.
    await menu('Server:appunti.txt', 'copia');
    await menu('Server:appunti.txt', 'incolla');
    await finche(() => c('Server:appunti (2).txt') && c('sftp:esito'), 'duplicato');
    await vai('Server', '${server.path}/cartella');
    await menu('Server:log.txt', 'incolla');
    await finche(() => c('Server:appunti.txt') && c('sftp:esito'), 'incollato in un\'altra cartella');
    expect(File('${server.path}/cartella/appunti.txt').readAsStringSync(), 'dal PC, nuovo');
    await menu('PC:log.txt', 'incolla');
    await finche(() => c('PC:appunti.txt') && c('sftp:esito'), 'incollato sul PC');
    expect(File('${pc.path}/appunti.txt').readAsStringSync(), 'dal PC, nuovo');
    // Sul PC non si rinomina e non si elimina.
    await t.tap(k('PC:log.txt'), buttons: kSecondaryMouseButton);
    await calma();
    expect(c('sftp-menu:copia'), isTrue);
    expect(c('sftp-menu:elimina') || c('sftp-menu:rinomina'), isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await calma();

    // Elimina: Canc e Invio non bastano, serve il pulsante.
    await vai('Server', server.path);
    await t.tap(k('Server:cartella'));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await finche(() => c('elimina:conferma'), 'conferma');
    expect(t.widget<Text>(k('elimina:quanto')).data, 'In tutto 3 file e 2 cartelle, compreso il contenuto.');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await finche(() => !c('elimina:conferma'), 'annullata');
    await calma();
    expect(Directory('${server.path}/cartella').existsSync(), isTrue);
    await menu('Server:cartella', 'elimina');
    await finche(() => c('elimina:conferma'), 'conferma');
    await t.tap(k('elimina:conferma'));
    await finche(() => c('sftp:esito') && !c('Server:cartella'), 'eliminata');
    expect(esito(), 'Eliminati 5 elementi');
    expect(Directory('${server.path}/cartella').existsSync(), isFalse);
    expect(File('${server.path}/appunti.txt').existsSync(), isTrue);

    // Una cartella che non c'e': il motivo, e si resta dov'eravamo.
    await vai('Server', '${server.path}/manca');
    await finche(() => c('Server:errore'), 'errore');
    expect(c('Server:appunti.txt'), isTrue);

    // Annullata a meta': sul server non resta niente, nemmeno il file provvisorio.
    final grande = File('${pc.path}/grande.bin').openSync(mode: FileMode.write)..truncateSync(3 << 30);
    grande.closeSync();
    await t.tap(k('PC:aggiorna'));
    await finche(() => c('PC:grande.bin'), 'file grande');
    await copia('PC', ['grande.bin']);
    await finche(
      () => server.listSync().any((f) => f.path.endsWith('.parte') && f.statSync().size > 0),
      'copia in corso',
    );
    // Chiudere la scheda adesso chiede conferma.
    await t.tap(k('chiudi:uno · SFTP'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('copia di file in corso'), findsOneWidget);
    await t.tap(find.text('Annulla').last);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(k('sftp:annulla'));
    await finche(() => c('sftp:esito'), 'annullata');
    expect(esito(), contains('Copia annullata'));
    expect(server.listSync().map((f) => f.uri.pathSegments.lastWhere((s) => s.isNotEmpty)).toSet(), {
      'appunti.txt',
      'appunti (2).txt',
    });

    // Bloccata: il contenuto non si vede e da qui non parte nulla.
    await t.tap(k('scheda:uno · SFTP'), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    await t.tap(k('scheda-menu:blocca-sessione'));
    await calma();
    await t.enterText(k('blocco:password'), 'temporanea');
    await t.enterText(k('blocco:ripeti'), 'temporanea');
    await t.tap(k('vault:conferma'));
    await finche(() => c('bloccata:uno · SFTP'), 'scheda bloccata');
    await calma();
    expect(k('Server:appunti.txt').hitTestable(), findsNothing);
    expect(k('PC:copia').hitTestable(), findsNothing);

    // Una sessione di tipo SFTP dall'albero, con il suo accesso; la connessione caduta si vede.
    await t.tap(k('nodo:Lab/file'));
    await calma();
    await t.tap(k('apri:Lab/file'));
    await accedi();
    await finche(() => c('stato-sftp') && stato().contains('Connesso'), 'sessione SFTP');
    expect(c('scheda:file'), isTrue);
    await finche(() => t.widget<TextField>(k('Server:percorso')).controller!.text.startsWith('/home'), 'casa');
    Process.runSync('pkill', ['-P', const String.fromEnvironment('OSF_SSH_PID')]);
    await finche(() => stato().contains('Disconnesso'), 'connessione caduta');
    // «Riconnetti» sulla stessa scheda.
    await t.tap(k('scheda:file'), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    await t.tap(k('scheda-menu:riconnetti'));
    await accedi();
    await finche(() => stato().contains('Connesso'), 'riconnessa');
    expect(find.byType(PaginaSftp), findsWidgets);
  });
}
