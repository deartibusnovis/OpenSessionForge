// Password lette da Dashlane, con una finta dcli e dati sintetici: collegamento dalla connessione e dai
// profili, uso, host da approvare, voce cambiata, Dashlane bloccato o assente, vault chiuso.
// Esecuzione dalla cartella app/: flutter test integration_test/dashlane_test.dart -d linux (o windows).
// Compila da sola la finta dcli (serve cargo).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/profili.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/esterni.dart';
import 'package:osf_app/src/rust/api/mcp.dart';
import 'package:osf_app/src/rust/api/terminale.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/vault.dart';

const marcato = 'SEGRETO-SINTETICO-1';
const principale = 'principale di prova';
const rifiuto = 'FattoreRifiutato { indice: 0, metodo: "password" }';
const idA = '11111111-1111-1111-1111-11111111111a';
const idB = '11111111-1111-1111-1111-11111111111b';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final sep = Platform.pathSeparator;
  final tmp = Directory.systemTemp.createTempSync('osf-dashlane-');
  final archivio = '${tmp.path}${sep}archivio.json';
  final cartellaDcli = Directory('${tmp.path}${sep}dcli finto')..createSync();
  final dcli = '${cartellaDcli.path}${sep}dcli.exe';
  final chiamate = File('${cartellaDcli.path}${sep}chiamate.txt');

  const hostA = 'Azienda/Linux/Produzione/host-a';
  const hostB = 'Azienda/Linux/Produzione/host-b';

  void finto({bool bloccato = false, bool accesso = true, int ritardo = 0}) =>
      File('${cartellaDcli.path}${sep}finto.json').writeAsStringSync(
        jsonEncode({
          'accesso': accesso,
          'bloccato': bloccato,
          'ritardo_ms': ritardo,
          'voci': [
            {
              'id': '{$idA}',
              'title': 'Linux lab',
              'login': 'lab-user',
              'url': 'host-a.example.invalid',
              'password': marcato,
              'note': 'SEGRETO-SINTETICO-NOTA',
            },
            {'id': '{$idB}', 'title': 'Linux altro', 'login': 'lab-admin', 'password': 'SEGRETO-SINTETICO-2'},
          ],
        }),
      );

  setUpAll(() async {
    await RustLib.init();
    final r = await Process.run('cargo', ['build', '--bin', 'dcli-finto'], workingDirectory: '../esterni');
    expect(r.exitCode, 0, reason: '${r.stderr}');
    File('../esterni/target/debug/dcli-finto${Platform.isWindows ? '.exe' : ''}').copySync(dcli);
    finto();
    Archivio.importa(percorso: percorsoLab).salvaLocale(percorso: archivio);
    compilaProfilo(archivio: archivio, nome: 'P', utente: 'lab-user', metodo: 'password', chiave: '');
    await creaVault(archivio: archivio, principale: principale);
  });
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));

  /// dcli gira fuori dal thread dell'interfaccia: `pumpAndSettle` non lo aspetta.
  Future<void> attendi(WidgetTester t, String chiave) async {
    final limite = DateTime.now().add(const Duration(seconds: 60));
    while (k(chiave).evaluate().isEmpty) {
      if (DateTime.now().isAfter(limite)) fail('$chiave: non arrivato in 60 secondi');
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pumpAndSettle();
  }

  Future<void> tocca(WidgetTester t, String chiave) async {
    await attendi(t, chiave);
    await t.ensureVisible(k(chiave));
    await t.pumpAndSettle();
    await t.tap(k(chiave));
    await t.pumpAndSettle();
  }

  Future<void> cerca(WidgetTester t, String testo) async {
    await attendi(t, 'dashlane:cerca');
    await t.enterText(k('dashlane:cerca'), testo);
    await tocca(t, 'dashlane:avvia-ricerca');
  }

  DatiConnessione dati(String percorso) =>
      Archivio.caricaLocale(percorso: archivio)!.connessione(percorso: percorso, archivio: archivio);

  /// Avvia l'accesso; `esiti` sono le risposte simulate del server, nell'ordine.
  Future<List<Credenziali>> avvia(WidgetTester t, DatiConnessione d, [List<Object?> esiti = const [null]]) async {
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
                altre: false,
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

  /// L'errore di una connessione vera verso una porta chiusa: la password si legge prima.
  Future<String> connetti(DatiConnessione d, {String? host}) async {
    try {
      await Terminale.connetti(
        p: ParametriSsh(
          host: host ?? d.host,
          porta: d.porta,
          improntaHost: 'SHA256:finta',
          utente: 'lab-user',
          interattiva: false,
          vault: riferimento(d, archivio, passphrase: false),
        ),
        colonne: 80,
        righe: 24,
        segreti: SegretiNascosti.nuovo(),
        rispondi: (_, _) async => null,
      );
      fail('connessione riuscita verso un host inesistente');
    } catch (e) {
      return testoErrore(e);
    }
  }

  void nessunSegretoSuDisco() {
    for (final f in tmp.listSync().whereType<File>()) {
      final testo = f.readAsStringSync();
      expect(testo, isNot(contains('SEGRETO-SINTETICO')), reason: f.path);
      expect(testo, isNot(contains(idA)), reason: f.path);
      expect(testo, isNot(contains('Linux lab')), reason: f.path);
    }
    expect(chiamate.readAsStringSync(), isNot(contains('SEGRETO')));
  }

  testWidgets('dcli assente, poi collegamento dalla connessione', (t) async {
    // La finta dcli non e' in PATH. Se sul PC ce n'e' una vera, qui non si puo' provare l'assenza.
    if (await statoDashlane(archivio: archivio) == StatoDashlane.mancante) {
      await avvia(t, dati(hostA));
      await tocca(t, 'cred:dashlane');
      await attendi(t, 'dashlane:mancante');
      await tocca(t, 'dashlane:annulla');
      expect(k('cred:password'), findsOneWidget);
    }
    await expectLater(scegliDcli(archivio: archivio, percorso: archivio), throwsA(anything));
    await scegliDcli(archivio: archivio, percorso: dcli);

    final c = await avvia(t, dati(hostA));
    await tocca(t, 'cred:dashlane');
    await cerca(t, 'linux');
    await attendi(t, 'dashlane-voce:$idA');
    expect(k('dashlane-voce:$idB'), findsOneWidget);
    expect(find.textContaining('SEGRETO'), findsNothing);
    await tocca(t, 'dashlane-voce:$idA');
    await tocca(t, 'vault:solo-questo');
    expect((c.single.dalVault, c.single.password), (true, ''));
    final v = vociVault(archivio: archivio).single;
    expect((v.nome, v.esterno, v.approvati.length), ('P', 'Linux lab', 1));
    nessunSegretoSuDisco();
  });

  testWidgets('uso, host non approvato, vault chiuso', (t) async {
    var c = await avvia(t, dati(hostA));
    expect(c.single.dalVault, isTrue);

    // La password arriva da dcli e la connessione prosegue fino alla rete.
    chiamate.writeAsStringSync('');
    expect(erroreDellaRete(await connetti(dati(hostA))), isTrue);
    expect(chiamate.readAsStringSync().trim(), 'read dl://$idA/password');

    // Host non approvato o vault chiuso: a Dashlane non si chiede nulla.
    chiamate.writeAsStringSync('');
    expect(await connetti(dati(hostA), host: 'altro.example.invalid'), contains('non approvata'));
    chiudiVault();
    expect(await connetti(dati(hostA)), contains('chiuso'));
    await expectLater(cercaInDashlane(archivio: archivio, cercato: 'linux'), throwsA(anything));
    expect(chiamate.readAsStringSync(), '');
    await sbloccaVault(archivio: archivio, principale: principale);

    // Chiuso mentre dcli risponde: la password si scarta.
    finto(ritardo: 2000);
    final inCorso = connetti(dati(hostA));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 700)));
    expect(chiamate.readAsStringSync(), contains('read'));
    chiudiVault();
    expect(await inCorso, contains('chiuso'));
    finto();
    await sbloccaVault(archivio: archivio, principale: principale);

    c = await avvia(t, dati(hostB));
    expect(k('vault:host'), findsOneWidget);
    await tocca(t, 'vault:approva');
    expect(c.single.dalVault, isTrue);
  });

  testWidgets('Dashlane bloccato o password rifiutata: si puo digitare e il collegamento resta', (t) async {
    finto(bloccato: true);
    final bloccato = await connetti(dati(hostA));
    expect(bloccato, startsWith('Dashlane: '));

    var c = await avvia(t, dati(hostA), [bloccato, null]);
    expect(k('cred:da-dashlane'), findsOneWidget);
    expect(t.widget<CheckboxListTile>(k('cred:ricorda')).value, isFalse);
    // Ancora bloccato: dice come sbloccarlo.
    await tocca(t, 'cred:dashlane-riprova');
    await attendi(t, 'dashlane:bloccato');
    expect(k('dashlane:apri-dcli'), findsOneWidget);
    finto();
    await tocca(t, 'dashlane:riprova');
    await t.runAsync(() async {
      while (c.length < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await t.pumpAndSettle();
    expect(c.last.dalVault, isTrue);

    // Rifiutata dal server: digitata per questa volta, il collegamento non cambia.
    c = await avvia(t, dati(hostA), [rifiuto, null]);
    expect(k('cred:motivo'), findsOneWidget);
    await t.enterText(find.descendant(of: k('cred:password'), matching: find.byType(EditableText)), 'a mano');
    await tocca(t, 'cred:connetti');
    expect((c.last.dalVault, c.last.ricorda), (false, false));
    expect(vociVault(archivio: archivio).single.esterno, 'Linux lab');
  });

  testWidgets('collegamento dai profili ed elenco dei segreti', (t) async {
    final a = Archivio.caricaLocale(percorso: archivio)!;
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Column(
              children: [
                ElevatedButton(
                  onPressed: () => gestisciProfili(ctx, a, archivio, cartellaXshell: '', onVai: (_) {}),
                  child: const Text('profili'),
                ),
                ElevatedButton(onPressed: () => mostraVoci(ctx, archivio), child: const Text('voci')),
              ],
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('profili'));
    await t.pumpAndSettle();
    expect(find.textContaining('voce «Linux lab»'), findsOneWidget);
    await tocca(t, 'dashlane-profilo:P');
    await cerca(t, 'admin');
    await attendi(t, 'dashlane-voce:$idB');
    expect(k('dashlane-voce:$idA'), findsNothing);
    await tocca(t, 'dashlane-voce:$idB');
    await tocca(t, 'vault:tutti');
    expect(find.textContaining('voce «Linux altro»'), findsOneWidget);
    await tocca(t, 'chiudi-profili');

    await t.tap(find.text('voci'));
    await t.pumpAndSettle();
    expect(find.textContaining('collegamento alla voce «Linux altro», la password resta in Dashlane'), findsOneWidget);
    expect(find.text('Segreti e collegamenti'), findsOneWidget);
    expect(find.byTooltip('Toglie collegamento e host approvati.\nLa voce in Dashlane resta.'), findsOneWidget);
    await tocca(t, 'vault-elimina:P');
    expect(vociVault(archivio: archivio), isEmpty);
    await tocca(t, 'vault:chiudi-voci');

    // Un collegamento fatto prima che il nome avesse un ripiego.
    final rif = RiferimentoVault(archivio: archivio, profilo: 'P', sessione: '');
    collegaDashlane(rif: rif, voce: idA, titolo: '', approvati: const []);
    expect(testoOrigine(rif), 'Password da Dashlane, voce «senza titolo»');
  });
}

/// Il nome sintetico non esiste in nessun DNS: qualunque sia il messaggio, non parla del vault.
bool erroreDellaRete(String e) => !e.startsWith('Dashlane') && !e.contains('vault') && !e.contains('approvata');
