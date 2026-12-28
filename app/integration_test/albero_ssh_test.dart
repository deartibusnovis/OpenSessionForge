// Prova end-to-end dell'apertura dall'albero: import di una cartella sintetica con una sessione
// verso l'sshd di laboratorio, doppio clic, impronta confermata al primo uso, password chiesta
// alla connessione, shell; alla seconda apertura l'impronta e' gia' nota.
// Si attiva con i --dart-define OSF_SSH_* (vedi tool/prova_terminale.sh e .ps1).

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:xterm/xterm.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

import 'copia_da_fuori.dart';

/// Selettore «Salva con nome» finto: risponde sempre con lo stesso file.
class _SalvaFinto extends FileSelectorPlatform {
  _SalvaFinto(this.percorso);
  final String percorso;
  String? proposto;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    proposto = options.suggestedName;
    return FileSaveLocation(percorso);
  }
}

/// File .xsh sintetico (UTF-16 LE con BOM), nessun segreto.
Uint8List xsh(String host, String porta, {String protocollo = 'SSH', String profilo = ''}) {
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
    if (profilo.isNotEmpty) ...['UseAuthProfile=1', 'AuthProfile=$profilo'],
  ].join('\r\n');
  final b = BytesBuilder()..add([0xff, 0xfe]);
  for (final u in testo.codeUnits) {
    b.add([u & 0xff, u >> 8]);
  }
  return b.toBytes();
}

