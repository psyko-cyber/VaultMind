/// I colori delle categorie e le icone dei servizi, uguali a quelli del PC.
///
/// Le coppie stanno in `tests/vettore/tinte.json` e il PC le tiene nel suo
/// CSS: copiate in due posti, alla prima correzione una resta indietro e la
/// stessa categoria ha due colori diversi sui due schermi.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultmind/icone.dart';
import 'package:vaultmind/schermate/scheda_voce.dart';
import 'package:vaultmind/servizi_elenco.dart';
import 'package:vaultmind/tema.dart';
import 'package:vaultmind/vault.dart';

double _contrasto(Color a, Color b) {
  final x = a.computeLuminance() + .05, y = b.computeLuminance() + .05;
  return max(x, y) / min(x, y);
}

Credenziale _voce(String titolo, {String categoria = ''}) => Credenziale(
    id: 1,
    title: titolo,
    tags: const [],
    critical: false,
    fields: const [],
    categoria: categoria);

void main() {
  final attese = jsonDecode(File('../tests/vettore/tinte.json').readAsStringSync())
      as Map<String, dynamic>;

  test('le tinte dei temi sono quelle del vettore', () {
    expect(attese.keys.toSet(), {for (final t in TemaId.values) t.name});
    for (final tema in TemaId.values) {
      final k = temaDati(tema).extension<Cristallo>()!;
      String esa(Color c) =>
          (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
      expect([for (final (a, b) in k.tinte) [esa(a), esa(b)]], attese[tema.name],
          reason: tema.name);
      for (final (a, b) in k.tinte) {
        expect(_contrasto(a, k.suNeon), greaterThanOrEqualTo(4.5), reason: '$tema $a');
        expect(_contrasto(b, k.suNeon), greaterThanOrEqualTo(4.5), reason: '$tema $b');
      }
    }
  });

  test('l\'indice è la posizione nell\'elenco, o la somma se non c\'è', () {
    final elenco = ['Casa', 'Lavoro', for (var i = 2; i < 10; i++) 'C$i'];
    expect(tintaCategoria('Casa', elenco), 0);
    expect(tintaCategoria('Lavoro', elenco), 1);
    expect(tintaCategoria('C9', elenco), 1); // la decima: si ricomincia
    expect(tintaCategoria('', elenco), 0);
    // «ab»: 97 * 31 + 98 = 3105, modulo 8 = 1.
    expect(tintaCategoria('ab', elenco), 1);
  });

  testWidgets('cambiate le categorie, il monogramma cambia colore', (tester) async {
    addTearDown(() => categorieVault.value = const []);
    categorieVault.value = const ['Casa', 'Lavoro'];
    await tester.pumpWidget(MaterialApp(
        theme: temaDati(TemaId.prisma),
        home: Center(child: Monogramma.voce(_voce('Qualcosa', categoria: 'Lavoro')))));
    Color primo() {
      final d = tester
          .widget<Container>(find.descendant(
              of: find.byType(Monogramma), matching: find.byType(Container)))
          .decoration as BoxDecoration;
      return (d.gradient as LinearGradient).colors.first;
    }

    final tinte = temaDati(TemaId.prisma).extension<Cristallo>()!.tinte;
    expect(primo(), tinte[1].$1);
    categorieVault.value = const ['Lavoro', 'Casa'];
    await tester.pump();
    expect(primo(), tinte[0].$1);
  });

  testWidgets('ogni servizio si disegna, e la sigla sta nella tessera',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: temaDati(TemaId.prisma),
      home: MediaQuery(
        // Col testo di sistema al doppio le lettere non devono crescere.
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: SingleChildScrollView(
          child: Wrap(children: [
            for (final s in elencoServizi.values) Monogramma.voce(_voce(s.nome)),
          ]),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.byType(Monogramma), findsNWidgets(elencoServizi.length));
    for (final t in find
        .descendant(of: find.byType(Monogramma), matching: find.byType(Text))
        .evaluate()) {
      expect(t.size!.width, lessThanOrEqualTo(40));
      expect(t.size!.height, lessThanOrEqualTo(20));
    }
  });

  testWidgets('l\'icona nei campi resta della sua misura', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: temaDati(TemaId.prisma),
      home: const Scaffold(
        body: TextField(decoration: InputDecoration(prefixIcon: IconaVM(Icone.cerca))),
      ),
    ));
    final disegno = find.descendant(
        of: find.byType(IconaVM), matching: find.byType(CustomPaint));
    expect(tester.getSize(disegno), const Size(24, 24));
  });

  group('l\'a capo delle email', () {
    // Come se in una riga ci stessero dieci caratteri.
    String a10(String t) => aCapoSensato(t, (r) => r.length <= 10);

    test('dopo la chiocciola, poi dopo punti e trattini', () {
      expect(a10('mario@example.com'), 'mario@\nexample.\ncom');
      expect(a10('a-b@c.it'), 'a-b@c.it');
      expect(a10('un.nome@ab.it'), 'un.nome@\nab.it');
      expect(a10('http://ab.example/log'), 'http://ab.\nexample/\nlog');
      expect(a10('http://abcd.ex/log'), 'http://abcd.\nex/log');
      expect(a10('https://www.sito.it/login'), 'https://www.\nsito.it/\nlogin');
    });

    test('il testo non cambia, a parte gli a capo', () {
      for (final t in [
        'nome.cognome.molto.lungo@sottodominio.azienda-con-nome-lungo.example',
        'vedi https://esempio.it/una/pagina?con=dati&altri=ancora per i dettagli',
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        'due  spazi\ne un a capo',
        '',
      ]) {
        if (!t.contains('\n')) expect(a10(t).replaceAll('\n', ''), t);
      }
      expect(a10('due  spazi\ne un a capo'), 'due  spazi\ne un a capo');
    });
  });
}
