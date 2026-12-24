/// «Da una foto»: riapre un backup nascosto in una foto (`foto.dart`).
///
/// La master si chiede **prima** di toccare qualcosa: serve ad aprire il
/// pacchetto, e così non si sostituisce il vault con una foto che poi non si
/// apre. Da lì in poi è l'import di sempre: stessa conferma, stessa copia del
/// vault di adesso messa da parte (`importaVault`).
///
/// Si chiude restituendo la [Sessione] già aperta: la password è appena stata
/// scritta, richiederla nella schermata dopo sarebbe un dispetto.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../archivio.dart';
import '../foto.dart';
import '../foto_io.dart' if (dart.library.js_interop) '../foto_web.dart';
import '../icone.dart';
import '../ponte_file.dart';
import '../sessione.dart';
import '../tema.dart';
import '../vault.dart';
import 'dialoghi.dart';
import 'salva_foto.dart' show RigaAvviso;

class SchermataApriFoto extends StatefulWidget {
  const SchermataApriFoto({super.key});

  @override
  State<SchermataApriFoto> createState() => _SchermataApriFotoState();
}

class _SchermataApriFotoState extends State<SchermataApriFoto> {
  final _password = TextEditingController();
  String? _occupato; // cosa sta facendo
  String? _errore;
  Uint8List? _corpo; // il pacchetto trovato nella foto, ancora cifrato
  VaultDaFoto? _aperto;

  @override
  void dispose() {
    _password.dispose();
    cartellaFoto().ignore();
    super.dispose();
  }

  Future<void> _scegli() async {
    setState(() => _errore = null);
    try {
      final dir = await cartellaFoto();
      final f = await scegliFoto();
      if (f == null || !mounted) return; // annullato: non è un errore
      setState(() => _occupato = 'Cerco il backup nella foto…');
      final pixel = '$dir/pixel';
      final m = await pixelDellaFoto(f.percorso, pixel);
      final letto = await leggiDalFile(pixel, m.w, m.h);
      await buttaFile(pixel);
      if (!mounted) return;
      setState(() {
        _corpo = letto.corpo;
        if (letto.corpo == null) {
          _errore = letto.rovinata
              ? 'In questa foto c\'è un backup, ma è rovinato: ne mancano dei '
                  'pezzi. Succede quando la foto viene modificata o '
                  'ricompressa. Se ne hai un\'altra copia, prova quella.'
              : 'In questa foto non trovo nessun backup. Se è quella giusta, '
                  'è una copia rimpicciolita: succede mandandola su WhatsApp '
                  'come foto. Serve il file originale, mandato come documento.';
        }
      });
    } on ErroreFoto catch (e) {
      if (mounted) setState(() => _errore = '$e');
    } catch (_) {
      if (mounted) {
        setState(() => _errore = 'Non sono riuscito a leggere la foto. '
            'Controlla lo spazio libero sul telefono, e riprova.');
      }
    } finally {
      if (mounted) setState(() => _occupato = null);
    }
  }

  Future<void> _apri() async {
    if (_password.text.isEmpty) return;
    setState(() {
      _occupato = 'Apro il backup…';
      _errore = null;
    });
    try {
      final v = await vaultDaPacchetto(_corpo!, _password.text);
      if (!mounted) return;
      _password.clear();
      setState(() => _aperto = v);
    } on WrongPassword {
      _dillo('Questa master password non apre la foto. Serve quella che usavi '
          'quando l\'hai creata.');
    } on VaultCorrupted catch (e) {
      _dillo('${e.message} La password è giusta: prova con un\'altra copia.');
    } catch (_) {
      _dillo('Non è stato possibile aprire il backup.');
    } finally {
      if (mounted) setState(() => _occupato = null);
    }
  }

