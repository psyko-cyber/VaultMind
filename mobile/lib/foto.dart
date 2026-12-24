/// Il backup dentro una foto: i byte cifrati si scrivono nei colori di una
/// foto qualunque, e si rileggono senza avere l'originale.
///
/// È lo stesso codice di `VaultMind_Windows/app/web/foto.js` (i colori) e di
/// `app/foto.py` (il pacchetto cifrato): si cambiano insieme, o una foto fatta
/// qui non si riapre sul PC. **Il perché di ogni scelta sta scritto là**; qui
/// solo quello che in Dart è diverso. `foto_test.dart` confronta i due pixel
/// per pixel.
///
/// Dentro ci va il JSON in chiaro del file del vault, compresso e ricifrato
/// con la **stessa chiave**: un cifrato non si comprime, e in una foto da 12
/// milioni di pixel ci stanno 35 KB.
///
/// Quello che vuole `dart:io` (zlib, i file dei pixel, gli isolate) sta in
/// `foto_io.dart`; nel browser la funzione è nascosta e c'è `foto_web.dart`.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'foto_io.dart' if (dart.library.js_interop) 'foto_web.dart';
import 'vault.dart';

const _passi = [4, 6, 6]; // Y, Cb, Cr
const _nPar = 128;

/// I byte utili di un blocco da 255.
const kFoto = 255 - _nPar;
const _magia = [0x56, 0x4D, 0x46, 0x31]; // "VMF1"

/// Lato lungo e quadretto, dal più robusto al più capiente.
typedef Taglia = (int lato, int quadretto);
const List<Taglia> taglieFoto = [
  (4032, 16), (4032, 12), (4032, 8), (5184, 8), (6048, 8), //
];

/// `Math.round` di JavaScript: `.round()` di Dart arrotonda i mezzi negativi
/// dall'altra parte, e i pixel non sarebbero più gli stessi.
int _tondo(double x) => (x + .5).floor();

// -------------------------------------------------------------- Reed-Solomon

final Uint8List _e = () {
  final e = Uint8List(512);
  for (var i = 0, x = 1; i < 255; i++) {
    e[i] = x;
    x <<= 1;
    if (x & 256 != 0) x ^= 0x11d;
  }
  for (var i = 255; i < 512; i++) {
    e[i] = e[i - 255];
  }
  return e;
}();

final Uint8List _l = () {
  final l = Uint8List(256);
  for (var i = 0; i < 255; i++) {
    l[_e[i]] = i;
  }
  return l;
}();

int _mul(int a, int b) => a != 0 && b != 0 ? _e[_l[a] + _l[b]] : 0;

final Uint8List _gen = () {
  var g = Uint8List.fromList([1]);
  for (var i = 0; i < _nPar; i++) {
    final q = Uint8List(g.length + 1);
    for (var j = 0; j < g.length; j++) {
      q[j] ^= g[j];
      q[j + 1] ^= _mul(g[j], _e[i]);
    }
    g = q;
  }
  return g;
}();

/// 127 byte -> 255 (gli stessi, più 128 di controllo in coda).
Uint8List rsCodifica(Uint8List dati) {
  final r = Uint8List(255)..setAll(0, dati);
  for (var i = 0; i < kFoto; i++) {
    final f = r[i];
    if (f == 0) continue;
    for (var j = 1; j <= _nPar; j++) {
      r[i + j] ^= _mul(_gen[j], f);
    }
  }
  return r..setAll(0, dati);
}

Uint8List? _sindromi(Uint8List m) {
  final s = Uint8List(_nPar);
  var male = false;
  for (var i = 0; i < _nPar; i++) {
    var v = 0;
    for (var j = 0; j < 255; j++) {
      v = _mul(v, _e[i]) ^ m[j];
    }
    s[i] = v;
    if (v != 0) male = true;
  }
  return male ? s : null;
}

