/// Il giro intero delle due schermate, dal vault alla foto e ritorno, con un
/// Android finto che i pixel li copia e basta: il codec è quello vero, alla
/// misura vera. Il JPG di Android si prova solo sul telefono.
@Timeout(Duration(minutes: 4))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultmind/archivio.dart';
import 'package:vaultmind/schermate/apri_foto.dart';
import 'package:vaultmind/schermate/salva_foto.dart';
import 'package:vaultmind/sessione.dart';
import 'package:vaultmind/tema.dart';
import 'package:vaultmind/vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const master = 'vettore-di-prova-2026';
  final salt = Uint8List.fromList(List.filled(16, 9));
  late Directory dir;
  late Uint8List chiave;
  late List<int> misure;
  String? daScegliere;
  var rovina = false; // il JPG esce diverso da quello che doveva
  var giri = 0;

  setUpAll(() async => chiave = await derivaChiave(master, salt));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('vm-foto');
    rovina = false;
    daScegliere = null;
    final canali = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    canali.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    canali.setMockMethodCallHandler(const MethodChannel('vaultmind/file'), (c) async {
      final a = c.arguments is Map ? c.arguments as Map : const {};
      switch (c.method) {
        case 'fotoCartella':
          return (Directory('${dir.path}/lavoro${giri++}')..createSync()).path;
        case 'fotoScegli':
          return daScegliere == null ? null : {'percorso': daScegliere, 'misure': misure};
        case 'fotoPixel':
          File(a['da'] as String).copySync(a['a'] as String);
          return misure;
        case 'fotoJpeg':
          misure = [a['w'] as int, a['h'] as int];
          final px = File(a['da'] as String).readAsBytesSync();
          if (rovina) px.fillRange(0, px.length, 90);
          File(a['a'] as String).writeAsBytesSync(px);
          return null;
        case 'fotoSalva':
          File(a['percorso'] as String).copySync('${dir.path}/salvata.jpg');
          return 'controllata';
      }
      return null;
    });
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> finche(WidgetTester t, Finder f) async {
    for (var i = 0; i < 600 && f.evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(f, findsWidgets);
  }

  Sessione sessione() => Sessione(
      Vault([
        for (var i = 1; i < 4; i++)
          Credenziale(id: i, title: 'Voce $i', tags: const [], critical: false,
              fields: const [Campo('password', 'però€')])
      ], salt: salt, extraRadice: const {'del_futuro': 1}),
      chiave);

  Widget app(Widget casa) => MaterialApp(theme: temaDati(TemaId.prisma), home: casa);

  testWidgets('si crea, si salva e si riapre', (t) async {
    await t.pumpWidget(app(SchermataSalvaFoto(sessione: sessione())));
    await t.tap(find.text('Creane una tu'));
    await t.pump();
    expect(find.text('Salva la foto'), findsNothing);
    await finche(t, find.text('Salva la foto'));
    expect(find.textContaining('tutte le 3 voci'), findsOneWidget);
    await t.ensureVisible(find.text('Salva la foto'));
    await t.tap(find.text('Salva la foto'));
    await finche(t, find.textContaining('Salvata. L\'ho riletta'));

    Object? tornata;
    daScegliere = '${dir.path}/salvata.jpg';
    await t.pumpWidget(app(Builder(
        builder: (c) => TextButton(
            onPressed: () async => tornata = await Navigator.of(c).push(
                MaterialPageRoute<Object>(builder: (_) => const SchermataApriFoto())),
            child: const Text('via')))));
    await t.tap(find.text('via'));
    await t.pumpAndSettle();
    await t.tap(find.text('Scegli la foto'));
    await finche(t, find.byType(TextField));

    await t.enterText(find.byType(TextField), 'un-altra-master');
    await t.tap(find.text('Apri'));
    await finche(t, find.textContaining('non apre la foto'));
    await t.enterText(find.byType(TextField), master);
    await t.tap(find.text('Apri'));
    await finche(t, find.text('3 voci'));
    expect(await t.runAsync(esisteVault), isFalse, reason: 'finora si è solo guardato');
    await t.tap(find.text('Usa questo vault'));
    for (var i = 0; i < 100 && tornata == null; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect((tornata as Sessione).vault.credenziali.length, 3);
    await t.runAsync(() async {
      final v = await apriVaultConChiave(await leggiVault(), chiave);
      expect(v.credenziali.map((c) => c.title), ['Voce 1', 'Voce 2', 'Voce 3']);
      expect(v.extraRadice, {'del_futuro': 1});
    });
  });

  testWidgets('se riletta non torna, non dice che è pronta', (t) async {
    rovina = true;
    await t.pumpWidget(app(SchermataSalvaFoto(sessione: sessione())));
    await t.tap(find.text('Creane una tu'));
    await finche(t, find.textContaining('il backup non tornava'));
    expect(find.text('Salva la foto'), findsNothing);
  });

  testWidgets('una foto qualunque: lo dice, e non chiede la master', (t) async {
    misure = [1200, 900];
    daScegliere = '${dir.path}/gatto';
    File(daScegliere!).writeAsBytesSync(Uint8List(1200 * 900 * 4)..fillRange(0, 9000, 200));
    await t.pumpWidget(app(const SchermataApriFoto()));
    await t.tap(find.text('Scegli la foto'));
    await finche(t, find.textContaining('non trovo nessun backup'));
    expect(find.byType(TextField), findsNothing);
  });
}
