// Agenti AI (R17) nell'app vera, con il ponte vero e senza server SSH: accensione, abbinamento,
// consensi per finestra, cartella e tutte, blocco, revoca.
// Serve il ponte: cargo build --manifest-path ../mcp/Cargo.toml --bin osf-mcp, poi
// flutter test integration_test/mcp_test.dart --dart-define=OSF_MCP_PONTE=<percorso assoluto>

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/mcp.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

import 'client_mcp.dart';
import 'riga_proprieta.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-mcp-app-');
  final sep = Platform.pathSeparator;
  final archivio = '${tmp.path}${sep}archivio.json';
  final cartella = '${tmp.path}${sep}mcp';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  const linux = 'Azienda/Linux/Produzione';
  Finder k(String chiave) => find.byKey(Key(chiave));

  testWidgets('un agente legge solo ciò che si collega', (t) async {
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
        if (vero()) return calma();
        await t.pump(const Duration(milliseconds: 100));
      }
      fail('timeout: $cosa');
    }

    Future<void> menuScheda(String scheda, String voce) async {
      await t.tap(k('scheda:$scheda'), buttons: kSecondaryMouseButton);
      await calma();
      await tocca('scheda-menu:$voce');
    }

    Future<void> agenti() async {
      await tocca('menu:Strumenti');
      await tocca('menu:agenti-ai');
    }

    Future<void> chiudi() async {
      await t.tap(find.widgetWithText(FilledButton, 'Chiudi'));
      await calma();
    }

    /// Una riga dell'elenco può essere fuori vista.
    Future<void> scorri(String chiave) async {
      await t.dragUntilVisible(k(chiave), k('ai:elenco'), const Offset(0, -80));
      await calma();
    }

    Archivio.importa(percorso: percorsoLab).salvaLocale(percorso: archivio);
    File('${tmp.path}${sep}ui.json')
        .writeAsStringSync('{"aperte":["Azienda","Azienda/Linux","$linux","Azienda/Windows"]}');
    cartellaMcp = cartella;
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    for (final p in ['$linux/host-a', '$linux/host-b']) {
      await t.tap(k('nodo:$p'));
      await calma();
      await tocca('apri:$p');
    }

    // Di partenza è tutto spento: il ponte non trova nessuno.
    var client = await ClientMcpProva.avvia(cartella);
    addTearDown(() => client.chiudi());
    var r = await client.chiama(t, 'list_sessions');
    expect(r.errore, isTrue);
    expect(r.testo, contains('Accetta agenti AI'));

    await agenti();
    expect(k('ai:tutte'), findsNothing);
    await tocca('ai:attivo');
    await attendi(() => k('ai:scollega-tutto').evaluate().isNotEmpty, 'server acceso');
    // La finestra, aperta bassa a server spento, cresce: il comando da copiare non resta tagliato.
    expect(t.getSize(k('finestra-corpo')).height, greaterThan(400));
    await chiudi();

    // Un rifiuto, poi 60 secondi di pausa anche per chi insiste.
    r = await client.chiama(
      t,
      'list_sessions',
      intanto: () async {
        await attendi(() => k('ai:accetta').evaluate().isNotEmpty, 'richiesta di abbinamento');
        expect(t.widget<Text>(k('ai:nome-client')).data, 'client-di-prova');
        await tocca('ai:rifiuta');
      },
    );
    expect(r.errore, isTrue);
    r = await client.chiama(t, 'list_sessions');
    expect(r.errore, isTrue);
    expect(k('ai:accetta'), findsNothing);

    // Riaccendendo si riparte da capo.
    await agenti();
    await tocca('ai:attivo');
    await tocca('ai:attivo');
    await attendi(() => k('ai:scollega-tutto').evaluate().isNotEmpty, 'server riacceso');
    await chiudi();
    r = await client.chiama(
      t,
      'list_sessions',
      intanto: () async {
        await attendi(() => k('ai:accetta').evaluate().isNotEmpty, 'nuova richiesta');
        await t.pump(const Duration(seconds: 1));
        await tocca('ai:accetta');
      },
    );
    expect(r.errore, isFalse, reason: r.testo);
    var e = await client.elenco(t);
    expect((e.finestre.length, e.altre), (0, 2), reason: 'delle altre solo il numero');

    // Una finestra: segno sulla scheda e lettura.
    expect(k('ai:host-a'), findsNothing);
    await menuScheda('host-a', 'ai');
    expect(k('ai:host-a'), findsOneWidget);
    expect(k('ai:host-b'), findsNothing);
    e = await client.elenco(t);
    expect((e.finestre.keys.join(), e.altre), ('host-a', 1));
    final a = {'window_id': e.finestre['host-a']};
    r = await client.chiama(t, 'read_screen', con: a);
    expect(r.errore, isFalse, reason: r.testo);
    expect(r.testo, contains('window: host-a'));
    // L'altra non si legge nemmeno indovinandone il nome.
    final altra = {'window_id': '${e.finestre['host-a']!.split('-').first}-scheda-1'};
    expect((await client.chiama(t, 'read_screen', con: altra)).errore, isTrue);

    // Un clic sul segno scollega subito.
    await tocca('ai:host-a');
    expect(k('ai:host-a'), findsNothing);
    expect((await client.chiama(t, 'read_screen', con: a)).errore, isTrue);

    // Dalla cartella; «mai» sulla sessione vince.
    await t.tap(k('nodo:$linux'));
    await calma();
    Future<void> accesso(String valore) async {
      await inVistaProprieta(t, 'modifica:accesso AI');
      await tocca('modifica:accesso AI');
      await tocca('ai:$valore');
      await tocca('applica');
    }

    await accesso('letture');
    e = await client.elenco(t);
    expect(e.finestre.keys, ['host-b'], reason: 'host-a scollegata a mano resta scollegata');
    await t.tap(k('nodo:$linux/host-b'));
    await calma();
    await accesso('mai');
    e = await client.elenco(t);
    expect((e.finestre.length, e.altre), (0, 2));

    // Aprire: solo le sessioni con «Può aprirle», senza conferma, in secondo piano e senza finestre.
    r = await client.chiama(t, 'list_openable_sessions');
    expect(r.testo, contains('accesso AI'), reason: 'nessuna');
    r = await client.chiama(t, 'open_session', con: {'session': '$linux/host-b'});
    expect((r.errore, r.testo.contains('non apribile')), (true, true), reason: r.testo);
    await accesso('apertura');
    r = await client.chiama(t, 'list_openable_sessions', con: {'search': 'produzione'});
    expect(r.testo, contains('$linux/host-b'));
    expect(r.testo, isNot(contains('host-a')));
    r = await client.chiama(t, 'open_session', con: {'session': '$linux/host-b'});
    expect(r.errore, isFalse, reason: r.testo);
    var aperta = jsonDecode(r.testo) as Map<String, dynamic>;
    expect(aperta['name'], 'host-b (2)');
    expect(aperta['state'], isNot(startsWith('Connesso')));
    expect(aperta['access'], contains('risky commands'), reason: 'di serie si scrive');
    expect(k('ai:host-b (2)'), findsOneWidget);
    expect(k('cred:password'), findsNothing);
    // La scheda che si guardava resta quella.
    expect(t.widget<Text>(find.descendant(of: k('scheda:host-b'), matching: find.text('host-b'))), isNotNull);
    await agenti();
    await scorri('ai:aperte:no');
    await tocca('ai:aperte:no');
    await chiudi();
    r = await client.chiama(t, 'open_session', con: {'session': '$linux/host-b'});
    aperta = jsonDecode(r.testo) as Map<String, dynamic>;
    expect((aperta['name'], aperta['access']), ('host-b (3)', 'read'));
    // Controllo completo: un secondo sì; senza connessione la scheda resta a confermare i comandi a rischio.
    await agenti();
    await scorri('ai:aperte:completo');
    await tocca('ai:aperte:completo');
    await tocca('ai:completo-annulla');
    bool scelto(String c) => t.widget<ListTile>(k('ai:aperte:$c')).selected;
    expect((scelto('no'), scelto('completo')), (true, false));
    await tocca('ai:aperte:completo');
    await tocca('ai:completo-si');
    expect((scelto('no'), scelto('rischio'), scelto('completo')), (false, false, true));
    await chiudi();
    r = await client.chiama(t, 'open_session', con: {'session': '$linux/host-b'});
    aperta = jsonDecode(r.testo) as Map<String, dynamic>;
    expect(aperta['access'], contains('risky commands'));
    await accesso('mai');
    e = await client.elenco(t);
    expect(e.finestre, isEmpty, reason: '«mai» vale anche per le schede aperte da un agente');

    // Tutte: prima serve un vault, poi la sua password.
    await agenti();
    await scorri('ai:tutte');
    expect(t.widget<SwitchListTile>(k('ai:tutte')).onChanged, isNull);
    await chiudi();
    await creaVault(archivio: archivio, principale: 'principale-di-prova');
    await agenti();
    await scorri('ai:tutte');
    await tocca('ai:tutte');
    await t.enterText(k('ai:principale'), 'sbagliata');
    await t.tap(k('vault:conferma'));
    await attendi(() => k('vault:errore').evaluate().isNotEmpty, 'password errata');
    // Dopo un errore la tastiera è sul pulsante.
    await t.tap(k('ai:principale'));
    await t.pump();
    await t.enterText(k('ai:principale'), 'principale-di-prova');
    await t.tap(k('vault:conferma'));
    await attendi(() => k('ai:principale').evaluate().isEmpty, 'consenso globale');
    expect(t.widget<SwitchListTile>(k('ai:tutte')).value, isTrue);
    await chiudi();
    await menuScheda('host-a', 'ai');
    e = await client.elenco(t);
    expect(e.finestre.keys, ['host-a'], reason: 'host-b è su «mai»');

    // Revoca: lo stesso programma deve chiedere di nuovo.
    await agenti();
    await scorri('ai:revoca:client-di-prova');
    await tocca('ai:revoca:client-di-prova');
    expect(k('ai:client:client-di-prova'), findsNothing);
    await chiudi();
    r = await client.chiama(
      t,
      'list_sessions',
      intanto: () async {
        await attendi(() => k('ai:accetta').evaluate().isNotEmpty, 'di nuovo la richiesta');
        await t.pump(const Duration(seconds: 1));
        await tocca('ai:accetta');
      },
    );
    expect(r.errore, isFalse, reason: r.testo);

    // «Scollega tutto» spegne e toglie i segni.
    await agenti();
    await tocca('ai:scollega-tutto');
    await chiudi();
    expect(k('ai:host-a'), findsNothing);
    expect((await client.chiama(t, 'list_sessions')).errore, isTrue);
  }, skip: pontePerProve.isEmpty);
}