/// Corregge fino a 64 byte sbagliati. Torna i 127 byte buoni, o `null`.
Uint8List? rsCorregge(Uint8List ricevuti) {
  final m = Uint8List.fromList(ricevuti);
  final s = _sindromi(m);
  if (s == null) return m.sublist(0, kFoto);
  // Berlekamp-Massey: il polinomio che ha per radici i posti sbagliati.
  var c = <int>[1], b0 = <int>[1];
  var l = 0, passo = 1, b = 1;
  for (var n = 0; n < _nPar; n++) {
    var d = s[n];
    for (var i = 1; i <= l && i < c.length; i++) {
      d ^= _mul(c[i], s[n - i]);
    }
    if (d == 0) {
      passo++;
      continue;
    }
    final t = List.of(c), k = _mul(d, _e[255 - _l[b]]);
    while (c.length < b0.length + passo) {
      c.add(0);
    }
    for (var i = 0; i < b0.length; i++) {
      c[i + passo] ^= _mul(k, b0[i]);
    }
    if (2 * l <= n) {
      l = n + 1 - l;
      b0 = t;
      b = d;
      passo = 1;
    } else {
      passo++;
    }
  }
  while (c.length > 1 && c.last == 0) {
    c.removeLast();
  }
  if (l > _nPar ~/ 2 || c.length - 1 != l) return null;
  final om = Uint8List(_nPar);
  for (var i = 0; i < _nPar; i++) {
    var v = 0;
    for (var j = 0; j <= l && j <= i; j++) {
      v ^= _mul(c[j], s[i - j]);
    }
    om[i] = v;
  }
  var trovati = 0;
  for (var p = 0; p < 255; p++) {
    // p = potenza della posizione
    final inv = (255 - p) % 255;
    var v = 0;
    for (var i = 0; i <= l; i++) {
      if (c[i] != 0) v ^= _e[(_l[c[i]] + inv * i) % 255];
    }
    if (v != 0) continue;
    var num = 0, den = 0;
    for (var i = 0; i < l; i++) {
      if (om[i] != 0) num ^= _e[(_l[om[i]] + inv * i) % 255];
    }
    for (var i = 1; i <= l; i += 2) {
      if (c[i] != 0) den ^= _e[(_l[c[i]] + inv * (i - 1)) % 255];
    }
    if (den == 0) return null;
    m[254 - p] ^= _mul(_mul(num, _e[255 - _l[den]]), _e[p]);
    trovati++;
  }
  if (trovati != l || _sindromi(m) != null) return null;
  return m.sublist(0, kFoto);
}

// ---------------------------------------------------------------- la griglia

Uint32List _mescola(int n) {
  final p = Uint32List(n);
  for (var i = 0; i < n; i++) {
    p[i] = i;
  }
  var x = 0x564D4631;
  for (var i = n - 1; i > 0; i--) {
    // Le maschere: in JavaScript questi conti stanno in 32 bit da soli.
    x ^= (x << 13) & 0xFFFFFFFF;
    x ^= x >> 17;
    x ^= (x << 5) & 0xFFFFFFFF;
    final j = x % (i + 1), t = p[i];
    p[i] = p[j];
    p[j] = t;
  }
  return p;
}

/// Chiama f(indice del bit, canale, u, v): u lungo il lato lungo.
void _perOgniBit(
    int nu, int nv, int nByte, void Function(int i, int k, int u, int v) f) {
  final per = nu * nv ~/ 8, p = _mescola(per * 3), q = nu ~/ 4;
  for (var i = 0; i < nByte; i++) {
    final g = p[i], can = g ~/ per, r = g % per, gv = r ~/ q, gu = r % q;
    for (var b = 0; b < 8; b++) {
      f(i * 8 + b, can, gu * 4 + (b & 3), gv * 2 + (b >> 2));
    }
  }
}

int _blocchi(int nu, int nv) => nu * nv * 3 ~/ 8 ~/ 255;

/// Le misure della foto pronta: pixel e lato del quadretto.
typedef MisureFoto = ({int w, int h, int c});

/// Quanto dev'essere grande la foto per portare [byte] byte, partendo da una
/// di [w] x [h]. `null` se il vault non ci sta nemmeno nella più capiente.
MisureFoto? misureFoto(int w, int h, int byte,
    {List<Taglia> taglie = taglieFoto}) {
  final r = math.max(.5, math.min(w, h) / math.max(w, h));
  for (final (lato, c) in taglie) {
    final corto = math.max(96, math.min(lato, _tondo(lato * r / 96) * 96));
    if (_blocchi(lato ~/ c, corto ~/ c) * kFoto >= byte) {
      return w >= h ? (w: lato, h: corto, c: c) : (w: corto, h: lato, c: c);
    }
  }
  return null;
}

// ----------------------------------------------------------------- scrivere

