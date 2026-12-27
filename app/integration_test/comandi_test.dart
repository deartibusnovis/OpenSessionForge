// Quick Commands (R07): creare gli insiemi, impostarli su cartelle e sessioni, la barra che segue la
// scheda attiva, rinominare ed eliminare. Nessun server.
// Esecuzione dalla cartella app/: flutter test integration_test/comandi_test.dart -d linux (o windows).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/linguette.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/vista.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/comandi.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

import 'riga_proprieta.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-comandi-');
  final sep = Platform.pathSeparator;
  final archivio = '${tmp.path}${sep}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  const linux = 'Azienda/Linux/Produzione';

  Finder k(String chiave) => find.byKey(Key(chiave));

  testWidgets('insiemi, proprietà ereditata e barra', (t) async {
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);

    Future<void> attendi() async {
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    Future<void> tocca(String chiave) async {
      await t.ensureVisible(k(chiave));
      await t.pumpAndSettle();
      await t.tap(k(chiave));
      await attendi();
    }

    Future<void> scrivi(String chiave, String testo) async {
      await t.tap(k(chiave));
      await t.enterText(k(chiave), testo);
      await t.pump();
    }

    Future<void> imposta(String nodo, String insieme) async {
      await tocca('nodo:$nodo');
      await inVistaProprieta(t, 'modifica:quick commands');
      await tocca('modifica:quick commands');
      await tocca('insieme:$insieme');
      await tocca('applica');
    }

    List<String> pulsanti() => [
      for (final w in t.widgetList(find.byWidgetPredicate((w) => '${w.key}'.startsWith("[<'quick:"))))
        '${w.key}'.split("'")[1].substring(6),
    ];
    String insieme() => t.widget<Text>(find.descendant(of: k('quick-insieme'), matching: find.byType(Text))).data!;

    final salvati = File('${tmp.path}${sep}quick_commands.json');

    Archivio.importa(percorso: percorsoLab).salvaLocale(percorso: archivio);
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    for (final n in ['Azienda', 'Azienda/Linux', linux]) {
      if (k('nodo:$n/').evaluate().isEmpty && k('nodo:$linux/host-a').evaluate().isEmpty) await t.tap(k('nodo:$n'));
      await attendi();
    }
    await tocca('nodo:$linux/host-a');
    await tocca('apri:$linux/host-a');
    // Senza insiemi c'è solo la linguetta; la barra dice da dove si comincia. Annullando non cambia nulla.
    expect(k('quick-commands'), findsNothing);
    await tocca('mostra-comandi');
    await tocca('quick-crea');
    expect(k('comando:nome'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await attendi();
    expect(k('quick-importa'), findsOneWidget);
    await tocca('mostra-comandi');
    expect(k('quick-commands'), findsNothing);
    await tocca('mostra-comandi');

    // Due insiemi dalla finestra.
    await tocca('menu:Strumenti');
    await tocca('menu:comandi');
    await scrivi('insieme:nome', 'Linux');
    await tocca('comandi:nuovo');
    await scrivi('comando:nome', 'Disco');
    await scrivi('comando:testo', 'df -h\nfree -m');
    await tocca('comandi:nuovo');
    await scrivi('comando:nome', 'Riavvia');
    await tocca('insiemi:salva');
    expect(k('insiemi:errore'), findsOneWidget, reason: 'un comando senza testo non si salva');
    expect(salvati.existsSync(), isFalse);
    await scrivi('comando:testo', 'sudo systemctl restart nginx');
    await tocca('comando:invia-a');
    await t.tap(find.text('Gruppo della scheda attiva').last);
    await attendi();
    await tocca('comando:conferma');
    await tocca('insiemi:nuovo');
    await scrivi('insieme:nome', 'Rete');
    await tocca('comandi:nuovo');
    await scrivi('comando:nome', 'Porte');
    await scrivi('comando:testo', 'ss -tlnp');
    await tocca('insiemi:salva');
    expect(k('insiemi:salva'), findsNothing);
    expect(salvati.existsSync(), isTrue);

    // La barra ora sceglie l'insieme, ma la sessione non ha ancora un insieme.
    expect(insieme(), 'Nessun gruppo');
    expect(k('quick-vuoto'), findsOneWidget);

    // Dalla cartella alla sessione; la scheda aperta segue subito.
    await imposta(linux, 'nome:Linux');
    expect(insieme(), 'Linux');
    expect(pulsanti(), ['Disco', 'Riavvia']);
    expect(find.text('al gruppo · chiede · Ctrl+F2'), findsOneWidget);
    expect((jsonDecode(File(archivio).readAsStringSync()) as Map)['versione'], 13);
    await imposta('$linux/host-b', 'nome:Rete');
    expect(pulsanti(), ['Disco', 'Riavvia'], reason: 'la barra segue la scheda attiva, non la riga scelta');
    await tocca('apri:$linux/host-b');
    expect(pulsanti(), ['Porte']);
    await tocca('scheda:host-a');
    expect(pulsanti(), ['Disco', 'Riavvia']);

    // Senza connessione, o senza un gruppo, il comando non parte e lo dice.
    await tocca('quick:Riavvia');
    expect(find.textContaining('host-a non è in un gruppo'), findsOneWidget);

    // Un altro insieme solo per questa scheda.
    await tocca('quick-insieme');
    await tocca('quick-scelta:nome:Rete');
    expect(pulsanti(), ['Porte']);
    await tocca('quick-insieme');
    await tocca('quick-scelta:sessione');
    expect(insieme(), 'Linux');

    // Un insieme in uso non si elimina; rinominato, cartella e barra lo seguono.
    await tocca('quick-insieme');
    await tocca('quick-modifica');
    expect(t.widget<TextButton>(k('insieme:elimina')).onPressed, isNull);
    expect(find.textContaining('Usato in: $linux'), findsOneWidget);
    await scrivi('insieme:nome', 'Server');
    await tocca('insiemi:salva');
    expect(insieme(), 'Server');
    expect(pulsanti(), ['Disco', 'Riavvia']);
    final a = Archivio.caricaLocale(percorso: archivio)!;
    expect(a.insiemiComandi(archivio: archivio).map((i) => i.nome), ['Rete', 'Server']);

    // Tasto destro sul comando: si apre proprio quello.
    await t.tap(k('quick:Riavvia'), buttons: kSecondaryMouseButton);
    await attendi();
    await tocca('quick-modifica-comando');
    expect(t.widget<TextField>(k('comando:nome')).controller!.text, 'Riavvia');
    await tocca('comando:elimina');
    await tocca('insiemi:salva');
    expect(pulsanti(), ['Disco']);

    // Nascosta dal menu, e lo si ricorda.
    await tocca('menu:Visualizza');
    await tocca('menu:Pannelli');
    await tocca('menu:barra-comandi');
    expect(k('quick-commands'), findsNothing);
    expect((jsonDecode(File('${tmp.path}${sep}ui.json').readAsStringSync()) as Map)['quickCommands'], isFalse);
  });

  testWidgets('il primo insieme creato dalla barra vuota vale per la scheda attiva', (t) async {
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final altro = Directory('${tmp.path}${sep}primo')..createSync();
    final archivio = '${altro.path}${sep}archivio.json';
    Archivio.importa(percorso: percorsoLab).salvaLocale(percorso: archivio);
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    Future<void> tocca(String chiave) async {
      await t.tap(k(chiave));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    // Anche prima di aprire una sessione la linguetta apre la barra.
    await tocca('mostra-comandi');
    expect(k('quick-crea'), findsOneWidget);
    await tocca('mostra-comandi');
    expect(k('quick-commands'), findsNothing);

    for (final n in ['Azienda', 'Azienda/Linux', linux]) {
      if (k('nodo:$linux/host-a').evaluate().isEmpty) await tocca('nodo:$n');
    }
    await tocca('nodo:$linux/host-a');
    await tocca('apri:$linux/host-a');
    await tocca('mostra-comandi');
    await tocca('quick-crea');
    await t.enterText(k('comando:nome'), 'Disco');
    await t.enterText(k('comando:testo'), 'df -h');
    await tocca('insiemi:salva');
    expect(k('quick:Disco'), findsOneWidget);
    expect(k('quick-crea'), findsNothing);

    // Senza puntina la barra sta sopra i terminali, che prendono anche il suo posto e poi non cambiano misura.
    Richiusura.attesa = const Duration(minutes: 5);
    addTearDown(() => Richiusura.attesa = const Duration(seconds: 3));
    double alto() => t.getSize(find.byType(VistaRiquadri)).height;
    final fissata = alto();
    await tocca('fissa-comandi');
    final intera = alto();
    expect(intera, greaterThan(fissata));
    expect(k('quick:Disco'), findsOneWidget);
    await tocca('quick-insieme');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(k('quick:Disco'), findsOneWidget, reason: 'un clic sulla barra non è fuori');
    await t.tapAt(t.getCenter(find.byType(VistaRiquadri)));
    await t.pumpAndSettle();
    expect(k('quick-commands'), findsNothing);
    expect(alto(), intera);

    // Da sola, dopo l'attesa.
    await tocca('mostra-comandi');
    expect(k('quick:Disco'), findsOneWidget);
    Richiusura.attesa = const Duration(milliseconds: 300);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(k('quick-commands'), findsNothing);
    expect(alto(), intera);

    // Al riavvio è chiusa; con la puntina resta.
    Future<void> riavvia() async {
      await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
      await t.pumpAndSettle();
      await tocca('nodo:$linux/host-a');
      await tocca('apri:$linux/host-a');
    }

    await riavvia();
    expect(k('quick-commands'), findsNothing);
    Richiusura.attesa = const Duration(minutes: 5);
    await tocca('mostra-comandi');
    await tocca('fissa-comandi');
    await riavvia();
    expect(k('quick-commands'), findsOneWidget);
  });

  testWidgets('«Usa in»: area, cartella e gruppo di schede, vince il più specifico', (t) async {
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final altro = Directory('${tmp.path}${sep}usa')..createSync();
    final archivio = '${altro.path}${sep}archivio.json';
    ComandoRapido comando(String n) =>
        ComandoRapido(nome: n, testo: 'uptime', inviaA: 'attiva', invio: true, conferma: false);
    InsiemeDaSalvare gruppo(String n) =>
        InsiemeDaSalvare(nome: n, comandi: [comando('Di $n')], impostatoSu: const [], gruppi: const [], aree: const []);
    final a = Archivio.importa(percorso: percorsoLab)
      ..applica(percorso: linux, proprieta: 'gruppo', valore: 'nodi', portata: 'cartella')
      ..salvaLocale(percorso: archivio)
      ..salvaInsiemiComandi(archivio: archivio, insiemi: [gruppo('A'), gruppo('B'), gruppo('C')]);
    expect(a.insiemiComandi(archivio: archivio).length, 3);
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    Future<void> tocca(String chiave) async {
      await t.ensureVisible(k(chiave));
      await t.pumpAndSettle();
      await t.tap(k(chiave));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    // Nella finestra: sceglie un gruppo di comandi e dove si usa.
    Future<void> usa(String gruppo, String dove, {String? nota}) async {
      await tocca('menu:Strumenti');
      await tocca('menu:comandi');
      await tocca('insiemi:$gruppo');
      await tocca('insieme:usa-in');
      await t.enterText(k('usa-in:cerca'), dove.split(':').last);
      await t.pumpAndSettle();
      await tocca('usa-in:$dove');
      if (nota != null) expect(find.text(nota), findsOneWidget);
      await tocca('usa-in:ok');
      expect(t.widget<TextButton>(k('insieme:elimina')).onPressed, isNull, reason: 'in uso');
      await tocca('insiemi:salva');
    }

    for (final n in ['Azienda', 'Azienda/Linux', linux]) {
      if (k('nodo:$linux/host-a').evaluate().isEmpty) await tocca('nodo:$n');
    }
    await tocca('nodo:$linux/host-a');
    await tocca('apri:$linux/host-a');
    expect(k('quick-vuoto'), findsOneWidget);
    await usa('A', 'area:Principale');
    expect(k('quick:Di A'), findsOneWidget);
    await usa('B', 'nodo:$linux');
    expect(k('quick:Di B'), findsOneWidget, reason: 'la cartella vince sull\'area');
    await usa('C', 'gruppo:nodi');
    expect(k('quick:Di C'), findsOneWidget, reason: 'il gruppo di schede vince sulla cartella');
    await tocca('quick-insieme');
    expect(find.text('Automatico: C, dal gruppo «nodi»'), findsOneWidget);
    await tocca('quick-scelta:nome:A');
    expect(k('quick:Di A'), findsOneWidget, reason: 'la scelta a mano vince su tutto');
    await tocca('quick-insieme');
    await tocca('quick-scelta:sessione');

    // Un gruppo di schede ha un gruppo di comandi solo: passa da C ad A.
    await usa('A', 'gruppo:nodi', nota: 'Prende il posto di «C»');
    expect(k('quick:Di A'), findsOneWidget);

    // L'area cambia nome e tiene i suoi comandi.
    await tocca('menu:Visualizza');
    await tocca('menu:aree');
    await tocca('menu:rinomina-area');
    await t.enterText(k('campo-nome'), 'Casa');
    await t.pump();
    await tocca('conferma-nome');
    final dopo = {
      for (final i in Archivio.caricaLocale(percorso: archivio)!.insiemiComandi(archivio: archivio))
        i.nome: (i.impostatoSu.join(), i.gruppi.join(), i.aree.join()),
    };
    expect(dopo, {'A': ('', 'nodi', 'Casa'), 'B': (linux, '', ''), 'C': ('', '', '')});
  });

  testWidgets('import da Xshell, assegnato a cartelle e sessioni', (t) async {
    t.view
      ..physicalSize = const Size(1440, 880)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final altro = Directory('${tmp.path}${sep}import')..createSync();
    final archivio = '${altro.path}${sep}archivio.json';
    final cartella = [Directory(percorsoLab).parent.path, 'QuickCommands', 'Sessions'].join(sep);
    Archivio.importa(percorso: cartella).salvaLocale(percorso: archivio);
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: cartella, percorsoArchivio: archivio));
    await t.pumpAndSettle();

    Future<void> tocca(String chiave) async {
      await t.tap(k(chiave));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    // Dalla finestra degli insiemi; quello proposto a finestra vuota non resta.
    await tocca('menu:Strumenti');
    await tocca('menu:comandi');
    await tocca('insiemi:importa');
    expect(t.widget<Text>(k('importa-insieme:Base')).data, 'Base · 3 comandi: Disco, Due righe, Senza Invio');
    expect(find.text('Azienda/Linux → Base'), findsOneWidget);
    expect(find.text('Azienda/Rete/sw-a → Lab'), findsOneWidget);
    await tocca('importa-comandi:importa');
    var a = Archivio.caricaLocale(percorso: archivio)!;
    expect([for (final i in a.insiemiComandi(archivio: archivio)) (i.nome, i.sessioni)], [('Base', 2), ('Lab', 1)]);

    // Una seconda volta non c'è nulla da fare.
    await tocca('menu:File');
    await tocca('menu:Importa');
    await tocca('menu:importa-comandi');
    expect(find.textContaining('già presente'), findsNWidgets(2));
    expect(t.widget<FilledButton>(k('importa-comandi:importa')).onPressed, isNull);
  });
}
