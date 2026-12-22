/// Il file del vault sul telefono: cosa si accetta e cosa si mette da parte
/// prima di sostituirlo.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultmind/archivio.dart';

String _finto(int n) => jsonEncode({
      'kdf': {'salt': base64.encode(List.filled(16, n))},
      'nonce': base64.encode(List.filled(12, n)),
      'ciphertext': base64.encode(List.filled(40, n)),
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('vaultmind-archivio');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('un file che somiglia a un vault non è un vault', () {
    expect(sembraUnVault(_finto(1)), isTrue);
    for (final no in [
      '',
      '[]',
      '{"kdf":{"salt":1},"nonce":1,"ciphertext":1}',
      '{"kdf":{"salt":""},"nonce":"","ciphertext":""}',
      _finto(1).replaceFirst(base64.encode(List.filled(12, 1)), 'AAAA'),
    ]) {
      expect(sembraUnVault(no), isFalse, reason: no);
    }
  });

  test('tre import di fila: il vault buono si ritrova', () async {
    await creaVault(_finto(1));
    for (final n in [2, 3, 4]) {
      await importaVault(_finto(n));
    }
    final copie = await copiePrecedenti();
    expect(copie.length, 3);
    expect(await leggiVault(), _finto(4));
    await ripristinaCopia(copie.last); // la più vecchia
    expect(await leggiVault(), _finto(1));
    expect((await copiePrecedenti()).length, 4); // anche il 4 è da parte
  });

  test('lo stesso backup due volte non riempie il telefono di copie', () async {
    await creaVault(_finto(1));
    await importaVault(_finto(1));
    expect(await copiePrecedenti(), isEmpty);
  });

  test('si leggono anche le copie col nome di prima, senza secondi', () async {
    File('${dir.path}/vault-precedente-20261110-1830.json').writeAsStringSync(_finto(1));
    expect((await copiePrecedenti()).single.quando, DateTime(2026, 11, 10, 18, 30));
  });

  test('prima di un sync si mette da parte il vault, una volta all\'ora', () async {
    await creaVault(_finto(1));
    final alba = DateTime(2026, 12, 22, 8);
    await copiaPrimaDelSync(adesso: alba);
    await copiaPrimaDelSync(adesso: alba.add(const Duration(minutes: 59)));
    expect((await copiePrecedenti()).length, 1);
    for (var h = 1; h <= 7; h++) {
      await copiaPrimaDelSync(adesso: alba.add(Duration(hours: h)));
    }
    final copie = await copiePrecedenti();
    expect(copie.length, 5); // le più vecchie se ne vanno
    expect(copie.first.quando, DateTime(2026, 12, 22, 15));
    expect(copie.first.motivo, 'prima di un sync');
  });

  test('eliminare toglie il vault e le copie', () async {
    await creaVault(_finto(1));
    await importaVault(_finto(2));
    await copiaPrimaDelSync();
    await eliminaVault();
    expect(await esisteVault(), isFalse);
    expect(await copiePrecedenti(), isEmpty);
  });
}