/// Scrive [corpo] dentro [px] (RGBA) **sul posto**. [caso] riempie di byte a
/// caso: a parametro solo perché i test possano confrontare i pixel con
/// quelli di `foto.js`.
void scriviNeiColori(Uint8List px, MisureFoto m, Uint8List corpo,
    void Function(Uint8List) caso) {
  final (:w, :h, :c) = m;
  final nx = w ~/ c, ny = h ~/ c, largo = w >= h;
  final nu = largo ? nx : ny, nv = largo ? ny : nx, nb = _blocchi(nu, nv);
  if (corpo.length > nb * kFoto) throw ArgumentError('troppo grande');
  final pieno = Uint8List(nb * kFoto);
  caso(pieno);
  pieno.setAll(0, corpo);
  final nudi = Uint8List(nb * 255);
  for (var i = 0; i < nb; i++) {
    nudi.setAll(i * 255,
        rsCodifica(Uint8List.sublistView(pieno, i * kFoto, (i + 1) * kFoto)));
  }
  final bit = Uint8List(nx * ny * 3);
  caso(bit);
  for (var i = 0; i < bit.length; i++) {
    bit[i] &= 1;
  }
  _perOgniBit(nu, nv, nudi.length, (i, k, u, v) {
    final x = largo ? u : v, y = largo ? v : u;
    bit[(y * nx + x) * 3 + k] = (nudi[i >> 3] >> (7 - (i & 7))) & 1;
  });

  final n = c * c;
  final fin = Float32List(n);
  var tot = 0.0;
  for (var y = 0; y < c; y++) {
    for (var x = 0; x < c; x++) {
      final f = .4 +
          .6 * math.sin(math.pi * (x + .5) / c) * math.sin(math.pi * (y + .5) / c);
      fin[y * c + x] = f;
      tot += f;
    }
  }
  for (var i = 0; i < n; i++) {
    fin[i] *= n / tot;
  }

  // Il giro sui pixel: sono milioni, quindi solo variabili sciolte e liste
  // tipizzate, niente oggetti per quadretto.
  final base = Float32List(n * 3);
  for (var cy = 0; cy < ny; cy++) {
    for (var cx = 0; cx < nx; cx++) {
      final inizio = (cy * c * w + cx * c) * 4;
      var mr = 0.0, mg = 0.0, mb = 0.0;
      for (var y = 0, q = 0; y < c; y++) {
        var o = inizio + y * w * 4;
        for (var x = 0; x < c; x++, o += 4) {
          final rr = px[o], gg = px[o + 1], bb = px[o + 2];
          final yy = 8 + (.299 * rr + .587 * gg + .114 * bb) * (239 / 255);
          final uu = (-.168736 * rr - .331264 * gg + .5 * bb) * .95;
          final vv = (.5 * rr - .418688 * gg - .081312 * bb) * .95;
          final r = yy + 1.402 * vv;
          final g = yy - .344136 * uu - .714136 * vv;
          final b = yy + 1.772 * uu;
          base[q++] = r;
          base[q++] = g;
          base[q++] = b;
          mr += r;
          mg += g;
          mb += b;
        }
      }
      mr /= n;
      mg /= n;
      mb /= n;
      final j = (cy * nx + cx) * 3;
      final a0 = .299 * mr + .587 * mg + .114 * mb;
      final a1 = 128 - .168736 * mr - .331264 * mg + .5 * mb;
      final a2 = 128 + .5 * mr - .418688 * mg - .081312 * mb;
      final t0 = _bersaglio(a0, _passi[0], bit[j]);
      final t1 = _bersaglio(a1, _passi[1], bit[j + 1]);
      final t2 = _bersaglio(a2, _passi[2], bit[j + 2]);
      var d0 = t0 - a0, d1 = t1 - a1, d2 = t2 - a2;
      for (var giro = 0; giro < 5; giro++) {
        final dr = d0 + 1.402 * d2;
        final dg = d0 - .344136 * d1 - .714136 * d2;
        final db = d0 + 1.772 * d1;
        var ir = 0, ig = 0, ib = 0;
        for (var y = 0, q = 0, f = 0; y < c; y++) {
          var o = inizio + y * w * 4;
          for (var x = 0; x < c; x++, o += 4, f++) {
            final s = fin[f];
            var v = _byte(base[q++] + dr * s);
            px[o] = v;
            ir += v;
            v = _byte(base[q++] + dg * s);
            px[o + 1] = v;
            ig += v;
            v = _byte(base[q++] + db * s);
            px[o + 2] = v;
            ib += v;
            px[o + 3] = 255;
          }
        }
        final sr = ir / n, sg = ig / n, sb = ib / n;
        final e0 = t0 - (.299 * sr + .587 * sg + .114 * sb);
        final e1 = t1 - (128 - .168736 * sr - .331264 * sg + .5 * sb);
        final e2 = t2 - (128 + .5 * sr - .418688 * sg - .081312 * sb);
        if (e0.abs() < .3 && e1.abs() < .5 && e2.abs() < .5) break;
        d0 += e0;
        d1 += e1;
        d2 += e2;
      }
    }
  }
}

