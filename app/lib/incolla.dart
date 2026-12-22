// Incolla nel terminale, da tasto destro, tastiera e menu: testo ripulito e conferma se contiene
// degli Invio. Gli appunti sono quelli del sistema, quindi vale anche il testo copiato altrove.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/tema.dart';

/// Testo pronto per il terminale: ogni a capo diventa un solo Invio (gli appunti di Windows usano
/// due caratteri) e spariscono i caratteri di controllo, che potrebbero chiudere in anticipo
/// l'incolla protetto della shell ed eseguire il resto.
String testoDaIncollare(String testo) =>
    testo.replaceAll(RegExp(r'\r\n|\n'), '\r').replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]'), '');

/// Testo degli appunti di sistema, vuoto se contengono altro.
Future<String> leggiAppunti() => conAppunti(() async => (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '');

/// Usa gli appunti di sistema. Su Windows un altro programma puo' tenerli occupati per un attimo, per
/// esempio mentre copia: si riprova prima di arrendersi.
Future<T> conAppunti<T>(Future<T> Function() usa) async {
  for (var tentativo = 1; ; tentativo++) {
    try {
      return await usa();
    } on PlatformException {
      if (tentativo == 5) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

/// Legge gli appunti e, se serve dopo la conferma, passa il testo ripulito a `invia`. `chiesto`
/// segue la chiusura della conferma, comunque vada: il terminale riprende la tastiera.
Future<void> incollaDagliAppunti(
  BuildContext context, {
  required void Function(String testo) invia,
  VoidCallback? chiesto,
  String? nota,
}) async {
  final String testo;
  try {
    testo = testoDaIncollare(await leggiAppunti());
  } on PlatformException {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Appunti occupati da un altro programma: riprova.')));
    }
    return;
  }
  if (testo.isEmpty || !context.mounted) return;
  if (testo.contains('\r')) {
    final si = await confermaIncolla(context, testo, nota: nota);
    if (!context.mounted) return;
    chiesto?.call();
    if (!si) return;
  }
  invia(testo);
}

/// Mostra il testo prima di mandarlo al server. Vero se si conferma.
Future<bool> confermaIncolla(BuildContext context, String testo, {String? nota}) async {
  final righe = _righe(testo);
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
          if (nota != null)
            Text(
              nota,
              style: const TextStyle(color: Osf.errore, fontWeight: FontWeight.w600),
            ),
          const SizedBox(height: 8),
          Expanded(child: AnteprimaTesto(testo, chiaveTesto: const Key('incolla:testo'))),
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

/// Le righe del testo, senza contare l'a capo finale.
List<String> _righe(String testo) => testo.replaceFirst(RegExp(r'\r$'), '').split('\r');

/// Testo pronto per il terminale, da leggere prima dell'invio; i testi molto lunghi sono tagliati.
class AnteprimaTesto extends StatelessWidget {
  const AnteprimaTesto(this.testo, {super.key, this.chiaveTesto});
  final String testo;
  final Key? chiaveTesto;

  static const _massimo = 20000;

  @override
  Widget build(BuildContext context) {
    final intero = _righe(testo).join('\n');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(border: Border.all(color: Osf.bordo)),
      child: SingleChildScrollView(
        child: Text(
          intero.length > _massimo
              ? '${intero.substring(0, _massimo)}\n[... altri ${intero.length - _massimo} caratteri]'
              : intero,
          key: chiaveTesto,
          style: const TextStyle(fontFamily: Osf.mono, fontSize: 13),
        ),
      ),
    );
  }
}
