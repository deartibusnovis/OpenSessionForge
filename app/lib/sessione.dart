// Finestre comuni all'apertura di una sessione dall'albero: impronta al primo uso,
// credenziali e domande della richiesta interattiva (MFA).

import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show AnyhowException;
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/agente.dart';
import 'package:osf_app/chiave.dart';
import 'package:osf_app/dashlane.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/profili.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/terminale.dart';
import 'package:osf_app/src/rust/api/vault.dart' show EsitoVault, cercaNelVault;
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';

extension AccessoSsh on DatiConnessione {
  /// Si entra con SSH: vale anche per i file (SFTP), con gli stessi metodi, chiavi e host approvati.
  bool get suSsh => protocollo == 'SSH' || protocollo == 'SFTP';
}

/// Credenziali per una connessione, digitate o prese dal vault.
class Credenziali {
  const Credenziali({
    required this.utente,
    required this.metodo,
    this.password = '',
    this.chiave = '',
    this.passphrase = '',
    this.salvaNelProfilo = false,
    this.ricorda = false,
    this.dalVault = false,
  });
  final String utente;
  final String metodo;
  final String password;

  /// Percorso del file, con il metodo «agente» l'impronta della chiave, con «dashlane» la nota.
  final String chiave;
  final String passphrase;

  /// Se la connessione riesce, compila il profilo con utente, metodo e percorso della chiave.
  final bool salvaNelProfilo;

  /// Se la connessione riesce, salva password o passphrase nel vault.
  final bool ricorda;

  /// Il segreto e' nel vault: qui mancano password e passphrase, le legge Rust alla connessione.
  final bool dalVault;

  /// Si entra con una chiave che puo' essere cifrata: il segreto e' la passphrase.
  bool get conPassphrase => metodo == 'chiave' || metodo == 'dashlane';
}

/// Accesso a una sessione dell'albero. Se serve un segreto si cerca prima nel vault. Se il profilo basta (chiave senza passphrase, agente o
/// richiesta interattiva) si connette senza finestra. Una chiave in Dashlane si legge subito, a vault aperto, e
/// la passphrase si chiede solo se risulta cifrata; se manca solo il segreto chiede quello; altrimenti, e
/// dopo un accesso rifiutato, mostra la finestra completa. Con `altre` la mostra subito.
/// `prova` tenta la connessione e restituisce `null` se riesce, altrimenti l'errore.
/// Restituisce falso se l'utente annulla. Con `daSola` non chiede nulla: lancia [ServeUtente].
Future<bool> accedi(
  BuildContext context,
  DatiConnessione d, {
  required String? archivio,
  required bool altre,
  required Future<Object?> Function(Credenziali) prova,
  bool daSola = false,
}) async {
  final ssh = d.suSsh;
  final completo = !altre && d.profilo.isNotEmpty && d.profiloManca.isEmpty;
  final aChiave = ssh && d.metodo == 'chiave';
  final conAgente = ssh && d.metodo == 'agente';
  final conNota = ssh && d.metodo == 'dashlane';
  final chiaveValida = aChiave && avvisoChiave(percorso: d.chiave) == null;
  final cifrata = chiaveValida && chiaveCifrata(percorso: d.chiave);
  Credenziali? c;
  if (completo && ssh && (d.metodo == 'interattiva' || conAgente || (chiaveValida && !cifrata))) {
    c = Credenziali(utente: d.utente, metodo: d.metodo, chiave: d.chiave);
  } else if (completo && conNota) {
    try {
      if (!await apriVault(context, archivio, daSola: daSola)) return false;
      final rif = riferimento(d, archivio, passphrase: true);
      final salvata = cercaNelVault(rif: rif, passphrase: true, destinazione: hostDi(d)) == EsitoVault.pronto;
      c = Credenziali(utente: d.utente, metodo: d.metodo, chiave: d.chiave, dalVault: salvata);
    } on ServeUtente {
      rethrow;
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testoErrore(e))));
      }
    }
  } else if (!altre && !conAgente && !conNota && _bastaIlSegreto(d) && (!aChiave || cifrata)) {
    try {
      switch (await segretoDalVault(context, d, archivio: archivio, passphrase: aChiave, daSola: daSola)) {
        case UsoVault.usa:
          c = Credenziali(utente: d.utente, metodo: d.metodo, chiave: d.chiave, dalVault: true);
        case UsoVault.annulla:
          return false;
        case UsoVault.digita:
      }
    } on ServeUtente {
      rethrow;
    } catch (e) {
      // Un vault illeggibile non impedisce di connettersi digitando.
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testoErrore(e))));
      }
    }
  }
  // La prima volta la chiave di Dashlane si prova senza sapere se e' cifrata.
  var primaNota = conNota && c != null;
  var soloSegreto = completo && !conNota && (!aChiave || chiaveValida);
  Credenziali? precedenti;
  String? motivo;
  while (true) {
    if (!context.mounted) return false;
    if (c == null && daSola) throw ServeUtente(motivo ?? 'le credenziali di questa sessione non sono salvate');
    c ??= await chiediCredenziali(
      context,
      d,
      archivio: archivio,
      soloSegreto: soloSegreto,
      precedenti: precedenti,
      motivo: motivo,
    );
    if (c == null) return false;
    if (ssh && c.metodo == 'dashlane') {
      if (!context.mounted || !await apriVault(context, archivio, daSola: daSola) || !context.mounted) return false;
    }
    final errore = await prova(c);
    if (!context.mounted) return true;
    if (errore == null) {
      final esito = await _dopoConnessione(context, d, c, archivio);
      if (esito != null && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(esito)));
      return true;
    }
    // Rete, impronta o altro: cambiare credenziali non serve, resta il messaggio nella scheda.
    if (!accessoRifiutato(errore) && !erroreDashlane(errore)) return true;
    soloSegreto = primaNota && mancaPassphrase(errore);
    primaNota = false;
    motivo = soloSegreto ? null : testoErrore(errore, host: d.host);
    precedenti = c;
    c = null;
  }
}