@pragma('vm:prefer-inline')
int _byte(double v) => v < 0
    ? 0
    : v > 255
        ? 255
        : (v + .5).toInt();

double _bersaglio(double m, int s, int b) {
  final q = 2 * s;
  var t = _tondo((m - b * s) / q) * q + b * s;
  while (t < 8) {
    t += q;
  }
  while (t > 247) {
    t -= q;
  }
  return t.toDouble();
}

// ------------------------------------------------------------------ leggere

/// Il colore medio di nx x ny quadretti, anche se non cadono sui pixel interi
/// (una foto passata per un'altra misura). Torna Y, Cb, Cr.
Float64List _medie(Uint8List px, int w, int h, int nx, int ny) {
  final fuori = Float64List(nx * ny * 3);
  final kx = nx / w, ky = ny / h;
  final cx = Int32List(w), fx = Float64List(w); // quadretto e quota
  for (var x = 0; x < w; x++) {
    final a = x * kx, i = math.min(nx - 1, (a + 1e-9).floor()), lim = i + 1;
    cx[x] = i * 3;
    fx[x] = a + kx <= lim + 1e-9 || i == nx - 1 ? 1 : (lim - a) / kx;
  }
  final riga = Float64List(nx * 3);
  for (var y = 0; y < h; y++) {
    riga.fillRange(0, riga.length, 0);
    for (var x = 0, o = y * w * 4; x < w; x++, o += 4) {
      final i = cx[x], f = fx[x];
      if (f == 1) {
        riga[i] += px[o];
        riga[i + 1] += px[o + 1];
        riga[i + 2] += px[o + 2];
      } else {
        final g = 1 - f;
        riga[i] += px[o] * f;
        riga[i + 1] += px[o + 1] * f;
        riga[i + 2] += px[o + 2] * f;
        riga[i + 3] += px[o] * g;
        riga[i + 4] += px[o + 1] * g;
        riga[i + 5] += px[o + 2] * g;
      }
    }
    final a = y * ky, j = math.min(ny - 1, (a + 1e-9).floor());
    final f = a + ky <= j + 1 + 1e-9 || j == ny - 1 ? 1.0 : (j + 1 - a) / ky;
    var o = j * nx * 3;
    for (var i = 0; i < nx * 3; i++) {
      fuori[o + i] += riga[i] * f;
    }
    if (f < 1) {
      o += nx * 3;
      for (var i = 0; i < nx * 3; i++) {
        fuori[o + i] += riga[i] * (1 - f);
      }
    }
  }
  final area = 1 / ((w / nx) * (h / ny));
  for (var i = 0; i < fuori.length; i += 3) {
    final r = fuori[i] * area, g = fuori[i + 1] * area, b = fuori[i + 2] * area;
    fuori[i] = .299 * r + .587 * g + .114 * b;
    fuori[i + 1] = 128 - .168736 * r - .331264 * g + .5 * b;
    fuori[i + 2] = 128 + .5 * r - .418688 * g - .081312 * b;
  }
  return fuori;
}

/// Com'è andata la lettura di una foto. Con [corpo] c'è anche [corretti]: i
/// byte rimessi a posto nel blocco messo peggio, su 64.
class LettoFoto {
  final Uint8List? corpo;
  final int corretti;

  /// Senza [corpo]: vero se un backup c'era ma mancano dei pezzi, falso se in
  /// questa foto non c'è niente. A chi la usa si dicono due cose diverse.
  final bool rovinata;

  const LettoFoto(Uint8List this.corpo, this.corretti) : rovinata = false;
  const LettoFoto.niente({required this.rovinata})
      : corpo = null,
        corretti = 0;
}

