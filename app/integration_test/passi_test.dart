// Passi dopo il login (R10): editor, ereditarietà, risposte nel vault, import dei Login Prompts e
// risposte chieste prima di connettersi. Nessun server: l'esecuzione è in passi_ssh_test.dart.
// Esecuzione dalla cartella app/: flutter test integration_test/passi_test.dart -d linux (o windows).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/passi.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/passi.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

const marcato = 'SEGRETO-SINTETICO-1';
const principale = 'principale di prova';
const labPrompts = '../lab/xshell8-sintetico/LoginPrompts';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-passi-');
  tearDownAll(() => tmp.deleteSync(recursive: true));
  String archivioIn(String nome) =>
      '${(Directory('${tmp.path}/$nome')..createSync()).path}${Platform.pathSeparator}archivio.json';

  Finder k(String chiave) => find.byKey(Key(chiave));

  /// I passi stanno sotto le proprieta': in una finestra bassa la riga non e' ancora costruita.
  Future<void> inFondo(WidgetTester t, String chiave) =>
      t.dragUntilVisible(k(chiave), k('pannello-proprieta'), const Offset(0, -60));

  Future<void> tocca(WidgetTester t, String chiave) async {
    if (chiave == 'modifica:passi') await inFondo(t, chiave);
    await t.ensureVisible(k(chiave));
    await t.pumpAndSettle();
    await t.tap(k(chiave));
    await t.pumpAndSettle();
  }

  Future<void> scrivi(WidgetTester t, String chiave, String testo) async {
    final campo = find.descendant(of: k(chiave), matching: find.byType(EditableText));
    await t.ensureVisible(campo);
    await t.pumpAndSettle();
    await t.tap(campo);
    await t.pump();
    await t.enterText(campo, testo);
    await t.pumpAndSettle();
  }

  Future<void> tipo(WidgetTester t, int passo, String nome) async {
    await tocca(t, 'passi:$passo:tipo');
    await t.tap(find.text(nome).last);
    await t.pumpAndSettle();
  }

  Future<void> modo(WidgetTester t, String nome) async {
    await t.tap(find.descendant(of: k('passi:modo'), matching: find.text(nome)));
    await t.pumpAndSettle();
  }

  /// Il vault lavora in Rust fuori dal thread dell'interfaccia: `pumpAndSettle` non lo aspetta.
  Future<void> attendi(WidgetTester t, Finder f) async {
    final limite = DateTime.now().add(const Duration(seconds: 60));
    while (f.evaluate().isEmpty && DateTime.now().isBefore(limite)) {
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pumpAndSettle();
    expect(f, findsWidgets);
  }

  bool acceso(WidgetTester t, String chiave) => t.widget<Checkbox>(k(chiave)).value!;

  void nessunSegretoSuDisco() {
    for (final f in tmp.listSync(recursive: true).whereType<File>()) {
      expect(f.readAsStringSync(), isNot(contains('SEGRETO-SINTETICO')), reason: f.path);
    }
  }

  testWidgets('editor: lista su una cartella, risposta nel vault, ereditarietà e annulla', (t) async {
    final archivio = archivioIn('editor');
    const cartella = 'Azienda/Linux/Produzione';
    const hostA = '$cartella/host-a';
    Archivio.importa(percorso: percorsoLab).salvaLocale(percorso: archivio);
    File('${File(archivio).parent.path}/ui.json')
        .writeAsStringSync('{"aperte":["Azienda","Azienda/Linux","$cartella"]}');
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await tocca(t, 'nodo:$cartella');
    await tocca(t, 'modifica:passi');
    expect(find.textContaining('Nessuna cartella sopra ha una lista'), findsOneWidget);
    await modo(t, 'Lista propria');
    expect(t.widget<FilledButton>(k('passi:anteprima')).onPressed, isNull, reason: 'lista vuota');

    await tocca(t, 'passi:aggiungi');
    await scrivi(t, 'passi:1:testo', 'sudo -i');
    await tocca(t, 'passi:aggiungi');
    await scrivi(t, 'passi:2:testo', 'x');
    await scrivi(t, 'passi:2:attendi', 'password for lab-user:');
    expect(k('passi:2:in-chiaro'), findsOneWidget, reason: 'una password scritta come testo resterebbe in chiaro');
    await tipo(t, 2, 'Risposta segreta');
    expect(k('passi:2:in-chiaro'), findsNothing);
    expect(acceso(t, 'passi:2:conferma'), isFalse);
    await scrivi(t, 'passi:2:attendi', '');
    expect(find.textContaining('un segreto richiede il testo'), findsOneWidget);
    await scrivi(t, 'passi:2:attendi', 'password for lab-user:');
    await scrivi(t, 'passi:2:risposta', marcato);

    // Un salto prima del segreto accende la conferma; spegnerla è una scelta che resta.
    await scrivi(t, 'passi:1:testo', 'ssh altro.example.invalid');
    expect(k('passi:2:salto'), findsOneWidget);
    expect(acceso(t, 'passi:2:conferma'), isTrue);
    await tocca(t, 'passi:2:conferma');
    await scrivi(t, 'passi:1:testo', 'ssh altro2.example.invalid');
    expect(acceso(t, 'passi:2:conferma'), isFalse);
    await scrivi(t, 'passi:1:testo', 'sudo -i');
    expect(k('passi:2:salto'), findsNothing);

    await tocca(t, 'passi:anteprima');
    expect(find.textContaining('host-a: nessun passo → 2 passi'), findsOneWidget);
    expect(k('portata:ramo'), findsOneWidget);
    await tocca(t, 'applica');
    await scrivi(t, 'vault:nuova', principale);
    await scrivi(t, 'vault:ripeti', principale);
    await t.tap(k('vault:conferma'));
    await attendi(t, k('vault:tutti'));
    await tocca(t, 'vault:tutti');
    await attendi(t, find.text('Passi salvati, risposte nel vault'));
    nessunSegretoSuDisco();
    final voce = vociVault(archivio: archivio).single;
    expect((voce.ambito, voce.nome), ('passo', '$cartella · passo 2'));
    expect(voce.approvati.map((h) => h.porta).toSet(), {22, 2222}, reason: 'host-a e host-b approvati insieme');

    // La sessione eredita; una lista propria parte dalla copia, senza la risposta.
    await tocca(t, 'nodo:$hostA');
    expect(find.text('2. attendi «password for lab-user:», invia risposta segreta'), findsOneWidget);
    await inFondo(t, 'origine:$hostA:passi');
    expect(find.descendant(of: k('origine:$hostA:passi'), matching: find.text('da $cartella')), findsOneWidget);
    await tocca(t, 'modifica:passi');
    await modo(t, 'Lista propria');
    await tocca(t, 'passi:copia');
    expect(find.textContaining('Già nel vault'), findsNothing);
    await tocca(t, 'passi:2:su');
    await tocca(t, 'passi:2:togli');
    await tocca(t, 'passi:anteprima');
    await tocca(t, 'applica');
    await inFondo(t, 'origine:$hostA:passi');
    expect(find.descendant(of: k('origine:$hostA:passi'), matching: find.text('locale')), findsOneWidget);
    Archivio salvato() => Archivio.caricaLocale(percorso: archivio)!;
    expect(salvato().passi(percorso: hostA).passi.single.attendi, 'password for lab-user:');

    // Annullare riporta la lista ereditata; «Nessun passo» la disattiva solo qui.
    await tocca(t, 'annulla-modifica');
    expect(salvato().passi(percorso: hostA).passi.length, 2);
    await tocca(t, 'modifica:passi');
    await modo(t, 'Nessun passo');
    await tocca(t, 'passi:anteprima');
    await tocca(t, 'applica');
    expect(find.text('disattivati qui'), findsOneWidget);
    expect(salvato().passi(percorso: '$cartella/host-b').passi.length, 2);

    // Riaprendo l'editor della cartella la risposta risulta salvata, ma non si vede.
    await tocca(t, 'nodo:$cartella');
    await tocca(t, 'modifica:passi');
    expect(find.textContaining('Già nel vault'), findsOneWidget);
    await tocca(t, 'passi:annulla');
    bloccaVault();
  });

  testWidgets('import dei Login Prompts: gruppi, segreti da compilare, liste esistenti intatte', (t) async {
    final archivio = archivioIn('prompts');
    Archivio.importa(percorso: labPrompts).salvaLocale(percorso: archivio);
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: labPrompts, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    for (final v in ['File', 'Importa', 'login-prompts']) {
      await t.tap(k('menu:$v'));
      await t.pumpAndSettle();
    }
    expect(t.widget<CheckboxListTile>(k('prompts:gruppo:Azienda/Linux')).value, isFalse, reason: 'ha un segreto');
    expect(find.textContaining('SEGRETO-SINTETICO'), findsNothing);
    await tocca(t, 'prompts:gruppo:Azienda/Linux');
    await tocca(t, 'prompts:importa');
    final a = Archivio.caricaLocale(percorso: archivio)!;
    expect(a.passi(percorso: 'Azienda/Linux').locale, isTrue);
    expect(a.passi(percorso: 'Azienda/Linux/lin-a').origine, 'Azienda/Linux');
    expect(a.passi(percorso: 'Azienda/Linux/lin-senza').passi, isEmpty, reason: 'in Xshell non aveva passi');
    expect(a.passi(percorso: 'Azienda/Linux/lin-vuota').passi, isEmpty, reason: 'in Xshell non inviava segreti');
    expect(a.passi(percorso: 'Azienda/Linux/lin-salto').passi.last.conferma, isTrue);
    nessunSegretoSuDisco();
    expect(k('annulla-modifica'), findsOneWidget);
  });

  testWidgets('prima di connettersi: risposta mancante, ricordata, host nuovo, vault bloccato', (t) async {
    final archivio = archivioIn('connessione');
    final a = Archivio.importa(percorso: percorsoLab);
    const cartella = 'Azienda/Linux/Produzione';
    PassoLogin segreto(String attendi, {bool profilo = false}) => PassoLogin(
      id: nuovoIdPasso(),
      attendi: attendi,
      testo: '',
      segreto: true,
      dalProfilo: profilo,
      conferma: false,
      aCapo: true,
    );
    a.applicaPassi(
      percorso: cartella,
      modo: ModoPassi.propria,
      passi: [segreto('enable:'), segreto('password:', profilo: true)],
      timeout: 5,
      portata: 'cartella',
    );
    a.salvaLocale(percorso: archivio);
    compilaProfilo(archivio: archivio, nome: 'P', utente: 'lab-user', metodo: 'password', chiave: '');
    await creaVault(archivio: archivio, principale: principale);
    DatiConnessione dati(String host) => a.connessione(percorso: '$cartella/$host', archivio: archivio);

    late BuildContext contesto;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              contesto = ctx;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    Future<Future<PassiPreparati?>> prepara(String host) async {
      final f = preparaPassi(contesto, dati(host), archivio: archivio, alLogin: true);
      await t.pumpAndSettle();
      return f;
    }

    // La password del profilo arriva dal login: qui si chiede solo la risposta del passo.
    var f = await prepara('host-a');
    expect(k('risposta:1'), findsOneWidget);
    expect(k('risposta:2'), findsNothing);
    await scrivi(t, 'risposta:1', marcato);
    await tocca(t, 'risposte:ricorda');
    await tocca(t, 'risposte:continua');
    var p = (await f)!;
    Map<String, String> risposte(Credenziali c) => {for (final r in p.connessione(c)!.risposte) r.passo: r.valore};
    expect(risposte(const Credenziali(utente: 'lab-user', metodo: 'password', password: 'pw')).values, [marcato, 'pw']);
    expect(risposte(const Credenziali(utente: 'altro', metodo: 'password', password: 'pw')).values, [
      marcato,
    ], reason: 'la password di un altro utente non vale per i passi');
    expect(await p.salva(contesto), contains('salvate nel vault'));
    nessunSegretoSuDisco();

    // Salvata per questo host: nessuna domanda e nessun valore in Dart.
    f = await prepara('host-a');
    p = (await f)!;
    expect(p.connessione()!.risposte, isEmpty);

    // Stesso passo, altro host: serve l'approvazione.
    f = await prepara('host-b');
    expect(k('vault:host'), findsOneWidget);
    await tocca(t, 'vault:approva');
    expect((await f)!.connessione()!.risposte, isEmpty);

    // Vault bloccato: annullare annulla la connessione, digitare chiede la risposta, che si può saltare.
    bloccaVault();
    f = await prepara('host-a');
    await tocca(t, 'vault:annulla');
    expect(await f, isNull);
    f = await prepara('host-a');
    await tocca(t, 'vault:digita');
    await tocca(t, 'risposte:senza');
    expect((await f)!.connessione(), isNull);
  });
}
