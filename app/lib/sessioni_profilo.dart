// Sessioni che usano un profilo di autenticazione, con la provenienza: impostato sulla sessione o
// ereditato da una cartella.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/tema.dart';

/// Elenco con ricerca. Restituisce il percorso della sessione scelta, `null` se si chiude.
Future<String?> mostraSessioniProfilo(BuildContext context, Archivio archivio, String profilo) => showDialog<String>(
  context: context,
  builder: (_) => _SessioniProfilo(archivio: archivio, profilo: profilo),
);

typedef _Uso = ({VoceAlbero voce, String cartella, String provenienza});

class _SessioniProfilo extends StatefulWidget {
  const _SessioniProfilo({required this.archivio, required this.profilo});
  final Archivio archivio;
  final String profilo;

  @override
  State<_SessioniProfilo> createState() => _SessioniProfiloState();
}

class _SessioniProfiloState extends State<_SessioniProfilo> {
  final _cerca = TextEditingController();
  late final List<_Uso> _usi = [
    for (final v in widget.archivio.voci())
      if (!v.cartella)
        for (final p in v.proprieta)
          if (p.nome == 'profilo' && p.valore == widget.profilo)
            (
              voce: v,
              cartella: v.percorso.substring(0, v.percorso.length - v.nome.length - 1),
              provenienza: p.locale ? 'impostato qui' : 'ereditato da ${p.origine}',
            ),
  ];

  @override
  void dispose() {
    _cerca.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtro = _cerca.text.trim().toLowerCase();
    final trovate = [
      for (final u in _usi)
        if ('${u.voce.percorso} ${u.provenienza}'.toLowerCase().contains(filtro)) u,
    ];
    return FinestraRidimensionabile(
      chiave: 'sessioni-profilo',
      larghezza: 560,
      altezza: 460,
      larghezzaMin: 380,
      altezzaMin: 280,
      titolo: Text('Sessioni con il profilo «${widget.profilo}» (${_usi.length})'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          TextField(
            key: const Key('cerca-sessione'),
            controller: _cerca,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search, size: 18),
              labelText: 'Cerca per nome o cartella',
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: trovate.isEmpty
                ? const Center(
                    child: Text('Nessuna sessione trovata', style: TextStyle(color: Osf.tenue)),
                  )
                : Material(
                    type: MaterialType.transparency,
                    child: ListView.builder(
                      itemCount: trovate.length,
                      itemBuilder: (context, i) {
                        final u = trovate[i];
                        return ListTile(
                          key: Key('usa-profilo:${u.voce.percorso}'),
                          dense: true,
                          leading: Icon(
                            iconaProtocollo(u.voce.protocollo),
                            size: 16,
                            color: coloreProtocollo(u.voce.protocollo),
                          ),
                          title: Text(u.voce.nome),
                          subtitle: Text(
                            '${u.cartella} · ${u.provenienza}',
                            style: const TextStyle(color: Osf.tenue, fontSize: 12),
                          ),
                          onTap: () => Navigator.pop(context, u.voce.percorso),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
      azioni: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Chiudi'))],
    );
  }
}
