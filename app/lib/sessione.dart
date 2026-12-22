// Finestre comuni all'apertura di una sessione dall'albero: impronta al primo uso,
// credenziali e domande della richiesta interattiva (MFA).

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show AnyhowException;
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/terminale.dart';
import 'package:osf_app/tema.dart';

/// Credenziali inserite per una connessione: non vengono salvate.
class Credenziali {
  const Credenziali({
    required this.utente,
    required this.metodo,
    this.password = '',
    this.chiave = '',
    this.passphrase = '',
  });
  final String utente;
  final String metodo;
  final String password;
  final String chiave;
  final String passphrase;
}

/// Restituisce l'impronta attesa: quella gia' confermata, oppure la ricevuta dal server dopo conferma.
/// `null` se l'utente rifiuta o la sonda fallisce (l'errore va in `errore`).
Future<String?> improntaConfermata(
  BuildContext context, {
  required String tipo,
  required String host,
  required int porta,
  required String? archivio,
  required Future<String> Function() sonda,
  void Function(String)? errore,
}) async {
  final nota = improntaNota(archivio: archivio, tipo: tipo, host: host, porta: porta);
  if (nota != null) return nota;
  final String ricevuta;
  try {
    ricevuta = await sonda();
  } catch (e) {
    errore?.call(testoErrore(e, host: host));
    return null;
  }
  if (!context.mounted) return null;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'impronta',
      larghezza: 480,
      altezza: 340,
      larghezzaMin: 360,
      altezzaMin: 240,
      titolo: Text(tipo == 'ssh' ? 'Nuovo host SSH' : 'Nuovo certificato RDP'),
      contenuto: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            Text('Prima connessione a $host:$porta. Impronta presentata dal server:'),
            const SizedBox(height: 8),
            SelectableText(
              ricevuta,
              key: const Key('impronta-ricevuta'),
              style: const TextStyle(fontFamily: 'monospace'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Confrontala con quella del server prima di confermare. Verra\' ricordata: '
              'se in futuro cambia, la connessione sara\' rifiutata.',
            ),
          ],
        ),
      ),
      azioni: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
        FilledButton(
          key: const Key('conferma-impronta'),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Mi fido'),
        ),
      ],
    ),
  );
  if (ok != true) return null;
  ricordaImpronta(archivio: archivio, tipo: tipo, host: host, porta: porta, impronta: ricevuta);
  return ricevuta;
}

/// Chiede le credenziali; `metodo` e' "password", "chiave" o "interattiva".
Future<Credenziali?> chiediCredenziali(BuildContext context, DatiConnessione d) {
  final utente = TextEditingController(text: d.utente);
  final password = TextEditingController();
  final chiave = TextEditingController(text: d.chiave);
  final passphrase = TextEditingController();
  var metodo = d.metodo;
  // Invio in un campo qualsiasi equivale a Connetti.
  void conferma(BuildContext ctx) => Navigator.pop(
    ctx,
    Credenziali(
      utente: utente.text.trim(),
      metodo: metodo,
      password: password.text,
      chiave: chiave.text.trim(),
      passphrase: passphrase.text,
    ),
  );
  return showDialog<Credenziali>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) => FinestraRidimensionabile(
        chiave: 'credenziali',
        larghezza: 460,
        altezza: 420,
        larghezzaMin: 360,
        altezzaMin: 260,
        titolo: Text('${d.protocollo} ${d.nome} · ${d.host}:${d.porta}'),
        contenuto: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: campiSpaziati([
              const SizedBox(height: 4),
              if (d.profilo.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Profilo: ${d.profilo}', key: const Key('cred:profilo')),
                ),
              TextField(
                key: const Key('cred:utente'),
                controller: utente,
                onSubmitted: (_) => conferma(ctx),
                autofocus: d.utente.isEmpty,
                decoration: const InputDecoration(labelText: 'Utente'),
              ),
              if (d.protocollo == 'SSH')
                DropdownButtonFormField<String>(
                  key: const Key('cred:metodo'),
                  initialValue: metodo,
                  decoration: const InputDecoration(labelText: 'Metodo'),
                  items: const [
                    DropdownMenuItem(value: 'password', child: Text('Password')),
                    DropdownMenuItem(value: 'chiave', child: Text('Chiave privata')),
                    DropdownMenuItem(value: 'interattiva', child: Text('Richiesta interattiva (MFA)')),
                  ],
                  onChanged: (v) => aggiorna(() => metodo = v ?? metodo),
                ),
              if (metodo == 'password' || d.protocollo != 'SSH')
                CampoTesto(
                  key: const Key('cred:password'),
                  controller: password,
                  onSubmitted: (_) => conferma(ctx),
                  segreto: true,
                  autofocus: d.utente.isNotEmpty,
                  decoration: const InputDecoration(labelText: 'Password'),
                ),
              if (metodo == 'chiave') ...[
                TextField(
                  key: const Key('cred:chiave'),
                  controller: chiave,
                  onSubmitted: (_) => conferma(ctx),
                  decoration: InputDecoration(
                    labelText: 'File chiave privata (OpenSSH)',
                    suffixIcon: IconButton(
                      key: const Key('scegli-chiave-cred'),
                      icon: const Icon(Icons.folder_open, size: 18),
                      tooltip: 'Scegli il file',
                      onPressed: () => scegliFileChiave(ctx, chiave),
                    ),
                  ),
                ),
                CampoTesto(
                  key: const Key('cred:passphrase'),
                  controller: passphrase,
                  autofocus: d.chiave.isNotEmpty,
                  onSubmitted: (_) => conferma(ctx),
                  segreto: true,
                  decoration: const InputDecoration(labelText: 'Passphrase'),
                ),
              ],
              const Text('Le credenziali non vengono salvate.'),
            ]),
          ),
        ),
        azioni: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(key: const Key('cred:connetti'), onPressed: () => conferma(ctx), child: const Text('Connetti')),
        ],
      ),
    ),
  );
}

