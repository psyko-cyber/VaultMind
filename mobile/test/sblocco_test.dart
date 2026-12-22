/// Un backup arrivato da un'altra app mentre c'è l'impronta attiva.
///
/// L'impronta parte da sola, e un dito appoggiato per abitudine faceva sparire
/// la domanda «Sostituire il vault?» aprendo il vault vecchio: il file era già
/// consumato e nessuno lo diceva. Trovato rileggendo la 7.5 prima di uscire.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultmind/archivio.dart';
import 'package:vaultmind/schermate/sblocco.dart';
import 'package:vaultmind/tema.dart';

String _finto(int n) => jsonEncode({
      'kdf': {'salt': base64.encode(List.filled(16, n))},
      'nonce': base64.encode(List.filled(12, n)),
      'ciphertext': base64.encode(List.filled(40, n)),
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  String? inAttesa;
  var impronte = 0;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('vaultmind-sblocco');
    impronte = 0;
    final canali = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    canali.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    canali.setMockMethodCallHandler(const MethodChannel('vaultmind/file'), (c) async {
      switch (c.method) {
        case 'inAttesa':
          final f = inAttesa;
          inAttesa = null;
          return f;
        case 'bioAttiva':
          return true;
        case 'bioSblocca':
          impronte++;
          return null; // annullata: qui conta solo QUANDO la si chiede
      }
      return null;
    });
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// I file veri vogliono tempo vero, che nei widget test non passa da solo.
  Future<void> aspetta(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> apri(WidgetTester t) async {
    await t.runAsync(() => creaVault(_finto(1)));
    await t.pumpWidget(MaterialApp(
        theme: temaDati(TemaId.prisma),
        home: const SchermataSblocco(vaultPresente: true)));
    await aspetta(t);
  }

  testWidgets('senza file l\'impronta parte da sola', (t) async {
    await apri(t);
    expect(impronte, 1);
  });

  testWidgets('con un file in arrivo prima si risponde, poi l\'impronta', (t) async {
    inAttesa = _finto(2);
    await apri(t);
    expect(find.text('Sostituire il vault di questo telefono?'), findsOneWidget);
    expect(impronte, 0);

    await t.tap(find.text('Annulla'));
    await aspetta(t);
    expect(impronte, 1);
    expect(await t.runAsync(leggiVault), _finto(1), reason: 'annullare non tocca niente');
  });
}
