/// Di che servizio è una voce, e com'è fatta la sua icona.
///
/// Le icone stanno **dentro l'app** (`servizi_elenco.dart`, generato da
/// `design/genera_servizi.py`): chiederle a Internet direbbe a qualcuno quali
/// servizi usi. È lo stesso codice di `servizi.py` sul PC, e i casi di
/// `tests/vettore/servizi.json` li provano tutti e due: cambiarne uno solo
/// vuol dire che la stessa voce ha due icone diverse sui due schermi.
library;

import 'dart:ui' show Path;

import 'servizi_elenco.dart';
import 'vault.dart';

class Servizio {
  final String nome;

  /// Le parole che lo fanno riconoscere nel titolo; con `=` davanti valgono
  /// solo se il titolo è tutto lì («Box», «Max»).
  final List<String> nomi;
  final List<String> domini;
  final int fondo, segno;

  /// Il disegno (24x24, solo M L C Z assoluti), oppure le lettere.
  final String? d;
  final String? sigla;

  const Servizio(
      {required this.nome,
      required this.nomi,
      required this.domini,
      required this.fondo,
      required this.segno,
      this.d,
      this.sigla});
}

final _nomi = <String, String>{};
final _esatti = <String, String>{};
final _domini = <String, String>{};
var _lungo = 0;

void _prepara() {
  if (_lungo > 0) return;
  _lungo = 1;
  elencoServizi.forEach((chiave, s) {
    for (final n in s.nomi) {
      if (n.startsWith('=')) {
        _esatti[n.substring(1)] = chiave;
      } else {
        _nomi[n] = chiave;
      }
      final quante = n.split(' ').length;
      if (quante > _lungo) _lungo = quante;
    }
    for (final d in s.domini) {
      _domini[d] = chiave;
    }
  });
}

final _parola = RegExp(r'[a-z0-9]+');
final _etichetta = RegExp(
    r'\b(url|uri|sito|link|web|website|indirizzo web|pagina)\b',
    caseSensitive: false);
final _ospite = RegExp(
    r'^\s*(?:[a-z][a-z0-9+.-]*://)?(?:[^/?#@\s]*@)?([a-z0-9-]+(?:\.[a-z0-9-]+)+)(?=[:/?#\s]|$)',
    caseSensitive: false);

// Dart non sa scomporre gli accenti: bastano quelli delle nostre lingue.
const _accenti = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
  'ç': 'c', 'ñ': 'n',
};
final _accentata = RegExp('[${_accenti.keys.join()}]');

/// «Password dell'ufficio» non è una voce della Dell.
final _dell = RegExp("\\bdell['’`´]");

List<String> _parole(String testo) => [
      for (final m in _parola.allMatches(testo
          .toLowerCase()
          .replaceAll(_dell, ' ')
          .replaceAllMapped(_accentata, (m) => _accenti[m[0]]!)
          .replaceAll(RegExp('[\u0300-\u036f]'), '')))
        m[0]!
    ];

String? _daOspite(String h) {
  final pezzi = h.split('.');
  for (var i = 0; i < pezzi.length - 1; i++) {
    final s = _domini[pezzi.sublist(i).join('.')];
    if (s != null) return s;
  }
  return null;
}

String? _daTitolo(String titolo) {
  final p = _parole(titolo);
  final esatto = _esatti[p.join(' ')];
  if (esatto != null) return esatto;
  for (var quante = p.length < _lungo ? p.length : _lungo; quante > 0; quante--) {
    for (var i = 0; i + quante <= p.length; i++) {
      final s = _nomi[p.sublist(i, i + quante).join(' ')];
      if (s != null) return s;
    }
  }
  return null;
}

/// La chiave del servizio, o `null` se non lo si riconosce: meglio l'iniziale
/// che il logo di un altro.
String? servizioDi(String titolo, Iterable<(String, String)> campi) {
  _prepara();
  for (final (etichetta, valore) in campi) {
    final i = valore.indexOf('://');
    if ((i >= 0 && i <= 9) || _etichetta.hasMatch(etichetta)) {
      final h = _ospite.firstMatch(valore)?.group(1)?.toLowerCase();
      // Oltre 253 caratteri non è un indirizzo, e cercarlo costa secondi.
      final s = h == null || h.length > 253 ? null : _daOspite(h);
      if (s != null) return s;
    }
  }
  return _daTitolo(titolo);
}

// Una voce non cambia mai: una modificata è un oggetto nuovo. Il conto si fa
// una volta sola per voce, e se ne va con lei.
final _perVoce = Expando<(Servizio?,)>();

Servizio? servizioDellaVoce(Credenziale c) => (_perVoce[c] ??= (
      elencoServizi[servizioDi(c.title, c.fields.map((f) => (f.label, f.value)))],
    )).$1;

final _tracciati = <String, Path>{};

/// Il disegno come `Path`, letto una volta sola: il generatore lascia solo
/// M, L, C e Z assoluti proprio perché qui bastino queste righe.
Path tracciatoServizio(String d) => _tracciati.putIfAbsent(d, () {
      final p = Path();
      for (final m in RegExp(r'([MLCZ])([^MLCZ]*)').allMatches(d)) {
        final v = [
          for (final n in m[2]!.split(' '))
            if (n.isNotEmpty) double.parse(n)
        ];
        switch (m[1]) {
          case 'M':
            p.moveTo(v[0], v[1]);
          case 'L':
            p.lineTo(v[0], v[1]);
          case 'C':
            p.cubicTo(v[0], v[1], v[2], v[3], v[4], v[5]);
          default:
            p.close();
        }
      }
      return p;
    });
