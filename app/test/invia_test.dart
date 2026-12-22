// «Invia a» (R13): chi riceve, chi resta fuori e perché, conferma prima dell'invio.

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

  testWidgets('destinatari in vista, esclusi con il motivo, invio solo dopo la conferma', (t) async {
    await t.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final stato = ValueNotifier(0);
    var schede = [
      _d('web-01', gruppo: 'web'),
      _d('web-02', gruppo: 'web'),
      _d('desk', motivo: 'desktop RDP'),
      _d('db', motivo: 'non collegata'),
    ];
    Invio? invio;
    var chiuso = false;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              invio = await chiediInvio(
                context,
                schede: () => schede,
                stato: stato,
                riferimento: 'k-web-01',
                ambito: Ambito.una,
                area: 'Casa',
              );
              chiuso = true;
            },
            child: const Text('apri'),
          ),
        ),
      ),
    );
    String conteggio() => t.widget<Text>(find.byKey(const Key('invia:conteggio'))).data!;
    bool attivo() => t.widget<FilledButton>(find.byKey(const Key('invia:continua'))).onPressed != null;
    Future<void> tocca(String k) async {
      await t.tap(find.byKey(Key(k)));
      await t.pumpAndSettle();
    }

    await t.tap(find.text('apri'));
    await t.pumpAndSettle();
    expect(find.text('Invia a · area Casa'), findsOneWidget);
    expect(conteggio(), 'Ricevono: 1 sessione');
    expect(attivo(), isFalse, reason: 'manca il testo');

    await t.enterText(find.byKey(const Key('invia:testo')), 'uptime\n');
    await tocca('invia:tutte');
    expect(conteggio(), 'Ricevono: 2 sessioni · escluse: 2');
    expect(find.text('desktop RDP'), findsOneWidget);
    expect(find.text('non collegata'), findsOneWidget);

    await tocca('invia:nome');
    expect(attivo(), isFalse, reason: 'filtro vuoto, nessun destinatario');
    await t.enterText(find.byKey(const Key('invia:filtro')), '*b');
    await t.pumpAndSettle();
    expect(conteggio(), 'Nessuna sessione riceve · escluse: 1');

    // Una connessione cade mentre la finestra è aperta.
    await tocca('invia:gruppo');
    expect(conteggio(), 'Ricevono: 2 sessioni');
    schede = [schede[0], _d('web-02', gruppo: 'web', motivo: 'non collegata'), ...schede.skip(2)];
    stato.value++;
    await t.pumpAndSettle();
    expect(conteggio(), 'Ricevono: 1 sessione · escluse: 1');

    // Annullata la conferma il testo resta; un Invio sulla conferma non invia.
    await tocca('invia:continua');
    expect(find.text('Inviare a 1 sessione?'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('Inviare a 1 sessione?'), findsNothing);
    expect(chiuso, isFalse);

    await tocca('invia:continua');
    await tocca('conferma-invio');
    expect(invio?.testo, 'uptime');
    expect(invio?.conInvio, isTrue);
    expect(invio?.chiavi, ['k-web-01']);
  });
}
