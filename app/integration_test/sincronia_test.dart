// Sincronizzazione nell'app: configurazione guidata sul primo e sul secondo PC, unione, conflitti, giro automatico,
// stati di errore, uscita, cambio della chiave, versioni precedenti. GitHub è finto: un server HTTP locale che risponde come le sue API.
// Esecuzione dalla cartella app/: flutter test integration_test/sincronia_test.dart -d linux (o windows).

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/sincronia.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/esterni.dart';
import 'package:osf_app/src/rust/api/sincronia.dart' as rust;
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

const principale = 'principale di prova';
const token = 'token-sintetico';

/// Cartella dove salvare le schermate, da riga di comando: --dart-define=OSF_SCHERMATE=...
const _schermate = String.fromEnvironment('OSF_SCHERMATE');

/// Un repo `lab/dati` con dentro un file solo.
class GithubFinto {
  GithubFinto(this._server) {
    _server.listen(_rispondi);
  }
  final HttpServer _server;
  String get indirizzo => 'http://127.0.0.1:${_server.port}';

  bool privato = true;
  bool guasto = false;
  String accettato = token;
  List<int>? file;
  int scritture = 0;
  String get _sha => 'sha$scritture';

  /// Com'era il file dopo ogni commit. Il primo ha il numero 1.
  final storia = <List<int>>[];

  Future<void> chiudi() => _server.close(force: true);

  Future<void> _rispondi(HttpRequest r) async {
    final corpo = await utf8.decodeStream(r);
    final (int stato, Object dati) = switch (r.method) {
      _ when guasto => (503, {}),
      _ when r.headers.value('authorization') != 'Bearer $accettato' => (401, {'message': 'Bad credentials'}),
      'GET' when r.uri.path == '/repos/lab/dati' => (200, {'private': privato}),
      'GET' when r.uri.path.endsWith('/commits') => (200, _commit(r.uri.queryParameters)),
      'GET' when r.uri.queryParameters['ref'] != null => _allora(r.uri.queryParameters['ref']!),
      'GET' when file == null => (404, {'message': 'Not Found'}),
      'GET' => (200, {'sha': _sha, 'encoding': 'base64', 'content': base64.encode(file!)}),
      'PUT' => _scrivi(jsonDecode(corpo) as Map<String, dynamic>),
      _ => (405, {}),
    };
    r.response
      ..statusCode = stato
      ..headers.contentType = ContentType.json
      ..headers.set('github-authentication-token-expiration', '2099-10-27 12:00:00 UTC')
      ..write(jsonEncode(dati));
    await r.response.close();
  }

  /// Un'ora fra un commit e l'altro.
  List<Object> _commit(Map<String, String> q) {
    final quanti = int.parse(q['per_page']!);
    final salta = (int.parse(q['page']!) - 1) * quanti;
    return [
      for (var n = storia.length; n > 0; n--)
        {
          'sha': n.toRadixString(16),
          'commit': {
            'committer': {'date': '2026-12-20T${'${n % 24}'.padLeft(2, '0')}:00:00Z'},
          },
        },
    ].skip(salta).take(quanti).toList();
  }

  (int, Object) _allora(String commit) {
    final contenuto = storia[int.parse(commit, radix: 16) - 1];
    return (200, {'sha': 'sha$commit', 'encoding': 'base64', 'content': base64.encode(contenuto)});
  }

  (int, Object) _scrivi(Map<String, dynamic> d) {
    if (d['sha'] != (file == null ? null : _sha)) return (409, {'message': 'does not match'});
    file = base64.decode(d['content'] as String);
    storia.add(file!);
    scritture++;
    return (
      200,
      {
        'content': {'sha': _sha},
      },
    );
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  const hostA = 'Azienda/Linux/Produzione/host-a';
  const hostB = 'Azienda/Linux/Produzione/host-b';

  late Directory tmp;
  late GithubFinto github;
  late List<String> pagine;
  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('osf-sincronia-');
    github = GithubFinto(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    rust.githubDiProva(server: github.indirizzo);
    pagine = [];
    apriPagina = (i) async => pagine.add(i);
    Sincronizzatore.attesaModifica = const Duration(seconds: 1);
  });
  tearDown(() async {
    rust.dimenticaSincronia();
    bloccaVault();
    await github.chiudi();
    tmp.deleteSync(recursive: true);
  });

