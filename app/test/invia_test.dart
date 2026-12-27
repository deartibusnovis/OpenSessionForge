// «Invia a» (R13): chi riceve, chi resta fuori e perché, quando si chiede conferma.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/invia.dart';

Destinatario _d(String titolo, {String? colore, String? gruppo, String? motivo}) =>
    (chiave: 'k-$titolo', titolo: titolo, colore: colore, gruppo: gruppo, motivo: motivo);

void main() {
  test('il filtro vale per il nome intero, con * e ?', () {
    expect(corrisponde('web-*', 'web-01'), isTrue);
    expect(corrisponde('WEB-0?', 'web-01'), isTrue);
    expect(corrisponde('web', 'web-01'), isFalse);
    expect(corrisponde('*01', 'web-01'), isTrue);
    expect(corrisponde('web.01', 'web-01'), isFalse);
    expect(corrisponde('db (2)', 'db (2)'), isTrue);
    expect(corrisponde('  ', 'web-01'), isFalse);
  });

  test('gruppo, colore, nome, tutte', () {
    final schede = [_d('web-01', gruppo: 'web', colore: 'rosso'), _d('web-02', gruppo: 'web'), _d('db')];
    List<String> chi(Ambito a, String? v) => [for (final d in scelte(schede, a, v)) d.titolo];
    expect(chi(Ambito.una, 'k-db'), ['db']);
    expect(chi(Ambito.gruppo, 'web'), ['web-01', 'web-02']);
    expect(chi(Ambito.gruppo, null), isEmpty);
    expect(chi(Ambito.colore, 'rosso'), ['web-01']);
    expect(chi(Ambito.colore, null), isEmpty);
    expect(chi(Ambito.nome, 'web*'), ['web-01', 'web-02']);
    expect(chi(Ambito.nome, ''), isEmpty);
    expect(chi(Ambito.tutte, null), hasLength(3));
  });

  testWidgets('riquadro: destinatari in vista, conferma solo quando cambia chi riceve', (t) async {
    await t.binding.setSurfaceSize(const Size(1200, 700));
    addTearDown(() => t.binding.setSurfaceSize(null));
    var schede = [
      _d('web-01', gruppo: 'web'),
      _d('web-02', gruppo: 'web'),
      _d('desk', motivo: 'desktop RDP'),
      _d('db', motivo: 'non collegata'),
    ];
    final c = Composizione();
    addTearDown(c.dispose);
    final inviati = <Invio>[];
    List<String>? diretta;
    late StateSetter ridisegna;
    var larghezza = 1100.0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, set) {
              ridisegna = set;
              return SizedBox(
                width: larghezza,
                height: 240,
                child: RiquadroComponi(
                  composizione: c,
                  schede: schede,
                  attiva: 'k-web-01',
                  area: 'Casa',
                  inDiretta: false,
                  onInvia: (i) {
                    inviati.add(i);
                    return 'fatto ${inviati.length}';
                  },
                  onDiretta: (chiavi) => diretta = chiavi,
                  onFermaDiretta: () {},
                  onChiudi: () {},
                ),
              );
            },
          ),
        ),
      ),
    );
    String testo(String k) => t.widget<Text>(find.byKey(Key(k))).data!;
    bool attivo(String k) => t.widget<ButtonStyleButton>(find.byKey(Key(k))).onPressed != null;
    Future<void> tocca(String k) async {
      await t.tap(find.byKey(Key(k)));
      await t.pumpAndSettle();
    }

    Future<void> ctrlInvio() async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
    }

    expect(find.widgetWithText(ChoiceChip, 'Area Casa'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Scheda attiva: web-01'), findsOneWidget);
    expect(testo('invia:conteggio'), 'Riceve 1: web-01');
    expect((attivo('invia:continua'), attivo('invia:diretta')), (false, false), reason: 'manca il testo');

    // Verso la sola scheda attiva niente conferma, e il testo resta.
    await t.enterText(find.byKey(const Key('invia:testo')), 'uptime\ndf -h\n');
    await t.pump();
    await ctrlInvio();
    expect(inviati.single.testo, 'uptime\rdf -h');
    expect(inviati.single.conInvio, isTrue);
    expect(inviati.single.chiavi, ['k-web-01']);
    expect(testo('invia:esito'), 'fatto 1');
    expect(c.testo.text, 'uptime\ndf -h\n');

    // Parte solo ciò che è selezionato.
    c.testo.selection = const TextSelection(baseOffset: 0, extentOffset: 6);
    await t.pump();
    expect(find.text('Invia la selezione a 1'), findsOneWidget);
    await ctrlInvio();
    expect(inviati.last.testo, 'uptime');

    await tocca('invia:tutte');
    expect(testo('invia:conteggio'), 'Ricevono 2: web-01, web-02');
    expect(testo('invia:escluse'), 'Escluse 2: desk (desktop RDP), db (non collegata)');

    // Un Invio di troppo sulla conferma non invia.
    await tocca('invia:continua');
    expect(find.text('Inviare a 2 sessioni?'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('Inviare a 2 sessioni?'), findsNothing);
    expect(inviati, hasLength(2));

    // Confermato una volta, lo stesso elenco non si richiede, nemmeno scelto in un altro modo.
    await tocca('invia:continua');
    await tocca('conferma-invio');
    expect(inviati.last.chiavi, ['k-web-01', 'k-web-02']);
    await tocca('invia:gruppo');
    await tocca('invia:continua');
    expect(inviati, hasLength(4));

    // Digitazione in diretta: sempre una conferma, con l'avviso sulle password.
    await tocca('invia:diretta');
    expect(find.textContaining('Anche le password'), findsOneWidget);
    await tocca('conferma-diretta');
    expect(diretta, ['k-web-01', 'k-web-02']);

    // Una connessione cade: l'elenco cambia e si torna a chiedere.
    schede = [schede[0], _d('web-02', gruppo: 'web', motivo: 'non collegata'), ...schede.skip(2)];
    ridisegna(() {});
    await t.pumpAndSettle();
    expect(attivo('invia:diretta'), isFalse);
    await tocca('invia:continua');
    expect(find.text('Inviare a 1 sessione?'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(inviati, hasLength(4));

    await tocca('invia:nome');
    expect(attivo('invia:continua'), isFalse, reason: 'filtro vuoto, nessun destinatario');
    await t.enterText(find.byKey(const Key('invia:filtro')), '*b');
    await t.pumpAndSettle();
    expect(testo('invia:conteggio'), 'Nessuna sessione riceve');

    // Stretto fra albero e proprietà resta tutto dentro.
    ridisegna(() => larghezza = 380);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