  Future<void> _usa() async {
    final v = _aperto!;
    try {
      if (await esisteVault()) {
        final modificato = await modificatoInLocale();
        if (!mounted) return;
        if (await confermaSovrascrittura(context, modificato: modificato) != true) {
          return;
        }
        if (!mounted) return;
      }
      setState(() => _occupato = 'Lo metto al suo posto…');
      await importaVault(v.cifrato);
      // La chiave dell'impronta era del vault di prima.
      await improntaDisattiva();
      if (mounted) Navigator.of(context).pop(Sessione(v.vault, v.chiave));
    } catch (_) {
      _dillo('Non sono riuscito a salvarlo: sul telefono è rimasto quello che '
          'c\'era. Controlla lo spazio libero, e riprova.');
      if (mounted) setState(() => _occupato = null);
    }
  }

  void _dillo(String testo) {
    if (mounted) setState(() => _errore = testo);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Da una foto')),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
            children: [
              ...(_aperto != null
                  ? _riepilogo(context, _aperto!)
                  : _corpo != null
                      ? _master(context)
                      : _inizio(context)),
              if (_errore != null) RigaAvviso(_errore!, errore: true),
            ],
          ),
        ),
      );

  Text _testo(String t) =>
      Text(t, style: TextStyle(fontSize: 14, color: context.cTesto, height: 1.5));

  Widget _pulsante(String testo, VoidCallback fai) => FilledButton(
        onPressed: _occupato != null ? null : fai,
        style: FilledButton.styleFrom(
          backgroundColor: context.cAccento,
          foregroundColor: context.cSuAccento,
          padding: const EdgeInsets.symmetric(vertical: 15),
        ),
        child: _occupato == null
            ? Text(testo, style: const TextStyle(fontWeight: FontWeight.w600))
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: context.cAccento)),
                  const SizedBox(width: 12),
                  Flexible(child: Text(_occupato!)),
                ],
              ),
      );

  List<Widget> _inizio(BuildContext context) => [
        _testo('Scegli la foto in cui avevi salvato il vault. Deve essere il '
            'file originale, non una copia rimpicciolita.'),
        const SizedBox(height: 22),
        _pulsante('Scegli la foto', _scegli),
      ];

  List<Widget> _master(BuildContext context) => [
        const RigaAvviso('Trovato: in questa foto c\'è un backup.',
            icona: Icone.spunta),
        const SizedBox(height: 14),
        _testo('Si apre con la master password che usavi quando hai fatto la foto.'),
        const SizedBox(height: 18),
        TextField(
          controller: _password,
          obscureText: true,
          autofocus: true,
          autofillHints: null, // o Google si offre di salvarla
          enabled: _occupato == null,
          onSubmitted: (_) => _apri(),
          decoration: InputDecoration(
            labelText: 'Master password',
            prefixIcon: IconaVM(Icone.lucchetto, color: context.cTenue),
          ),
        ),
        const SizedBox(height: 16),
        _pulsante('Apri', _apri),
        _altra(context),
      ];

  List<Widget> _riepilogo(BuildContext context, VaultDaFoto v) {
    String due(int n) => n.toString().padLeft(2, '0');
    final q = v.quando, n = v.vault.credenziali.length;
    return [
      Text(n == 1 ? '1 voce' : '$n voci',
          style: TextStyle(
              fontFamily: 'Space Grotesk',
              fontSize: 26,
              fontWeight: FontWeight.w600,
              color: context.cTesto)),
      const SizedBox(height: 6),
      _testo('Foto fatta il ${due(q.day)}/${due(q.month)}/${q.year} alle '
          '${due(q.hour)}:${due(q.minute)}. Quello che hai aggiunto o cambiato '
          'dopo non c\'è. Se il telefono è collegato a un PC, le modifiche più '
          'recenti tornano da lì.'),
      const SizedBox(height: 22),
      _pulsante('Usa questo vault', _usa),
      _altra(context),
    ];
  }

  Widget _altra(BuildContext context) => TextButton(
        onPressed: _occupato != null
            ? null
            : () => setState(() {
                  _corpo = null;
                  _aperto = null;
                  _errore = null;
                  _password.clear();
                }),
        child: Text('Scegli un\'altra foto', style: TextStyle(color: context.cTenue)),
      );
}
