/// Le modifiche che arrivano insieme, e i secret 2FA in blocco: due modi in
/// cui fino alla 7.4 si perdevano dati senza nessun errore (pentest del
/// 22/12/2026).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultmind/sessione.dart';
import 'package:vaultmind/totp.dart';
import 'package:vaultmind/vault.dart';

final _chiave = Uint8List.fromList(List.filled(32, 7));
final _salt = Uint8List.fromList(List.filled(16, 3));

Credenziale _voce(int id, String titolo, [List<Campo> campi = const []]) =>
    Credenziale(id: id, title: titolo, tags: const [], critical: false,
        fields: campi, uid: 'uid-$titolo');

void main() {
  Sessione sessione(List<Credenziale> voci, {Future<void> Function(String)? scrivi}) =>
      Sessione(Vault(voci, salt: _salt), _chiave, scrivi: scrivi ?? (_) async {});

  test('due salvataggi insieme restano tutti e due', () async {
    final s = sessione([_voce(1, 'Prima')],
        scrivi: (_) => Future.delayed(const Duration(milliseconds: 20)));
    await Future.wait([
      for (var i = 0; i < 5; i++) s.aggiungiVoce(titolo: 'Voce $i', campi: const []),
    ]);
    expect(s.vault.credenziali.length, 6);
    expect(s.vault.credenziali.map((c) => c.id).toSet().length, 6);
  });

  test('un salvataggio fallito non ferma i successivi', () async {
    var giro = 0;
    final s = sessione([], scrivi: (_) async {
      if (giro++ == 0) throw const FileSystemException('disco pieno');
    });
    final a = s.aggiungiVoce(titolo: 'A', campi: const []);
    final b = s.aggiungiVoce(titolo: 'B', campi: const []);
    await expectLater(a, throwsA(isA<FileSystemException>()));
    await b;
    expect(s.vault.credenziali.single.title, 'B');
  });

  test('il sync non passa sopra a quello che si sta salvando', () async {
    final s = sessione([_voce(1, 'Prima')],
        scrivi: (_) => Future.delayed(const Duration(milliseconds: 20)));
    final mandato = s.vault;
    final mia = s.aggiungiVoce(titolo: 'Appena scritta', campi: const []);
    final presa =
        await s.applicaFusione([_voce(1, 'Dal PC')], const [], const [], attesa: mandato);
    await mia;
    expect(presa, isFalse);
    expect(s.vault.credenziali.first.title, 'Appena scritta');
    expect(await s.applicaFusione([_voce(1, 'Dal PC')], const [], const [], attesa: s.vault),
        isTrue);
  });

  test('chiusa non scrive più, ma finisce quello che era in fila', () async {
    var scritture = 0;
    final s = sessione([], scrivi: (_) async => scritture++);
    final prima = s.aggiungiVoce(titolo: 'A', campi: const []);
    await s.chiudi();
    await prima;
    expect(scritture, 1);
    await expectLater(s.aggiungiVoce(titolo: 'B', campi: const []),
        throwsA(isA<ModificaRifiutata>()));
    await expectLater(s.applicaFusione(const [], const [], const []),
        throwsA(isA<ModificaRifiutata>()));
    expect(scritture, 1);
  });

  test('una scheda rimasta aperta durante il sync salva nella voce giusta', () async {
    final s = sessione([_voce(1, 'Mia', [const Campo('Password', 'x')])]);
    // Il primo sync dà al telefono gli id del PC: l'1 adesso è un'altra.
    await s.applicaFusione([_voce(1, 'Banca'), _voce(2, 'Mia')], const [], const []);
    await s.modificaVoce(1, uid: 'uid-Mia', titolo: 'Mia', campi: const [Campo('Password', 'y')],
        tags: const [], critica: false, categoria: '');
    expect(s.vault.credenziali.firstWhere((c) => c.id == 1).title, 'Banca');
    expect(s.vault.credenziali.firstWhere((c) => c.id == 2).fields.single.value, 'y');
    await s.eliminaVoce(1, uid: 'uid-Mia');
    expect(s.vault.credenziali.single.title, 'Banca');
  });

  group('2FA', () {
    final casi = (jsonDecode(File('../tests/vettore/otp_abbina.json').readAsStringSync())
            as List)
        .cast<Map<String, dynamic>>();
    for (final c in casi) {
      test('abbina: ${c['nome']}', () {
        final voci = [
          for (final (i, v) in (c['voci'] as List).indexed)
            _voce(i, v['title'] as String,
                [for (final f in v['fields'] as List) Campo.fromJson(f as Map<String, dynamic>)])
        ];
        final r = vocePerOtp(voci, c['issuer'] as String, c['conto'] as String);
        expect(r == null ? null : voci.indexOf(r), c['atteso']);
      });
    }

    test('in blocco non si perde nessun secret', () async {
      var scritture = 0;
      final s = sessione([
        _voce(1, 'Google (mario@gmail.com)', [const Campo('OTP (2FA)', 'AAAABBBBCCCCDDDD')]),
        _voce(2, 'GitHub', [const Campo('Email', 'mario@x.it'), const Campo('Secret key', 'zz')]),
      ], scrivi: (_) async => scritture++);
      const conti = [
        DatiOtp(secret: 'JBSWY3DPEHPK3PXP', issuer: 'Google', nome: 'uno@gmail.com'),
        DatiOtp(secret: 'JBSWY3DPEHPK3PXQ', issuer: 'Google', nome: 'due@gmail.com'),
        DatiOtp(secret: 'JBSWY3DPEHPK3PXR', issuer: 'Google', nome: 'due@gmail.com', cifre: 8),
        DatiOtp(secret: 'AAAABBBBCCCCDDDD', issuer: 'Google', nome: 'mario@gmail.com'),
      ];
      final r = await s.aggiungiOtp(conti);
      expect((r.accorpati, r.creati, r.gia, r.saltati), (0, 2, 1, 1));
      expect(scritture, 1);
      final valori = [for (final v in s.vault.credenziali) for (final f in v.fields) f.value];
      expect(valori, containsAll(['AAAABBBBCCCCDDDD', 'JBSWY3DPEHPK3PXP', 'JBSWY3DPEHPK3PXQ', 'zz']));
      expect((await s.aggiungiOtp(conti)).gia, 3); // riletto: niente doppioni
      expect(s.vault.credenziali.length, 4);
    });
  });
}
