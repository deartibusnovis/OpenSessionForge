// Caratteri di menu, elenco delle sessioni e terminali (R16): scelta, elenco di quelli installati e
// sezione in Opzioni. Per ora valgono per tutta l'app.

import 'dart:io';
import 'dart:math';
import 'dart:ui' show ParagraphBuilder, ParagraphConstraints;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/tema.dart';
import 'package:xterm/xterm.dart';

typedef Carattere = ({String famiglia, double dimensione});
typedef Caratteri = ({Carattere menu, Carattere elenco, Carattere terminale});

const Caratteri caratteriPredefiniti = (
  menu: (famiglia: Osf.ui, dimensione: 13),
  elenco: (famiglia: Osf.ui, dimensione: 13),
  terminale: (famiglia: Osf.mono, dimensione: 13.5),
);

/// Limiti delle dimensioni; per i terminali valgono anche per lo zoom della scheda.
const limitiInterfaccia = (min: 10.0, max: 20.0);
const limitiTerminale = (min: 7.0, max: 36.0);

/// I caratteri in uso: menu, elenco e terminali aperti seguono i cambi.
final caratteri = ValueNotifier<Caratteri>(caratteriPredefiniti);

Map<String, dynamic> caratteriInJson(Caratteri c) => {
  for (final (nome, v) in [('menu', c.menu), ('elenco', c.elenco), ('terminale', c.terminale)])
    nome: {'famiglia': v.famiglia, 'dimensione': v.dimensione},
};

/// Un valore che manca o non si legge torna a quello predefinito, senza toccare gli altri.
Caratteri caratteriDaJson(Object? json) {
  Carattere leggi(String nome, Carattere base, ({double min, double max}) limiti) {
    final v = json is Map ? json[nome] : null;
    if (v is! Map) return base;
    final (famiglia, dimensione) = (v['famiglia'], v['dimensione']);
    return (
      famiglia: famiglia is String && famiglia.isNotEmpty ? famiglia : base.famiglia,
      dimensione: dimensione is num && dimensione.isFinite
          ? dimensione.toDouble().clamp(limiti.min, limiti.max)
          : base.dimensione,
    );
  }

  const base = caratteriPredefiniti;
  return (
    menu: leggi('menu', base.menu, limitiInterfaccia),
    elenco: leggi('elenco', base.elenco, limitiInterfaccia),
    terminale: leggi('terminale', base.terminale, limitiTerminale),
  );
}

/// Righe compatte che crescono con il carattere.
double altezzaVoceMenu() => max(26, caratteri.value.menu.dimensione * 2);
double altezzaRigaElenco() => max(22, (caratteri.value.elenco.dimensione * 1.7).roundToDouble());

/// Se il carattere scelto non c'e' piu', al suo posto vale quello incluso nell'app.
TextStyle stileCarattere(Carattere c) =>
    TextStyle(fontFamily: c.famiglia, fontFamilyFallback: const [Osf.ui], fontSize: c.dimensione);

TerminalStyle stileTerminale(Carattere c, {double? dimensione}) => TerminalStyle(
  fontFamily: c.famiglia,
  fontSize: dimensione ?? c.dimensione,
  fontFamilyFallback: [Osf.mono, ...const TerminalStyle().fontFamilyFallback],
);

/// Misura minima di un riquadro della griglia (R11), in caratteri del terminale.
typedef RiquadroMinimo = ({int colonne, int righe});

const RiquadroMinimo riquadroMinimoPredefinito = (colonne: 46, righe: 11);
const limitiRiquadro = (min: 5, max: 200);

RiquadroMinimo riquadroMinimoDaJson(Object? json) {
  int leggi(String nome, int base) => switch (json) {
    {'colonne': final int c} when nome == 'colonne' => c.clamp(limitiRiquadro.min, limitiRiquadro.max),
    {'righe': final int r} when nome == 'righe' => r.clamp(limitiRiquadro.min, limitiRiquadro.max),
    _ => base,
  };
  return (
    colonne: leggi('colonne', riquadroMinimoPredefinito.colonne),
    righe: leggi('righe', riquadroMinimoPredefinito.righe),
  );
}

