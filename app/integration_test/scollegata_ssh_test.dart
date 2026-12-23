// Una sessione SSH caduta diventa grigia, anche se e' caduta mentre era bloccata (R11, R15), e
// riprende i colori solo quando e' di nuovo collegata.
// Si attiva con i --dart-define OSF_SSH_* (vedi tool/prova_terminale.sh).

import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vista.dart';
import 'package:xterm/xterm.dart';

import 'albero_ssh_test.dart' show xsh;

/// Dove salvare le schermate da guardare a mano; vuoto = nessuna.
const _schermate = String.fromEnvironment('OSF_SCHERMATE');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-scollegata-ssh-');
  final sep = Platform.pathSeparator;
  final sessioni = Directory('${tmp.path}${sep}Sessions${sep}Lab')..createSync(recursive: true);
  for (final n in ['uno', 'due']) {
    File('${sessioni.path}$sep$n.xsh').writeAsBytesSync(xsh(PredefinitiSsh.host, PredefinitiSsh.porta));
  }
  final archivio = '${tmp.path}${sep}dati${sep}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));
  bool c(String chiave) => k(chiave).evaluate().isNotEmpty;

  testWidgets('sessione SSH scollegata in grigio', (t) async {
    t.view
      ..physicalSize = const Size(1440, 900)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    ricordaImpronta(
      archivio: archivio,
      tipo: 'ssh',
      host: PredefinitiSsh.host,
      porta: int.parse(PredefinitiSsh.porta),
      impronta: PredefinitiSsh.impronta,
    );
    Archivio.importa(percorso: '${tmp.path}${sep}Sessions').salvaLocale(percorso: archivio);
    await t.pumpWidget(OsfApp(percorsoIniziale: tmp.path, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    if (!c('nodo:Lab/uno')) {
      await t.tap(k('nodo:Lab'));
      await t.pumpAndSettle();
    }

    Future<void> attendi(bool Function() vero, String cosa) async {
      for (var i = 0; i < 200; i++) {
        if (vero()) return;
        await t.pump(const Duration(milliseconds: 100));
      }
      fail('timeout: $cosa');
    }

    Future<Terminal> entra() async {
      await attendi(() => c('cred:password'), 'credenziali');
      await t.enterText(k('cred:password'), PredefinitiSsh.password);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump(const Duration(milliseconds: 100));
      return (t.state<State<PaginaTerminale>>(find.byType(PaginaTerminale).last) as dynamic).terminal as Terminal;
    }

    Future<Terminal> apri(String nome) async {
      await t.tap(k('nodo:Lab/$nome'));
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(k('apri:Lab/$nome'));
      final term = await entra();
      await attendi(() => term.buffer.getText().contains('\$'), 'shell di $nome');
      return term;
    }

    /// Differenza massima tra rosso, verde e blu nei pixel del terminale di `term`: 0 = tutto grigio.
    /// Senza il bordo, dove i pixel si mescolano col divisore.
    Future<int> colore(Terminal term) async {
      final vista = find.byWidgetPredicate((w) => w is TerminalView && w.terminal == term);
      final radice = t.binding.renderViews.first;
      final foto = await (radice.debugLayer! as OffsetLayer).toImage(t.getRect(vista).deflate(2));
      final dati = (await foto.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      foto.dispose();
      var massimo = 0;
      for (var i = 0; i < dati.length; i += 4) {
        final (r, g, b) = (dati[i], dati[i + 1], dati[i + 2]);
        massimo = max(massimo, max(r, max(g, b)) - min(r, min(g, b)));
      }
      return massimo;
    }

    Future<void> fotografa(String nome) async {
      if (_schermate.isEmpty) return;
      final foto = await (t.binding.renderViews.first.debugLayer! as OffsetLayer).toImage(
        Offset.zero & const Size(1440, 900),
        pixelRatio: 2,
      );
      final png = (await foto.toByteData(format: ui.ImageByteFormat.png))!;
      File('$_schermate$sep$nome.png').writeAsBytesSync(png.buffer.asUint8List());
    }

    final uno = await apri('uno');
    // Un riquadro a destra per la seconda sessione.
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyE);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    final due = await apri('due');
    for (final x in [uno, due]) {
      x.textInput("printf '\\033[41mrosso\\033[0m \\033[32mverde\\033[0m pronta-%s\\n' \$((6*7))\r");
      await attendi(() => x.buffer.getText().contains('pronta-42'), 'testo colorato');
    }
    await t.pump(const Duration(milliseconds: 300));
    expect((c('scollegata:uno'), c('scollegata:due')), (false, false));
    expect(await colore(uno), greaterThan(80));
    expect(await colore(due), greaterThan(80));
    await fotografa('collegate');

    // «due» cade mentre e' bloccata: la scheda e' grigia subito, il terminale quando si sblocca.
    await t.tap(k('blocca:due'));
    await attendi(() => c('blocco:password'), 'richiesta della password');
    await t.enterText(k('blocco:password'), 'temp-1');
    await t.enterText(k('blocco:ripeti'), 'temp-1');
    await t.tap(k('vault:conferma'));
    await attendi(() => c('bloccata:due'), 'bloccata');
    await t.pumpAndSettle();
    Process.runSync('pkill', ['-P', const String.fromEnvironment('OSF_SSH_PID')]);
    await attendi(() => c('scollegata:uno') && c('scollegata:due'), 'cadute');
    expect(find.text('La connessione è chiusa.'), findsOneWidget);
    await t.enterText(find.byWidgetPredicate((w) => '${w.key}'.contains('sblocco:scheda-')), 'temp-1');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await attendi(() => !c('bloccata:due'), 'sbloccata');
    await t.pumpAndSettle();
    for (final x in [uno, due]) {
      expect(await colore(x), lessThan(4), reason: 'tutto grigio');
      expect(x.buffer.getText(), contains('pronta-42'), reason: 'il contenuto resta');
    }
    final stati = t.widgetList<Text>(k('stato-ssh')).map((x) => x.data);
    expect(stati, everyElement(contains('Connessione interrotta')));
    // Il riquadro attivo si riconosce ancora, ma senza blu.
    final bordo = t.widget<DecoratedBox>(k('riquadro-attivo')).decoration as BoxDecoration;
    expect(bordo.border!.top.color, Osf.grigio);
    await fotografa('scollegate');

    // Riconnessa, «due» riprende i colori; «uno» resta grigia.
    await t.tap(k('scheda:due'), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    await t.tap(k('scheda-menu:riconnetti'));
    await attendi(() => c('cred:password'), 'credenziali');
    expect(c('scollegata:due'), isTrue, reason: 'grigia finché non è collegata');
    await entra();
    await attendi(() => !c('scollegata:due'), 'ricollegata');
    await t.pumpAndSettle();
    expect(await colore(due), greaterThan(80));
    expect(await colore(uno), lessThan(4));
    expect(find.byWidgetPredicate((w) => w is Spento && w.attivo), findsOneWidget);
    await fotografa('ricollegata');
  }, skip: PredefinitiSsh.impronta.isEmpty);
}
