/// «Creane una tu»: l'immagine per chi non vuole usare una sua foto. Un cielo
/// di notte coi cristalli dell'app, ogni volta diverso.
///
/// Si disegna **a riquadri** e non tutta insieme: 4032 pixel di lato, e 6048
/// per i vault grandi, superano quello che la scheda grafica di molti telefoni
/// sa tenere in una volta sola, e lì l'immagine tornerebbe rimpicciolita o
/// nera senza dire niente.
library;

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'foto.dart';

/// Cielo in alto, cielo all'orizzonte, i due colori della luce.
const _tavolozze = [
  (0xFF0A0B2A, 0xFF5B3F9E, 0xFF8C7CFF, 0xFF3CE2FF),
  (0xFF04142B, 0xFF1C6A86, 0xFF35E0C0, 0xFF7DB4FF),
  (0xFF1B0B2E, 0xFFB4557F, 0xFFFF7AC8, 0xFFFFC98A),
  (0xFF0A1028, 0xFF8A6A3C, 0xFFFFD978, 0xFF7F9BFF),
  (0xFF071A24, 0xFF3D5FA8, 0xFF62C8FF, 0xFFD59BFF),
];

/// Disegna l'immagine e ne passa i pixel RGBA a [riga], una fascia alla volta
/// dall'alto in basso. [seme] decide il disegno: stesso seme, stessa immagine.
Future<void> disegnaCielo(MisureFoto m, int seme,
    Future<void> Function(Uint8List fascia) riga) async {
  final registra = PictureRecorder();
  _dipingi(Canvas(registra), m.w.toDouble(), m.h.toDouble(), Random(seme));
  final quadro = registra.endRecording();
  const lato = 2016, alto = 504;
  for (var y = 0; y < m.h; y += alto) {
    final h = min(alto, m.h - y);
    final fascia = Uint8List(m.w * h * 4);
    for (var x = 0; x < m.w; x += lato) {
      final w = min(lato, m.w - x);
      final r = PictureRecorder();
      Canvas(r)
        ..clipRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()))
        ..translate(-x.toDouble(), -y.toDouble())
        ..drawPicture(quadro);
      final pezzo = r.endRecording();
      final img = await pezzo.toImage(w, h);
      final px = (await img.toByteData(format: ImageByteFormat.rawRgba))!
          .buffer
          .asUint8List();
      for (var i = 0; i < h; i++) {
        fascia.setRange((i * m.w + x) * 4, (i * m.w + x + w) * 4, px, i * w * 4);
      }
      img.dispose();
      pezzo.dispose();
    }
    await riga(fascia);
  }
  quadro.dispose();
}