/// Un carattere del terminale in pixel logici, misurato come fa xterm.
Size misuraCella(Carattere c, TextScaler scala) {
  const prova = 'mmmmmmmmmm';
  final stile = stileTerminale(c).toTextStyle();
  final p =
      (ParagraphBuilder(stile.getParagraphStyle())
            ..pushStyle(stile.getTextStyle(textScaler: scala))
            ..addText(prova))
          .build()
        ..layout(const ParagraphConstraints(width: double.infinity));
  final misura = Size(p.maxIntrinsicWidth / prova.length, p.height);
  p.dispose();
  return misura;
}

typedef CarattereInstallato = ({String nome, bool fisso});

const _inclusi = <CarattereInstallato>[(nome: Osf.ui, fisso: false), (nome: Osf.mono, fisso: true)];

/// Caratteri installati nel sistema piu' i due inclusi, in ordine alfabetico. Se il sistema non
/// risponde restano i due inclusi.
Future<List<CarattereInstallato>> caratteriInstallati() async {
  final perNome = {for (final c in _inclusi) c.nome: c};
  try {
    for (final c in await leggiCaratteriDiSistema()) {
      perNome.putIfAbsent(c.nome, () => c);
    }
  } catch (_) {
    // Elenco solo piu' corto: la scelta resta possibile.
  }
  return perNome.values.toList()..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
}

/// Sostituibile nelle prove.
@visibleForTesting
Future<List<CarattereInstallato>> Function() leggiCaratteriDiSistema = _leggiDalSistema;

Future<List<CarattereInstallato>> _leggiDalSistema() async {
  if (Platform.isWindows) {
    final voci = await const MethodChannel('osf/finestra').invokeListMethod<Map<Object?, Object?>>('caratteri');
    return [for (final v in voci ?? const []) (nome: v['nome']! as String, fisso: v['fisso']! as bool)];
  }
  // Linux, per sviluppo e prove: 100 e' la spaziatura fissa di fontconfig.
  final r = await Process.run('fc-list', ['--format', '%{family[0]}\t%{spacing}\n']);
  return [
    for (final riga in (r.stdout as String).split('\n'))
      if (riga.split('\t') case [final nome, final spazi] when nome.isNotEmpty) (nome: nome, fisso: spazi == '100'),
  ];
}

/// Sezione «Caratteri» di Opzioni.
class SceltaCaratteri extends StatefulWidget {
  const SceltaCaratteri({super.key, required this.valore, required this.onCambia});

  final Caratteri valore;
  final ValueChanged<Caratteri> onCambia;

  @override
  State<SceltaCaratteri> createState() => _SceltaCaratteriState();
}

class _SceltaCaratteriState extends State<SceltaCaratteri> {
  List<CarattereInstallato> _installati = _inclusi;