/// Chiave di laboratorio senza passphrase, generata da tool/prova_terminale.sh.
const chiaveLab = String.fromEnvironment('OSF_SSH_CHIAVE');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-albero-ssh-');
  final sep = Platform.pathSeparator;
  final archivio = '${tmp.path}${sep}dati${sep}archivio.json';
  final sessioni = Directory('${tmp.path}${sep}Sessions${sep}Lab')..createSync(recursive: true);
  File('${sessioni.path}${sep}sshd.xsh').writeAsBytesSync(xsh(PredefinitiSsh.host, PredefinitiSsh.porta));
  if (chiaveLab.isNotEmpty) {
    File('${sessioni.path}${sep}chiave.xsh')
        .writeAsBytesSync(xsh(PredefinitiSsh.host, PredefinitiSsh.porta, profilo: 'LabChiave'));
  }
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
    for (final v in ['File', 'Importa', 'importa-sessioni']) {
      await t.tap(find.byKey(Key('menu:$v')));
      await t.pumpAndSettle();
    }
    await t.tap(find.byKey(const Key('cartella-sessions')));
    await t.pumpAndSettle();
    expect(t.state<TerminalViewState>(vista).hasInputConnection, isFalse, reason: 'focus al campo cartella');
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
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
    // Finestra stretta: le schede vanno a capo, tutte visibili, e il terminale perde righe.
    final righe = terminal.viewHeight;
    double y(String titolo) => t.getTopLeft(find.byKey(Key('scheda:$titolo'))).dy;
    expect(y('rdp-ko (2)'), y('sshd'));
    await t.binding.setSurfaceSize(const Size(900, 720));
    await t.pumpAndSettle();
    expect(y('rdp-ko (2)'), greaterThan(y('sshd')));
    expect(t.getTopRight(find.byKey(const Key('scheda:rdp-ko (2)'))).dx, lessThanOrEqualTo(900));
    final strette = terminal.viewHeight;
    await t.binding.setSurfaceSize(null);
    await t.pumpAndSettle();
    expect(terminal.viewHeight, righe);
    expect(strette, isNot(righe));

    expect(
      t.getCenter(find.byKey(const Key('chiudi:rdp-ko'))).dx,
      lessThan(
        t.getTopLeft(find.descendant(of: find.byKey(const Key('scheda:rdp-ko')), matching: find.text('rdp-ko'))).dx,
      ),
      reason: 'la x sta a sinistra del nome',
    );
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

    if (chiaveLab.isEmpty) return;
    // Profilo completo con chiave senza passphrase: connessione diretta, nessuna finestra.
    compilaProfilo(archivio: archivio, nome: 'LabChiave', utente: 'lab-user', metodo: 'chiave', chiave: chiaveLab);
    Future<Terminal> diretta() async {
      await apri(t, 'Lab/chiave');
      await attendi(t, find.byType(PaginaTerminale), 'scheda');
      final term = (t.state<State<PaginaTerminale>>(find.byType(PaginaTerminale)) as dynamic).terminal as Terminal;
      for (var i = 0; i < 150 && !term.buffer.getText().contains('\$'); i++) {
        await t.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const Key('cred:utente')), findsNothing, reason: 'nessuna finestra di credenziali');
      }
      expect(term.buffer.getText(), contains('\$'));
      return term;
    }

    var term = await diretta();
    // Ctrl+rotella: carattere piu' grande, meno colonne, e il server lo sa; Ctrl+0 ripristina.
    final colonne = term.viewWidth;
    final centro = t.getCenter(find.byType(TerminalView));
    final mouse = TestPointer(7, PointerDeviceKind.mouse)..hover(centro);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    for (var i = 0; i < 5; i++) {
      await t.sendEventToBinding(mouse.scroll(const Offset(0, -100)));
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(term.viewWidth, lessThan(colonne));
    term.textInput('stty size\r');
    final attesa = '${term.viewHeight} ${term.viewWidth}';
    for (var i = 0; i < 50 && !term.buffer.getText().contains(attesa); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(term.buffer.getText(), contains(attesa));
    await t.tap(find.byType(TerminalView));
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.digit0);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(term.viewWidth, colonne);

    // Ctrl+A arriva al server (inizio riga); seleziona tutto e copia passano dal menu.
    Future<void> con(LogicalKeyboardKey tenuto, LogicalKeyboardKey k) async {
      await t.sendKeyDownEvent(tenuto);
      await t.sendKeyEvent(k);
      await t.sendKeyUpEvent(tenuto);
      await t.pump(const Duration(milliseconds: 200));
    }

    Future<void> ctrl(LogicalKeyboardKey k) => con(LogicalKeyboardKey.controlLeft, k);

    term.textInput('riga-\$((6*7))');
    await t.pump(const Duration(milliseconds: 300));
    await ctrl(LogicalKeyboardKey.keyA);
    term.textInput('echo inizio-\r');
    for (var i = 0; i < 50 && !term.buffer.getText().contains('inizio-riga-42'); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(term.buffer.getText(), contains('inizio-riga-42'));
    for (final v in ['Modifica', 'Seleziona tutto', 'Modifica', 'Copia']) {
      await t.tap(find.byKey(Key('menu:$v')));
      await t.pumpAndSettle();
    }
    expect((await Clipboard.getData(Clipboard.kTextPlain))?.text, contains('inizio-riga-42'));
    expect(
      t.state<TerminalViewState>(find.byType(TerminalView)).hasInputConnection,
      isTrue,
      reason: 'dopo il menu la tastiera torna al terminale',
    );

    // Ctrl+Ins copia la selezione; senza selezione non tocca gli appunti.
    final selezione = t.widget<TerminalView>(vista).controller!;
    await Clipboard.setData(const ClipboardData(text: 'altro'));
    await ctrl(LogicalKeyboardKey.insert);
    expect((await Clipboard.getData(Clipboard.kTextPlain))?.text, contains('inizio-riga-42'));
    selezione.clearSelection();
    await Clipboard.setData(const ClipboardData(text: 'altro'));
    await ctrl(LogicalKeyboardKey.insert);
    expect((await Clipboard.getData(Clipboard.kTextPlain))?.text, 'altro');

    // Tasto destro: una riga si incolla subito, più righe solo dopo la conferma.
    Future<void> destro() async {
      await t.tap(find.byType(TerminalView), buttons: kSecondaryMouseButton);
      await t.pumpAndSettle();
    }

    Future<void> schermo(String atteso) async {
      for (var i = 0; i < 50 && !term.buffer.getText().contains(atteso); i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(term.buffer.getText(), contains(atteso));
    }

    await Clipboard.setData(const ClipboardData(text: 'echo destro-\$((40+2))'));
    await destro();
    expect(find.byKey(const Key('incolla:conferma')), findsNothing);
    term.textInput('\r');
    await schermo('destro-42');
    await Clipboard.setData(const ClipboardData(text: 'echo multi-\$((1+1))\r\necho multi-\$((2+2))\r\n'));
    await destro();
    expect(find.text('Incollare 2 righe?'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(term.buffer.getText(), isNot(contains('multi-')));
    await destro();
    await t.tap(find.byKey(const Key('incolla:conferma')));
    await t.pumpAndSettle();
    // Con l'incolla protetto la shell aspetta un Invio, senza li esegue da sola.
    term.textInput('\r');
    await schermo('multi-4');
    expect(term.buffer.getText(), contains('multi-2'));

    // Tastiera e menu, con il testo copiato da un altro programma: una riga subito, più righe solo dopo la conferma.
    await copiaDaFuori('echo tasti-\$((40+3))');
    await ctrl(LogicalKeyboardKey.keyV);
    await t.pumpAndSettle();
    term.textInput('\r');
    await schermo('tasti-43');
    // Maiusc+Ins segue la stessa strada, conferma compresa.
    await copiaDaFuori('echo ins-\$((40+4))');
    await con(LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.insert);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('incolla:conferma')), findsNothing);
    term.textInput('\r');
    await schermo('ins-44');
    await copiaDaFuori('echo righe-\$((1+1))\r\necho righe-\$((2+2))\r\n');
    await con(LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.insert);
    await t.pumpAndSettle();
    expect(find.text('Incollare 2 righe?'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(term.buffer.getText(), isNot(contains('righe-')));
    await copiaDaFuori('echo ancora-\$((1+1))\r\necho ancora-\$((2+2))\r\n');
    await ctrl(LogicalKeyboardKey.keyV);
    await t.pumpAndSettle();
    expect(find.text('Incollare 2 righe?'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(term.buffer.getText(), isNot(contains('ancora-')));
    for (final v in ['Modifica', 'Incolla']) {
      await t.tap(find.byKey(Key('menu:$v')));
      await t.pumpAndSettle();
    }
    await t.tap(find.byKey(const Key('incolla:conferma')));
    await t.pumpAndSettle();
    term.textInput('\r');
    await schermo('ancora-4');
    expect(term.buffer.getText(), contains('ancora-2'));

    // Registrazione dal menu del tasto destro: output pulito, niente password con eco spento.
    final registro = File('${tmp.path}${sep}registro.log');
    final finto = _SalvaFinto(registro.path);
    FileSelectorPlatform.instance = finto;
    Future<void> voceScheda(String voce) async {
      await t.tap(find.byKey(const Key('scheda:chiave')), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key('scheda-menu:$voce')));
      await t.pumpAndSettle();
    }

    await voceScheda('registra');
    expect(finto.proposto, startsWith('chiave_'));
    expect(find.byKey(const Key('in-registrazione:chiave')), findsOneWidget);
    // Il terminale mostra il testo digitato solo se l'eco e' attivo.
    term.textInput("printf '\\033[31mrosso-%s\\033[0m\\n' \$((6*7)); read -s x; echo letto-\${#x}\r");
    await t.pump(const Duration(milliseconds: 500));
    term.textInput('SEGRETO-SINTETICO\r');
    for (var i = 0; i < 50 && !term.buffer.getText().contains('letto-17'); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await voceScheda('registra');
    expect(find.byKey(const Key('in-registrazione:chiave')), findsNothing);
    final testo = registro.readAsStringSync();
    expect(testo, contains(RegExp(r'^rosso-42$', multiLine: true)));
    expect(testo, contains('letto-17'));
    expect(testo, isNot(contains('SEGRETO')));
    expect(testo, isNot(contains('\x1b')));
    expect(testo.split('\n').first, contains('printf'), reason: 'la prima riga ha il comando intero');

    // Chiudi tutte con una connessione attiva: conferma con il numero; annullando resta tutto.
    for (final v in ['Schede', 'chiudi-schede', 'chiudi-tutte']) {
      await t.tap(find.byKey(Key('menu:$v')));
      await t.pumpAndSettle();
    }
    expect(find.text('Una connessione è attiva e verrà chiusa.'), findsOneWidget);
    await t.tap(find.text('Annulla').last);
    await t.pumpAndSettle();
    expect(find.byType(PaginaTerminale), findsOneWidget);

    // Lo stesso dal tasto destro dell'area, anche se se ne guarda un'altra: la conferma dice quale.
    for (final v in ['Visualizza', 'aree', 'nuova-area']) {
      await t.tap(find.byKey(Key('menu:$v')));
      await t.pumpAndSettle();
    }
    await t.enterText(find.byKey(const Key('campo-nome')), 'Vuota');
    await t.pump();
    await t.tap(find.byKey(const Key('conferma-nome')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('area:Principale')), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('area-menu:chiudi-schede')));
    await t.pumpAndSettle();
    expect(find.text("Chiudere 1 scheda dell'area «Principale»?"), findsOneWidget);
    expect(find.text('Una connessione è attiva e verrà chiusa.'), findsOneWidget);
    await t.tap(find.text('Annulla').last);
    await t.pumpAndSettle();
    expect(find.byType(PaginaTerminale, skipOffstage: false), findsOneWidget);
    // Senza schede l'area si elimina senza chiedere.
    await t.tap(find.byKey(const Key('area:Vuota')), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('area-menu:elimina')));
    await t.pumpAndSettle();
    expect(find.byType(PaginaTerminale), findsOneWidget);

    // La shell termina da se' (con un codice diverso da zero): la scheda si chiude.
    await t.pump(const Duration(seconds: 2));
    term.textInput('false\r');
    term.textInput('\x04');
    for (var i = 0; i < 100 && find.byType(PaginaTerminale).evaluate().isNotEmpty; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(PaginaTerminale), findsNothing, reason: 'scheda chiusa dopo Ctrl+D');

    // La connessione cade (processo sshd della sessione terminato): la scheda resta con l'output.
    term = await diretta();
    await t.pump(const Duration(seconds: 2));
    await voceScheda('registra');
    term.textInput('echo ultima-\$((6*7)); sleep 1; kill -9 \$PPID\r');
    await attendi(t, find.textContaining('Connessione interrotta'), 'connessione caduta');
    expect(find.byType(PaginaTerminale), findsOneWidget);
    expect(find.text('Connetti'), findsOneWidget);
    expect(find.byKey(const Key('in-registrazione:chiave')), findsNothing, reason: 'si ferma da sola');
    expect(registro.readAsStringSync(), contains('ultima-42'));
    await t.tap(find.byKey(const Key('chiudi:chiave')));
    await t.pumpAndSettle();

    term = await diretta();
    for (final k in ['menu:Schede', 'menu:chiudi-schede', 'menu:chiudi-tutte', 'conferma-chiudi-schede']) {
      await t.tap(find.byKey(Key(k)));
      await t.pumpAndSettle();
    }
    expect(find.byType(PaginaTerminale), findsNothing);
  }, skip: PredefinitiSsh.impronta.isEmpty);

  // Connessione vera con la password letta dal vault in Rust: nessuna finestra di credenziali.
  testWidgets('albero: password dal vault', (t) async {
    final dati = Directory('${tmp.path}${sep}dati-vault')..createSync();
    final archivioVault = '${dati.path}${sep}archivio.json';
    final sessioniVault = Directory('${tmp.path}${sep}SessionsVault${sep}Lab')..createSync(recursive: true);
    File('${sessioniVault.path}${sep}sshd.xsh')
        .writeAsBytesSync(xsh(PredefinitiSsh.host, PredefinitiSsh.porta, profilo: 'LabVault'));
    final a = Archivio.importa(percorso: sessioniVault.parent.path)..salvaLocale(percorso: archivioVault);
    compilaProfilo(archivio: archivioVault, nome: 'LabVault', utente: 'lab-user', metodo: 'password', chiave: '');
    final porta = int.parse(PredefinitiSsh.porta);
    ricordaImpronta(
      archivio: archivioVault,
      tipo: 'ssh',
      host: PredefinitiSsh.host,
      porta: porta,
      impronta: PredefinitiSsh.impronta,
    );
    await creaVault(archivio: archivioVault, principale: 'principale di prova');
    await salvaNelVault(
      rif: RiferimentoVault(
        archivio: archivioVault,
        profilo: 'LabVault',
        sessione: a.connessione(percorso: 'Lab/sshd', archivio: archivioVault).sessione,
      ),
      passphrase: false,
      segreto: PredefinitiSsh.password,
      approvati: [HostVault(protocollo: 'SSH', host: PredefinitiSsh.host, porta: porta)],
    );

    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: tmp.path, percorsoArchivio: archivioVault));
    await t.pumpAndSettle();
    await apri(t, 'Lab/sshd');
    await attendi(t, find.byType(PaginaTerminale), 'scheda');
    final stato = t.state<State<PaginaTerminale>>(find.byType(PaginaTerminale));
    final terminal = (stato as dynamic).terminal as Terminal;
    for (var i = 0; i < 150 && !terminal.buffer.getText().contains('\$'); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(terminal.buffer.getText(), contains('\$'));
    expect(find.byKey(const Key('cred:connetti')), findsNothing);
    // Bloccare il vault non tocca la connessione aperta.
    bloccaVault();
    terminal.textInput('echo vault-\$((6*7))\r');
    for (var i = 0; i < 100 && !terminal.buffer.getText().contains('vault-42'); i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(terminal.buffer.getText(), contains('vault-42'));
  });
}
