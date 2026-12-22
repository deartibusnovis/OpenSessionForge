// Campo per il file della chiave privata: selettore di sistema, chiavi note e avviso sul file.
// Si maneggiano solo percorsi, mai il contenuto della chiave.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/tema.dart';

/// Chiavi da proporre; un errore di lettura non deve impedire di aprire il dialogo.
List<ChiaveNota> chiaviProposte(String? archivio) {
  try {
    return chiaviNote(archivio: archivio);
  } catch (_) {
    return const [];
  }
}

class CampoChiave extends StatelessWidget {
  const CampoChiave({
    super.key,
    required this.prefisso,
    required this.controller,
    required this.note,
    required this.onCambiato,
    this.onSubmitted,
    this.avviso,
  });

  /// Prefisso delle chiavi dei widget: `cred` o `profilo`.
  final String prefisso;
  final TextEditingController controller;
  final List<ChiaveNota> note;
  final VoidCallback onCambiato;
  final ValueChanged<String>? onSubmitted;
  final String? avviso;

  /// Nessun filtro per estensione: le chiavi OpenSSH spesso non ne hanno. Annullando non cambia nulla.
  Future<void> _scegli() async {
    try {
      final f = await openFile(confirmButtonText: 'Scegli');
      if (f != null) _usa(f.path);
    } catch (_) {
      // Selettore non disponibile su questa piattaforma: si continua a scrivere a mano.
    }
  }

  void _usa(String percorso) {
    controller.text = percorso;
    onCambiato();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: Key('$prefisso:chiave'),
          controller: controller,
          onChanged: (_) => onCambiato(),
          onSubmitted: onSubmitted,
          decoration: InputDecoration(
            labelText: 'File chiave privata',
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (note.isNotEmpty)
                  PopupMenuButton<String>(
                    key: Key('chiavi-note-$prefisso'),
                    icon: const Icon(Icons.key, size: 18),
                    tooltip: 'Chiavi note',
                    onSelected: _usa,
                    itemBuilder: (_) => [
                      for (final n in note)
                        PopupMenuItem(
                          value: n.percorso,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(n.percorso, overflow: TextOverflow.ellipsis),
                              Text(n.origine, style: const TextStyle(fontSize: 11, color: Osf.tenue)),
                            ],
                          ),
                        ),
                    ],
                  ),
                IconButton(
                  key: Key('scegli-chiave-$prefisso'),
                  icon: const Icon(Icons.folder_open, size: 18),
                  tooltip: 'Scegli il file',
                  onPressed: _scegli,
                ),
              ],
            ),
          ),
        ),
        // A campo vuoto le prime chiavi note si vedono subito, senza aprire il menu.
        if (controller.text.trim().isEmpty && note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final n in note.take(4))
                  Tooltip(
                    message: '${n.percorso}\n${n.origine}',
                    child: ActionChip(
                      key: Key('chiave-nota:${n.percorso}'),
                      label: Text(n.percorso.split(Platform.pathSeparator).last, style: const TextStyle(fontSize: 12)),
                      onPressed: () => _usa(n.percorso),
                    ),
                  ),
              ],
            ),
          ),
        if (avviso case final a?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              a,
              key: Key('avviso-chiave-$prefisso'),
              style: const TextStyle(color: Osf.sovrascritto, fontSize: 12),
            ),
          ),
      ],
    );
  }
}
