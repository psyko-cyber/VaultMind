/// Le icone dei servizi: gli stessi casi del PC (`test_foto.py`, «Servizi»).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultmind/servizi.dart';
import 'package:vaultmind/servizi_elenco.dart';

void main() {
  test('riconosce gli stessi servizi del PC', () {
    final casi = jsonDecode(
        File('${Directory.current.parent.path}/tests/vettore/servizi.json')
            .readAsStringSync()) as List;
    expect(casi, isNotEmpty);
    for (final c in casi) {
      expect(
          servizioDi(c['titolo'] as String,
              [for (final f in c['campi'] as List) (f[0] as String, f[1] as String)]),
          c['servizio'],
          reason: jsonEncode(c));
    }
  });

  test('ogni servizio ha qualcosa da disegnare, e sta nella griglia', () {
    elencoServizi.forEach((chiave, s) {
      expect((s.d == null) != (s.sigla == null), isTrue, reason: chiave);
      if (s.d == null) {
        expect(s.sigla!.length, inInclusiveRange(1, 3), reason: chiave);
        return;
      }
      // I punti del contorno e non `getBounds`, che conta anche i punti di
      // controllo: quelli dalla griglia escono, il disegno no.
      var quanti = 0;
      for (final m in tracciatoServizio(s.d!).computeMetrics()) {
        for (var l = 0.0; l <= m.length; l += .5) {
          final p = m.getTangentForOffset(l)!.position;
          quanti++;
          expect(min(p.dx, p.dy) >= -.1 && max(p.dx, p.dy) <= 24.1, isTrue,
              reason: '$chiave esce dalla griglia in $p');
        }
      }
      expect(quanti, greaterThan(10), reason: chiave);
    });
  });
}
