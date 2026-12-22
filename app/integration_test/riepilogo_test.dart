// Riepilogo modificabile e sessioni di un profilo. Nessun server.
// Esecuzione dalla cartella app/: flutter test integration_test/riepilogo_test.dart -d linux (o windows).

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-riepilogo-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  const cartella = 'Azienda/Linux/Produzione';
  const a = '$cartella/host-a';

  Finder k(String chiave) => find.byKey(Key(chiave));
  String valore(WidgetTester t, String nome) => t.widget<Text>(k('riepilogo-valore:$nome')).data!;
  String nota(WidgetTester t) => t.widget<Text>(k('riepilogo-nota')).data!;
  Archivio salvato() => Archivio.caricaLocale(percorso: archivio)!;

  Future<void> tocca(WidgetTester t, String chiave) async {
    await t.ensureVisible(k(chiave));
    await t.pumpAndSettle();
    await t.tap(k(chiave));
    // I nodi e le righe che aprono una finestra attendono lo scadere del doppio clic.
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> scrivi(WidgetTester t, String nome, String testo) async {
    await tocca(t, 'riepilogo:$nome');
    await t.enterText(k('riepilogo-campo'), testo);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
  }

  Future<void> apri(WidgetTester t) async {
    if (!File(archivio).existsSync()) {
      Archivio.importa(percorso: percorsoLab).salvaLocale(percorso: archivio);
    }
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
  }

  testWidgets('un clic modifica il valore sul posto, con annulla e ripristino', (t) async {
    await apri(t);
    for (final p in ['Azienda', 'Azienda/Linux', cartella, a]) {
      await tocca(t, 'nodo:$p');
    }
    final host = valore(t, 'Host');

    // Il campo si apre con il testo selezionato e il fuoco; Esc lo chiude senza salvare.
    await tocca(t, 'riepilogo:Host');
    final campo = t.widget<TextField>(k('riepilogo-campo'));
    expect(campo.focusNode!.hasFocus, isTrue);
    expect(campo.controller!.selection.textInside(campo.controller!.text), host);
    await t.enterText(k('riepilogo-campo'), 'scartato.example.invalid');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(k('riepilogo-campo'), findsNothing);
    expect(valore(t, 'Host'), host);

    // Un valore non valido resta nel campo con il motivo, e non si salva.
    await scrivi(t, 'Host', 'lab-user@nuovo.example.invalid');
    expect(nota(t), contains('Scrivi solo il nome'));
    await t.enterText(k('riepilogo-campo'), 'nuovo.example.invalid');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(valore(t, 'Host'), 'nuovo.example.invalid');
    expect(salvato().connessione(percorso: a, archivio: archivio).host, 'nuovo.example.invalid');

    // Porta ereditata: si dice che vale solo qui, e vuota torna a ereditare.
    await tocca(t, 'riepilogo:Porta');
    expect(nota(t), 'Ereditato da Azienda: cambia solo per questa sessione.');
    await scrivi(t, 'Porta', '70000');
    expect(nota(t), 'La porta va da 1 a 65535.');
    await t.enterText(k('riepilogo-campo'), '2201');
    await tocca(t, 'riepilogo-salva');
    expect(valore(t, 'Porta'), '2201');
    await scrivi(t, 'Porta', '');
    expect(valore(t, 'Porta'), '22');

    // Il ripristino dell'host, e «Annulla» come per le altre modifiche.
    await tocca(t, 'riepilogo:Host');
    await tocca(t, 'riepilogo-torna');
    expect(valore(t, 'Host'), host);
    await tocca(t, 'annulla-modifica');
    expect(valore(t, 'Host'), 'nuovo.example.invalid');

    await scrivi(t, 'Descrizione', '');
    expect(valore(t, 'Descrizione'), '');
    await scrivi(t, 'Descrizione', 'Server di prova');
    expect(valore(t, 'Descrizione'), 'Server di prova');

    // Protocollo dal menu: la porta standard lo segue.
    await tocca(t, 'riepilogo:Protocollo');
    await tocca(t, 'riepilogo-protocollo:RDP');
    expect((valore(t, 'Protocollo'), valore(t, 'Porta')), ('RDP', '3389'));
    await tocca(t, 'annulla-modifica');
    expect((valore(t, 'Protocollo'), valore(t, 'Porta')), ('SSH', '22'));

    // Accesso apre la scelta del profilo; cambiando elemento la modifica aperta si abbandona.
    await tocca(t, 'riepilogo:Accesso');
    expect(k('cerca-profilo'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    await tocca(t, 'riepilogo:Nome');
    await tocca(t, 'nodo:$cartella');
    expect(k('riepilogo-campo'), findsNothing);
  });

  testWidgets('cambiando nome seguono selezione, cartelle aperte, recenti e schede', (t) async {
    await apri(t);
    await tocca(t, 'nodo:$a');
    await t.tap(k('apri:$a'));
    await t.pump(const Duration(milliseconds: 500));
    // La connessione non riesce: basta che la scheda sia aperta.
    expect(k('scheda:host-a'), findsOneWidget);

    await scrivi(t, 'Nome', 'HOST-B');
    expect(nota(t), contains("c'è già"));
    await t.enterText(k('riepilogo-campo'), 'rinominata');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(valore(t, 'Nome'), 'rinominata');
    expect(k('recente:$cartella/rinominata'), findsOneWidget);

    await tocca(t, 'nodo:Azienda/Linux');
    await scrivi(t, 'Nome', 'Server');
    const nuova = 'Azienda/Server/Produzione/rinominata';
    expect(k('nodo:$nuova'), findsOneWidget, reason: 'le cartelle restano aperte');
    await tocca(t, 'scheda:host-a');
    expect(valore(t, 'Nome'), 'rinominata', reason: 'la scheda ritrova la sua sessione');
    expect(File('${tmp.path}/ui.json').readAsStringSync(), contains(nuova));

    await tocca(t, 'annulla-modifica');
    expect(k('nodo:$cartella/rinominata'), findsOneWidget);
    await scrivi(t, 'Nome', 'host-a');
    await tocca(t, 'chiudi:host-a');
  });

  testWidgets('un utente diverso non usa la password del profilo', (t) async {
    await apri(t);
    compilaProfilo(archivio: archivio, nome: 'P', utente: 'del-profilo', metodo: 'password', chiave: '');
    await creaVault(archivio: archivio, principale: 'principale sintetica di prova');
    addTearDown(bloccaVault);
    DatiConnessione dati() => salvato().connessione(percorso: a, archivio: archivio);
    EsitoVault cerca() => cercaNelVault(
      rif: riferimento(dati(), archivio, passphrase: false),
      passphrase: false,
      destinazione: hostDi(dati()),
    );
    await salvaNelVault(
      rif: riferimento(dati(), archivio, passphrase: false),
      passphrase: false,
      segreto: 'segreto sintetico',
      approvati: [hostDi(dati())],
    );
    expect(cerca(), EsitoVault.pronto);

    await tocca(t, 'nodo:$a');
    await scrivi(t, 'Host', 'spostato.example.invalid');
    expect(cerca(), EsitoVault.daApprovare);
    await tocca(t, 'annulla-modifica');
    expect(cerca(), EsitoVault.pronto);

    await scrivi(t, 'Utente', 'altro-utente');
    expect(valore(t, 'Utente'), 'altro-utente');
    expect(cerca(), EsitoVault.assente);
    await scrivi(t, 'Utente', '');
    expect(valore(t, 'Utente'), 'del-profilo');
    expect(cerca(), EsitoVault.pronto);
  });

  testWidgets('le proprietà e la finestra della password dicono cosa è modificato a mano', (t) async {
    await apri(t);
    String testo(String chiave) => t.widget<Text>(k(chiave)).data!;
    String origine(String campo) => t.widget<Etichetta>(k('dato-origine:$campo')).testo;
    // La cartella non ha questi dati.
    await tocca(t, 'nodo:$cartella');
    expect(k('dato:utente'), findsNothing);

    // I test precedenti lasciano l'host cambiato e il profilo P con il suo utente.
    await tocca(t, 'nodo:$a');
    expect(origine('host'), 'modificato a mano');
    await tocca(t, 'dato-ripristina:host');
    expect(origine('host'), 'da Xshell');
    expect((testo('dato-valore:utente'), origine('utente')), ('del-profilo', 'dal profilo «P»'));
    expect(k('dato-ripristina:utente'), findsNothing);
    expect(k('riepilogo-modificato:Utente'), findsNothing);

    Future<void> chiedi() async {
      final d = salvato().connessione(percorso: a, archivio: archivio);
      chiediCredenziali(t.element(k('riepilogo')), d, archivio: archivio, soloSegreto: true).ignore();
      await t.pumpAndSettle();
    }

    await chiedi();
    expect((testo('cred:con-utente'), testo('cred:profilo')), ('Utente: del-profilo', 'Profilo: P'));
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();

    await scrivi(t, 'Utente', 'altro-utente');
    expect((testo('dato-valore:utente'), origine('utente')), ('altro-utente', 'modificato a mano'));
    expect(testo('dato-sotto:utente'), 'al posto di «del-profilo», dal profilo «P»');
    expect(k('riepilogo-modificato:Utente'), findsOneWidget);
    await chiedi();
    expect(testo('cred:con-utente'), 'Utente: altro-utente (modificato a mano)');
    expect(testo('cred:profilo'), 'Profilo: P');
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();

    // Una porta propria puo' venire dall'import: il pallino non la segna.
    await scrivi(t, 'Porta', '2201');
    expect(k('riepilogo-modificato:Porta'), findsNothing);
    await scrivi(t, 'Porta', '');

    await tocca(t, 'dato-ripristina:utente');
    expect((testo('dato-valore:utente'), origine('utente')), ('del-profilo', 'dal profilo «P»'));
    expect(valore(t, 'Utente'), 'del-profilo');
    expect(k('riepilogo-modificato:Utente'), findsNothing);

    // Profilo senza utente: il nome proposto arriva da Xshell, e lo si dice.
    compilaProfilo(archivio: archivio, nome: 'P', utente: '', metodo: 'password', chiave: '');
    final d = salvato().connessione(percorso: a, archivio: archivio);
    chiediCredenziali(t.element(k('riepilogo')), d, archivio: archivio).ignore();
    await t.pumpAndSettle();
    expect(testo('cred:da-compilare'), 'Il profilo «P» non ha un utente: uso «${d.utente}», dal file di Xshell.');
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    compilaProfilo(archivio: archivio, nome: 'P', utente: 'del-profilo', metodo: 'password', chiave: '');
  });

  testWidgets('le sessioni di un profilo: ricerca, provenienza e salto nell\'albero', (t) async {
    await apri(t);
    await tocca(t, 'espandi:Azienda');
    expect(k('nodo:$a'), findsNothing);
    await tocca(t, 'apri-profili');
    await tocca(t, 'sessioni-profilo:P');
    final riga = t.widget<ListTile>(k('usa-profilo:$a'));
    expect((riga.title! as Text).data, 'host-a');
    expect((riga.subtitle! as Text).data, '$cartella · ereditato da Azienda');
    await t.enterText(k('cerca-sessione'), 'host-b');
    await t.pumpAndSettle();
    expect(k('usa-profilo:$a'), findsNothing);
    await t.enterText(k('cerca-sessione'), 'host-a');
    await t.pumpAndSettle();
    await tocca(t, 'usa-profilo:$a');
    expect(k('chiudi-profili'), findsNothing);
    expect(k('nodo:$a'), findsOneWidget);
    expect(valore(t, 'Nome'), 'host-a');
  });
}