  Finder k(String chiave) => find.byKey(Key(chiave));
  bool c(String chiave) => k(chiave).evaluate().isNotEmpty;

  /// Ogni PC di prova è una cartella.
  String pc(String nome) => '${tmp.path}${Platform.pathSeparator}$nome${Platform.pathSeparator}archivio.json';

  void prepara(String nome, void Function(Archivio a) modifica) {
    Directory(File(pc(nome)).parent.path).createSync();
    final a = Archivio.importa(percorso: percorsoLab);
    modifica(a);
    a.salvaLocale(percorso: pc(nome));
  }

  void host(Archivio a, String percorso, String valore) =>
      a.modificaDato(percorso: percorso, campo: 'host', valore: valore);

  String hostSalvato(String nome, String percorso) =>
      Archivio.caricaLocale(percorso: pc(nome))!.connessione(percorso: percorso, archivio: pc(nome)).host;

  Future<void> fotografa(WidgetTester t, String nome) async {
    if (_schermate.isEmpty) return;
    await t.pumpAndSettle();
    final foto = await (t.binding.renderViews.first.debugLayer! as OffsetLayer).toImage(
      Offset.zero & const Size(1280, 900),
    );
    final png = (await foto.toByteData(format: ui.ImageByteFormat.png))!;
    File('$_schermate/$nome.png').writeAsBytesSync(png.buffer.asUint8List());
    foto.dispose();
  }