/// Cerca un backup in una foto RGBA.
LettoFoto leggiDaiColori(Uint8List px, int w, int h,
    {List<Taglia> taglie = taglieFoto}) {
  var rovinata = false;
  final lungo = math.max(w, h), cortoVero = math.min(w, h);
  for (final (lato, c) in taglie) {
    final corto = _tondo(lato * cortoVero / lungo / 96) * 96;
    if (corto < 96 || corto > lato) continue;
    final nu = lato ~/ c, nv = corto ~/ c;
    if (lungo < nu * 2) continue; // meno di due pixel a quadretto
    for (final largo in w == h ? const [true, false] : [w > h]) {
      final nx = largo ? nu : nv, ny = largo ? nv : nu, nb = _blocchi(nu, nv);
      if (nb == 0) continue;
      final m = _medie(px, w, h, nx, ny);
      final bit = Uint8List(m.length);
      for (var i = 0; i < m.length; i++) {
        bit[i] = _tondo(m[i] / _passi[i % 3]) & 1;
      }
      final posti = Uint32List(nb * 255 * 8);
      _perOgniBit(nu, nv, nb * 255, (i, k, u, v) {
        posti[i] = (u * 4096 + v) * 3 + k;
      });
      // Girata o specchiata dalla galleria: la griglia è la stessa, letta
      // dall'altro capo.
      for (var verso = 0; verso < 4; verso++) {
        Uint8List blocco(int b) {
          final r = Uint8List(255);
          for (var i = 0; i < 255; i++) {
            var v = 0;
            for (var t = 0; t < 8; t++) {
              final q = posti[(b * 255 + i) * 8 + t], k = q % 3, uv = q ~/ 3;
              var u = uv ~/ 4096, z = uv % 4096;
              if (verso & 1 != 0) u = nu - 1 - u;
              if (verso & 2 != 0) z = nv - 1 - z;
              v = v << 1 |
                  bit[((largo ? z : u) * nx + (largo ? u : z)) * 3 + k];
            }
            r[i] = v;
          }
          return r;
        }

        final grezzo = blocco(0), primo = rsCorregge(grezzo);
        if (primo == null) continue;
        var nostro = true;
        for (var i = 0; i < 4; i++) {
          if (primo[i] != _magia[i]) nostro = false;
        }
        if (!nostro) continue;
        final n = 8 + ByteData.sublistView(primo).getUint32(4);
        if (n > nb * kFoto) continue;
        final quanti = (n + kFoto - 1) ~/ kFoto;
        final corpo = Uint8List(quanti * kFoto);
        var peggio = 0, ok = true;
        for (var b = 0; b < quanti; b++) {
          final g = b == 0 ? grezzo : blocco(b);
          final d = b == 0 ? primo : rsCorregge(g);
          if (d == null) {
            ok = false;
            break;
          }
          final giusto = rsCodifica(d);
          var e = 0;
          for (var i = 0; i < 255; i++) {
            if (giusto[i] != g[i]) e++;
          }
          peggio = math.max(peggio, e);
          corpo.setAll(b * kFoto, d);
        }
        if (ok) return LettoFoto(corpo.sublist(0, n), peggio);
        rovinata = true;
      }
    }
  }
  return LettoFoto.niente(rovinata: rovinata);
}

// ------------------------------------------------- il pacchetto (foto.py)

final _aadFoto = utf8.encode('vaultmind-foto');

/// Oltre è un file fatto per esplodere: vedi `foto.py`.
const massimoChiaro = 64 * 1024 * 1024;

const _nonTrovato = 'In questa foto non c\'è un backup di VaultMind.';

/// Il contenuto in chiaro di un file del vault, byte per byte. Si parte dal
/// file e non dal [Vault] in memoria: così che cosa ci finisce dentro lo
/// decide `cifraVault` e basta, chiavi sconosciute comprese.
Future<Uint8List> _contenutoDi(String cifrato, Uint8List chiave) async {
  final blob = jsonDecode(cifrato) as Map<String, dynamic>;
  return _decifra(base64.decode(blob['ciphertext'] as String),
      base64.decode(blob['nonce'] as String), chiave, kAad);
}

Future<Uint8List> _decifra(Uint8List dati, List<int> nonce, Uint8List chiave,
    List<int> aad) async {
  final fine = dati.length - 16; // il tag sta in coda, come lo mette Python
  return Uint8List.fromList(await AesGcm.with256bits().decrypt(
    SecretBox(Uint8List.sublistView(dati, 0, fine),
        nonce: nonce, mac: Mac(Uint8List.sublistView(dati, fine))),
    secretKey: SecretKey(chiave),
    aad: aad,
  ));
}

Future<Uint8List> _cifra(List<int> chiaro, List<int> nonce, Uint8List chiave,
    List<int> aad) async {
  final s = await AesGcm.with256bits().encrypt(chiaro,
      secretKey: SecretKey(chiave), nonce: nonce, aad: aad);
  return Uint8List.fromList([...s.cipherText, ...s.mac.bytes]);
}

