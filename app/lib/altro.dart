// «Altro» in fondo al pannello proprietà: raccoglie le righe senza un valore, chiuse di serie.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/riepilogo.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/tema.dart';

/// Senza un valore e senza una scelta: ciò che una cartella o la sessione ha tolto apposta si vede.
bool _nessunaScelta(String origine) => origine == 'predefinito' || origine == 'non applicabile';

bool nonValorizzata(ValoreRisolto p) => p.valore == null && _nessunaScelta(p.origine);

/// Host, utente o descrizione vuoti; svuotati a mano restano in vista, con il ripristino.
bool datoVuoto(RigaRiepilogo r) => r.valore.isEmpty && !modificatoAMano(r);

/// Se i passi non si leggono la riga resta in vista: mostra l'errore.
bool passiNonValorizzati(Archivio archivio, VoceAlbero voce) {
  try {
    final n = archivio.passi(percorso: voce.percorso);
    return n.passi.isEmpty && _nessunaScelta(n.origine);
  } catch (_) {
    return false;
  }
}

class VoceAltro extends StatelessWidget {
  const VoceAltro({super.key, required this.quante, required this.aperta, required this.onPremi});

  final int quante;
  final bool aperta;
  final VoidCallback onPremi;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    expanded: aperta,
    child: Material(
      color: aperta ? Osf.rialzato : Colors.transparent,
      shape: const Border(top: BorderSide(color: Osf.bordo)),
      child: InkWell(
        key: const Key('altro'),
        hoverColor: Osf.hover,
        onTap: onPremi,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 14, 9),
          child: Row(
            children: [
              const Text('Altro', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  quante == 1 ? '1 non valorizzata' : '$quante non valorizzate',
                  key: const Key('altro-quante'),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: Osf.tenue),
                ),
              ),
              Icon(aperta ? Icons.expand_less : Icons.expand_more, size: 18, color: Osf.accento),
            ],
          ),
        ),
      ),
    ),
  );
}
