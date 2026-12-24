/// Il database si accorge delle voci nuove.
///
/// Prima la schermata si costruiva l'indice da sola e si iscriveva alla
/// sessione per rifarlo a ogni notifica. Ora l'indice arriva dalla casa, che ne
/// tiene **uno solo** per chat e database e lo rifà solo quando le voci cambiano
/// davvero: su 800 voci le due costruzioni a ogni salvataggio erano l'attesa a
/// schermo fermo che si vedeva sull'iPhone.
///
/// Spostando quella responsabilità si sposta anche il rischio: se l'arrivo di
/// un indice diverso non facesse ripartire la ricerca, una voce appena salvata
/// non si troverebbe più. È esattamente quello che questo test tiene fermo, ed
/// è l'unico pezzo del giro che la suite non copriva.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultmind/ricerca.dart';
import 'package:vaultmind/schermate/database.dart';
import 'package:vaultmind/schermate/scheda_voce.dart';
import 'package:vaultmind/sessione.dart';
import 'package:vaultmind/tema.dart';
import 'package:vaultmind/vault.dart';

void main() {
  final chiave = Uint8List.fromList(List<int>.generate(32, (i) => i * 7 % 251));
  final salt = Uint8List.fromList(List<int>.filled(16, 3));

  Credenziale voce(int id, String titolo) => Credenziale(
        id: id,
        title: titolo,
        tags: const [],
        critical: false,
        fields: const [Campo('utente', 'mario')],
      );

  /// La schermata come la costruisce la casa: l'indice viene da fuori.
  Widget schermata(Sessione s) => MaterialApp(
        theme: temaDati(TemaId.prisma),
        home: SezioneDatabase(
            sessione: s, indice: IndiceRicerca(s.vault.credenziali)),
      );

  testWidgets('una voce aggiunta compare senza rifare la schermata',
      (tester) async {
    final sessione = Sessione(Vault([voce(1, 'Amazon')], salt: salt), chiave);

    await tester.pumpWidget(schermata(sessione));
    expect(find.text('Amazon'), findsOneWidget);
    expect(find.text('Banca Intesa'), findsNothing);

    // Quello che fa un salvataggio: la sessione cambia valore, e la casa
    // ridisegna passando un indice nuovo.
    sessione.value = sessione.vault
        .con(credenziali: [voce(2, 'Banca Intesa'), voce(1, 'Amazon')]);
    await tester.pumpWidget(schermata(sessione));
    await tester.pump();

    expect(find.text('Banca Intesa'), findsOneWidget,
        reason: 'la voce appena salvata deve comparire nell\'elenco');
    expect(find.text('Amazon'), findsOneWidget);
  });

  testWidgets('con una ricerca in corso la voce nuova si trova', (tester) async {
    final sessione = Sessione(Vault([voce(1, 'Amazon')], salt: salt), chiave);

    await tester.pumpWidget(schermata(sessione));
    await tester.enterText(find.byType(TextField), 'banca');
    // La ricerca aspetta che si smetta di scrivere.
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Banca Intesa'), findsNothing);

    sessione.value = sessione.vault
        .con(credenziali: [voce(2, 'Banca Intesa'), voce(1, 'Amazon')]);
    await tester.pumpWidget(schermata(sessione));
    await tester.pump();

    expect(find.text('Banca Intesa'), findsOneWidget,
        reason: 'la ricerca deve ripartire sul nuovo indice, non su quello vecchio');
  });

  testWidgets('se le voci non cambiano la ricerca non riparte da capo',
      (tester) async {
    final sessione = Sessione(Vault([voce(1, 'Amazon')], salt: salt), chiave);
    final indice = IndiceRicerca(sessione.vault.credenziali);

    Widget conStessoIndice() => MaterialApp(
          theme: temaDati(TemaId.prisma),
          home: SezioneDatabase(sessione: sessione, indice: indice),
        );

    await tester.pumpWidget(conStessoIndice());
    await tester.pumpWidget(conStessoIndice());
    await tester.pump();

    // Lo stesso indice due volte non deve rompere niente: è il caso normale
    // quando a cambiare è solo una categoria e la lista delle voci resta quella.
    expect(find.text('Amazon'), findsOneWidget);
  });

  // ------------------------------------------------------- le lettere A-Z

  /// Righe di quattro altezze diverse: con e senza utente, col 2FA (che col
  /// testo ingrandito è la più alta), e un titolo che prende un altro font.
  List<Credenziale> tante() => [
        for (var i = 0; i < 240; i++)
          Credenziale(
            id: i + 1,
            title: '${String.fromCharCode(65 + i % 24)}${i.isEven ? 'è' : 'o'} '
                'voce $i${i % 7 == 0 ? ' \u{1F511}\u4E2D' : ''}',
            tags: const [],
            critical: i % 5 == 0,
            fields: [
              if (i % 3 != 0) const Campo('utente', 'mario'),
              if (i % 4 == 0) const Campo('2FA', 'JBSWY3DPEHPK3PXP'),
            ],
          ),
      ];

  for (final scala in [1.0, 1.3, 2.0]) {
    testWidgets('l\'altezza prevista di una riga è quella vera (testo x$scala)',
        (tester) async {
      final sessione = Sessione(Vault(tante(), salt: salt), chiave);
      late MisureRiga misure;
      await tester.pumpWidget(MaterialApp(
        theme: temaDati(TemaId.prisma),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scala)),
          child: Scaffold(
            body: Builder(builder: (context) {
              misure = MisureRiga.di(context);
              return SingleChildScrollView(
                child: Column(children: [
                  for (final c in tante().take(30))
                    RigaVoce(credenziale: c, sessione: sessione),
                ]),
              );
            }),
          ),
        ),
      ));
      for (final r in tester.widgetList<RigaVoce>(find.byType(RigaVoce))) {
        final vera = tester.getSize(find.byWidget(r)).height;
        final prevista = misure.di(r.credenziale);
        expect(prevista, inInclusiveRange(vera, vera + 1),
            reason: r.credenziale.title);
      }
    });

    testWidgets('toccando una lettera l\'elenco ci arriva esatto (testo x$scala)',
        (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scala;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final sessione = Sessione(Vault(tante(), salt: salt), chiave);
      await tester.pumpWidget(schermata(sessione));

      final lettere = tester.widget<LettereLaterali>(find.byType(LettereLaterali));
      expect(lettere.lettere, [for (var i = 0; i < 24; i++) String.fromCharCode(65 + i)]);

      final colonna = tester.getRect(find.descendant(
          of: find.byType(LettereLaterali), matching: find.byType(GestureDetector)));
      final elenco = tester.getRect(find.byType(ListView).last);
      for (final l in [12, 5, 20, 1]) {
        await tester.tapAt(Offset(
            colonna.center.dx, colonna.top + colonna.height * (l + .5) / 24));
        await tester.pump();
        final iniziale = String.fromCharCode(65 + l);
        // La prima riga in vista è la prima di quella lettera, a filo.
        final righe = tester
            .widgetList<RigaVoce>(find.byType(RigaVoce))
            .where((r) => r.credenziale.title.startsWith(iniziale));
        final cima = righe
            .map((r) => tester.getTopLeft(find.byWidget(r)).dy)
            .reduce((a, b) => a < b ? a : b);
        expect(cima, moreOrLessEquals(elenco.top, epsilon: .5), reason: iniziale);
        // E la lettera si vede in grande, poi se ne va.
        expect(
            tester.widgetList<Text>(find.text(iniziale)).any((t) => t.style?.fontSize == 30),
            isTrue);
        await tester.pump(const Duration(seconds: 1));
        expect(
            tester.widgetList<Text>(find.text(iniziale)).any((t) => t.style?.fontSize == 30),
            isFalse);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('le lettere non coprono le righe né il «+»', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    final sessione = Sessione(Vault(tante(), salt: salt), chiave);
    await tester.pumpWidget(schermata(sessione));
    final colonna = tester.getRect(find.descendant(
        of: find.byType(LettereLaterali), matching: find.byType(GestureDetector)));
    expect(colonna.overlaps(tester.getRect(find.byType(FloatingActionButton))), isFalse);
    expect(colonna.overlaps(tester.getRect(find.byType(RigaVoce).first)), isFalse);
    // Trascinando si passa su più lettere e ci si ferma sull'ultima.
    final g = await tester.startGesture(colonna.topCenter + const Offset(0, 2));
    await g.moveTo(colonna.center);
    await tester.pump();
    await g.moveTo(colonna.bottomCenter - const Offset(0, 1));
    await tester.pump();
    await g.up();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('X'), findsWidgets);
  });

  testWidgets('niente lettere con poche voci, con più gruppi o cercando',
      (tester) async {
    final poche = Sessione(Vault(tante().take(20).toList(), salt: salt), chiave);
    await tester.pumpWidget(schermata(poche));
    expect(find.byType(LettereLaterali), findsNothing);

    final voci = [
      for (final (i, c) in tante().indexed)
        c.conCategoria(i.isEven ? 'Casa' : 'Lavoro')
    ];
    final gruppi = Sessione(
        Vault(voci, salt: salt, categorie: const ['Casa', 'Lavoro']), chiave);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(schermata(gruppi));
    expect(find.byType(LettereLaterali), findsNothing);
    // Filtrata una categoria l'ordine è uno solo, e tornano.
    await tester.tap(find.text('Casa').first);
    await tester.pump();
    expect(find.byType(LettereLaterali), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'voce');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(LettereLaterali), findsNothing);
  });
}
