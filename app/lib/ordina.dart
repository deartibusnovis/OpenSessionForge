// Ordine delle schede dal tasto destro: alfabetico o per ultimo uso, diretto o inverso.
// Vale una volta, come mettere in ordine una scrivania: dopo, le schede si spostano e si aprono come sempre.

enum CriterioSchede { alfabetico, recente }

/// Prima e dopo come li leggerebbe una persona: maiuscole ignorate e numeri interi, «host-2» prima di «host-10».
int confrontaNomi(String a, String b) {
  final pezzi = RegExp(r'\d+|\D+');
  final (pa, pb) = (pezzi.allMatches(a.toLowerCase()).toList(), pezzi.allMatches(b.toLowerCase()).toList());
  for (var i = 0; i < pa.length && i < pb.length; i++) {
    final (x, y) = (pa[i][0]!, pb[i][0]!);
    final (nx, ny) = (BigInt.tryParse(x), BigInt.tryParse(y));
    final c = nx != null && ny != null ? nx.compareTo(ny) : x.compareTo(y);
    if (c != 0) return c;
  }
  final c = pa.length.compareTo(pb.length);
  return c != 0 ? c : a.compareTo(b);
}

/// Le schede in ordine: `diretto` è dalla A alla Z, o dall'ultima usata. `affianca` tiene vicini i gruppi.
List<T> ordinaSchede<T>(
  List<T> schede,
  CriterioSchede criterio, {
  required bool diretto,
  required String Function(T) titolo,
  required int Function(T) usata,
  required List<T> Function(List<T>) affianca,
}) {
  final ordinate = [...schede]
    ..sort((a, b) {
      final c = switch (criterio) {
        CriterioSchede.alfabetico => confrontaNomi(titolo(a), titolo(b)),
        CriterioSchede.recente => usata(b).compareTo(usata(a)),
      };
      return diretto ? c : -c;
    });
  return affianca(ordinate);
}