/// Il pacchetto da nascondere nella foto, a partire dal file del vault
/// ([cifrato], quello di `Sessione.testoCifrato`).
Future<Uint8List> imballaVault(String cifrato, Uint8List chiave,
    {int? quando}) async {
  final sale = base64.decode(
      ((jsonDecode(cifrato) as Map)['kdf'] as Map)['salt'] as String);
  return imballa(await _contenutoDi(cifrato, chiave), chiave, sale,
      quando: quando);
}

Future<Uint8List> imballa(List<int> contenuto, Uint8List chiave, Uint8List sale,
    {int? quando}) async {
  final nonce = AesGcm.with256bits().newNonce();
  final stretto = comprimi(contenuto);
  final ms = quando ?? oraOra();
  final testa = ByteData(17)
    ..setUint32(4, 8 + 1 + sale.length + 12 + stretto.length + 16)
    // In due metà: `setUint64` nel browser non esiste.
    ..setUint32(8, ms ~/ 0x100000000)
    ..setUint32(12, ms % 0x100000000)
    ..setUint8(16, sale.length);
  final t = Uint8List.fromList(
      [..._magia, ...Uint8List.sublistView(testa, 4), ...sale, ...nonce]);
  final corpo = await _cifra(stretto, nonce, chiave, [..._aadFoto, ...t]);
  return Uint8List.fromList([...t, ...corpo]);
}

/// Un backup trovato in una foto e aperto con la sua master.
class VaultDaFoto {
  /// Il testo del file del vault, pronto per `importaVault`.
  final String cifrato;
  final Vault vault;
  final Uint8List chiave;
  final DateTime quando;
  const VaultDaFoto(this.cifrato, this.vault, this.chiave, this.quando);
}

/// Apre il pacchetto. [VaultCorrupted] se non è dei nostri, [WrongPassword] se
/// la master non lo apre.
Future<({Uint8List contenuto, Uint8List chiave, Uint8List sale, int quando})>
    spacchetta(Uint8List dati, String master) async {
  if (dati.length < 17) throw const VaultCorrupted(_nonTrovato);
  final t = ByteData.sublistView(dati);
  final ls = dati[16], fine = 17 + ls + 12;
  for (var i = 0; i < 4; i++) {
    if (dati[i] != _magia[i]) throw const VaultCorrupted(_nonTrovato);
  }
  if (dati.length != 8 + t.getUint32(4) || ls < 8 || dati.length < fine + 16) {
    throw const VaultCorrupted(_nonTrovato);
  }
  final sale = dati.sublist(17, 17 + ls);
  final chiave = await derivaChiave(master, sale);
  final Uint8List stretto;
  try {
    // L'intestazione è autenticata: data e sale non si possono ritoccare.
    stretto = await _decifra(
        Uint8List.sublistView(dati, fine),
        dati.sublist(17 + ls, fine),
        chiave,
        [..._aadFoto, ...Uint8List.sublistView(dati, 0, fine)]);
  } catch (_) {
    throw const WrongPassword();
  }
  final contenuto = decomprimi(stretto, massimoChiaro);
  if (contenuto == null) {
    throw const VaultCorrupted('Il backup in questa foto non è leggibile.');
  }
  return (
    contenuto: contenuto,
    chiave: chiave,
    sale: sale,
    quando: t.getUint32(8) * 0x100000000 + t.getUint32(12),
  );
}

/// Dal pacchetto al file del vault. Il contenuto si ricifra **così com'è**, e
/// il file si riapre subito: se c'è qualcosa che non va si scopre adesso, non
/// dopo averlo messo al posto del vault buono.
Future<VaultDaFoto> vaultDaPacchetto(Uint8List dati, String master) async {
  final p = await spacchetta(dati, master);
  final nonce = AesGcm.with256bits().newNonce();
  final cifrato = jsonEncode({
    'version': 1,
    'kdf': {
      'alg': 'argon2id',
      'salt': base64.encode(p.sale),
      'time_cost': kArgon2TimeCost,
      'memory_cost': kArgon2MemoryKiB,
      'parallelism': kArgon2Parallelism,
    },
    'cipher': 'aes-256-gcm',
    'nonce': base64.encode(nonce),
    'ciphertext': base64.encode(await _cifra(p.contenuto, nonce, p.chiave, kAad)),
  });
  return VaultDaFoto(cifrato, await apriVaultConChiave(cifrato, p.chiave),
      p.chiave, DateTime.fromMillisecondsSinceEpoch(p.quando));
}
