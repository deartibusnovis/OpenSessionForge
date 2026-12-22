import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/licenze.dart';

void main() {
  test('un blocco Rust per riga di intestazione', () {
    final voci = licenzeRust('%%% uno 1.0, due 2.0\nTesto A\n\nriga\n\n%%% tre 3.0\nTesto B\n').toList();
    expect(voci.map((v) => v.packages), [
      ['uno 1.0', 'due 2.0'],
      ['tre 3.0'],
    ]);
    expect(voci.first.paragraphs.map((p) => p.text), ['Testo A', 'riga']);
  });

  testWidgets('la pagina delle licenze contiene font e librerie Rust', (t) async {
    registraLicenze();
    final voci = await t.runAsync(() => LicenseRegistry.licenses.toList());
    final nomi = {for (final v in voci!) ...v.packages};
    expect(nomi, containsAll(['Inter', 'JetBrains Mono']));
    expect(nomi.any((n) => n.startsWith('russh ')), isTrue);
    expect(nomi.any((n) => n.startsWith('ironrdp-pdu ')), isTrue);
  });
}