  /// Rete e Argon2id girano fuori dal thread dell'interfaccia: `pumpAndSettle` non li aspetta.
  Future<void> attendi(WidgetTester t, bool Function() vero, String cosa) async {
    final limite = DateTime.now().add(const Duration(seconds: 60));
    while (!vero()) {
      if (DateTime.now().isAfter(limite)) fail('$cosa: non arrivato in 60 secondi');
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pumpAndSettle();
  }

  Future<void> tocca(WidgetTester t, String chiave) async {
    await t.ensureVisible(k(chiave));
    await t.pumpAndSettle();
    await t.tap(k(chiave));
    await t.pumpAndSettle();
  }

  Future<void> scrivi(WidgetTester t, String chiave, String testo) async {
    final campo = find.descendant(of: k(chiave), matching: find.byType(EditableText), matchRoot: true);
    await t.ensureVisible(campo);
    await t.pumpAndSettle();
    await t.tap(campo);
    await t.pump();
    await t.enterText(campo, testo);
    await t.pump();
  }

  Future<void> menu(WidgetTester t, String voce) async {
    await tocca(t, 'menu:Strumenti');
    await tocca(t, 'menu:sincronia');
    await tocca(t, 'menu:sincronia-$voce');
  }

  /// Avvia l'app su un PC, come dopo una riapertura: vault chiuso, niente chiave in memoria.
  Future<void> avvia(WidgetTester t, String nome) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const SizedBox());
    rust.dimenticaSincronia();
    bloccaVault();
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: pc(nome)));
    await t.pumpAndSettle();
  }

  String stato(WidgetTester t) =>
      t.widget<Text>(find.descendant(of: k('sincronia:stato'), matching: find.byType(Text))).data!;
  String errore(WidgetTester t) =>
      t.widget<Text>(find.descendant(of: k('sincronia:errore'), matching: find.byType(Text))).data!;

  Future<void> aspettaStato(WidgetTester t, Pattern testo) =>
      attendi(t, () => c('sincronia:stato') && testo.matchAsPrefix(stato(t))?.end == stato(t).length, '$testo');

  /// Tutto a posto, con l'ora dell'ultimo giro.
  final aPosto = RegExp(r'Ultima sincronizzazione: (ieri, )?\d\d:\d\d');

  Future<void> avanti(WidgetTester t, bool Function() poi, String cosa) async {
    await t.tap(k('sincronia:avanti'));
    await t.pump();
    await attendi(t, poi, cosa);
  }

  /// Dal menu fino al passo della chiave, creando il vault.
  Future<void> configura(WidgetTester t, String nomePc) async {
    await menu(t, 'attiva');
    await scrivi(t, 'vault:nuova', principale);
    await scrivi(t, 'vault:ripeti', principale);
    await t.tap(k('vault:conferma'));
    await t.pump();
    await attendi(t, () => c('sincronia:repo'), 'configurazione');
    await scrivi(t, 'sincronia:repo', 'https://github.com/lab/dati');
    await scrivi(t, 'sincronia:nome', nomePc);
    await fotografa(t, '1-repo');
    await avanti(t, () => c('sincronia:token'), 'passo del token');
    await scrivi(t, 'sincronia:token', token);
  }

  Future<String> primoPc(WidgetTester t) async {
    await avvia(t, 'uno');
    expect(k('sincronia:stato'), findsNothing);
    await configura(t, 'uno');
    await avanti(t, () => c('sincronia:nuovo-codice'), 'codice');
    final codice = t.widget<SelectableText>(k('sincronia:nuovo-codice')).data!;
    await tocca(t, 'sincronia:salvato');
    await fotografa(t, '3-chiave');
    await avanti(t, () => !c('sincronia:avanti'), 'fine della configurazione');
    await aspettaStato(t, aPosto);
    return codice;
  }

  testWidgets('due PC: configurazione, prima unione, conflitto, giro automatico', (t) async {
    prepara('uno', (a) => host(a, hostA, 'uno.example.invalid'));
    prepara('due', (a) {
      host(a, hostA, 'due.example.invalid');
      a.creaCartella(nome: 'Solo sul due');
    });

    // Primo PC: errori spiegati, poi codice da salvare prima di attivare.
    await avvia(t, 'uno');
    await menu(t, 'attiva');
    await tocca(t, 'vault:annulla');
    expect(k('sincronia:repo'), findsNothing);
    await configura(t, 'uno');
    await tocca(t, 'sincronia:github');
    await fotografa(t, '2-token');
    expect(pagine.single, contains('contents=write'));
    github.privato = false;
    await avanti(t, () => c('sincronia:errore'), 'rifiuto del repo pubblico');
    expect(errore(t), contains('pubblico'));
    github.privato = true;
    await avanti(t, () => c('sincronia:nuovo-codice'), 'codice');
    final codice = t.widget<SelectableText>(k('sincronia:nuovo-codice')).data!;
    await t.tap(k('sincronia:avanti'));
    await t.pumpAndSettle();
    expect(k('sincronia:avanti'), findsOneWidget, reason: 'senza aver salvato il codice non si attiva');
    await tocca(t, 'sincronia:copia');
    expect((await Clipboard.getData(Clipboard.kTextPlain))?.text, codice);
    await tocca(t, 'sincronia:salvato');
    await avanti(t, () => !c('sincronia:avanti'), 'fine della configurazione');
    await aspettaStato(t, aPosto);
    expect(github.scritture, 1);
    // Nel repo niente di leggibile, su disco niente segreti.
    expect(utf8.decode(github.file!, allowMalformed: true), isNot(contains('example.invalid')));
    for (final f in File(pc('uno')).parent.listSync(recursive: true).whereType<File>()) {
      final testo = utf8.decode(f.readAsBytesSync(), allowMalformed: true);
      expect(testo, isNot(contains(token)), reason: f.path);
      expect(testo, isNot(contains(codice)), reason: f.path);
    }

    // Una modifica qualsiasi parte da sola.
    await tocca(t, 'nodo:Azienda');
    final a = Archivio.caricaLocale(percorso: pc('uno'))!;
    a.creaCartella(nome: 'Dopo');
    a.salvaLocale(percorso: pc('uno'));
    await attendi(t, () => github.scritture == 2, 'giro automatico');

    // Secondo PC: codice sbagliato, poi giusto; prima unione con conferma e una scelta.
    await avvia(t, 'due');
    await configura(t, 'due');
    await avanti(t, () => c('sincronia:codice'), 'codice richiesto');
    await scrivi(t, 'sincronia:codice', rust.nuovoCodice());
    await avanti(t, () => c('sincronia:errore'), 'codice sbagliato');
    expect(errore(t), contains('non apre'));
    await scrivi(t, 'sincronia:codice', codice);
    await avanti(t, () => c('sincronia:unisci'), 'conferma della prima unione');
    expect(find.text('diverse: scegli tu, una per una'), findsOneWidget);
    await fotografa(t, '4-unione');
    await tocca(t, 'sincronia:dopo');
    expect(stato(t), 'Prima unione da confermare');
    expect(github.scritture, 2);
    await tocca(t, 'sincronia:stato');
    await tocca(t, 'sincronia:azione');
    await t.tap(k('sincronia:unisci'));
    await t.pump();
    await attendi(t, () => c('sincronia:applica'), 'finestra dei conflitti');
    expect(find.text('1 conflitto da risolvere'), findsOneWidget);
    expect(find.text('uno.example.invalid'), findsOneWidget);
    expect(hostSalvato('due', hostA), 'due.example.invalid');
    await t.tap(find.text('uno.example.invalid'));
    await t.pumpAndSettle();
    await fotografa(t, '5-conflitti');
    await t.tap(k('sincronia:applica'));
    await t.pump();
    await attendi(t, () => !c('sincronia:applica'), 'scelta applicata');
    await aspettaStato(t, aPosto);
    expect(hostSalvato('due', hostA), 'uno.example.invalid');
    // Arrivata dal primo PC, e visibile senza riavviare.
    expect(k('nodo:Dopo'), findsOneWidget);
    expect(k('nodo:Solo sul due'), findsOneWidget);

    // Di nuovo il primo: a vault chiuso aspetta, aprendolo riparte.
    await avvia(t, 'uno');
    expect(stato(t), 'Sincronizzazione: vault chiuso');
    expect(k('nodo:Solo sul due'), findsNothing);
    await menu(t, 'adesso');
    await scrivi(t, 'vault:principale', principale);
    await t.tap(k('vault:conferma'));
    await t.pump();
    await aspettaStato(t, aPosto);
    expect(k('nodo:Solo sul due'), findsOneWidget);
  });

  testWidgets('errori, token nuovo, uscita, codice e disattivazione', (t) async {
    prepara('uno', (a) => host(a, hostB, 'b.example.invalid'));
    final codice = await primoPc(t);

    void modifica(String cartella) {
      final a = Archivio.caricaLocale(percorso: pc('uno'))!;
      a.creaCartella(nome: cartella);
      a.salvaLocale(percorso: pc('uno'));
    }

    // Senza rete: resta tutto qui, e uscendo l'app lo dice.
    github.guasto = true;
    modifica('Prima');
    await aspettaStato(t, RegExp(r'Non sincronizzato, 1 voce da inviare · ultima: (ieri, )?\d\d:\d\d'));
    final uscita = WidgetsBinding.instance.handleRequestAppExit();
    await attendi(t, () => c('sincronia:resta'), 'domanda prima di uscire');
    await fotografa(t, '7-uscita');
    await tocca(t, 'sincronia:resta');
    expect(await uscita, AppExitResponse.cancel);

    // Tornata la rete, uscendo manda da sola.
    github.guasto = false;
    final prima = github.scritture;
    AppExitResponse? risposta;
    WidgetsBinding.instance.handleRequestAppExit().then((r) => risposta = r);
    await attendi(t, () => risposta != null, 'uscita');
    expect((risposta, github.scritture), (AppExitResponse.exit, prima + 1));

    github.privato = false;
    await menu(t, 'adesso');
    await aspettaStato(t, 'Il repo è pubblico');
    github.privato = true;

    // Con una finestra aperta il giro automatico aspetta.
    await menu(t, 'impostazioni');
    expect(find.text('scade il 27/10/2099'), findsOneWidget);
    modifica('Seconda');
    await t.pump(const Duration(seconds: 3));
    expect(github.scritture, prima + 1);

    await fotografa(t, '8-impostazioni');
    await tocca(t, 'sincronia:mostra-codice');
    await scrivi(t, 'vault:principale', principale);
    await t.tap(k('vault:conferma'));
    await t.pump();
    await attendi(t, () => c('sincronia:nuovo-codice'), 'codice di recupero');
    expect(t.widget<SelectableText>(k('sincronia:nuovo-codice')).data, codice);
    await t.tap(find.text('Chiudi').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Chiudi').last);
    await attendi(t, () => github.scritture == prima + 2, 'giro dopo aver chiuso la finestra');

    // Token revocato, poi rinnovato.
    github.accettato = 'token-nuovo';
    await menu(t, 'adesso');
    await aspettaStato(t, 'Token rifiutato');
    await tocca(t, 'sincronia:stato');
    await fotografa(t, '9-token');
    await tocca(t, 'sincronia:azione');
    await scrivi(t, 'sincronia:token', 'token-nuovo');
    await t.tap(k('vault:conferma'));
    await t.pump();
    await aspettaStato(t, aPosto);

    // Spenta: il file nel repo resta.
    await menu(t, 'impostazioni');
    await tocca(t, 'sincronia:disattiva');
    await tocca(t, 'sincronia:conferma-disattiva');
    await t.tap(find.text('Chiudi').last);
    await t.pumpAndSettle();
    expect(k('sincronia:stato'), findsNothing);
    expect(github.file, isNotNull);
    expect(rust.configSincronia(archivio: pc('uno')), isNull);
  });

  testWidgets('voce di Dashlane, chiave nuova, versioni precedenti, ripartenza', (t) async {
    prepara('uno', (_) {});
    prepara('due', (_) {});
    final codice = await primoPc(t);
    final dati = Archivio.caricaLocale(percorso: pc('uno'))!.connessione(percorso: hostA, archivio: pc('uno'));
    final host = HostVault(protocollo: 'SSH', host: dati.host, porta: dati.porta);
    RiferimentoVault rif(String nome) => RiferimentoVault(archivio: pc(nome), profilo: '', sessione: dati.sessione);

    // Collegare una password a Dashlane parte come ogni altra modifica, ma non va in chiaro da nessuna parte.
    collegaDashlane(rif: rif('uno'), voce: 'voce-sintetica', titolo: 'Server lab', approvati: [host]);
    await attendi(t, () => github.scritture == 2, 'collegamento inviato');
    await aspettaStato(t, aPosto);
    for (final f in File(pc('uno')).parent.listSync().whereType<File>()) {
      expect(utf8.decode(f.readAsBytesSync(), allowMalformed: true), isNot(contains('Server lab')), reason: f.path);
    }

    await avvia(t, 'due');
    await configura(t, 'due');
    await avanti(t, () => c('sincronia:codice'), 'codice richiesto');
    await scrivi(t, 'sincronia:codice', codice);
    await avanti(t, () => c('sincronia:unisci'), 'conferma della prima unione');
    await t.tap(k('sincronia:unisci'));
    await t.pump();
    await aspettaStato(t, aPosto);
    expect(originePassword(rif: rif('due')).voce, 'Server lab');
    expect(cercaNelVault(rif: rif('due'), passphrase: false, destinazione: host), EsitoVault.daApprovare);

    // Chiave nuova dal secondo PC.
    await menu(t, 'impostazioni');
    await fotografa(t, '10-impostazioni');
    await tocca(t, 'sincronia:cambia-chiave');
    await scrivi(t, 'vault:principale', 'sbagliata di prova');
    await avanti(t, () => c('sincronia:errore'), 'password sbagliata');
    await scrivi(t, 'vault:principale', principale);
    await fotografa(t, '11-cambia');
    await avanti(t, () => c('sincronia:nuovo-codice'), 'codice nuovo');
    final nuovo = t.widget<SelectableText>(k('sincronia:nuovo-codice')).data!;
    expect(nuovo, isNot(codice));
    final prima = github.scritture;
    await tocca(t, 'sincronia:salvato');
    await fotografa(t, '12-codice');
    await avanti(t, () => !c('sincronia:nuovo-codice'), 'chiave cambiata');
    expect(github.scritture, prima + 1);
    await aspettaStato(t, aPosto);

    // Il primo si ferma, poi riparte con il codice nuovo.
    await avvia(t, 'uno');
    await menu(t, 'adesso');
    await scrivi(t, 'vault:principale', principale);
    await t.tap(k('vault:conferma'));
    await t.pump();
    await aspettaStato(t, 'La chiave è cambiata');
    await tocca(t, 'sincronia:stato');
    await fotografa(t, '13-cambiata');
    await tocca(t, 'sincronia:azione');
    await scrivi(t, 'sincronia:codice', codice);
    await t.tap(k('vault:conferma'));
    await t.pump();
    await attendi(t, () => find.textContaining('non apre').evaluate().isNotEmpty, 'codice vecchio rifiutato');
    await scrivi(t, 'sincronia:codice', nuovo);
    await fotografa(t, '14-inserisci');
    await t.tap(k('vault:conferma'));
    await t.pump();
    await aspettaStato(t, aPosto);

    // Una modifica e una cartella nuova, poi indietro.
    final a = Archivio.caricaLocale(percorso: pc('uno'))!;
    final hostPrima = hostSalvato('uno', hostB);
    final n = github.scritture;
    a.modificaDato(percorso: hostB, campo: 'host', valore: 'cambiato.example.invalid');
    a.creaCartella(nome: 'Di troppo');
    a.salvaLocale(percorso: pc('uno'));
    await attendi(t, () => github.scritture == n + 1, 'modifica inviata');
    await aspettaStato(t, aPosto);
    await menu(t, 'impostazioni');
    await t.tap(k('sincronia:versioni'));
    await t.pump();
    // La prima versione ha ancora la chiave di prima.
    await attendi(t, () => find.text('non leggibile').evaluate().length == 2, 'versioni aperte');
    await tocca(t, 'sincronia:versione:1');
    await attendi(t, () => find.text('Spariscono').evaluate().isNotEmpty, 'anteprima');
    expect(find.text('Di troppo'), findsOneWidget);
    expect(find.text('host-b'), findsOneWidget);
    await fotografa(t, '15-versioni');
    await t.tap(k('sincronia:ripristina'));
    await t.pump();
    await attendi(t, () => !c('sincronia:ripristina'), 'ripristino');
    await t.tap(find.text('Chiudi').last);
    await t.pumpAndSettle();
    expect(github.scritture, n + 2);
    expect(hostSalvato('uno', hostB), hostPrima);
    expect(k('nodo:Di troppo'), findsNothing);
    expect(originePassword(rif: rif('uno')).voce, 'Server lab');
    final copie = File(pc('uno')).parent.listSync().whereType<Directory>().map((d) => d.path);
    expect(copie.where((p) => p.contains('copia-prima-ripristino')), hasLength(1));

    // Il messaggio in basso copre la barra di stato finché non sparisce.
    await attendi(t, () => find.byType(SnackBar).evaluate().isEmpty, 'messaggio sparito');
    // Qualcuno svuota il repo: solo con la conferma si riparte da qui.
    github.file = null;
    await menu(t, 'adesso');
    await aspettaStato(t, 'File vecchio o mancante nel repo');
    expect(github.scritture, n + 2);
    await tocca(t, 'sincronia:stato');
    await tocca(t, 'sincronia:azione');
    await fotografa(t, '16-riparti');
    await t.tap(k('sincronia:riparti'));
    await t.pump();
    await aspettaStato(t, aPosto);
    expect(github.scritture, n + 3);
  });
}
