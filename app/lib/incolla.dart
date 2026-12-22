// Incolla nel terminale: testo ripulito e, con il tasto destro, conferma se contiene degli Invio.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/tema.dart';

/// Testo pronto per il terminale: ogni a capo diventa un solo Invio (gli appunti di Windows usano
/// due caratteri) e spariscono i caratteri di controllo, che potrebbero chiudere in anticipo
/// l'incolla protetto della shell ed eseguire il resto.
String testoDaIncollare(String testo) =>
    testo.replaceAll(RegExp(r'\r\n|\n'), '\r').replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]'), '');

/// Mostra il testo prima di mandarlo al server. Vero se si conferma.
Future<bool> confermaIncolla(BuildContext context, String testo) async {
  const massimo = 20000;
  final righe = testo.replaceFirst(RegExp(r'\r$'), '').split('\r');
  final intero = righe.join('\n');
  final si = await showDialog<bool>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'incolla',
      larghezza: 560,
      altezza: 360,
      titolo: Text(righe.length == 1 ? 'Incollare una riga con Invio?' : 'Incollare ${righe.length} righe?'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Ogni a capo vale come Invio e può eseguire un comando sul server.'),
          const SizedBox(height: 8),
          Expanded(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(border: Border.all(color: Osf.bordo)),
              child: SingleChildScrollView(
                child: Text(
                  intero.length > massimo
                      ? '${intero.substring(0, massimo)}\n[... altri ${intero.length - massimo} caratteri]'
                      : intero,
                  key: const Key('incolla:testo'),
                  style: const TextStyle(fontFamily: Osf.mono, fontSize: 13),
                ),
              ),
            ),
          ),
        ],
      ),
      azioni: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
        FilledButton(
          key: const Key('incolla:conferma'),
          autofocus: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Incolla'),
        ),
      ],
    ),
  );
  return si ?? false;
}