/// Domande della richiesta interattiva (OTP, password, conferme). `null` = annulla.
Future<List<String>?> rispondiDomande(BuildContext context, String istruzioni, List<DomandaSsh> domande) {
  if (!context.mounted) return Future.value(null);
  final campi = [for (final _ in domande) TextEditingController()];
  return showDialog<List<String>>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'domande',
      larghezza: 460,
      altezza: 340,
      larghezzaMin: 360,
      altezzaMin: 220,
      titolo: const Text('Richiesta del server'),
      contenuto: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            if (istruzioni.isNotEmpty) Text(istruzioni),
            for (var i = 0; i < domande.length; i++)
              CampoTesto(
                key: Key('domanda:$i'),
                controller: campi[i],
                segreto: !domande[i].eco,
                autofocus: i == 0,
                decoration: InputDecoration(labelText: domande[i].testo.trim()),
                onSubmitted: (_) {
                  if (i == domande.length - 1) Navigator.pop(ctx, [for (final c in campi) c.text]);
                },
              ),
          ],
        ),
      ),
      azioni: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
        FilledButton(
          key: const Key('domanda:invia'),
          onPressed: () => Navigator.pop(ctx, [for (final c in campi) c.text]),
          child: const Text('Invia'),
        ),
      ],
    ),
  );
}

/// Errore leggibile: toglie gli involucri del bridge (`AnyhowException(Connessione("..."))`) e
/// spiega i casi di rete piu' comuni, con il codice del sistema operativo tra parentesi.
String testoErrore(Object e, {String? host}) {
  var t = e is AnyhowException ? e.message : '$e';
  final interno = RegExp(r'^\w+\("(.*)"\)$', dotAll: true).firstMatch(t.trim());
  if (interno != null) t = interno.group(1)!.replaceAll(r'\"', '"');
  final chi = host == null || host.isEmpty ? 'l\'host' : '«$host»';
  final codice = RegExp(r'os error (\d+)').firstMatch(t)?.group(1);
  final basso = t.toLowerCase();
  if (codice == '11001' ||
      codice == '11004' ||
      basso.contains('failed to lookup') ||
      basso.contains('name or service not known') ||
      basso.contains('no such host')) {
    final consiglio = host != null && host.isNotEmpty && !host.contains('.')
        ? ' È un nome corto: serve il suffisso DNS della rete (VPN attiva?) oppure il nome completo.'
        : ' Controlla il nome e la VPN.';
    return 'Il DNS non trova $chi.$consiglio';
  }
  if (codice == '10061' || codice == '111' || basso.contains('connection refused')) {
    return '$chi risponde ma la porta è chiusa (connessione rifiutata).';
  }
  if (codice == '10060' || codice == '110' || basso.contains('timed out') || basso == 'timeout') {
    return 'Nessuna risposta da $chi entro il tempo limite (firewall, VPN o host spento?).';
  }
  if (codice == '10065' || codice == '10051' || codice == '113' || codice == '101') {
    return '$chi non è raggiungibile da questa rete.';
  }
  return t;
}

/// Campo di testo; se `segreto`, nasconde il valore e offre l'occhio per mostrarlo.
class CampoTesto extends StatefulWidget {
  const CampoTesto({
    super.key,
    required this.controller,
    this.segreto = false,
    this.autofocus = false,
    this.decoration = const InputDecoration(),
    this.onSubmitted,
  });

  final TextEditingController controller;
  final bool segreto;
  final bool autofocus;
  final InputDecoration decoration;
  final ValueChanged<String>? onSubmitted;

  @override
  State<CampoTesto> createState() => _CampoTestoState();
}

class _CampoTestoState extends State<CampoTesto> {
  bool _visibile = false;
  // Fuori dall'ordine di tabulazione: Tab passa da un campo all'altro.
  final _occhio = FocusNode(skipTraversal: true);

  @override
  void dispose() {
    _occhio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nascosto = widget.segreto && !_visibile;
    return TextField(
      controller: widget.controller,
      obscureText: nascosto,
      autofocus: widget.autofocus,
      onSubmitted: widget.onSubmitted,
      decoration: widget.segreto
          ? widget.decoration.copyWith(
              suffixIcon: IconButton(
                key: const Key('mostra-segreto'),
                tooltip: nascosto ? 'Mostra' : 'Nascondi',
                iconSize: 18,
                focusNode: _occhio,
                icon: Icon(nascosto ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                onPressed: () => setState(() => _visibile = !_visibile),
              ),
            )
          : widget.decoration,
    );
  }
}
