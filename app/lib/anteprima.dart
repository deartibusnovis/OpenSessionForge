// Anteprima di una modifica alle proprietà, con la portata della propagazione (R02).

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';

/// Anteprima delle variazioni. Su una cartella chiede anche fin dove propagare: chi non ha un
/// valore proprio eredita già, propagare toglie i valori propri sotto. Restituisce la portata scelta,
/// `null` se si annulla. `conta` manca per le sessioni, che non hanno nulla sotto.
Future<String?> chiediPortata(
  BuildContext context, {
  required List<String> Function(String portata) calcola,
  ConteggiPropagazione Function()? conta,
}) async {
  var portata = 'cartella';
  List<String> variazioni;
  ConteggiPropagazione? conteggi;
  try {
    variazioni = calcola(portata);
    conteggi = conta?.call();
  } catch (e) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testoErrore(e))));
    return null;
  }
  String quanti(int n, String uno, String molti) => switch (n) {
    0 => 'nessuna ha un valore proprio',
    1 => '1 $uno torna a ereditare',
    _ => '$n $molti tornano a ereditare',
  };
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) => FinestraRidimensionabile(
        chiave: conteggi == null ? 'anteprima-variazioni' : 'anteprima-propagazione',
        larghezza: 560,
        altezza: conteggi == null ? 360 : 520,
        larghezzaMin: 380,
        altezzaMin: conteggi == null ? 240 : 400,
        titolo: Text('Anteprima: ${variazioni.length} variazioni'),
        contenuto: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (conteggi case final c?) ...[
              const Text('Chi non ha un valore proprio segue già la cartella. Applica a:'),
              RadioGroup<String>(
                groupValue: portata,
                onChanged: (v) {
                  if (v == null) return;
                  aggiorna(() {
                    portata = v;
                    variazioni = calcola(v);
                  });
                },
                child: Column(
                  children: [
                    for (final (valore, titolo, nota) in [
                      ('cartella', 'Solo questa cartella', 'i valori propri sotto restano com\'erano'),
                      (
                        'sottocartelle',
                        'Anche le sottocartelle',
                        quanti(c.sottocartelle, 'sottocartella', 'sottocartelle'),
                      ),
                      ('sessioni', 'Anche le sessioni di questa cartella', quanti(c.sessioni, 'sessione', 'sessioni')),
                      ('ramo', 'Sottocartelle e sessioni, tutto il ramo', quanti(c.ramo, 'voce', 'voci')),
                    ])
                      RadioListTile<String>(
                        key: Key('portata:$valore'),
                        value: valore,
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        contentPadding: EdgeInsets.zero,
                        title: Text(titolo),
                        subtitle: Text(nota),
                      ),
                  ],
                ),
              ),
              const Divider(height: 12),
            ],
            Expanded(
              child: variazioni.isEmpty
                  ? const Align(alignment: Alignment.topLeft, child: Text('Nessun valore effettivo cambia.'))
                  : ListView(children: [for (final v in variazioni) Text(v)]),
            ),
          ],
        ),
        azioni: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(
            key: const Key('applica'),
            onPressed: () => Navigator.pop(ctx, portata),
            child: const Text('Applica'),
          ),
        ],
      ),
    ),
  );
}