/// Utente, metodo e chiave sono noti: manca al piu' il segreto.
bool _bastaIlSegreto(DatiConnessione d) =>
    d.utente.isNotEmpty && d.profiloManca.isEmpty && (d.profilo.isNotEmpty || d.metodo != 'chiave');

/// Cosa manca al profilo. Un campo Utente gia' compilato farebbe sembrare sbagliato «manca l'utente»:
/// si dice da dove arriva quel nome.
String _avvisoProfilo(DatiConnessione d) {
  const utente = "l'utente";
  if (d.utente.isEmpty || !d.profiloManca.startsWith(utente)) return 'Nel profilo manca ${d.profiloManca}.';
  final altro = d.profiloManca.substring(utente.length).replaceFirst(' e ', '');
  return 'Il profilo «${d.profilo}» non ha un utente: uso «${d.utente}», dal file di Xshell.'
      '${altro.isEmpty ? '' : ' Manca anche $altro.'}';
}

/// Vero se l'errore dipende dalle credenziali (o dalla chiave) e non dalla rete.
bool accessoRifiutato(Object e) {
  final t = '${e is AnyhowException ? e.message : e}';
  return RegExp(
    r'FattoreRifiutato|FattoreMancante|^\s*(?:Chiave|Agente)\(|LOGON|logon|CredSSP|Credssp|credssp|AccessDenied|access denied',
  ).hasMatch(t);
}

/// Ricorda la chiave usata e, se richiesto, compila il profilo e salva il segreto nel vault.
/// Restituisce il messaggio da mostrare.
Future<String?> _dopoConnessione(BuildContext context, DatiConnessione d, Credenziali c, String? archivio) async {
  try {
    if (c.metodo == 'chiave' && c.chiave.isNotEmpty && d.suSsh) {
      ricordaChiave(archivio: archivio, percorso: c.chiave);
    }
    if (c.salvaNelProfilo) {
      compilaProfilo(archivio: archivio, nome: d.profilo, utente: c.utente, metodo: c.metodo, chiave: c.chiave);
      profiliCambiati.value++;
    }
    final passphrase = d.suSsh && c.conPassphrase;
    final segreto = passphrase ? c.passphrase : c.password;
    if (c.ricorda && segreto.isNotEmpty) {
      return await salvaSegreto(
        context,
        d,
        archivio: archivio,
        passphrase: passphrase,
        segreto: segreto,
        nelProfilo: c.salvaNelProfilo,
      );
    }
    return c.salvaNelProfilo ? 'Profilo «${d.profilo}» aggiornato' : null;
  } catch (e) {
    return 'Connesso, ma il salvataggio non è riuscito: ${testoErrore(e)}';
  }
}

