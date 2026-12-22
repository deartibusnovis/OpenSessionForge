// Riepilogo sotto l'albero, come in Xshell: i valori effettivi dell'elemento selezionato su due
// colonne. Doppio clic per modificare, tasto destro per copiare.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/profili.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/tema.dart';

/// `proprieta` e' il nome con cui si modifica; `null` se nell'app non si puo' ancora cambiare.
typedef RigaRiepilogo = ({String nome, String valore, String? proprieta});

List<RigaRiepilogo> righeRiepilogo(Archivio archivio, List<VoceAlbero> voci, VoceAlbero v, String? percorsoArchivio) {
  RigaRiepilogo riga(String nome, String valore, [String? proprieta]) =>
      (nome: nome, valore: valore, proprieta: proprieta);
  if (v.cartella) {
    final dentro = voci.where((x) => !x.cartella && x.percorso.startsWith('${v.percorso}/')).length;
    return [
      riga('Nome', v.nome),
      riga('Sessioni', '$dentro'),
      for (final p in v.proprieta)
        if (p.locale) riga(p.nome, p.valore ?? 'nessuno', p.nome),
    ];
  }
  final DatiConnessione d;
  try {
    d = archivio.connessione(percorso: v.percorso, archivio: percorsoArchivio);
  } catch (e) {
    return [riga('Nome', v.nome), riga('Errore', testoErrore(e))];
  }
  final accesso = metodiProfilo[d.metodo] ?? d.metodo;
  return [
    riga('Nome', d.nome),
    riga('Host', d.host),
    riga('Utente', d.utente),
    riga('Protocollo', d.protocollo),
    riga('Porta', '${d.porta}', 'porta'),
    riga('Accesso', d.profilo.isEmpty ? accesso : '${d.profilo} · $accesso', 'profilo'),
    riga('Descrizione', archivio.descrizione(percorso: v.percorso)),
  ];
}

class Riepilogo extends StatelessWidget {
  const Riepilogo({super.key, required this.righe, required this.onModifica});

  final List<RigaRiepilogo> righe;

  /// Doppio clic su un valore modificabile, con il nome della proprieta'.
  final ValueChanged<String> onModifica;

  static const _bordo = BorderSide(color: Osf.bordo);

  Future<void> _menu(BuildContext context, RigaRiepilogo r, Offset dove) async {
    final copia = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(dove & Size.zero, Offset.zero & MediaQuery.of(context).size),
      items: [
        PopupMenuItem(
          key: const Key('riepilogo-copia'),
          value: true,
          enabled: r.valore.isNotEmpty,
          child: const Text('Copia'),
        ),
        PopupMenuItem(
          key: const Key('riepilogo-modifica'),
          value: false,
          enabled: r.proprieta != null,
          child: const Text('Modifica...'),
        ),
      ],
    );
    if (copia == true) await Clipboard.setData(ClipboardData(text: r.valore));
    if (copia == false) onModifica(r.proprieta!);
  }

  void _doppioClic(BuildContext context, RigaRiepilogo r) {
    if (r.proprieta case final p?) return onModifica(p);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('«${r.nome}» nell\'app non si può ancora modificare.')));
  }

  @override
  Widget build(BuildContext context) {
    if (righe.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Text('Seleziona una cartella o una sessione', style: TextStyle(color: Osf.tenue, fontSize: 12)),
      );
    }
    return ListView(
      children: [
        for (final r in righe)
          InkWell(
            key: Key('riepilogo:${r.nome}'),
            onDoubleTap: () => _doppioClic(context, r),
            onSecondaryTapUp: (e) => _menu(context, r, e.globalPosition),
            child: Container(
              constraints: const BoxConstraints(minHeight: 23),
              decoration: const BoxDecoration(border: Border(bottom: _bordo)),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: 96,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: const BoxDecoration(border: Border(right: _bordo)),
                      child: Text(r.nome, style: const TextStyle(fontSize: 12, color: Osf.tenue)),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        child: Text(
                          r.valore,
                          key: Key('riepilogo-valore:${r.nome}'),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
