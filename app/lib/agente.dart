// Scelta di una chiave tra quelle di un agente SSH (OpenSSH, Pageant). La chiave privata resta
// nell'agente: qui passa solo la sua impronta.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/terminale.dart';
import 'package:osf_app/tema.dart';

/// Le prove automatiche la sostituiscono: i runner non hanno un agente.
@visibleForTesting
Future<List<ChiaveAgenteSsh>> Function() leggiChiaviAgente = chiaviAgente;

/// `ssh-ed25519` diventa `Ed25519`.
String _tipo(String t) => switch (t) {
  'ssh-ed25519' => 'Ed25519',
  'ssh-rsa' => 'RSA',
  _ when t.startsWith('ecdsa-') => 'ECDSA',
  _ when t.startsWith('sk-') => 'token',
  _ => t,
};

String _breve(String impronta) => impronta.length > 19 ? '${impronta.substring(0, 19)}…' : impronta;

class CampoAgente extends StatefulWidget {
  const CampoAgente({super.key, required this.prefisso, required this.impronta, required this.onScelta, this.avviso});

  /// Prefisso delle chiavi dei widget: `cred` o `profilo`.
  final String prefisso;

  /// Chiave scelta, vuota se nessuna.
  final String impronta;
  final ValueChanged<String> onScelta;
  final String? avviso;

  @override
  State<CampoAgente> createState() => _CampoAgenteState();
}

class _CampoAgenteState extends State<CampoAgente> {
  /// `null` finché l'agente non risponde.
  List<ChiaveAgenteSsh>? _chiavi;
  String? _errore;

  @override
  void initState() {
    super.initState();
    _leggi();
  }

  Future<void> _leggi() async {
    List<ChiaveAgenteSsh> chiavi = const [];
    String? errore;
    try {
      chiavi = await leggiChiaviAgente();
      if (chiavi.isEmpty) errore = 'L\'agente non ha chiavi: aggiungine una, per esempio con ssh-add.';
    } catch (e) {
      errore = testoErrore(e);
    }
    if (!mounted) return;
    setState(() {
      _chiavi = chiavi;
      _errore = errore;
    });
  }

  void _rileggi() {
    setState(() {
      _chiavi = null;
      _errore = null;
    });
    _leggi();
  }

  @override
  Widget build(BuildContext context) {
    final chiavi = _chiavi;
    final scelta = widget.impronta;
    final assente = chiavi != null && scelta.isNotEmpty && !chiavi.any((c) => c.impronta == scelta);
    final avviso =
        widget.avviso ??
        _errore ??
        (assente ? 'La chiave scelta ora non è nell\'agente: caricala prima di connetterti.' : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                key: ValueKey('${widget.prefisso}:agente:${chiavi?.length}'),
                initialValue: scelta.isEmpty ? null : scelta,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Chiave dell\'agente',
                  hintText: chiavi == null ? 'Leggo le chiavi...' : null,
                  helperText: scelta.isEmpty ? null : scelta,
                  helperMaxLines: 2,
                ),
                items: [
                  if (scelta.isNotEmpty && (chiavi == null || assente))
                    DropdownMenuItem(value: scelta, child: Text(_breve(scelta))),
                  for (final c in chiavi ?? const <ChiaveAgenteSsh>[])
                    DropdownMenuItem(
                      value: c.impronta,
                      child: Text(
                        [if (c.commento.isNotEmpty) c.commento, _tipo(c.tipo), _breve(c.impronta)].join(' · '),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => widget.onScelta(v ?? ''),
              ),
            ),
            IconButton(
              key: Key('${widget.prefisso}:agente-rileggi'),
              iconSize: 18,
              icon: const Icon(Icons.refresh),
              tooltip: 'Rileggi le chiavi dell\'agente',
              onPressed: chiavi == null ? null : _rileggi,
            ),
          ],
        ),
        if (avviso != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              avviso,
              key: Key('${widget.prefisso}:agente-avviso'),
              style: const TextStyle(color: Osf.sovrascritto, fontSize: 12),
            ),
          ),
      ],
    );
  }
}
