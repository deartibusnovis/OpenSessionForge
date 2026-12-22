// Passi dopo il login (R10) su un sshd vero di laboratorio: comandi, prompt di `su` con la password
// del profilo, conferma, maschera dell'eco, timeout, tasto che ferma, riesecuzione.
// Si attiva con i --dart-define OSF_SSH_* (vedi tool/prova_terminale.sh).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/passi.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/terminale.dart';
import 'package:xterm/xterm.dart';

import 'albero_ssh_test.dart' show xsh;

const marcato = 'SEGRETO-SINTETICO-ECO';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  testWidgets('passi dopo il login su sshd', (t) async {
    final tmp = Directory.systemTemp.createTempSync('osf-passi-ssh-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final sep = Platform.pathSeparator;
    final archivio = '${tmp.path}${sep}archivio.json';
    final lab = Directory('${tmp.path}${sep}Sessions${sep}Lab')..createSync(recursive: true);
    for (final n in ['uno', 'lento', 'tasto']) {
      File('${lab.path}$sep$n.xsh')
          .writeAsBytesSync(xsh(PredefinitiSsh.host, PredefinitiSsh.porta, profilo: 'LabPassi'));
    }
    final a = Archivio.importa(percorso: lab.parent.path);
    PassoLogin passo(
      String attendi, {
      String testo = '',
      bool segreto = false,
      bool profilo = false,
      bool conferma = false,
    }) => PassoLogin(
      id: nuovoIdPasso(),
      attendi: attendi,
      testo: testo,
      segreto: segreto,
      dalProfilo: profilo,
      conferma: conferma,
      aCapo: true,
    );
    void imposta(String percorso, List<PassoLogin> passi, {int timeout = 10}) => a.applicaPassi(
      percorso: percorso,
      modo: ModoPassi.propria,
      passi: passi,
      timeout: timeout,
      portata: 'cartella',
    );
    imposta('Lab/uno', [
      // Le sequenze che interrogano il terminale provocano risposte automatiche: non sono tasti.
      passo('', testo: r"printf '\033[6n\033[c'; while read -rsn1 -t 0.5 x; do :; done; clear; echo primo-$((6*7))"),
      passo(r'$', testo: r"su lab-user -c 'echo su-$((6*7))'"),
      passo('assword:', segreto: true, profilo: true),
      passo(r'$', testo: r"read -p 'eco del segreto: ' x; echo lungo-${#x}"),
      passo('eco del segreto:', segreto: true, conferma: true),
    ]);
    imposta('Lab/lento', [passo('prompt che non arriva', testo: 'echo mai')], timeout: 2);
    imposta('Lab/tasto', [passo('prompt che non arriva', testo: 'echo mai')]);
    a.salvaLocale(percorso: archivio);
    compilaProfilo(archivio: archivio, nome: 'LabPassi', utente: 'lab-user', metodo: 'password', chiave: '');
    ricordaImpronta(
      archivio: archivio,
      tipo: 'ssh',
      host: PredefinitiSsh.host,
      porta: int.parse(PredefinitiSsh.porta),
      impronta: PredefinitiSsh.impronta,
    );
    bloccaVault();
    await t.pumpWidget(OsfApp(percorsoIniziale: lab.parent.path, percorsoArchivio: archivio));
    await t.pumpAndSettle();

    Finder k(String chiave) => find.byKey(Key(chiave));
    Future<void> attendi(bool Function() vero, String cosa, {Terminal? terminal}) async {
      for (var i = 0; i < 150; i++) {
        await t.pump(const Duration(milliseconds: 100));
        if (vero()) return;
      }
      fail('timeout: $cosa\n${terminal?.buffer.getText()}');
    }

    String striscia() => k('passi:stato').evaluate().isEmpty ? '' : t.widget<Text>(k('passi:stato')).data!;

    Future<Terminal> apri(String nome, {bool conRisposte = false}) async {
      await t.tap(k('nodo:Lab/$nome'));
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(k('apri:Lab/$nome'));
      if (conRisposte) {
        await attendi(() => k('risposta:5').evaluate().isNotEmpty, 'risposte dei passi');
        await t.enterText(find.descendant(of: k('risposta:5'), matching: find.byType(EditableText)), marcato);
        await t.tap(k('risposte:continua'));
      }
      await attendi(() => k('cred:password').evaluate().isNotEmpty, 'credenziali');
      await t.pumpAndSettle();
      await t.enterText(k('cred:password'), PredefinitiSsh.password);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump(const Duration(milliseconds: 100));
      return (t.state<State<PaginaTerminale>>(find.byType(PaginaTerminale)) as dynamic).terminal as Terminal;
    }

    Future<void> chiudi(String nome) async {
      await t.tap(k('chiudi:$nome'));
      await t.pumpAndSettle();
    }

    var term = await apri('uno', conRisposte: true);
    String testo() => term.buffer.getText();
    await attendi(() => striscia().startsWith('Passo 5 di 5: Invio'), 'conferma', terminal: term);
    expect(testo(), contains('primo-42'));
    expect(testo(), contains('su-42'), reason: 'su ha accettato la password del profilo digitata al login');
    expect(testo(), isNot(contains(RegExp(r'lungo-\d'))), reason: 'senza conferma non parte nulla');
    final righe = term.viewHeight;
    term.textInput('\r');
    await attendi(() => testo().contains('lungo-${marcato.length}'), 'segreto confermato', terminal: term);
    expect(testo(), contains('•••'));
    expect(testo(), isNot(contains(marcato)));
    expect(testo(), isNot(contains(PredefinitiSsh.password)));
    await t.pump(const Duration(milliseconds: 300));
    expect(k('passi:stato'), findsNothing);
    expect(term.viewHeight, righe, reason: 'la striscia non ridimensiona la shell');
    term.textInput('echo libera-\$((6*7))\r');
    await attendi(() => testo().contains('libera-42'), 'shell utilizzabile', terminal: term);

    // Riesecuzione dal menu su un prompt già fermo, poi un tasto diverso da Invio ferma la conferma.
    await t.pump(const Duration(seconds: 1));
    await t.tap(k('scheda:uno'), buttons: 2);
    await t.pumpAndSettle();
    await t.tap(k('scheda-menu:riesegui-passi'));
    await attendi(() => k('risposta:5').evaluate().isNotEmpty, 'nuove risposte');
    await t.pumpAndSettle();
    expect(k('risposta:3'), findsOneWidget, reason: 'senza un login la password del profilo si chiede');
    await t.enterText(
      find.descendant(of: k('risposta:3'), matching: find.byType(EditableText)),
      PredefinitiSsh.password,
    );
    await t.enterText(find.descendant(of: k('risposta:5'), matching: find.byType(EditableText)), marcato);
    await t.tap(k('risposte:continua'));
    await attendi(() => striscia().startsWith('Passo 5 di 5: Invio'), 'seconda conferma', terminal: term);
    term.textInput('\x03');
    await attendi(() => striscia().contains('fermata da te'), 'fermata', terminal: term);
    expect(testo(), isNot(contains(marcato)));
    await t.tap(k('passi:chiudi-striscia'));
    await t.pump();
    expect(k('passi:stato'), findsNothing);
    await chiudi('uno');

    term = await apri('lento');
    await attendi(() => striscia().contains('non è arrivato in 2 secondi'), 'timeout', terminal: term);
    term.textInput('echo viva-\$((6*7))\r');
    await attendi(() => testo().contains('viva-42'), 'shell dopo il timeout', terminal: term);
    await chiudi('lento');

    term = await apri('tasto');
    await attendi(() => k('passi:ferma').evaluate().isNotEmpty, 'attesa', terminal: term);
    await t.tap(k('passi:ferma'));
    await attendi(() => striscia().contains('fermata da te'), 'pulsante Ferma', terminal: term);
    await chiudi('tasto');

    // Dal menu della sessione ci si connette senza eseguirli.
    await t.tap(k('nodo:Lab/tasto'), buttons: 2);
    await t.pumpAndSettle();
    await t.tap(k('menu:senza-passi'));
    await attendi(() => k('cred:password').evaluate().isNotEmpty, 'credenziali');
    await t.pumpAndSettle();
    await t.enterText(k('cred:password'), PredefinitiSsh.password);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump(const Duration(milliseconds: 100));
    term = (t.state<State<PaginaTerminale>>(find.byType(PaginaTerminale)) as dynamic).terminal as Terminal;
    await attendi(() => testo().contains('\$'), 'shell', terminal: term);
    await t.pump(const Duration(seconds: 1));
    expect(k('passi:stato'), findsNothing);
    await chiudi('tasto');
  }, skip: PredefinitiSsh.impronta.isEmpty);
}
