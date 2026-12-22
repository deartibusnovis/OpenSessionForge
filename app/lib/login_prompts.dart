// Import dei Login Prompts di Xshell come passi dopo il login (R10), con anteprima.
// I file di Xshell si leggono soltanto; le risposte nascoste diventano segreti da compilare.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/passi.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/passi.dart';
import 'package:osf_app/tema.dart';

/// Vero se l'archivio è cambiato.
Future<bool> importaLoginPrompts(
  BuildContext context,
  Archivio archivio, {
  required String cartella,
  required String? percorsoArchivio,
}) async {
  void avvisa(String testo) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testo)));
  }

  try {
    final prompts = LoginPrompts.leggi(archivio: archivio, cartella: cartella);
    final gruppi = prompts.gruppi(archivio: archivio);
    if (prompts.trovati() == 0 && prompts.note().isEmpty) {
      avvisa('Nessun Login Prompt attivo in $cartella');
      return false;
    }
    final scelti = await showDialog<List<String>>(
      context: context,
      builder: (_) => _AnteprimaPrompts(archivio: archivio, prompts: prompts, gruppi: gruppi),
    );
    if (scelti == null) return false;
    archivio.importaLoginPrompts(prompts: prompts, scelti: scelti);
    archivio.salvaLocale(percorso: percorsoArchivio);
    return true;
  } catch (e) {
    avvisa(testoErrore(e));
    return false;
  }
}

class _AnteprimaPrompts extends StatefulWidget {
  const _AnteprimaPrompts({required this.archivio, required this.prompts, required this.gruppi});
  final Archivio archivio;
  final LoginPrompts prompts;
  final List<GruppoPassi> gruppi;

  @override
  State<_AnteprimaPrompts> createState() => _AnteprimaPromptsState();
}

class _AnteprimaPromptsState extends State<_AnteprimaPrompts> {
  /// Di serie solo le liste senza risposte segrete proprie: due risposte nascoste possono essere
  /// diverse anche se le liste sembrano uguali, quindi lì decide l'utente.
  late final Set<String> _scelti = {
    for (final g in widget.gruppi)
      if (!_haSegreti(g)) g.cartella,
  };
  late AnteprimaLoginPrompts _anteprima = _calcola();
  late final _note = widget.prompts.note();

  static bool _haSegreti(GruppoPassi g) => g.passi.any((p) => p.segreto);

  AnteprimaLoginPrompts _calcola() =>
      widget.archivio.anteprimaLoginPrompts(prompts: widget.prompts, scelti: _scelti.toList());

  Widget _titolo(String t) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
  );

  @override
  Widget build(BuildContext context) {
    final a = _anteprima;
    return FinestraRidimensionabile(
      chiave: 'login-prompts',
      larghezza: 680,
      altezza: 560,
      larghezzaMin: 440,
      altezzaMin: 320,
      titolo: const Text('Importa i Login Prompts di Xshell'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          Text(
            '${widget.prompts.trovati()} sessioni con Login Prompts · ${a.variazioni.length} voci cambiano · '
            '${a.daCompilare} risposte segrete da compilare',
            key: const Key('prompts:conteggi'),
          ),
          const SizedBox(height: 4),
          const Text(
            'I file di Xshell non vengono modificati e le liste già impostate qui non si toccano. '
            'Una risposta segreta si scrive nei passi, o alla prima connessione.',
            style: TextStyle(fontSize: 12, color: Osf.tenue),
          ),
          Expanded(
            child: ListView(
              children: [
                if (widget.gruppi.isNotEmpty) ...[
                  _titolo('Liste uguali: metterle una volta sola sulla cartella?'),
                  for (final g in widget.gruppi)
                    CheckboxListTile(
                      key: Key('prompts:gruppo:${g.percorso}'),
                      value: _scelti.contains(g.cartella),
                      onChanged: (v) => setState(() {
                        v! ? _scelti.add(g.cartella) : _scelti.remove(g.cartella);
                        _anteprima = _calcola();
                      }),
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${g.percorso} · ${g.sessioni} sessioni'),
                      subtitle: Text(
                        [
                          for (final (i, p) in g.passi.indexed) '${i + 1}. ${descriviPasso(p)}',
                          if (_haSegreti(g)) 'Spunta solo se la risposta segreta è la stessa per tutte.',
                        ].join('\n'),
                      ),
                    ),
                ],
                if (_note.isNotEmpty) ...[
                  _titolo('Da controllare'),
                  for (final n in _note) Text(n, style: const TextStyle(fontSize: 12, color: Osf.attenuato)),
                ],
                _titolo('Cosa cambia'),
                if (a.variazioni.isEmpty) const Text('Nulla.', style: TextStyle(fontSize: 12)),
                for (final v in a.variazioni) Text(v, style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
      azioni: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
        FilledButton(
          key: const Key('prompts:importa'),
          onPressed: a.variazioni.isEmpty ? null : () => Navigator.pop(context, _scelti.toList()),
          child: const Text('Importa'),
        ),
      ],
    );
  }
}
