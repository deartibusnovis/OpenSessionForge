// Prova end-to-end dell'apertura dall'albero: import di una cartella sintetica con una sessione
// verso l'sshd di laboratorio, doppio clic, impronta confermata al primo uso, password chiesta
// alla connessione, shell; alla seconda apertura l'impronta e' gia' nota.
// Si attiva con i --dart-define OSF_SSH_* (vedi tool/prova_terminale.sh e .ps1).

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:xterm/xterm.dart';

/// File .xsh sintetico (UTF-16 LE con BOM), nessun segreto.
Uint8List xsh(String host, String porta, {String protocollo = 'SSH'}) {
  final testo = [
    '[SessionInfo]',
    'Version=8.0',
    '[CONNECTION]',
    'Host=$host',
    'Port=$porta',
    'Protocol=$protocollo',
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

  final tmp = Directory.systemTemp.createTempSync('osf-albero-ssh-');
  final sep = Platform.pathSeparator;
  final archivio = '${tmp.path}${sep}dati${sep}archivio.json';
  final sessioni = Directory('${tmp.path}${sep}Sessions${sep}Lab')..createSync(recursive: true);
  File('${sessioni.path}${sep}sshd.xsh').writeAsBytesSync(xsh(PredefinitiSsh.host, PredefinitiSsh.porta));
  // Sessione RDP verso un host che non esiste: la connessione fallisce gia' alla sonda.
  File('${sessioni.path}${sep}rdp-ko.xsh').writeAsBytesSync(xsh('nessuno.example.invalid', '3389', protocollo: 'RDP'));
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Future<void> attendi(WidgetTester t, Finder f, String cosa) async {
    for (var i = 0; i < 150; i++) {
      await t.pump(const Duration(milliseconds: 100));
      if (f.evaluate().isNotEmpty) return;
    }
    fail('timeout: $cosa');
  }

  /// Il pulsante ▶ compare sulla riga selezionata (o al passaggio del mouse).
  Future<void> apri(WidgetTester t, String percorso) async {
    await t.tap(find.byKey(Key('nodo:$percorso')));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('apri:$percorso')));
  }

  Future<Terminal> apriEdAccedi(WidgetTester t, {required bool primaVolta}) async {
    await apri(t, 'Lab/sshd');
    await t.pump();
    if (primaVolta) {
      await attendi(t, find.byKey(const Key('conferma-impronta')), 'conferma impronta');
      expect(find.text(PredefinitiSsh.impronta), findsOneWidget, reason: 'impronta mostrata = quella del server');
      await t.tap(find.byKey(const Key('conferma-impronta')));
    }
    await attendi(t, find.byKey(const Key('cred:password')), 'credenziali');
    expect(find.byKey(const Key('conferma-impronta')), findsNothing);
    await t.enterText(find.byKey(const Key('cred:password')), PredefinitiSsh.password);
    // Invio nel campo password equivale a Connetti.
    await t.testTextInput.receiveAction(TextInputAction.done);
    final stato = t.state<State<PaginaTerminale>>(find.byType(PaginaTerminale));
    final terminal = (stato as dynamic).terminal as Terminal;
    for (var i = 0; i < 150; i++) {
      await t.pump(const Duration(milliseconds: 100));
      if (terminal.buffer.getText().contains('\$')) return terminal;
    }
    fail('shell non arrivata: ${terminal.buffer.getText()}');
  }

  testWidgets('albero: apertura SSH con impronta al primo uso e credenziali', (t) async {
    await t.pumpWidget(OsfApp(percorsoIniziale: '${tmp.path}${sep}Sessions', percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('importa')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('conferma-import')));
    await t.pumpAndSettle();

    final terminal = await apriEdAccedi(t, primaVolta: true);
    terminal.textInput('echo albero-\$((6*7))\r');
    for (var i = 0; i < 100 && !terminal.buffer.getText().contains('albero-42'); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(terminal.buffer.getText(), contains('albero-42'));

    // Focus: dopo un clic sull'albero e sul campo cartella, un clic nel terminale lo riprende
    // e riapre la connessione di input (bug visto su Windows).
    final vista = find.byType(TerminalView);
    await t.tap(find.byKey(const Key('nodo:Lab')));
    await t.tap(find.byKey(const Key('cartella-sessions')));
    await t.pumpAndSettle();
    expect(t.state<TerminalViewState>(vista).hasInputConnection, isFalse, reason: 'focus al campo cartella');
    await t.tap(vista);
    await t.pump(const Duration(milliseconds: 200));
    expect(t.state<TerminalViewState>(vista).hasInputConnection, isTrue, reason: 'focus tornato al terminale');

    // Nascondere e rimostrare i pannelli non deve ricreare la scheda (connessione persa).
    for (final k in ['mostra-proprieta', 'mostra-proprieta', 'mostra-albero', 'mostra-albero']) {
      await t.tap(find.byKey(Key(k)));
      await t.pumpAndSettle();
    }
    expect(find.text('Connetti'), findsNothing, reason: 'sessione ancora connessa');
    terminal.textInput('echo ancora-\$((6*7))\r');
    for (var i = 0; i < 100 && !terminal.buffer.getText().contains('ancora-42'); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(terminal.buffer.getText(), contains('ancora-42'));

    // Due aperture di una RDP che fallisce non toccano la scheda SSH gia' connessa.
    for (var n = 0; n < 2; n++) {
      await apri(t, 'Lab/rdp-ko');
      await attendi(t, find.textContaining('Errore'), 'errore RDP');
      // Oltre il tempo del doppio clic: il clic successivo non va letto come doppio.
      await t.pump(const Duration(milliseconds: 400));
    }
    await t.tap(find.byKey(const Key('scheda:sshd')));
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(PaginaTerminale, skipOffstage: false),
        matching: find.text('Connetti', skipOffstage: false),
      ),
      findsNothing,
      reason: 'SSH ancora connessa dopo le RDP fallite',
    );
    terminal.textInput('echo dopo-rdp\r');
    for (var i = 0; i < 100 && !terminal.buffer.getText().contains('dopo-rdp\r\n'); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(terminal.buffer.getText(), contains('dopo-rdp'));
    expect(find.byKey(const Key('scheda:rdp-ko (2)')), findsOneWidget, reason: 'seconda apertura numerata');
    await t.tap(find.byKey(const Key('chiudi:rdp-ko')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chiudi:rdp-ko (2)')));
    await t.pumpAndSettle();
    expect(File('${tmp.path}${sep}dati${sep}known_hosts.json').readAsStringSync(), contains(PredefinitiSsh.impronta));

    // Recenti: la sessione aperta per ultima e' in cima e si riapre da li'.
    expect(find.byKey(const Key('recente:Lab/rdp-ko')), findsOneWidget);
    expect(find.byKey(const Key('recente:Lab/sshd')), findsOneWidget);
    expect(
      t.getTopLeft(find.byKey(const Key('recente:Lab/rdp-ko'))).dy,
      lessThan(t.getTopLeft(find.byKey(const Key('recente:Lab/sshd'))).dy),
    );
    expect(
      File('${tmp.path}${sep}dati${sep}ui.json').readAsStringSync(),
      contains('"recenti":["Lab/rdp-ko","Lab/sshd"]'),
    );

    // Chiusura della scheda (chiude la connessione) e riapertura: impronta gia' nota.
    await t.tap(find.byKey(const Key('chiudi:sshd')));
    await t.pumpAndSettle();
    expect(find.byType(PaginaTerminale), findsNothing);
    await apriEdAccedi(t, primaVolta: false);
    await t.tap(find.byKey(const Key('chiudi:sshd')));
    await t.pumpAndSettle();
  }, skip: PredefinitiSsh.impronta.isEmpty);
}
