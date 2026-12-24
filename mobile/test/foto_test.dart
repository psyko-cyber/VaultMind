/// Il backup in una foto: lo stesso contratto del PC (`tests/test_foto.py`).
///
/// `vettore/foto/` l'ha scritto `foto.js`: se si apre qui, una foto fatta dal
/// PC si apre sul telefono. Il contrario lo prova il confronto coi pixel di
/// `foto.js`, che si salta dove Node non c'è.
///
/// Le foto sono piccole, con una taglia solo per i test; quella vera si prova
/// in fondo, e ci si legge anche quanto costa.
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultmind/foto.dart';
import 'package:vaultmind/foto_cielo.dart';
import 'package:vaultmind/foto_io.dart';
import 'package:vaultmind/vault.dart';

const List<Taglia> taglie = [(384, 8)];

/// La foto finta di `test_foto.py`: sfumature, un cielo bruciato, un'ombra nera.
Uint8List disegna(int w, int h) {
  final px = Uint8List(w * h * 4);
  for (var y = 0, o = 0; y < h; y++) {
    for (var x = 0; x < w; x++, o += 4) {
      final (r, g, b) = y < h ~/ 5
          ? (255, 255, 255)
          : x < w ~/ 6
              ? (0, 0, 0)
              : (x * 255 ~/ w, y * 255 ~/ h, (x * y) % 97 + 60);
      px[o] = r;
      px[o + 1] = g;
      px[o + 2] = b;
      px[o + 3] = 255;
    }
  }
  return px;
}

void Function(Uint8List) casoDa(int seme) {
  final r = Random(seme);
  return (a) {
    for (var i = 0; i < a.length; i++) {
      a[i] = r.nextInt(256);
    }
  };
}

Uint8List corpoFinto(int n) {
  final c = Uint8List(8 + n);
  casoDa(3)(c);
  c.setAll(0, ascii.encode('VMF1'));
  ByteData.sublistView(c).setUint32(4, n);
  return c;
}

/// Ricopia i pixel prendendoli da dove dice [da] (x, y nuovi -> x, y vecchi).
Uint8List muovi(Uint8List px, int w, int nw, int nh, (int, int) Function(int, int) da) {
  final f = Uint8List(nw * nh * 4);
  for (var y = 0; y < nh; y++) {
    for (var x = 0; x < nw; x++) {
      final (a, b) = da(x, y);
      f.setRange((y * nw + x) * 4, (y * nw + x) * 4 + 4, px, (b * w + a) * 4);
    }
  }
  return f;
}

