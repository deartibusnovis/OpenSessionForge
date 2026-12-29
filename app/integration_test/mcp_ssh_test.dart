// Agenti AI (R17) con un server SSH vero: schermo e scrollback arrivano, le password no, e si scrive
// solo dove e quando l'utente vuole.
// Si attiva con i --dart-define OSF_SSH_* e OSF_MCP_PONTE (vedi tool/prova_terminale.sh).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/blocco.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/mcp.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:osf_app/vault.dart';
import 'package:xterm/xterm.dart';

import 'client_mcp.dart';
import 'riga_proprieta.dart';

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

  final tmp = Directory.systemTemp.createTempSync('osf-mcp-ssh-');
  final sep = Platform.pathSeparator;
  final cartella = '${tmp.path}${sep}mcp';
  final sessioni = Directory('${tmp.path}${sep}Sessions${sep}Lab')..createSync(recursive: true);
  File('${sessioni.path}${sep}uno.xsh').writeAsBytesSync(xsh());
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));

  testWidgets('un agente legge una sessione vera', (t) async {
    var avanti = Duration.zero;
    creaOrologio = () => Orologio(sistema: () => DateTime.now().add(avanti));
    addTearDown(() => creaOrologio = Orologio.new);
    t.view
      ..physicalSize = const Size(1440, 1000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);

    Future<void> calma() async {
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    Future<void> tocca(String chiave) async {
      await t.ensureVisible(k(chiave));
      await t.pumpAndSettle();
      await t.tap(k(chiave));
      await calma();
    }

    Future<void> attendi(bool Function() vero, String cosa) async {
      for (var i = 0; i < 200; i++) {
        if (vero()) return;
        await t.pump(const Duration(milliseconds: 100));
      }
      fail('timeout: $cosa');
    }

    Future<void> menuScheda(String scheda, String voce) async {
      await t.tap(k('scheda:$scheda'), buttons: kSecondaryMouseButton);
      await calma();
      await tocca('scheda-menu:$voce');
    }

    cartellaMcp = cartella;
    final archivio = '${tmp.path}${sep}dati${sep}archivio.json';
    await t.pumpWidget(OsfApp(percorsoIniziale: '${tmp.path}${sep}Sessions', percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await tocca('importa');
    await tocca('conferma-import');
    await tocca('nodo:Lab');
    await tocca('nodo:Lab/uno');
    await t.tap(k('apri:Lab/uno'));
    await attendi(() => k('conferma-impronta').evaluate().isNotEmpty, 'impronta');
    await t.tap(k('conferma-impronta'));
    await attendi(() => k('cred:password').evaluate().isNotEmpty, 'credenziali');
    await t.enterText(k('cred:password'), PredefinitiSsh.password);
    await t.testTextInput.receiveAction(TextInputAction.done);

    Terminal terminale([int i = 0]) =>
        (t.stateList<State<PaginaTerminale>>(find.byType(PaginaTerminale, skipOffstage: false)).elementAt(i) as dynamic)
                .terminal
            as Terminal;
    final term = terminale();
    await attendi(() => term.buffer.getText().contains('\$'), 'shell');

    /// Come da tastiera: un carattere alla volta, poi Invio.
    Future<void> digita(Terminal su, String testo, {int millisecondi = 30}) async {
      for (final c in testo.split('')) {
        su.textInput(c);
        await t.pump(Duration(milliseconds: millisecondi));
      }
      su.keyInput(TerminalKey.enter);
      await t.pump(const Duration(milliseconds: 100));
    }

    Future<void> attendiTesto(Terminal su, Pattern cosa) =>
        attendi(() => su.buffer.getText().contains(cosa), 'testo $cosa');

    // Prima di collegarla: anche questo poi si legge.
    await digita(term, r'for i in $(seq 1 300); do echo prima-$i; done');
    await attendiTesto(term, 'prima-300\n');

    await menuScheda('uno', 'ai');
    await tocca('ai:attivo');
    await attendi(() => k('ai:scollega-tutto').evaluate().isNotEmpty, 'server acceso');
    await t.tap(find.widgetWithText(FilledButton, 'Chiudi'));
    await calma();
    expect(k('ai:uno'), findsOneWidget);

    final client = await ClientMcpProva.avvia(cartella);
    addTearDown(client.chiudi);
    await client.chiama(
      t,
      'list_sessions',
      intanto: () async {
        await attendi(() => k('ai:accetta').evaluate().isNotEmpty, 'richiesta di abbinamento');
        await t.pump(const Duration(seconds: 1));
        await tocca('ai:accetta');
      },
    );
    var id = (await client.elenco(t)).finestre['uno']!;

    Future<String> leggi(String strumento, [Map<String, Object?> con = const {}]) async {
      final r = await client.chiama(t, strumento, con: {'window_id': id, ...con});
      expect(r.errore, isFalse, reason: r.testo);
      return r.testo;
    }

    String corpo(String risposta) => risposta.substring(risposta.indexOf('\n---') + 1);
    String? campo(String risposta, String nome) => RegExp('^$nome: (.*)\$', multiLine: true).firstMatch(risposta)?[1];

    // Tutto lo scrollback a pezzi, senza buchi né doppioni.
    final numeri = <int>[];
    String? cursore = 'start';
    for (var giri = 0; giri < 20; giri++) {
      final r = await leggi('read_scrollback', {'cursor': cursore, 'max_lines': 50});
      numeri.addAll(RegExp(r'^prima-(\d+)$', multiLine: true).allMatches(r).map((m) => int.parse(m[1]!)));
      cursore = campo(r, 'cursor');
      if (campo(r, 'more_lines') == null) break;
    }
    expect(numeri, [for (var i = 1; i <= 300; i++) i]);

    // Solo il seguito, e un comando che si vede si legge com'è.
    await digita(term, 'echo novita-\$((6*7))');
    await attendiTesto(term, 'novita-42');
    var r = await leggi('read_scrollback', {'cursor': cursore});
    expect(r, contains('echo novita-\$((6*7))'));
    expect(r, contains('novita-42'));
    expect(r, isNot(contains('prima-300')));

    // La password usata per entrare, stampata da un comando.
    await digita(term, "read -s segreto; echo \"[\$segreto]\"; echo fine-\$((1+1))");
    await t.pump(const Duration(milliseconds: 300));
    term.paste(PredefinitiSsh.password);
    term.keyInput(TerminalKey.enter);
    await attendiTesto(term, 'fine-2');
    expect(term.buffer.getText(), contains('[${PredefinitiSsh.password}]'), reason: 'sullo schermo c\'è');
    r = await leggi('read_screen');
    expect(r, isNot(contains(PredefinitiSsh.password)));
    expect(r, contains('[[nascosto]]'));

    // Digitate senza eco, piano e in fretta: la risposta non le contiene nemmeno se poi si stampano,
    // spezzate dal bordo dello schermo comprese.
    for (final (i, ms) in [120, 1].indexed) {
      final valore = 'VALORE-MARCATO-$i';
      await digita(
        term,
        "read -s -p 'Pass''word: ' x; echo; echo giro-\$((0+$i)):\$x; "
        "printf '%*s%s\\n' \$((COLUMNS-5)) '' \"\$x\"; echo fine-giro-\$((0+$i))",
      );
      await attendiTesto(term, 'Password: ');
      await t.pump(const Duration(milliseconds: 200));
      await digita(term, valore, millisecondi: ms);
      await attendiTesto(term, RegExp('^fine-giro-$i', multiLine: true));
      expect(term.buffer.getText(), contains(valore));
      r = await leggi('read_screen');
      expect(r.replaceAll('\n', ''), isNot(contains(valore)));
      expect(r, contains('giro-$i:[nascosto]'));
      // Il comando, digitato dove si vede, non è finito tra i segreti.
      expect(r, contains("read -s -p 'Pass''word: ' x"));
      term.textInput('\x0c');
      await t.pump(const Duration(milliseconds: 300));
    }
    // Una copia della scheda usa la stessa connessione: conosce gli stessi segreti ma va collegata.
    await menuScheda('uno', 'Duplica');
    await attendi(() => k('scheda:uno (2)').evaluate().isNotEmpty, 'scheda nuova');
    await attendi(() => terminale(1).buffer.getText().contains('\$'), 'seconda shell');
    expect(k('ai:uno (2)'), findsNothing);
    await menuScheda('uno (2)', 'ai');
    final prima = id;
    id = (await client.elenco(t)).finestre['uno (2)']!;
    await digita(terminale(1), "read x; echo \"[\$x]\"; echo fine-\$((1+2))");
    await t.pump(const Duration(milliseconds: 300));
    terminale(1).paste('${PredefinitiSsh.password}\r');
    await attendiTesto(terminale(1), 'fine-3');
    r = await leggi('read_screen');
    expect(r, isNot(contains(PredefinitiSsh.password)));
    id = prima;

    // Programma a tutto schermo.
    await t.tap(k('scheda:uno'));
    await calma();
    await digita(term, "printf '\\033[?1049h\\033[Htutto-schermo'; read -n1; printf '\\033[?1049l'");
    await attendi(() => term.isUsingAltBuffer, 'schermo alternativo');
    r = await leggi('read_screen');
    expect(campo(r, 'full_screen_program'), 'true');
    expect(corpo(r), contains('tutto-schermo'));
    expect(await leggi('read_scrollback'), isNot(contains('tutto-schermo\n')));
    term.textInput('q');
    await attendi(() => !term.isUsingAltBuffer, 'schermo normale');

    // Scrivere: collegata non basta, serve il permesso per questa scheda.
    Future<({String testo, bool errore})> esegui(String comando, {String? conferma, int secondi = 8}) => client.chiama(
      t,
      'run_command',
      con: {'window_id': id, 'command': comando, 'timeout_seconds': secondi},
      intanto: conferma == null
          ? null
          : () async {
              await attendi(() => k('ai:comando').evaluate().isNotEmpty, 'conferma');
              expect(t.widget<SelectableText>(k('ai:comando')).data, comando);
              await t.tap(k('ai:invia'), warnIfMissed: false);
              await t.pump(const Duration(milliseconds: 100));
              expect(k('ai:comando'), findsOneWidget, reason: 'un clic già partito non conferma');
              await t.pump(const Duration(seconds: 1));
              await tocca(conferma);
            },
    );
    var e = await esegui('echo no');
    expect(e.errore, isTrue);
    expect(e.testo, contains('sola lettura'));

    await menuScheda('uno', 'ai-invio');
    await tocca('ai:permetti');
    expect(find.descendant(of: k('ai:uno'), matching: find.text('AI attiva')), findsOneWidget);

    // Conferma ogni comando.
    e = await esegui('echo fatto-\$((40+2))', conferma: 'ai:invia');
    expect(e.errore, isFalse, reason: e.testo);
    expect(e.testo, contains('fatto-42'));
    expect(e.testo, isNot(contains('still_running')));
    e = await esegui('echo mai-\$((40+3))', conferma: 'ai:non-inviare');
    expect(e.errore, isTrue);
    expect(term.buffer.getText(), isNot(contains('mai-')));

    // Solo a rischio.
    await menuScheda('uno', 'ai-invio');
    await menuScheda('uno', 'ai-invio');
    await tocca('ai:invio:rischio');
    await tocca('ai:permetti');
    await t.pump(const Duration(seconds: 5));
    e = await esegui('cd /tmp && pwd');
    expect(e.testo, contains('\n/tmp\n'));
    expect(e.testo, isNot(contains('still_running')));
    e = await esegui('rmdir /tmp/osf-non-esiste', conferma: 'ai:invia');
    expect(e.testo, contains('osf-non-esiste'));

    // Conferme sospese per 10 minuti, solo qui: il prossimo a rischio parte da sé, cancellare no.
    final segno = find.descendant(of: k('ai:uno'), matching: find.textContaining('fino alle'));
    e = await esegui('sh -c "echo primo-\$((1+1))"', conferma: 'ai:invia-dieci');
    expect(e.testo, contains('primo-2'));
    expect(segno, findsOneWidget);
    e = await esegui('sh -c "echo secondo-\$((1+2))"');
    expect(e.testo, contains('secondo-3'));
    e = await esegui('rmdir /tmp/osf-non-esiste', conferma: 'ai:invia');
    expect(e.errore, isFalse, reason: e.testo);
    await menuScheda('uno', 'ai-conferma');
    expect(segno, findsNothing);
    e = await esegui('sh -c "echo terzo-\$((1+3))"', conferma: 'ai:invia-dieci');
    expect(segno, findsOneWidget);
    // Finisce da sé, anche se il PC ha dormito.
    avanti = durataSenzaConferma;
    await t.pump(const Duration(seconds: 2));
    expect(segno, findsNothing);
    e = await esegui('sh -c "echo quarto-\$((1+4))"', conferma: 'ai:invia');
    expect(e.testo, contains('quarto-5'));

    // Un comando lungo: si aspetta, si cerca un testo, si ferma.
    e = await esegui('sleep 3; echo sveglia-\$((1+4)); sleep 60', secondi: 1);
    expect(e.testo, contains('still_running: true'));
    e = await client.chiama(t, 'wait_for', con: {'window_id': id, 'text': 'sveglia-5', 'timeout_seconds': 8});
    expect(e.testo, contains('sveglia-5'));
    e = await client.chiama(
      t,
      'send_keys',
      con: {
        'window_id': id,
        'keys': ['ctrl_c'],
      },
    );
    expect(e.errore, isFalse, reason: e.testo);

    // Una freccia richiama un comando: il prossimo non deve attaccarsi.
    await client.chiama(
      t,
      'send_keys',
      con: {
        'window_id': id,
        'keys': ['up'],
      },
    );
    e = await esegui('uptime');
    expect(e.testo, contains('ctrl_c'));
    await client.chiama(
      t,
      'send_keys',
      con: {
        'window_id': id,
        'keys': ['ctrl_c'],
      },
    );

    // L'utente sta scrivendo.
    term.textInput('ls ');
    await t.pump(const Duration(milliseconds: 200));
    e = await esegui('uptime');
    expect(e.testo, contains('riga a metà'));
    term.textInput('\x15');
    await t.pump(const Duration(milliseconds: 200));

    // Il server vuole una password: la digita l'utente, e l'agente non la vede né la può cercare.
    e = await esegui("read -s -p 'Password: ' x; echo; echo \"[\$x]\"");
    expect(e.testo, contains('still_running: true'));
    e = await esegui('indovina');
    expect(e.testo, contains('deve digitarlo'));
    await digita(term, 'SEGRETO-MARCATO');
    await attendiTesto(term, '[SEGRETO-MARCATO]');
    e = await client.chiama(
      t,
      'wait_for',
      con: {'window_id': id, 'text': 'SEGRETO-MARCATO', 'cursor': cursore, 'timeout_seconds': 1},
    );
    expect(e.testo, contains('still_running: true'));
    expect(e.testo, isNot(contains('SEGRETO-MARCATO')));

    // Tutto nel registro, con chi e cosa; i permessi finiscono con la scheda scollegata.
    await tocca('menu:Strumenti');
    await tocca('menu:agenti-ai');
    await t.dragUntilVisible(k('ai:registro'), k('ai:elenco'), const Offset(0, -80));
    await calma();
    await tocca('ai:registro');
    expect(find.text('rmdir /tmp/osf-non-esiste'), findsOneWidget);
    expect(find.textContaining('client-di-prova · confermato e inviato'), findsWidgets);
    await t.tap(find.widgetWithText(FilledButton, 'Chiudi').last);
    await calma();
    await t.tap(find.widgetWithText(FilledButton, 'Chiudi'));
    await calma();
    await tocca('ai:uno');
    e = await esegui('uptime');
    expect(e.testo, contains('non collegata'));
    await menuScheda('uno', 'ai');
    e = await esegui('uptime');
    expect(e.testo, contains('sola lettura'));

    // Un agente apre la sessione da sé: senza password salvata si ferma e lo dice, senza finestre.
    await t.tap(k('nodo:Lab/uno'));
    await calma();
    await inVistaProprieta(t, 'modifica:accesso AI');
    await tocca('modifica:accesso AI');
    await tocca('ai:apertura');
    await tocca('applica');
    Future<Map<String, dynamic>> apri() async {
      final r = await client.chiama(t, 'open_session', con: {'session': 'Lab/uno'});
      expect(r.errore, isFalse, reason: r.testo);
      expect(k('cred:password'), findsNothing);
      expect(k('vault:conferma'), findsNothing);
      return jsonDecode(r.testo) as Map<String, dynamic>;
    }

    expect((await apri())['state'], contains('Serve l\'utente: le credenziali'));
    // Con la password nel vault entra, e scrive subito.
    final dati = Archivio.caricaLocale(percorso: archivio)!.connessione(percorso: 'Lab/uno', archivio: archivio);
    await creaVault(archivio: archivio, principale: 'principale-di-prova');
    await salvaNelVault(
      rif: riferimento(dati, archivio, passphrase: false),
      passphrase: false,
      segreto: PredefinitiSsh.password,
      approvati: [hostDi(dati)],
    );
    final inVista = FocusManager.instance.primaryFocus;
    final nuova = await apri();
    expect(nuova['state'], startsWith('Connesso'));
    expect(FocusManager.instance.primaryFocus, inVista, reason: 'la tastiera non si sposta');
    final nelVecchio = id;
    id = nuova['window_id'] as String;
    e = await client.chiama(t, 'wait_for', con: {'window_id': id, 'timeout_seconds': 8});
    e = await esegui('echo aperta-\$((5+4))');
    expect(e.testo, contains('aperta-9'));
    id = nelVecchio;
    // Andandoci, i tasti arrivano al suo terminale.
    // Sul nome: al centro della scheda c'è il segno dell'agente, che scollega.
    await t.tap(find.descendant(of: k('scheda:${nuova['name']}'), matching: find.text('${nuova['name']}')));
    await calma();
    final fuoco = FocusManager.instance.primaryFocus;
    expect((fuoco?.debugLabel, fuoco == inVista), ('terminale', false), reason: '$fuoco');
    // «Consenti sempre»: non scade, e resta dopo un blocco e una riconnessione.
    final aperta = nuova['name'] as String;
    final libera = find.descendant(of: k('ai:$aperta'), matching: find.text('AI attiva · senza conferme'));
    id = nuova['window_id'] as String;
    e = await esegui('sh -c "echo uno-\$((2+1))"', conferma: 'ai:invia-sempre');
    expect(e.testo, contains('uno-3'));
    avanti += const Duration(hours: 5);
    await t.pump(const Duration(seconds: 2));
    expect(libera, findsOneWidget);
    final liberaRiquadro = find.descendant(
      of: k('riquadro-ai:$aperta'),
      matching: find.text('AI attiva · senza conferme'),
    );
    expect(liberaRiquadro, findsOneWidget);
    await menuScheda(aperta, 'blocca-sessione');
    await attendi(() => k('blocco:password').evaluate().isNotEmpty, 'password del blocco');
    await t.enterText(k('blocco:password'), 'temp-1');
    await t.enterText(k('blocco:ripeti'), 'temp-1');
    await t.tap(k('vault:conferma'));
    await attendi(() => k('bloccata:$aperta').evaluate().isNotEmpty, 'scheda bloccata');
    e = await esegui('sh -c "echo mai"');
    expect(e.testo, contains('bloccata'));
    await t.enterText(find.byWidgetPredicate((w) => w is TextField && '${w.key}'.contains('sblocco:')), 'temp-1');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await attendi(() => k('bloccata:$aperta').evaluate().isEmpty, 'scheda sbloccata');
    await t.tap(find.text('Disconnetti').hitTestable());
    await calma();
    await menuScheda(aperta, 'riconnetti');
    await client.chiama(t, 'wait_for', con: {'window_id': id, 'timeout_seconds': 8});
    e = await esegui('sh -c "echo due-\$((2+2))"');
    expect(e.testo, contains('due-4'));
    e = await esegui('rmdir /tmp/osf-non-esiste', conferma: 'ai:invia');
    expect(e.errore, isFalse, reason: e.testo);
    await menuScheda(aperta, 'ai-conferma');
    expect(libera, findsNothing);
    expect(liberaRiquadro, findsNothing);
    e = await esegui('sh -c "echo tre"', conferma: 'ai:non-inviare');
    expect(e.errore, isTrue);

    // Controllo completo: serve un secondo sì, e poi non si chiede nemmeno per cancellare.
    Finder completo(String scheda) =>
        find.descendant(of: k('ai:$scheda'), matching: find.text('AI · controllo completo'));
    await menuScheda(aperta, 'ai-invio');
    await menuScheda(aperta, 'ai-invio');
    await tocca('ai:invio:completo');
    await tocca('ai:permetti');
    expect(t.widget<Text>(k('ai:completo-schede')).data, aperta);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await calma();
    expect(k('ai:completo-si'), findsNothing, reason: 'Invio annulla');
    expect(completo(aperta), findsNothing);
    await tocca('ai:permetti');
    await tocca('ai:completo-si');
    expect(completo(aperta), findsOneWidget);
    expect(
      find.descendant(of: k('riquadro-ai:$aperta'), matching: find.text('AI · controllo completo')),
      findsOneWidget,
    );
    e = await esegui('rmdir /tmp/osf-non-esiste');
    expect(e.errore, isFalse, reason: e.testo);
    // Tolto, si torna a confermare i comandi a rischio.
    await menuScheda(aperta, 'ai-completo');
    expect(completo(aperta), findsNothing);
    e = await esegui('rmdir /tmp/osf-non-esiste', conferma: 'ai:invia');
    expect(e.errore, isFalse, reason: e.testo);

    // Per tutto un gruppo: solo le schede collegate, le altre si vedono con il motivo.
    await menuScheda(aperta, 'gruppo');
    await tocca('scheda-menu:gruppo:nuovo');
    await t.enterText(k('campo-nome'), 'Prova');
    await t.pump();
    await tocca('conferma-nome');
    Future<void> insieme(String su, String menu) async {
      await t.tap(k(su), buttons: kSecondaryMouseButton);
      await calma();
      await tocca('$menu:ai-invio-insieme');
      await tocca('ai:invio:completo');
      await tocca('ai:permetti');
    }

    await insieme('gruppo:Prova', 'scheda-menu');
    expect(t.widget<Text>(k('ai:completo-schede')).data, contains(aperta));
    expect(t.widget<Text>(k('ai:escluse').last).data, contains('non collegata'));
    await tocca('ai:completo-si');
    expect(completo(aperta), findsOneWidget);
    expect(k('gruppo-completo:Prova'), findsOneWidget);
    e = await esegui('rmdir /tmp/osf-non-esiste');
    expect(e.errore, isFalse, reason: e.testo);
    // La connessione che cade lo spegne, solo lì, e riconnettersi non lo riaccende.
    await t.tap(find.text('Disconnetti').hitTestable());
    await calma();
    expect(completo(aperta), findsNothing);
    await menuScheda(aperta, 'riconnetti');
    await client.chiama(t, 'wait_for', con: {'window_id': id, 'timeout_seconds': 8});
    e = await esegui('rmdir /tmp/osf-non-esiste', conferma: 'ai:invia');
    expect(e.errore, isFalse, reason: e.testo);

    // Per un'area, vista da un'altra; e si toglie a tutte insieme.
    await tocca('menu:Visualizza');
    await tocca('menu:aree');
    await tocca('menu:nuova-area');
    await t.enterText(k('campo-nome'), 'Vuota');
    await t.pump();
    await tocca('conferma-nome');
    await insieme('area:Principale', 'area-menu');
    await tocca('ai:completo-si');
    expect(k('area-completo:Principale'), findsOneWidget);
    expect(k('area-completo:Vuota'), findsNothing);
    e = await esegui('rmdir /tmp/osf-non-esiste');
    expect(e.errore, isFalse, reason: e.testo);
    await t.tap(k('area:Principale'), buttons: kSecondaryMouseButton);
    await calma();
    await tocca('area-menu:ai-basta-insieme');
    expect(k('area-completo:Principale'), findsNothing);
    e = await esegui('uptime');
    expect(e.testo, contains('sola lettura'));
    await tocca('area:Principale');

    // Anche per le schede che un agente apre: da collegata non chiede mai.
    await tocca('menu:Strumenti');
    await tocca('menu:agenti-ai');
    await t.dragUntilVisible(k('ai:aperte:completo'), k('ai:elenco'), const Offset(0, -80));
    await calma();
    await tocca('ai:aperte:completo');
    await tocca('ai:completo-si');
    await t.tap(find.widgetWithText(FilledButton, 'Chiudi'));
    await calma();
    final libera2 = await apri();
    id = libera2['window_id'] as String;
    expect(libera2['access'], contains('nothing is confirmed'));
    expect(completo('${libera2['name']}'), findsOneWidget);
    await client.chiama(t, 'wait_for', con: {'window_id': id, 'timeout_seconds': 8});
    e = await esegui('rmdir /tmp/osf-non-esiste');
    expect(e.errore, isFalse, reason: e.testo);
    id = nelVecchio;

    // A vault chiuso non chiede la password principale.
    chiudiVault();
    expect((await apri())['state'], contains('il vault è chiuso'));

    // Scheda bloccata: non si legge finché non si sblocca.
    await menuScheda('uno', 'blocca-sessione');
    await attendi(() => k('blocco:password').evaluate().isNotEmpty, 'password del blocco');
    await t.enterText(k('blocco:password'), 'temp-1');
    await t.enterText(k('blocco:ripeti'), 'temp-1');
    await t.tap(k('vault:conferma'));
    await attendi(() => k('bloccata:uno').evaluate().isNotEmpty, 'scheda bloccata');
    var bloccata = await client.chiama(t, 'read_screen', con: {'window_id': id});
    expect(bloccata.errore, isTrue);
    expect(bloccata.testo, contains('bloccata'));

    // Tutta l'app, con la password principale.
    await calma();
    await tocca('menu:Strumenti');
    await tocca('menu:Blocca app');
    await attendi(() => k('sblocco:app').evaluate().isNotEmpty, 'app bloccata');
    bloccata = await client.chiama(t, 'list_sessions');
    expect(bloccata.errore, isTrue);
    expect(bloccata.testo, contains('OpenSessionForge è bloccata'));
  }, skip: pontePerProve.isEmpty || PredefinitiSsh.impronta.isEmpty);
}