  @override
  void initState() {
    super.initState();
    caratteriInstallati().then((c) {
      if (mounted) setState(() => _installati = c);
    });
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.valore;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _riga(
          'menu',
          'Menu',
          v.menu,
          caratteriPredefiniti.menu.dimensione,
          limitiInterfaccia,
          'File   Modifica   Visualizza',
          (c) => widget.onCambia((menu: c, elenco: v.elenco, terminale: v.terminale)),
        ),
        _riga(
          'elenco',
          'Elenco sessioni',
          v.elenco,
          caratteriPredefiniti.elenco.dimensione,
          limitiInterfaccia,
          'Produzione   web-01   db-02',
          (c) => widget.onCambia((menu: v.menu, elenco: c, terminale: v.terminale)),
        ),
        _riga(
          'terminale',
          'Terminali',
          v.terminale,
          caratteriPredefiniti.terminale.dimensione,
          limitiTerminale,
          r'lab-user@web-01:~$ ls -l   0O 1lI',
          (c) => widget.onCambia((menu: v.menu, elenco: v.elenco, terminale: c)),
          soloFissi: true,
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Expanded(
              child: Text(
                'Per i terminali l\'elenco mostra solo i caratteri a larghezza fissa. Ctrl+rotella cambia ancora la '
                'singola scheda, Ctrl+0 torna alla dimensione scelta qui.',
                style: TextStyle(color: Osf.tenue, fontSize: 12),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              key: const Key('caratteri:ripristina'),
              onPressed: v == caratteriPredefiniti ? null : () => widget.onCambia(caratteriPredefiniti),
              child: const Text('Ripristina'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _riga(
    String chiave,
    String titolo,
    Carattere c,
    double partenza,
    ({double min, double max}) limiti,
    String prova,
    ValueChanged<Carattere> cambia, {
    bool soloFissi = false,
  }) {
    final nomi = [
      for (final i in _installati)
        if (!soloFissi || i.fisso) i.nome,
    ];
    // Misure intere, piu' quella di partenza (13,5 nei terminali) e quella in uso.
    final dimensioni = {for (var d = limiti.min; d <= limiti.max; d++) d, partenza, c.dimensione}.toList()..sort();
    final famiglia = DropdownMenu<String>(
      key: Key('carattere:$chiave'),
      label: Text(titolo),
      initialSelection: c.famiglia,
      expandedInsets: EdgeInsets.zero,
      menuHeight: 300,
      enableFilter: true,
      textStyle: const TextStyle(fontSize: 13),
      // Alto come il campo della dimensione.
      inputDecorationTheme: Theme.of(context).inputDecorationTheme.copyWith(
        constraints: const BoxConstraints.tightFor(height: 36),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10),
        suffixIconConstraints: const BoxConstraints.tightFor(width: 36, height: 36),
      ),
      dropdownMenuEntries: [
        if (!nomi.contains(c.famiglia)) DropdownMenuEntry(value: c.famiglia, label: '${c.famiglia} (non trovato)'),
        for (final n in nomi) DropdownMenuEntry(value: n, label: n),
      ],
      onSelected: (n) {
        if (n != null) cambia((famiglia: n, dimensione: c.dimensione));
      },
    );
    final dimensione = DropdownButtonFormField<double>(
      // Il campo tiene il suo valore: con «Ripristina» va ricreato.
      key: ValueKey('dimensione:$chiave:${c.dimensione}'),
      initialValue: c.dimensione,
      menuMaxHeight: 300,
      isExpanded: true,
      style: const TextStyle(fontFamily: Osf.ui, fontSize: 13, color: Osf.testo),
      decoration: const InputDecoration(labelText: 'Dimensione'),
      items: [for (final d in dimensioni) DropdownMenuItem(value: d, child: Text(testoDimensione(d)))],
      onChanged: (d) => cambia((famiglia: c.famiglia, dimensione: d!)),
    );
    final anteprima = Container(
      key: Key('anteprima:$chiave'),
      constraints: const BoxConstraints(minHeight: 36),
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Osf.centro,
        border: Border.all(color: Osf.bordo),
        borderRadius: BorderRadius.circular(Osf.raggio),
      ),
      child: Text(
        prova,
        maxLines: 1,
        overflow: TextOverflow.clip,
        softWrap: false,
        style: soloFissi ? stileTerminale(c).toTextStyle(color: Osf.testo) : stileCarattere(c),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: LayoutBuilder(
        builder: (_, spazio) {
          // Larga: tutto su una riga. Stretta: l'anteprima va sotto.
          final larga = spazio.maxWidth >= 560;
          final campi = [
            larga ? SizedBox(width: 230, child: famiglia) : Expanded(child: famiglia),
            const SizedBox(width: 8),
            SizedBox(width: 100, child: dimensione),
          ];
          if (larga) {
            return Row(
              children: [
                ...campi,
                const SizedBox(width: 8),
                Expanded(child: anteprima),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: campi),
              const SizedBox(height: 6),
              anteprima,
            ],
          );
        },
      ),
    );
  }
}

String testoDimensione(double d) => d == d.roundToDouble() ? '${d.round()}' : '$d'.replaceAll('.', ',');