/// Restituisce l'impronta attesa: quella gia' confermata, oppure la ricevuta dal server dopo conferma.
/// `null` se l'utente rifiuta o la sonda fallisce (l'errore va in `errore`). Con `daSola` un host nuovo
/// non si conferma: lancia [ServeUtente].
Future<String?> improntaConfermata(
  BuildContext context, {
  required String tipo,
  required String host,
  required int porta,
  required String? archivio,
  required Future<String> Function() sonda,
  void Function(String)? errore,
  bool daSola = false,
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
  if (daSola) throw const ServeUtente('è la prima connessione a questo host e va confermata la sua impronta');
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

/// Chiede le credenziali; `metodo` e' "password", "chiave", "interattiva", "agente" o "dashlane".
/// Con `soloSegreto` mostra solo password o passphrase (il resto lo dice il profilo).
/// `precedenti` e `motivo`: valori e spiegazione del tentativo appena rifiutato.
Future<Credenziali?> chiediCredenziali(
  BuildContext context,
  DatiConnessione d, {
  String? archivio,
  bool soloSegreto = false,
  Credenziali? precedenti,
  String? motivo,
}) {
  final note = d.suSsh ? chiaviProposte(archivio) : const <ChiaveNota>[];
  var ridotta = soloSegreto;
  var salvaNelProfilo = precedenti?.salvaNelProfilo ?? false;
  // Voce di Dashlane appena usata senza riuscirci.
  final dashlane = precedenti != null && precedenti.dalVault && !(d.suSsh && precedenti.conPassphrase)
      ? voceCollegata(riferimento(d, archivio, passphrase: false))
      : null;
  // Se il server ha appena rifiutato il segreto del vault, quello nuovo lo sostituisce. Un
  // collegamento a Dashlane invece resta, salvo richiesta.
  var ricorda = (precedenti?.ricorda ?? false) || ((precedenti?.dalVault ?? false) && dashlane == null);
  final utente = TextEditingController(text: precedenti?.utente ?? d.utente);
  final password = TextEditingController();
  var metodo = precedenti?.metodo ?? d.metodo;
  final chiaveNota = precedenti?.chiave ?? d.chiave;
  final chiave = TextEditingController(text: metodo == 'agente' || metodo == 'dashlane' ? '' : chiaveNota);
  var agente = metodo == 'agente' ? chiaveNota : '';
  var nota = metodo == 'dashlane' ? chiaveNota : '';
  final passphrase = TextEditingController();
  bool conChiave() => metodo == 'chiave' && d.suSsh;
  bool conAgente() => metodo == 'agente' && d.suSsh;
  bool conNota() => metodo == 'dashlane' && d.suSsh;
  bool conPassphrase() => conChiave() || conNota();

  /// C'è una password o una passphrase da scrivere.
  bool conSegreto() => !d.suSsh || metodo == 'password' || conPassphrase();
  // Il segreto si ritrova solo se la prossima volta utente, metodo e chiave saranno questi.
  // Un utente scritto nella sessione vince anche su quello appena salvato nel profilo.
  bool altroUtente() => d.utenteProprio && utente.text.trim() != d.utente;
  bool ricordabile() =>
      (salvaNelProfilo && !altroUtente()) ||
      (_bastaIlSegreto(d) &&
          utente.text.trim() == d.utente &&
          (!d.suSsh || metodo == d.metodo) &&
          (!conChiave() || chiave.text.trim() == d.chiave) &&
          (!conNota() || nota == d.chiave));
  // Un problema gia' visibile (chiave del profilo spostata o non valida) si dice subito.
  String? errore;
  String? avviso = conChiave() && chiave.text.isNotEmpty ? avvisoChiave(percorso: chiave.text) : null;
  // Invio in un campo qualsiasi equivale a Connetti.
  void conDashlane(BuildContext ctx) =>
      Navigator.pop(ctx, Credenziali(utente: d.utente, metodo: d.metodo, chiave: d.chiave, dalVault: true));
  Future<void> collega(BuildContext ctx, StateSetter aggiorna) async {
    try {
      if (await collegaConnessione(ctx, d, archivio) && ctx.mounted) conDashlane(ctx);
    } catch (e) {
      if (ctx.mounted) aggiorna(() => errore = testoErrore(e));
    }
  }

  void conferma(BuildContext ctx, StateSetter aggiorna) {
    if (conAgente() && agente.isEmpty) {
      aggiorna(() => avviso = 'Scegli una chiave dell\'agente.');
      return;
    }
    if (conNota() && nota.isEmpty) {
      aggiorna(() => avviso = 'Scegli la nota con la chiave.');
      return;
    }
    // Come nel profilo: il primo Connetti mostra l'avviso sulla chiave, il secondo prova comunque.
    if (conChiave() && avviso == null) {
      final a = chiave.text.trim().isEmpty
          ? 'Indica il file della chiave privata.'
          : avvisoChiave(percorso: chiave.text);
      if (a != null) {
        aggiorna(() => avviso = a);
        return;
      }
    }
    Navigator.pop(
      ctx,
      Credenziali(
        utente: utente.text.trim(),
        metodo: metodo,
        password: password.text,
        // Anche in RDP, che non la usa: salvando il profilo la sua chiave deve restare.
        chiave: switch (metodo) {
          'agente' => agente,
          'dashlane' => nota,
          _ => chiave.text.trim(),
        },
        passphrase: passphrase.text,
        salvaNelProfilo: salvaNelProfilo,
        ricorda: ricorda && conSegreto() && ricordabile(),
      ),
    );
  }

  return showDialog<Credenziali>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) => FinestraRidimensionabile(
        key: ValueKey(ridotta),
        chiave: ridotta ? 'credenziali-segreto' : 'credenziali',
        larghezza: 460,
        altezza: ridotta ? 350 : 630,
        larghezzaMin: 360,
        altezzaMin: ridotta ? 220 : 260,
        titolo: Text('${d.protocollo} ${d.nome} · ${d.host}:${d.porta}'),
        contenuto: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: campiSpaziati([
              const SizedBox(height: 4),
              if (ridotta || d.profilo.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Con chi si entra: puo' non essere l'utente del profilo.
                      if (ridotta)
                        Text(
                          'Utente: ${d.utente}${d.utenteProprio ? ' (modificato a mano)' : ''}',
                          key: const Key('cred:con-utente'),
                        ),
                      if (d.profilo.isNotEmpty)
                        Text(
                          'Profilo: ${d.profilo}',
                          key: const Key('cred:profilo'),
                          style: ridotta ? const TextStyle(color: Osf.attenuato, fontSize: 12) : null,
                        ),
                    ],
                  ),
                ),
              if (motivo != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    motivo,
                    key: const Key('cred:motivo'),
                    style: const TextStyle(color: Osf.errore),
                  ),
                ),
              if (dashlane != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: RiprovaDashlane(voce: dashlane, archivio: archivio, riprova: () => conDashlane(ctx)),
                ),
              if (!ridotta && precedenti != null && precedenti.metodo == 'dashlane' && d.suSsh)
                Align(
                  alignment: Alignment.centerLeft,
                  child: RiprovaDashlane(
                    voce: titoloNota(precedenti.chiave),
                    nota: true,
                    archivio: archivio,
                    riprova: () => Navigator.pop(ctx, precedenti),
                  ),
                ),
              if (errore case final e?)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(e, style: const TextStyle(color: Osf.errore)),
                ),
              if (!ridotta && d.profiloManca.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _avvisoProfilo(d),
                    key: const Key('cred:da-compilare'),
                    style: const TextStyle(color: Osf.sovrascritto, fontSize: 12),
                  ),
                ),
              if (!ridotta)
                TextField(
                  key: const Key('cred:utente'),
                  controller: utente,
                  onSubmitted: (_) => conferma(ctx, aggiorna),
                  autofocus: d.utente.isEmpty,
                  decoration: const InputDecoration(labelText: 'Utente'),
                ),
              if (!ridotta && d.suSsh)
                DropdownButtonFormField<String>(
                  key: const Key('cred:metodo'),
                  initialValue: metodo,
                  decoration: const InputDecoration(labelText: 'Metodo'),
                  items: const [
                    DropdownMenuItem(value: 'password', child: Text('Password')),
                    DropdownMenuItem(value: 'chiave', child: Text('Chiave privata')),
                    DropdownMenuItem(value: 'agente', child: Text('Agente SSH')),
                    DropdownMenuItem(value: 'dashlane', child: Text('Chiave da Dashlane')),
                    DropdownMenuItem(value: 'interattiva', child: Text('Richiesta interattiva (MFA)')),
                  ],
                  onChanged: (v) => aggiorna(() {
                    metodo = v ?? metodo;
                    avviso = null;
                  }),
                ),
              if (conAgente())
                CampoAgente(
                  prefisso: 'cred',
                  impronta: agente,
                  avviso: avviso,
                  onScelta: (v) => aggiorna(() {
                    agente = v;
                    avviso = null;
                  }),
                ),
              if (conNota() && !ridotta)
                CampoNota(
                  prefisso: 'cred',
                  nota: nota,
                  archivio: archivio,
                  avviso: avviso,
                  onScelta: (v) => aggiorna(() {
                    nota = v;
                    avviso = null;
                  }),
                ),
              if (metodo == 'password' || !d.suSsh)
                CampoTesto(
                  key: const Key('cred:password'),
                  controller: password,
                  onSubmitted: (_) => conferma(ctx, aggiorna),
                  segreto: true,
                  autofocus: d.utente.isNotEmpty,
                  decoration: const InputDecoration(labelText: 'Password'),
                ),
              if (conChiave() && !ridotta)
                CampoChiave(
                  prefisso: 'cred',
                  controller: chiave,
                  note: note,
                  avviso: avviso,
                  onCambiato: () => aggiorna(() => avviso = null),
                  onSubmitted: (_) => conferma(ctx, aggiorna),
                ),
              if (conPassphrase())
                CampoTesto(
                  key: const Key('cred:passphrase'),
                  controller: passphrase,
                  autofocus: d.chiave.isNotEmpty,
                  onSubmitted: (_) => conferma(ctx, aggiorna),
                  segreto: true,
                  decoration: const InputDecoration(labelText: 'Passphrase'),
                ),
              if (!ridotta && d.profilo.isNotEmpty)
                CheckboxListTile(
                  key: const Key('cred:salva-profilo'),
                  value: salvaNelProfilo,
                  onChanged: (v) => aggiorna(() => salvaNelProfilo = v ?? false),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Salva nel profilo se la connessione riesce'),
                  subtitle: Text(
                    '${d.suSsh ? 'Utente, metodo e quale chiave usare' : 'Solo l\'utente'}. '
                    'Vale per ${d.profiloSessioni == 1 ? '1 sessione' : '${d.profiloSessioni} sessioni'}.',
                  ),
                ),
              if (conSegreto())
                ListenableBuilder(
                  listenable: Listenable.merge([utente, chiave]),
                  builder: (_, _) => CheckboxListTile(
                    key: const Key('cred:ricorda'),
                    value: ricorda && ricordabile(),
                    onChanged: ricordabile() ? (v) => aggiorna(() => ricorda = v ?? false) : null,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text('Ricorda ${conPassphrase() ? 'la passphrase' : 'la password'} nel vault'),
                    subtitle: Text(
                      ricordabile() && dashlane != null
                          ? 'Sostituisce il collegamento a Dashlane, voce «$dashlane».'
                          : ricordabile()
                          ? 'Cifrata con la password principale. Altrimenti non viene salvata.'
                          : altroUtente()
                          ? 'La sessione ha un utente suo: per ricordare questo, cambialo prima nel riepilogo.'
                          : d.profilo.isEmpty
                          ? 'Serve un profilo con utente e metodo da assegnare alla sessione.'
                          : 'Questi dati non sono nel profilo: scegli prima «Salva nel profilo».',
                    ),
                  ),
                ),
              // Solo per la password di questo profilo o sessione, che la prossima volta si ritrova.
              if (metodo == 'password' || !d.suSsh)
                Align(
                  alignment: Alignment.centerLeft,
                  child: ListenableBuilder(
                    listenable: utente,
                    builder: (_, _) => TextButton.icon(
                      key: const Key('cred:dashlane'),
                      onPressed: ricordabile() && !salvaNelProfilo ? () => collega(ctx, aggiorna) : null,
                      icon: const Icon(Icons.cloud_outlined, size: 16),
                      label: Text(
                        dashlane == null ? 'Leggi la password da Dashlane...' : 'Scegli un\'altra voce di Dashlane...',
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ),
        azioni: [
          if (ridotta)
            TextButton(
              key: const Key('cred:altre'),
              onPressed: () => aggiorna(() => ridotta = false),
              child: const Text('Altre credenziali'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(
            key: const Key('cred:connetti'),
            onPressed: () => conferma(ctx, aggiorna),
            child: Text(avviso == null || conAgente() || conNota() ? 'Connetti' : 'Connetti comunque'),
          ),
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
  final rifiutato = RegExp(r'FattoreRifiutato .*metodo: "([\w-]+)"').firstMatch(t)?.group(1);
  if (rifiutato != null) {
    final cosa = switch (rifiutato) {
      'publickey' => 'la chiave',
      'password' => 'utente o password',
      _ => 'la risposta alla richiesta interattiva',
    };
    return 'Accesso rifiutato: il server non accetta $cosa.';
  }
  if (t.contains('CredSSP') || t.contains('access denied')) {
    return 'Accesso RDP non riuscito: controlla utente, dominio e password ($t).';
  }
  if (t == 'nessun agente SSH attivo') {
    return Platform.isWindows
        ? 'Nessun agente SSH attivo: avvia Pageant o il servizio di Windows «OpenSSH Authentication Agent».'
        : 'Nessun agente SSH attivo: serve ssh-agent, con SSH_AUTH_SOCK visibile all\'app.';
  }
  if (t.contains('FattoreMancante')) return 'Il server chiede un altro metodo di accesso: $t';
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