void _dipingi(Canvas t, double w, double h, Random r) {
  double fra(double a, double b) => a + (b - a) * r.nextDouble();
  final (alto, basso, luce1, luce2) = _tavolozze[r.nextInt(_tavolozze.length)];
  final u = min(w, h); // tutte le misure in frazioni del lato corto
  final orizzonte = h * fra(.70, .80);
  final tutto = Rect.fromLTWH(0, 0, w, h);

  t.drawRect(
      tutto,
      Paint()
        ..shader = Gradient.linear(Offset(w * fra(.3, .7), 0),
            Offset(w * .5, orizzonte), [Color(alto), Color(basso)]));

  // Le nuvole di luce: grandi, sfumate, sommate al cielo.
  for (var i = 0; i < 7; i++) {
    final c = Offset(w * fra(-.05, 1.05), orizzonte * fra(.05, 1));
    final raggio = u * fra(.25, .7);
    final colore = Color(i.isEven ? luce1 : luce2);
    t.drawRect(
        tutto,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = Gradient.radial(c, raggio, [
            colore.withValues(alpha: fra(.10, .24)),
            colore.withValues(alpha: .05),
            colore.withValues(alpha: 0),
          ], [
            0,
            .5,
            1
          ]));
  }

  // Le stelle: tante piccole, poche grandi con l'alone.
  final stelle = 260 + r.nextInt(200);
  for (var i = 0; i < stelle; i++) {
    final c = Offset(w * r.nextDouble(), orizzonte * r.nextDouble());
    final k = pow(r.nextDouble(), 6).toDouble();
    final raggio = u * (.0006 + .0022 * k);
    final chiaro = fra(.35, .95);
    if (k > .72) {
      t.drawCircle(
          c,
          raggio * 7,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = Gradient.radial(c, raggio * 7, [
              Color(luce2).withValues(alpha: .45),
              Color(luce2).withValues(alpha: 0)
            ]));
    }
    t.drawCircle(
        c, raggio, Paint()..color = Color.fromRGBO(255, 255, 255, chiaro));
  }

  // I cristalli, dal fondo al primo piano: più vicini, più grandi e più nitidi.
  final centro = w * fra(.35, .65);
  for (var piano = 0; piano < 3; piano++) {
    final quanti = 7 + r.nextInt(5) - piano;
    final base = orizzonte + (h - orizzonte) * (.15 + piano * .38);
    for (var i = 0; i < quanti; i++) {
      final x = w * (i + fra(.1, .9)) / quanti;
      // Più alti verso il centro della scena: fa un gruppo, non uno steccato.
      final vicino = 1 - min(1, (x - centro).abs() / (w * .55));
      final altezza =
          u * fra(.12, .26) * (.55 + piano * .28) * (.6 + 1.1 * vicino);
      _cristallo(t, Offset(x, base + u * .02), altezza,
          altezza * fra(.15, .24), fra(-.32, .32), Color(luce1), Color(luce2),
          Color(alto), .45 + piano * .27, r);
    }
    // La foschia fra un piano e l'altro.
    t.drawRect(
        Rect.fromLTRB(0, base - u * .10, w, h),
        Paint()
          ..shader = Gradient.linear(Offset(0, base - u * .10), Offset(0, h), [
            Color(basso).withValues(alpha: 0),
            Color.lerp(Color(basso), Color(alto), .45 + piano * .2)!
                .withValues(alpha: piano == 2 ? .95 : .75),
          ]));
  }
}

/// Un prisma visto di tre quarti: tre facce, la punta, uno spigolo acceso.
void _cristallo(Canvas t, Offset piede, double alto, double largo, double storto,
    Color luce1, Color luce2, Color ombra, double corpo, Random r) {
  t.save();
  t.translate(piede.dx, piede.dy);
  t.rotate(storto);
  final spalla = -alto * (.68 + r.nextDouble() * .14);
  final a = -largo, d = largo;
  final b = -largo * (.15 + r.nextDouble() * .35), c = largo * .45;
  final punta = Offset(largo * (r.nextDouble() - .5) * .5, -alto);
  final giu = spalla + alto * .05; // le spalle delle facce davanti
  void faccia(List<Offset> p, double chiaro) {
    final colore = Color.lerp(ombra, Color.lerp(luce1, luce2, chiaro)!,
        .30 + .6 * chiaro)!;
    t.drawPath(
        Path()..addPolygon(p, true),
        Paint()
          ..shader = Gradient.linear(punta, Offset(0, alto * .1), [
            Color.lerp(colore, const Color(0xFFFFFFFF), .30 * chiaro)!
                .withValues(alpha: corpo),
            Color.lerp(colore, ombra, .55)!.withValues(alpha: corpo),
          ]));
  }

  const fondo = 0.0;
  faccia([Offset(a, fondo), Offset(a, spalla), Offset(b, giu), Offset(b, fondo)], .55);
  faccia([Offset(b, fondo), Offset(b, giu), Offset(c, giu), Offset(c, fondo)], .95);
  faccia([Offset(c, fondo), Offset(c, giu), Offset(d, spalla), Offset(d, fondo)], .25);
  faccia([Offset(a, spalla), punta, Offset(b, giu)], .75);
  faccia([Offset(b, giu), punta, Offset(c, giu)], 1);
  faccia([Offset(c, giu), punta, Offset(d, spalla)], .4);
  final filo = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = max(1, alto * .004)
    ..strokeCap = StrokeCap.round
    ..color = Color.lerp(luce2, const Color(0xFFFFFFFF), .6)!
        .withValues(alpha: .6 * corpo);
  t.drawPath(
      Path()
        ..moveTo(b, fondo)
        ..lineTo(b, giu)
        ..lineTo(punta.dx, punta.dy)
        ..lineTo(c, giu)
        ..lineTo(c, fondo),
      filo);
  t.restore();
}
