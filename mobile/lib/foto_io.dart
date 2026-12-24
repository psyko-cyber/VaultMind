/// La parte di `foto.dart` che vuole un telefono: zlib, i pixel e gli isolate.
///
/// I pixel viaggiano fra Kotlin e Dart **in un file** della cache, non sul
/// canale: sono 49 MB per una foto normale e 110 per la più grande, e il
/// canale ne farebbe tre copie, una nella memoria di Java che non basta. Il
/// lavoro sta in un isolate, o la schermata resterebbe ferma per secondi.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show FileImage, ImageProvider;

import 'foto.dart';

Uint8List comprimi(List<int> dati) =>
    Uint8List.fromList(ZLibEncoder(level: 9).convert(dati));

/// `null` se non è zlib o se gonfiandosi passa [massimo]. Si conta un pezzo
/// alla volta: `zlib.decode` darebbe la misura solo dopo averla occupata.
Uint8List? decomprimi(Uint8List dati, int massimo) {
  final fuori = BytesBuilder(copy: false);
  try {
    final filtro = RawZLibFilter.inflateFilter()
      ..process(dati, 0, dati.length);
    for (var pezzo = filtro.processed();
        pezzo != null;
        pezzo = filtro.processed()) {
      if (fuori.length + pezzo.length > massimo) return null;
      fuori.add(pezzo);
    }
  } on FormatException {
    return null;
  }
  return fuori.takeBytes();
}

void _caso(Uint8List a) {
  final r = Random.secure();
  for (var i = 0; i < a.length; i += 4) {
    final v = r.nextInt(1 << 32);
    for (var k = 0; k < 4 && i + k < a.length; k++) {
      a[i + k] = v >> (8 * k);
    }
  }
}

/// Scrive [corpo] nei pixel RGBA del file [pixel], sul posto. Con [grana]
/// prima ci mette un filo di rumore: serve ai disegni, che di loro sono lisci
/// e dove i quadretti si vedrebbero.
Future<void> scriviNelFile(String pixel, MisureFoto m, Uint8List corpo,
        {bool grana = false}) =>
    Isolate.run(() {
      final f = File(pixel);
      final px = f.readAsBytesSync();
      if (px.length != m.w * m.h * 4) {
        throw StateError('pixel: ${px.length} byte per ${m.w}x${m.h}');
      }
      if (grana) _grana(px, m);
      scriviNeiColori(px, m, corpo, _caso);
      f.writeAsBytesSync(px);
    });

/// Un po' per pixel, come la grana di una foto, e un po' per quadretto: una
/// sfumatura liscia portata ai multipli di un passo farebbe le fasce, e uno
/// scarto a caso prima dell'arrotondamento le scioglie.
void _grana(Uint8List px, MisureFoto m) {
  final r = Random(), nx = m.w ~/ m.c, riga = Int8List(nx * 3);
  var x = r.nextInt(0x7FFFFFFF) | 1;
  for (var y = 0, o = 0; y < m.h; y++) {
    if (y % m.c == 0) {
      for (var i = 0; i < riga.length; i++) {
        riga[i] = r.nextInt(9) - 4;
      }
    }
    for (var i = 0; i < m.w; i++, o += 4) {
      x ^= (x << 13) & 0xFFFFFFFF;
      x ^= x >> 17;
      x ^= (x << 5) & 0xFFFFFFFF;
      final d = (x & 7) - 3, q = i ~/ m.c * 3;
      for (var k = 0; k < 3; k++) {
        px[o + k] = (px[o + k] + d + riga[q + k]).clamp(0, 255);
      }
    }
  }
}

Future<LettoFoto> leggiDalFile(String pixel, int w, int h) =>
    Isolate.run(() => leggiDaiColori(File(pixel).readAsBytesSync(), w, h));

/// Accoda [byte] al file: chi disegna lo fa a strisce, per non avere tutta
/// l'immagine in memoria.
Future<void> accoda(String file, Uint8List byte) =>
    File(file).writeAsBytes(byte, mode: FileMode.append);

Future<void> buttaFile(String file) async {
  try {
    await File(file).delete();
  } on FileSystemException {
    // Non c'era: va bene così. La cartella si svuota comunque alla prossima.
  }
}

ImageProvider immagineDalFile(String file) => FileImage(File(file));
