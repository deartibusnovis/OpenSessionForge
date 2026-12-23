// Finestra delle credenziali: quando si salta, quando chiede solo il segreto, quando è completa.
// Nessun server: la connessione è simulata. Chiavi: solo intestazioni sintetiche, nessuna vera.
// Esecuzione: flutter test integration_test/accesso_test.dart -d linux (o windows).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/agente.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/terminale.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-accesso-');
  final sep = Platform.pathSeparator;
  final archivio = '${tmp.path}${sep}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  String chiave(String nome, String corpo) {
    final f = File('${tmp.path}$sep$nome')
      ..writeAsStringSync('-----BEGIN OPENSSH PRIVATE KEY-----\n$corpo\n-----END OPENSSH PRIVATE KEY-----\n');
    return f.path;
  }

  final inChiaro = chiave('lab_chiaro', 'b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ');
  final cifrata = chiave('lab_cifrata', 'b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHI');

  DatiConnessione dati({
    String metodo = 'chiave',
    String chiave = '',
    String manca = '',
    String profilo = 'Lab',
    String protocollo = 'SSH',
  }) => DatiConnessione(
    appunti: '',
    nome: 'host-a',
    protocollo: protocollo,
    host: 'host-a.example.invalid',
    porta: 22,
    utente: 'lab-user',
    metodo: metodo,
    chiave: chiave,
    profilo: profilo,
    profiloManca: manca,
    profiloSessioni: 3,
    sessione: 'sessione-a',
    utenteProprio: false,
    profiloPassword: profilo,
  );

  /// Avvia l'accesso; `esiti` sono le risposte simulate del server, nell'ordine.
  Future<List<Credenziali>> avvia(WidgetTester t, DatiConnessione d, List<Object?> esiti, {bool altre = false}) async {
    final tentativi = <Credenziali>[];
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => accedi(
                ctx,
                d,
                archivio: archivio,
                altre: altre,
                prova: (c) async {
                  tentativi.add(c);
                  return esiti[tentativi.length - 1];
                },
              ),
              child: const Text('avvia'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('avvia'));
    await t.pumpAndSettle();
    return tentativi;
  }

  final utente = find.byKey(const Key('cred:utente'));
  final passphrase = find.byKey(const Key('cred:passphrase'));
  final connetti = find.byKey(const Key('cred:connetti'));
  const rifiuto = 'FattoreRifiutato { indice: 0, metodo: "publickey" }';

  testWidgets('chiave senza passphrase: diretta; rifiutata: finestra completa e salvataggio nel profilo', (t) async {
    expect((await avvia(t, dati(chiave: inChiaro), [null])).single.chiave, inChiaro);
    expect(connetti, findsNothing);

    final tentativi = await avvia(t, dati(chiave: inChiaro), [rifiuto, null]);
    expect(tentativi, hasLength(1));
    expect(utente, findsOneWidget);
    expect(find.textContaining('non accetta la chiave'), findsOneWidget);
    await t.enterText(utente, 'lab-admin');
    await t.ensureVisible(find.byKey(const Key('cred:salva-profilo')));
    await t.tap(find.byKey(const Key('cred:salva-profilo')));
    await t.pumpAndSettle();
    await t.tap(connetti);
    await t.pumpAndSettle();
    expect(tentativi.last.utente, 'lab-admin');
    final json = File('${tmp.path}${sep}profili.json').readAsStringSync();
    expect(json, contains('lab-admin'));
    expect(json, contains('lab_chiaro'));
  });

  testWidgets('serve solo il segreto: finestra ridotta, con passaggio a quella completa', (t) async {
    final tentativi = await avvia(t, dati(chiave: cifrata), [null]);
    expect(tentativi, isEmpty);
    expect(utente, findsNothing);
    await t.enterText(find.descendant(of: passphrase, matching: find.byType(EditableText)), 'finta');
    await t.tap(connetti);
    await t.pumpAndSettle();
    expect((tentativi.single.utente, tentativi.single.passphrase), ('lab-user', 'finta'));
    expect(File('${tmp.path}${sep}profili.json').readAsStringSync(), isNot(contains('finta')));

    await avvia(t, dati(metodo: 'password'), []);
    expect(utente, findsNothing);
    expect(find.byKey(const Key('cred:password')), findsOneWidget);
    await t.tap(find.byKey(const Key('cred:altre')));
    await t.pumpAndSettle();
    expect(utente, findsOneWidget);
  });

  testWidgets('finestra completa: profilo incompleto, altre credenziali, chiave non valida', (t) async {
    await avvia(t, dati(chiave: inChiaro, manca: "l'utente"), []);
    expect(utente, findsOneWidget);
    expect(passphrase, findsOneWidget, reason: 'il metodo del profilo vale anche senza utente');
    expect(find.textContaining('non ha un utente: uso «'), findsOneWidget);

    expect(await avvia(t, dati(chiave: inChiaro), [], altre: true), isEmpty);
    expect(utente, findsOneWidget);

    await avvia(t, dati(chiave: '${tmp.path}${sep}assente'), []);
    expect(find.textContaining('non esiste'), findsOneWidget);
    expect(find.text('Connetti comunque'), findsOneWidget);

    // Errore di rete: niente finestra, resta il messaggio nella scheda.
    expect(await avvia(t, dati(chiave: inChiaro), ['connection refused']), hasLength(1));
    expect(connetti, findsNothing);
  });

  testWidgets('chiave dell\'agente: diretta, poi scelta dall\'elenco, mai la password', (t) async {
    const prima = 'SHA256:primaprimaprimaprimaprimaprimaprimaprima123';
    const altra = 'SHA256:altraaltraaltraaltraaltraaltraaltraaltra123';
    final vere = leggiChiaviAgente;
    addTearDown(() => leggiChiaviAgente = vere);
    const chiaviFinte = [
      ChiaveAgenteSsh(impronta: prima, commento: 'chiave-uno', tipo: 'ssh-ed25519'),
      ChiaveAgenteSsh(impronta: altra, commento: 'chiave-due', tipo: 'ssh-rsa'),
    ];
    leggiChiaviAgente = () async => chiaviFinte;
    final d = dati(metodo: 'agente', chiave: prima);

    final diretta = (await avvia(t, d, [null])).single;
    expect((diretta.metodo, diretta.chiave, diretta.password), ('agente', prima, ''));
    expect(connetti, findsNothing);

    // La chiave manca dall'agente: resta il metodo del profilo, senza ripiego sulla password.
    final tentativi = await avvia(t, d, ['Agente("la chiave $prima non è nell\'agente SSH")', null]);
    expect(tentativi, hasLength(1));
    expect(find.textContaining('non è nell\'agente SSH'), findsOneWidget);
    expect(find.byKey(const Key('cred:password')), findsNothing);
    expect(find.byKey(const Key('cred:ricorda')), findsNothing);
    await t.tap(find.textContaining('chiave-uno'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('chiave-due').last);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('cred:salva-profilo')));
    await t.tap(find.byKey(const Key('cred:salva-profilo')));
    await t.pumpAndSettle();
    await t.tap(connetti);
    await t.pumpAndSettle();
    expect(tentativi.last.chiave, altra);
    final json = File('${tmp.path}${sep}profili.json').readAsStringSync();
    expect(json, contains(altra));
    expect(json, contains('"agente"'));

    // Nessuna chiave scelta: non si prova nemmeno. Agente spento: lo dice, e si può rileggere.
    leggiChiaviAgente = () async => throw 'Agente("nessun agente SSH attivo")';
    final vuota = await avvia(t, dati(metodo: 'agente', manca: 'la chiave dell\'agente'), [null]);
    expect(find.textContaining('Nessun agente SSH attivo'), findsOneWidget);
    await t.tap(connetti);
    await t.pumpAndSettle();
    expect(vuota, isEmpty);
    expect(find.text('Scegli una chiave dell\'agente.'), findsOneWidget);
    leggiChiaviAgente = () async => chiaviFinte;
    await t.tap(find.byKey(const Key('cred:agente-rileggi')));
    await t.pumpAndSettle();
    await t.tap(find.text('Chiave dell\'agente'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('chiave-uno').last);
    await t.pumpAndSettle();
    await t.tap(connetti);
    await t.pumpAndSettle();
    expect(vuota.single.chiave, prima);
  });

  testWidgets('chiavi note proposte a campo vuoto', (t) async {
    final cartella = Directory('${tmp.path}${sep}ssh')..createSync();
    File(inChiaro).copySync('${cartella.path}${sep}id_lab');
    File('${cartella.path}${sep}id_lab.pub').writeAsStringSync('ssh-ed25519 AAAA lab\n');
    final note = chiaviNote(archivio: archivio, cartella: cartella.path);
    expect(note.map((n) => n.percorso), contains(inChiaro));
    expect(note.map((n) => n.percorso), contains('${cartella.path}${sep}id_lab'));
    expect(note.where((n) => n.percorso.endsWith('.pub')), isEmpty);

    await avvia(t, dati(manca: 'il file della chiave'), []);
    await t.ensureVisible(find.byKey(Key('chiave-nota:$inChiaro')));
    await t.tap(find.byKey(Key('chiave-nota:$inChiaro')));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byKey(const Key('cred:chiave'))).controller!.text, inChiaro);
  });
}
