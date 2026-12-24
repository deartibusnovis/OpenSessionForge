// Blocco di una sessione SSH vera (R15): il server continua a lavorare, ma tasti, incolla e passi
// dopo il login non lo raggiungono e il contenuto non si vede.
// Si attiva con i --dart-define OSF_SSH_* (vedi tool/prova_terminale.sh e .ps1).

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/blocco.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/passi.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:xterm/xterm.dart';

import 'albero_ssh_test.dart' show xsh;
import 'riga_proprieta.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-blocco-ssh-');
  final sep = Platform.pathSeparator;
  final sessioni = Directory('${tmp.path}${sep}Sessions${sep}Lab')..createSync(recursive: true);
  for (final n in ['uno', 'due']) {
    File('${sessioni.path}$sep$n.xsh').writeAsBytesSync(xsh(PredefinitiSsh.host, PredefinitiSsh.porta));
  }
  final archivio = '${tmp.path}${sep}dati${sep}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));

  testWidgets('sessione SSH bloccata', (t) async {
    var avanti = Duration.zero;
    creaOrologio = () => Orologio(sistema: () => DateTime.now().add(avanti));
    ricordaImpronta(
      archivio: archivio,
      tipo: 'ssh',
      host: PredefinitiSsh.host,
      porta: int.parse(PredefinitiSsh.porta),
      impronta: PredefinitiSsh.impronta,
    );
    PassoLogin passo(String attendi, String testo) => PassoLogin(
      id: nuovoIdPasso(),
      attendi: attendi,
      testo: testo,
      segreto: false,
      dalProfilo: false,
      conferma: false,
      aCapo: true,
    );
    Archivio.importa(percorso: '${tmp.path}${sep}Sessions')
      ..applicaPassi(
        percorso: 'Lab/due',
        modo: ModoPassi.propria,
        passi: [passo('', "sleep 4; read -p 'pron''to: ' x"), passo('pronto:', 'passo-partito')],
        timeout: 30,
        portata: 'cartella',
      )
      ..applica(percorso: 'Lab', proprieta: 'gruppo', valore: 'Lab', portata: 'cartella')
      ..salvaLocale(percorso: archivio);
    await t.pumpWidget(OsfApp(percorsoIniziale: tmp.path, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    if (k('nodo:Lab/uno').evaluate().isEmpty) {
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

    Future<void> menu(List<String> voci) async {
      for (final v in voci) {
        await t.tap(k('menu:$v'));
        await t.pumpAndSettle();
      }
    }

    MenuItemButton voce(String id) => t.widget<MenuItemButton>(k('menu:$id'));

    Future<Terminal> apri(String nome) async {
      await t.tap(k('nodo:Lab/$nome'));
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(k('apri:Lab/$nome'));
      await attendi(() => k('cred:password').evaluate().isNotEmpty, 'credenziali');
      await t.enterText(k('cred:password'), PredefinitiSsh.password);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump(const Duration(milliseconds: 100));
      return (t.state<State<PaginaTerminale>>(find.byType(PaginaTerminale).last) as dynamic).terminal as Terminal;
    }

    var term = await apri('uno');
    String testo() => term.buffer.getText();
    await attendi(() => testo().contains('\$'), 'shell');
    final vista = t.state<TerminalViewState>(find.byType(TerminalView));
    final colonne = term.viewWidth;

    String scheda() => (t.widget<ModuloSblocco>(find.byType(ModuloSblocco))).chiave;
    var nome = 'uno';
    bool bloccata() => k('bloccata:$nome').evaluate().isNotEmpty;
    Future<void> prova(String password) async {
      await t.enterText(k('sblocco:${scheda()}'), password);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      await attendi(() => find.text('Attendi...').evaluate().isEmpty, 'verifica');
      await t.pump(const Duration(milliseconds: 100));
    }

    // Un lavoro in corso, che deve continuare anche a scheda bloccata.
    term.textInput('for i in \$(seq 1 600); do echo tic-\$i; sleep 0.1; done &\r');
    await attendi(() => testo().contains('tic-3'), 'lavoro avviato');

    // Blocco dalla scorciatoia, con password temporanea.
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await attendi(() => k('blocco:password').evaluate().isNotEmpty, 'richiesta della password');
    await t.enterText(k('blocco:password'), 'temp-1');
    await t.enterText(k('blocco:ripeti'), 'temp-1');
    await t.tap(k('vault:conferma'));
    await attendi(bloccata, 'scheda bloccata');
    await t.pump(const Duration(milliseconds: 300));

    // Coperta: niente tastiera né mouse, stessa misura, nessuna azione dal menu.
    expect(vista.hasInputConnection, isFalse);
    expect(find.byType(TerminalView).hitTestable(), findsNothing);
    expect(term.viewWidth, colonne);
    final prima = testo();
    expect(prima, contains('tic-'));
    expect(find.semantics.byLabel(RegExp('tic-')), findsNothing);
    await Clipboard.setData(const ClipboardData(text: 'echo incollato-\$((6*7))'));
    await menu(['Modifica']);
    for (final v in ['Copia', 'Incolla', 'Seleziona tutto']) {
      expect(voce(v).onPressed, isNull, reason: v);
    }
    await menu(['Modifica']);
    // Nemmeno da tastiera.
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.insert);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump(const Duration(milliseconds: 300));
    await menu(['Schede']);
    for (final v in ['registra', 'blocca-sessione']) {
      expect(voce(v).onPressed, isNull, reason: v);
    }
    for (final (sotto, v) in [
      ('Connessione', 'riesegui-passi'),
      ('duplica-scheda', 'duplica'),
      ('duplica-scheda', 'duplica-nuova'),
    ]) {
      if (k('menu:$v').evaluate().isEmpty) await menu([sotto]);
      expect(voce(v).onPressed, isNull, reason: v);
    }
    // «Invia a» la mostra tra chi resta fuori.
    await menu(['invia']);
    expect(t.widget<Text>(find.byKey(const Key('invia:escluse'))).data, contains('(bloccata)'));
    expect(find.text('Attendi...'), findsNothing);
    await t.tap(find.byKey(const Key('componi:chiudi')));
    await t.pumpAndSettle();

    // Anche chi scavalca la copertura si ferma prima del server.
    term.textInput('echo digitato-\$((6*7))\r');
    term.paste('echo incollato-\$((6*7))\r');
    term.keyInput(TerminalKey.enter);
    await attendi(() => testo().split('tic-').length > prima.split('tic-').length + 5, 'il lavoro continua');
    expect(testo(), isNot(contains('digitato')));
    expect(testo(), isNot(contains('incollato')));

    // Password errata, poi giusta: si torna al terminale con la tastiera.
    await prova('sbagliata');
    expect(bloccata(), isTrue);
    expect(find.textContaining('Password errata'), findsOneWidget);
    await prova('temp-1');
    await attendi(() => !bloccata(), 'sbloccata');
    await attendi(() => vista.hasInputConnection, 'tastiera al terminale');
    expect(testo(), isNot(contains('digitato')), reason: 'l\'input scartato non arriva dopo');
    term.textInput('kill %1; echo libera-\$((6*7))\r');
    await attendi(() => testo().contains('libera-42'), 'terminale sbloccato');

    // Inattività ereditata dalla cartella: si apre con la password principale.
    await creaVault(archivio: archivio, principale: 'principale-di-prova');
    await t.tap(k('nodo:Lab'));
    await t.pump(const Duration(milliseconds: 400));
    await inVistaProprieta(t, 'modifica:$proprietaBlocco');
    await t.pumpAndSettle();
    await t.tap(k('modifica:$proprietaBlocco'));
    await t.pumpAndSettle();
    await t.tap(k('vai-anteprima'));
    await t.pumpAndSettle();
    await t.tap(k('applica'));
    await t.pumpAndSettle();
    avanti += const Duration(minutes: 4);
    await t.pump(const Duration(seconds: 2));
    expect(bloccata(), isFalse);
    avanti += const Duration(minutes: 2);
    await attendi(bloccata, 'blocco per inattività');
    await prova('temp-1');
    expect(bloccata(), isTrue);
    await prova('principale-di-prova');
    await attendi(() => !bloccata(), 'sbloccata con la principale');

    // Il tempo passa anche per una sessione in un'area di lavoro che non si vede.
    await menu(['Visualizza', 'aree', 'nuova-area']);
    await t.enterText(k('campo-nome'), 'Casa');
    await t.pump();
    await t.tap(k('conferma-nome'));
    await t.pumpAndSettle();
    expect(k('scheda:uno'), findsNothing);
    avanti += const Duration(minutes: 6);
    await t.pump(const Duration(seconds: 2));
    term.textInput('echo nascosta-\$((6*7))\r');
    await t.tap(k('area:Principale'));
    await attendi(bloccata, 'bloccata nell\'area nascosta');
    await t.pumpAndSettle();
    await prova('principale-di-prova');
    await attendi(() => !bloccata(), 'sbloccata dopo l\'area');
    term.textInput('echo dopo-\$((6*7))\r');
    await attendi(() => testo().contains('dopo-42'), 'terminale sbloccato');
    expect(testo(), isNot(contains('nascosta')));

    // Chiudere una scheda bloccata e collegata chiede conferma.
    await t.tap(k('blocca:uno'));
    await attendi(() => k('blocco:password').evaluate().isNotEmpty, 'richiesta');
    await t.tap(k('vault:conferma'));
    await attendi(bloccata, 'bloccata con la sola principale');
    await t.pumpAndSettle();
    await t.tap(k('chiudi:uno'));
    await t.pumpAndSettle();
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(k('scheda:uno'), findsOneWidget);
    // Lo stesso con la X nella barra del titolo (la pagina coperta ha la sua, sotto).
    await t.tap(k('chiudi-riquadro:uno').hitTestable());
    await t.pumpAndSettle();
    await t.tap(k('conferma-chiudi-schede'));
    await t.pumpAndSettle();
    expect(k('scheda:uno'), findsNothing);

    // Bloccata con un passo in attesa: il passo si ferma e non parte allo sblocco.
    nome = 'due';
    term = await apri('due');
    await attendi(() => testo().contains('sleep 4'), 'primo passo inviato');
    await t.tap(k('blocca:due'));
    await attendi(() => k('blocco:password').evaluate().isNotEmpty, 'richiesta');
    await t.tap(k('vault:conferma'));
    await attendi(bloccata, 'bloccata durante i passi');
    await attendi(() => testo().contains('pronto:'), 'prompt atteso dal passo');
    await t.pump(const Duration(seconds: 2));
    await prova('principale-di-prova');
    await attendi(() => !bloccata(), 'sbloccata');
    await t.pump(const Duration(seconds: 1));
    expect(testo(), isNot(contains('passo-partito')));
    expect(t.widget<Text>(k('passi:stato')).data, contains('fermata'));

    // Il gruppo intero: nessuna delle due sessioni riceve, poi si riaprono insieme.
    final due = term;
    due.textInput('x\r');
    nome = 'uno';
    term = await apri('uno');
    await attendi(() => testo().contains('\$'), 'seconda shell');
    Future<void> gruppo(String voce) async {
      await t.tap(k('gruppo:Lab'), buttons: kSecondaryMouseButton);
      await t.pumpAndSettle();
      await t.tap(k('scheda-menu:$voce'));
      await t.pumpAndSettle();
    }

    await gruppo('blocca-gruppo');
    await t.enterText(k('blocco:password'), 'temp-2');
    await t.enterText(k('blocco:ripeti'), 'temp-2');
    await t.tap(k('vault:conferma'));
    await attendi(() => bloccata() && k('bloccata:due').evaluate().isNotEmpty, 'gruppo bloccato');
    await t.pumpAndSettle();
    for (final x in [term, due]) {
      x.textInput('echo scartato-\$((6*7))\r');
    }
    await t.pump(const Duration(seconds: 1));
    await gruppo('sblocca-gruppo');
    await t.enterText(k('sblocco:insieme'), 'temp-2');
    await t.tap(k('vault:conferma'));
    await attendi(() => !bloccata() && k('bloccata:due').evaluate().isEmpty, 'gruppo sbloccato');
    for (final x in [term, due]) {
      x.textInput('echo arriva-\$((6*7))\r');
      await attendi(() => x.buffer.getText().contains('arriva-42'), 'sessione sbloccata');
      expect(x.buffer.getText(), isNot(contains('scartato')));
    }

    // Il tempo ereditato dalla cartella è in comune: chi lavora in «uno» tiene aperta anche «due».
    bool bloccataDue() => k('bloccata:due').evaluate().isNotEmpty;
    Future<void> lavoraInUno() async {
      // Un clic su «due» nell'elenco porta alla sua scheda: prima si torna su «uno».
      await t.tap(k('nodo:Lab/uno'));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      await t.tap(find.byWidgetPredicate((w) => w is TerminalView && w.terminal == term));
      await t.pump(const Duration(milliseconds: 400));
    }

    Future<void> passano(int minuti) async {
      avanti += Duration(minutes: minuti);
      await t.pump(const Duration(seconds: 2));
      await t.pump();
    }

    await passano(4);
    await lavoraInUno();
    await passano(4);
    expect((bloccata(), bloccataDue()), (false, false));
    await passano(2);
    expect((bloccata(), bloccataDue()), (true, true), reason: 'si bloccano insieme');
    await t.pumpAndSettle();
    await gruppo('sblocca-gruppo');
    await t.enterText(k('sblocco:insieme'), 'principale-di-prova');
    await t.tap(k('vault:conferma'));
    await attendi(() => !bloccata() && !bloccataDue(), 'riaperte insieme');
    await t.pumpAndSettle();

    // Con un tempo suo «due» conta da sola.
    await t.tap(k('nodo:Lab/due'));
    await t.pump(const Duration(milliseconds: 400));
    await inVistaProprieta(t, 'modifica:$proprietaBlocco');
    await t.pumpAndSettle();
    await t.tap(k('modifica:$proprietaBlocco'));
    await t.pumpAndSettle();
    await t.tap(k('blocco:minuti'));
    await t.pumpAndSettle();
    await t.tap(find.text('1 minuto').last);
    await t.pumpAndSettle();
    await t.tap(k('vai-anteprima'));
    await t.pumpAndSettle();
    await t.tap(k('applica'));
    await t.pumpAndSettle();
    await lavoraInUno();
    await passano(2);
    expect((bloccata(), bloccataDue()), (false, true));
    await gruppo('sblocca-gruppo');
    await t.enterText(k('sblocco:insieme'), 'principale-di-prova');
    await t.tap(k('vault:conferma'));
    await attendi(() => !bloccataDue(), 'riaperta');
    await t.pumpAndSettle();

    // Tasto destro sulla scheda: un tempo solo suo, che vince su quello della sessione.
    Future<void> menuTempo(String scheda) async {
      await t.tap(k('scheda:$scheda'), buttons: kSecondaryMouseButton);
      await t.pumpAndSettle();
      await t.tap(k('scheda-menu:tempo'));
      await t.pumpAndSettle();
    }

    String riga(String chiave) =>
        t.widget<Text>(find.descendant(of: k('tempo:$chiave'), matching: find.byType(Text)).first).data!;
    Future<void> scegli(String chiave) async {
      await t.tap(k('tempo:$chiave'));
      await t.pumpAndSettle();
    }

    Future<void> riapri() async {
      await t.pumpAndSettle();
      await gruppo('sblocca-gruppo');
      await t.enterText(k('sblocco:insieme'), 'principale-di-prova');
      await t.tap(k('vault:conferma'));
      await attendi(() => !bloccata() && !bloccataDue(), 'riaperte');
      await t.pumpAndSettle();
    }

    await menuTempo('uno');
    expect(riga('eredita'), 'Come la sessione: 5 minuti, da Lab');
    expect(t.widget<MenuItemButton>(k('tempo:salva')).onPressed, isNull);
    await scegli('eredita');
    await menuTempo('due');
    expect(riga('eredita'), 'Come la sessione: 1 minuto, della sessione');
    await scegli('15');
    await lavoraInUno();
    await passano(2);
    expect((bloccata(), bloccataDue()), (false, false), reason: 'la scheda vince sulla sessione');
    await passano(4);
    expect((bloccata(), bloccataDue()), (true, false), reason: 'e ha un cronometro suo');
    // Da bloccata il tempo non si cambia.
    await t.tap(k('scheda:uno'), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    expect(t.widget<PopupMenuItem<Object?>>(k('scheda-menu:tempo')).enabled, isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await riapri();

    // Salvato sulla sessione è lo stesso valore di Proprietà.
    String proprio() => t.widget<Text>(k('valore:Lab/due:$proprietaBlocco')).data!;
    await t.tap(k('nodo:Lab/due'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(proprio(), '1 minuto');
    await menuTempo('due');
    expect(riga('salva'), 'Salva sulla sessione: 15 minuti');
    await scegli('salva');
    expect(proprio(), '15 minuti');
    await menuTempo('due');
    expect(riga('eredita'), 'Come la sessione: 15 minuti, della sessione');
    // «Mai» sulla scheda la lascia aperta qualunque sia il tempo della sessione.
    await scegli('0');
    await passano(20);
    expect((bloccata(), bloccataDue()), (true, false));
    await riapri();
    await menuTempo('due');
    await scegli('eredita');

    // Senza un tempo di sessione o cartella vale quello di Opzioni, con un cronometro in comune.
    for (final dove in ['Lab/due', 'Lab']) {
      await t.tap(k('nodo:$dove'));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      await inVistaProprieta(t, 'modifica:$proprietaBlocco');
      await t.pumpAndSettle();
      await t.tap(k('modifica:$proprietaBlocco'));
      await t.pumpAndSettle();
      await t.tap(find.text('Eredita'));
      await t.pumpAndSettle();
      await t.tap(k('applica'));
      await t.pumpAndSettle();
    }
    await passano(60);
    expect((bloccata(), bloccataDue()), (false, false), reason: 'di serie mai');
    await menu(['Strumenti', 'Opzioni...']);
    await t.tap(k('opzioni:scheda:sicurezza'));
    await t.pumpAndSettle();
    await t.tap(k('opzione:sessioni-dopo'));
    await t.pumpAndSettle();
    await t.tap(find.text('Dopo 5 minuti').last);
    await t.pumpAndSettle();
    await t.tap(k('opzioni:salva'));
    await t.pumpAndSettle();
    expect(File('${tmp.path}${sep}dati${sep}ui.json').readAsStringSync(), contains('"sessioniDopo":5'));
    await passano(4);
    expect((bloccata(), bloccataDue()), (false, false), reason: 'il tempo nuovo si conta da adesso');
    await menuTempo('due');
    expect(riga('eredita'), 'Come la sessione: 5 minuti, da Opzioni');
    await scegli('eredita');
    await lavoraInUno();
    await passano(4);
    expect((bloccata(), bloccataDue()), (false, false));
    await passano(2);
    expect((bloccata(), bloccataDue()), (true, true), reason: 'insieme, col tempo di Opzioni');
    await riapri();

    // Un'area intera, bloccata mentre se ne guarda un'altra: le sue sessioni restano vive ma non ricevono.
    Future<void> tocca(String chiave, {int pulsante = kPrimaryButton}) async {
      await t.tap(k(chiave), buttons: pulsante);
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    await menu(['Visualizza', 'aree', 'nuova-area']);
    await t.enterText(k('campo-nome'), 'Casa');
    await t.pump();
    await tocca('conferma-nome');
    await tocca('area:Principale', pulsante: kSecondaryMouseButton);
    await tocca('area-menu:blocca');
    await t.enterText(k('blocco:password'), 'temp-3');
    await t.enterText(k('blocco:ripeti'), 'temp-3');
    await t.tap(k('vault:conferma'));
    await attendi(() => k('area-bloccata:Principale').evaluate().isNotEmpty, 'area bloccata');
    await t.pumpAndSettle();
    for (final x in [term, due]) {
      x.textInput('echo scartato-\$((6*7))\r');
    }
    await t.pump(const Duration(seconds: 1));
    await tocca('area:Principale', pulsante: kSecondaryMouseButton);
    await tocca('area-menu:sblocca');
    await t.enterText(k('sblocco:insieme'), 'temp-3');
    await t.tap(k('vault:conferma'));
    await attendi(() => k('area-bloccata:Principale').evaluate().isEmpty, 'area sbloccata');
    for (final x in [term, due]) {
      x.textInput('echo riapre-\$((6*7))\r');
      await attendi(() => x.buffer.getText().contains('riapre-42'), 'sessione dell\'area sbloccata');
      expect(x.buffer.getText(), isNot(contains('scartato')));
    }
  }, skip: PredefinitiSsh.impronta.isEmpty);
}