void main() {
  final repo = Directory.current.parent.path;
  final vettore = Directory('$repo/tests/vettore/foto');
  final contenuto = utf8.encode('{"credentials":[],"chiave_del_futuro":[1,"però€"]}');
  final sale = Uint8List.fromList(List.filled(16, 115));
  const master = 'vettore-di-prova-2026';
  late Uint8List chiave;
  setUpAll(() async => chiave = await derivaChiave(master, sale));

  test('la foto fatta da foto.js si apre qui', () async {
    final atteso = jsonDecode(File('${vettore.path}/atteso.json').readAsStringSync()) as Map;
    final codec = await ui.instantiateImageCodec(
        File('${vettore.path}/vettore.png').readAsBytesSync());
    final img = (await codec.getNextFrame()).image;
    final px = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    final r = leggiDaiColori(px, img.width, img.height,
        taglie: [for (final t in atteso['taglie'] as List) (t[0] as int, t[1] as int)]);
    expect(r.corpo, isNotNull);
    final p = await spacchetta(r.corpo!, atteso['master'] as String);
    expect(p.quando, atteso['quando']);
    expect(jsonDecode(utf8.decode(p.contenuto)), atteso['contenuto']);
  });

  group('i colori', () {
    test('dritta, girata, capovolta e specchiata', () {
      final corpo = corpoFinto(200);
      for (final (w, h) in [(384, 288), (288, 384)]) {
        final px = disegna(w, h);
        scriviNeiColori(px, (w: w, h: h, c: 8), corpo, casoDa(1));
        final versi = {
          'dritta': (px, w, h),
          'girata': (muovi(px, w, h, w, (x, y) => (y, h - 1 - x)), h, w),
          'capovolta': (muovi(px, w, w, h, (x, y) => (w - 1 - x, h - 1 - y)), w, h),
          'specchiata': (muovi(px, w, w, h, (x, y) => (w - 1 - x, y)), w, h),
        };
        versi.forEach((nome, f) {
          expect(leggiDaiColori(f.$1, f.$2, f.$3, taglie: taglie).corpo, corpo,
              reason: '$w x $h $nome');
        });
      }
    });

    test('regge il disturbo, e non inventa', () {
      final corpo = corpoFinto(200), px = disegna(384, 288);
      scriviNeiColori(px, (w: 384, h: 288, c: 8), corpo, casoDa(1));
      final r = Random(5);
      for (var i = 0; i < px.length; i++) {
        if (i % 4 != 3) px[i] = (px[i] + r.nextInt(19) - 9).clamp(0, 255);
      }
      expect(leggiDaiColori(px, 384, 288, taglie: taglie).corpo, corpo);

      final vuota = leggiDaiColori(disegna(384, 288), 384, 288, taglie: taglie);
      expect((vuota.corpo, vuota.rovinata), (null, false));

      px.fillRange(px.length ~/ 2, px.length, 128);
      expect(leggiDaiColori(px, 384, 288, taglie: taglie).corpo, isNull);
    });

    test('«rovinata» quando il primo blocco si legge e gli altri no', () {
      // Due blocchi, e un guasto che cresce: a un certo punto cede uno solo.
      final corpo = corpoFinto(240);
      var viste = 0;
      for (var quanto = 40; quanto < 160; quanto += 2) {
        final px = disegna(384, 288);
        scriviNeiColori(px, (w: 384, h: 288, c: 8), corpo, casoDa(1));
        px.fillRange(px.length - 384 * 4 * quanto, px.length, 128);
        final r = leggiDaiColori(px, 384, 288, taglie: taglie);
        if (r.corpo != null) expect(r.corpo, corpo);
        if (r.rovinata) viste++;
      }
      expect(viste, greaterThan(0));
    });

    test('le misure sono quelle del PC', () {
      for (final (byte, c, lato) in [
        (3000, 16, 4032), (12000, 12, 4032), (30000, 8, 4032), //
        (55000, 8, 5184), (75000, 8, 6048),
      ]) {
        final m = misureFoto(4000, 3000, byte)!;
        expect((m.c, max(m.w, m.h)), (c, lato));
        expect(min(m.w, m.h) % 96, 0);
      }
      expect(misureFoto(4000, 3000, 200000), isNull);
      expect(misureFoto(900, 1600, 3000)!.w, lessThan(4032));
    });

    test('Reed-Solomon: 64 errori sì, oltre mai byte sbagliati', () {
      final r = Random(7);
      for (final guasti in [0, 1, 17, 63, 64, 65, 70, 90, 128, 255]) {
        for (var giro = 0; giro < 5; giro++) {
          final dati = Uint8List(kFoto);
          casoDa(guasti * 10 + giro)(dati);
          final m = rsCodifica(dati);
          for (final i in (List.generate(255, (i) => i)..shuffle(r)).take(guasti)) {
            m[i] ^= 1 + r.nextInt(255);
          }
          final buoni = rsCorregge(m);
          guasti <= 64 ? expect(buoni, dati) : expect(buoni, isNull);
        }
      }
    });

    test('stessi pixel di foto.js, col caso fermo', () {
      final dir = Directory.systemTemp.createTempSync('vm-foto');
      try {
        final corpo = corpoFinto(240);
        // Un caso che si rifà uguale nelle due lingue: 0, 1, 2... per 37.
        void caso(Uint8List a) {
          for (var i = 0; i < a.length; i++) {
            a[i] = (i * 37 + (i >> 8)) & 255;
          }
        }

        File('${dir.path}/p.js').writeAsStringSync('''
const fs=require("fs"),F=require(process.argv[2]);
const [w,h,c]=process.argv.slice(4).map(Number),f=process.argv[3];
const px=new Uint8ClampedArray(fs.readFileSync(f+".px"));
F.scrivi(px,w,h,c,fs.readFileSync(f+".corpo"),a=>{for(let i=0;i<a.length;i++)a[i]=(i*37+(i>>8))&255;});
fs.writeFileSync(f+".px",px);
''');
        for (final (w, h, c) in [(384, 288, 8), (288, 384, 8), (576, 480, 12), (768, 576, 16)]) {
          final f = '${dir.path}/$w-$h', px = disegna(w, h);
          // Senza Node il file resterebbe com'era, e il confronto fallirebbe.
          File('$f.px').writeAsBytesSync(px);
          File('$f.corpo').writeAsBytesSync(corpo);
          final ProcessResult p;
          try {
            p = Process.runSync('node', [
              '${dir.path}/p.js', '$repo/VaultMind_Windows/app/web/foto.js', f, '$w', '$h', '$c' //
            ]);
          } on ProcessException {
            markTestSkipped('Node non c\'è');
            return;
          }
          expect(p.exitCode, 0, reason: '${p.stderr}');
          scriviNeiColori(px, (w: w, h: h, c: c), corpo, caso);
          final suoi = File('$f.px').readAsBytesSync();
          var diversi = 0;
          for (var i = 0; i < px.length; i++) {
            if (px[i] != suoi[i]) diversi++;
          }
          expect(diversi, 0, reason: '$w x $h: $diversi byte su ${px.length}');
        }
      } finally {
        dir.deleteSync(recursive: true);
      }
    });
  });

  group('il pacchetto', () {
    test('va e torna, con un nonce nuovo ogni volta', () async {
      final a = await imballa(contenuto, chiave, sale, quando: 1700000000123);
      final b = await imballa(contenuto, chiave, sale, quando: 1700000000123);
      expect(a, isNot(b));
      final p = await spacchetta(a, master);
      expect(p.contenuto, contenuto);
      expect(p.chiave, chiave);
      expect(p.sale, sale);
      expect(p.quando, 1700000000123);
    });

    test('master sbagliata e byte ritoccati', () async {
      final d = await imballa(contenuto, chiave, sale);
      await expectLater(spacchetta(d, '${master}x'), throwsA(isA<WrongPassword>()));
      for (final i in [10, 20, 35, d.length - 1]) {
        final b = Uint8List.fromList(d)..[i] ^= 1; // data, sale, nonce, cifrato
        await expectLater(spacchetta(b, master), throwsA(isA<WrongPassword>()),
            reason: 'byte $i');
      }
    });

    test('quello che non è nostro', () async {
      final d = await imballa(contenuto, chiave, sale);
      for (final b in [
        Uint8List(0),
        ascii.encode('VMF1'),
        Uint8List(200),
        d.sublist(0, d.length - 1),
        Uint8List.fromList([...d, 0]),
        Uint8List.fromList(d)..[3] = 0x32,
      ]) {
        await expectLater(spacchetta(b, master), throwsA(isA<VaultCorrupted>()));
      }
    });

    test('una bomba si ferma al tetto', () {
      final stretto = comprimi(Uint8List(5 * 1024 * 1024));
      expect(stretto.length, lessThan(10000));
      expect(decomprimi(stretto, 5 * 1024 * 1024 - 1), isNull);
      expect(decomprimi(stretto, 5 * 1024 * 1024)!.length, 5 * 1024 * 1024);
      expect(decomprimi(Uint8List.fromList([1, 2, 3, 4]), 100), isNull);
    });
  });

  test('dal vault alla foto e ritorno, chiavi sconosciute comprese', () async {
    final v = Vault([
      Credenziale(
          id: 1, title: 'Banca', tags: const [], critical: true,
          fields: const [Campo('password', 'però€🔑')], extra: const {'nuova': 1}),
    ], salt: sale, categorie: const ['Banche'],
        lapidi: const [Lapide('x', rev: 2, mod: 3)],
        extraRadice: const {'sync_pc': {'a': 'b'}, 'del_futuro': [1, 2]});
    final corpo = await imballaVault(await cifraVault(v, chiave), chiave);
    final px = disegna(384, 288);
    scriviNeiColori(px, (w: 384, h: 288, c: 8), corpo, casoDa(2));
    final letto = leggiDaiColori(px, 384, 288, taglie: taglie).corpo!;
    expect(letto, corpo);
    final da = await vaultDaPacchetto(letto, master);
    expect(da.chiave, chiave);
    expect(DateTime.now().difference(da.quando).inMinutes, 0);
    final w = await apriVault(da.cifrato, master);
    for (final x in [da.vault, w]) {
      expect(x.credenziali.single.toJson(), v.credenziali.single.toJson());
      expect(x.categorie, v.categorie);
      expect(x.lapidi.single.uid, 'x');
      expect(x.extraRadice, v.extraRadice);
    }
  });

  test('una foto vera da 12 milioni di pixel: disegnata, scritta e riletta dal file', () async {
    final dir = Directory.systemTemp.createTempSync('vm-foto');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = '${dir.path}/px', corpo = corpoFinto(35000);
    final m = misureFoto(4032, 3024, corpo.length)!;
    expect(m, (w: 4032, h: 3072, c: 8)); // il lato corto è multiplo di 96
    final t = Stopwatch()..start();
    int giro() {
      final x = t.elapsedMilliseconds;
      t.reset();
      return x;
    }

    await disegnaCielo(m, 1, (r) => accoda(f, r));
    final disegno = giro();
    await scriviNelFile(f, m, corpo, grana: true);
    final scritta = giro();
    final r = await leggiDalFile(f, m.w, m.h);
    final letta = giro();
    expect(r.corpo, corpo);
    // Grana e riempimento sono a caso: qualche quadretto vicino al nero può
    // uscire storto. Su 25 foto il peggio è stato 3, e se ne riparano 64.
    expect(r.corretti, lessThan(16));
    // ignore: avoid_print
    print('${m.w}x${m.h}: disegno $disegno ms, scrittura $scritta ms, lettura $letta ms');
  });
}
