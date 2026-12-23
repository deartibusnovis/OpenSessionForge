// Creare, duplicare, rinominare, spostare (anche trascinando), archiviare, eliminare e ripristinare dall'albero. Nessun server.
// Esecuzione dalla cartella app/: flutter test integration_test/struttura_test.dart -d linux (o windows).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/tema.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  late Directory tmp;
  late String archivio;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('osf-struttura-');
    archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  });
  tearDown(() {
    bloccaVault();
    tmp.deleteSync(recursive: true);
  });

  const linux = 'Azienda/Linux';
  const cartella = '$linux/Produzione';
  const a = '$cartella/host-a';

  Finder k(String chiave) => find.byKey(Key(chiave));
  String valore(WidgetTester t, String nome) => t.widget<Text>(k('riepilogo-valore:$nome')).data!;
  String testo(WidgetTester t, String chiave) => t.widget<Text>(k(chiave)).data!;
  List<String> salvate() => [
    for (final v in Archivio.caricaLocale(percorso: archivio)!.voci())
      if (!v.cartella) v.percorso,
  ];

  // Il doppio clic ritarda il tocco singolo.
  Future<void> attendi(WidgetTester t) async {
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> tocca(WidgetTester t, String chiave) async {
    await t.ensureVisible(k(chiave));
    await t.pumpAndSettle();
    await t.tap(k(chiave));
    await attendi(t);
  }

  Future<void> destro(WidgetTester t, String nodo, String voce) async {
    await t.ensureVisible(k('nodo:$nodo'));
    await t.pumpAndSettle();
    await t.tap(k('nodo:$nodo'), buttons: kSecondaryMouseButton);
    await attendi(t);
    await tocca(t, 'menu:$voce');
  }

  Future<void> file(WidgetTester t, String voce) async {
    await tocca(t, 'menu:File');
    await tocca(t, 'menu:$voce');
  }

  Future<void> scrivi(WidgetTester t, String campo, String testo) async {
    // Dopo un clic altrove il testo andrebbe perso: prima si riprende il campo.
    await t.tap(k('struttura:$campo'));
    await t.enterText(k('struttura:$campo'), testo);
    await t.pump();
  }

  Future<void> scegli(WidgetTester t, String campo, String voce) async {
    await tocca(t, 'struttura:$campo');
    await t.tap(find.text(voce).last);
    await t.pumpAndSettle();
  }

  Future<void> apri(WidgetTester t, {bool lab = true, void Function(Archivio a)? prepara}) async {
    // Su Windows la finestra di prova e' bassa.
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    if (lab) {
      final dati = Archivio.importa(percorso: percorsoLab);
      prepara?.call(dati);
      dati.salvaLocale(percorso: archivio);
    }
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    if (lab) {
      for (final p in ['Azienda', linux, cartella]) {
        await tocca(t, 'nodo:$p');
      }
    }
  }

  testWidgets('senza importare si comincia da una cartella e una sessione', (t) async {
    await apri(t, lab: false);
    await file(t, 'nuova-cartella');
    await tocca(t, 'struttura:conferma');
    expect(testo(t, 'struttura:errore'), 'Il nome non può essere vuoto.');
    await scrivi(t, 'nome', 'Casa');
    await tocca(t, 'struttura:conferma');
    expect(k('nodo:Casa'), findsOneWidget);

    await destro(t, 'Casa', 'nuovaSessione');
    expect(t.widget<TextField>(k('struttura:porta')).controller!.text, '22');
    await scegli(t, 'protocollo', 'RDP');
    expect(t.widget<TextField>(k('struttura:porta')).controller!.text, '3389');
    await tocca(t, 'struttura:conferma');
    expect(testo(t, 'struttura:errore'), contains('vuoto'));
    await scrivi(t, 'host', 'pc.example.invalid');
    await scrivi(t, 'utente', 'lab-user');
    await tocca(t, 'struttura:conferma');
    // Senza nome vale l'host; la voce nuova e' selezionata.
    expect(
      [
        for (final r in ['Nome', 'Host', 'Utente', 'Protocollo', 'Porta']) valore(t, r),
      ],
      ['pc.example.invalid', 'pc.example.invalid', 'lab-user', 'RDP', '3389'],
    );
    expect(k('riepilogo-modificato:Host'), findsNothing);
    expect(t.widget<Etichetta>(k('dato-origine:host')).testo, 'scritto nell\'app');

    // Nello spazio vuoto si crea una cartella in cima.
    await t.tapAt(t.getBottomLeft(k('sfondo-albero')) + const Offset(40, -20), buttons: kSecondaryMouseButton);
    await attendi(t);
    await tocca(t, 'menu:nuovaCartella');
    await scrivi(t, 'nome', 'casa');
    await tocca(t, 'struttura:conferma');
    expect(testo(t, 'struttura:errore'), contains("c'è già"));
    await scrivi(t, 'nome', 'Ufficio');
    await tocca(t, 'struttura:conferma');
    expect(k('nodo:Ufficio'), findsOneWidget);
    expect(salvate(), ['Casa/pc.example.invalid']);
  });

  testWidgets('duplica, rinomina e sposta, con anteprima e annulla', (t) async {
    await apri(t);
    await destro(t, a, 'duplica');
    expect(valore(t, 'Nome'), 'host-a (2)');
    await destro(t, '$a (2)', 'rinomina');
    await scrivi(t, 'nome', 'HOST-B');
    await tocca(t, 'struttura:conferma');
    expect(testo(t, 'struttura:errore'), contains("c'è già"));
    await scrivi(t, 'nome', 'copia');
    await tocca(t, 'struttura:conferma');
    expect(salvate(), contains('$cartella/copia'));

    await destro(t, '$cartella/copia', 'sposta');
    expect(t.widget<FilledButton>(k('struttura:conferma')).onPressed, isNull);
    await scegli(t, 'cartella', 'Azienda/Windows');
    expect(k('struttura:cambia'), findsOneWidget);
    await tocca(t, 'struttura:conferma');
    expect(k('nodo:Azienda/Windows/copia'), findsOneWidget);
    await tocca(t, 'annulla-modifica');
    expect(salvate(), contains('$cartella/copia'));
  });

  testWidgets('una sessione si trascina in un\'altra cartella', (t) async {
    await apri(t);
    Offset centro(String nodo) => t.getCenter(k('nodo:$nodo'));
    Future<TestGesture> prendi(String nodo) async {
      final g = await t.startGesture(centro(nodo), kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(0, 5));
      await t.pump();
      expect(k('trascina:etichetta'), findsNothing, reason: 'un clic poco fermo non trascina');
      await g.moveBy(const Offset(0, 10));
      await t.pump();
      expect(k('trascina:etichetta'), findsOneWidget);
      return g;
    }

    // Esc lascia tutto com'era.
    final prima = salvate();
    var g = await prendi(a);
    await g.moveTo(centro('Azienda/Rete'));
    await t.pump();
    expect(testo(t, 'trascina:etichetta'), 'host-a → Rete');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(k('trascina:etichetta'), findsNothing);
    await g.up();
    await attendi(t);
    expect(salvate(), prima);

    // Nessun valore cambia: si sposta subito, e «Annulla» la riporta.
    g = await prendi(a);
    await g.moveTo(centro(linux));
    await t.pump();
    await g.up();
    await attendi(t);
    expect(salvate(), contains('$linux/host-a'));
    expect(k('struttura:conferma'), findsNothing);
    await t.tap(find.widgetWithText(SnackBarAction, 'Annulla'));
    await attendi(t);
    expect(salvate(), prima);

    // Una cartella chiusa si apre fermandosi sopra; lasciare nella propria cartella non fa nulla.
    expect(k('nodo:Azienda/Rete/host-a'), findsNothing);
    g = await prendi(a);
    await g.moveTo(centro('Azienda/Rete'));
    await t.pump(const Duration(milliseconds: 800));
    await t.pump();
    expect(k('nodo:Azienda/Rete/host-a'), findsOneWidget);
    await g.moveTo(centro(cartella));
    await t.pump();
    expect(testo(t, 'trascina:etichetta'), 'host-a');
    await g.up();
    await attendi(t);
    expect(salvate(), prima);

    // In Rete c'e' gia' un host-a.
    g = await prendi(a);
    await g.moveTo(centro('Azienda/Rete/host-a'));
    await t.pump();
    expect(testo(t, 'trascina:etichetta'), 'host-a → Rete');
    await g.up();
    await attendi(t);
    expect(find.textContaining('non spostata'), findsOneWidget);
    expect(salvate(), prima);
  });

  testWidgets('trascinando dove cambia il profilo si conferma', (t) async {
    await apri(
      t,
      prepara: (x) =>
          x.applica(percorso: 'Azienda/Windows', proprieta: 'profilo', valore: 'Altro', portata: 'cartella'),
    );
    final prima = salvate();
    Future<void> trascina() async {
      final g = await t.startGesture(t.getCenter(k('nodo:$a')), kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(0, 12));
      await g.moveTo(t.getCenter(k('nodo:Azienda/Windows')));
      await t.pump();
      await g.up();
      await attendi(t);
    }

    await trascina();
    expect(k('struttura:cambia'), findsOneWidget);
    expect(find.textContaining('→ Altro'), findsOneWidget);
    await t.tap(find.text('Annulla').last);
    await t.pumpAndSettle();
    expect(salvate(), prima);
    await trascina();
    await tocca(t, 'struttura:conferma');
    expect(salvate(), contains('Azienda/Windows/host-a'));
  });

  testWidgets('una cartella eliminata va nel Cestino e torna, la scheda resta aperta', (t) async {
    await apri(t);
    final prima = salvate();
    await tocca(t, 'nodo:$a');
    await t.tap(k('apri:$a'));
    await t.pump(const Duration(milliseconds: 500));
    expect(k('scheda:host-a'), findsOneWidget);

    await destro(t, linux, 'elimina');
    expect(
      testo(t, 'elimina-voce:testo'),
      allOf(contains('Contiene 2 sessioni e 1 sottocartella'), contains('scheda aperta resta')),
    );
    await t.tap(find.text('Annulla').last);
    await t.pumpAndSettle();
    expect(salvate(), prima);

    await destro(t, linux, 'elimina');
    await tocca(t, 'elimina-voce:si');
    expect(k('nodo:$linux'), findsNothing);
    expect(k('scheda:host-a'), findsOneWidget);
    expect((jsonDecode(File(archivio).readAsStringSync()) as Map)['versione'], 9);

    await file(t, 'cestino');
    await tocca(t, 'ripristina:$linux');
    expect(testo(t, 'cestino:nota'), 'Ripristinata: $linux');
    expect(find.text('Il Cestino è vuoto'), findsOneWidget);
    await tocca(t, 'cestino:chiudi');
    expect(salvate(), prima);
    expect(k('nodo:$a'), findsOneWidget, reason: 'le cartelle erano aperte');
  });

  testWidgets('una cartella archiviata si annulla, si cerca, si ripristina e passa nel Cestino', (t) async {
    await apri(t);
    final prima = salvate();
    await tocca(t, 'nodo:$a');
    await t.tap(k('apri:$a'));
    await t.pump(const Duration(milliseconds: 500));

    await destro(t, linux, 'archivia');
    expect(k('nodo:$linux'), findsNothing);
    expect(k('scheda:host-a'), findsOneWidget);
    expect((jsonDecode(File(archivio).readAsStringSync()) as Map)['versione'], 11);
    await t.tap(find.widgetWithText(SnackBarAction, 'Annulla'));
    await attendi(t);
    expect(salvate(), prima);

    // La cartella d'origine cambia nome, e l'archiviata la segue.
    await destro(t, linux, 'archivia');
    await destro(t, 'Azienda', 'rinomina');
    await scrivi(t, 'nome', 'Ditta');
    await tocca(t, 'struttura:conferma');
    await tocca(t, 'menu:Schede');
    await tocca(t, 'menu:archivio');
    expect(k('archivio:Ditta/Linux'), findsOneWidget);
    await t.enterText(k('archivio:cerca'), 'non esiste');
    await t.pump();
    expect(find.text('Nessuna voce corrisponde'), findsOneWidget);
    await t.enterText(k('archivio:cerca'), 'HOST-A');
    await t.pump();
    expect(find.textContaining('contiene $a'), findsOneWidget);
    await tocca(t, 'ripristina:Ditta/Linux');
    expect(testo(t, 'archivio:nota'), 'Ripristinata: Ditta/Linux');
    await tocca(t, 'archivio:chiudi');
    expect(salvate(), contains('Ditta/Linux/Produzione/host-a'));

    await destro(t, 'Ditta/Linux', 'archivia');
    await tocca(t, 'menu:Schede');
    await tocca(t, 'menu:archivio');
    await tocca(t, 'elimina:Ditta/Linux');
    await tocca(t, 'elimina-archiviata:si');
    expect(find.text("L'archivio è vuoto"), findsOneWidget);
    await tocca(t, 'archivio:chiudi');
    await file(t, 'cestino');
    expect(k('cestino:Ditta/Linux'), findsOneWidget);
  });

  testWidgets('svuotare chiede il vault e il reimport elenca le eliminate', (t) async {
    await apri(t);
    await creaVault(archivio: archivio, principale: 'una frase di prova');
    bloccaVault();
    await destro(t, a, 'elimina');
    await tocca(t, 'elimina-voce:si');

    // Dal Cestino torna com'era; prima si vede che non torna da sola.
    await file(t, 'Importa');
    await tocca(t, 'menu:importa-sessioni');
    expect(k('riprendi:$a'), findsOneWidget);
    expect(t.widget<FilledButton>(k('conferma-import')).onPressed, isNull);
    await t.tap(find.text('Annulla').last);
    await t.pumpAndSettle();

    await file(t, 'cestino');
    await tocca(t, 'cestino:svuota');
    await tocca(t, 'svuota-cestino:si');
    // Prima della finestra si chiede a Windows se c'e' Hello: la prima volta puo' metterci un po'.
    for (var i = 0; i < 50 && k('vault:principale').evaluate().isEmpty; i++) {
      await attendi(t);
    }
    await t.tap(find.text('Annulla').last);
    await t.pumpAndSettle();
    expect(testo(t, 'struttura:errore'), contains('non svuotato'));
    expect(k('cestino:$a'), findsOneWidget);
    await sbloccaVault(archivio: archivio, principale: 'una frase di prova');
    await tocca(t, 'cestino:svuota');
    await tocca(t, 'svuota-cestino:si');
    expect(find.text('Il Cestino è vuoto'), findsOneWidget);
    await tocca(t, 'cestino:chiudi');

    await file(t, 'Importa');
    await tocca(t, 'menu:importa-sessioni');
    expect(find.text('Torna come in Xshell'), findsOneWidget);
    await tocca(t, 'riprendi:$a');
    await tocca(t, 'conferma-import');
    expect(salvate(), contains(a));
    expect(k('nodo:$a'), findsOneWidget);
  });
}
