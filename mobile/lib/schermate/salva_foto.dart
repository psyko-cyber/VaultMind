/// «Salva in una foto»: il vault cifrato dentro una foto della galleria, o
/// dentro un'immagine disegnata al momento. Il come sta in `foto.dart`.
///
/// **Non si dice «pronta» prima di averla riletta**: il JPG appena scritto si
/// riapre da capo e i byte trovati si confrontano con quelli che ci dovevano
/// stare. Un backup che si scopre rotto il giorno che serve non è un backup.
library;

import 'dart:math';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../foto.dart';
import '../foto_cielo.dart';
import '../foto_io.dart' if (dart.library.js_interop) '../foto_web.dart';
import '../icone.dart';
import '../ponte_file.dart';
import '../sessione.dart';
import '../tema.dart';

enum _Passo {
  prepara('Preparo l\'immagine'),
  scrive('Ci scrivo dentro il vault'),
  rilegge('La rileggo, per essere sicuro che ci sia tutto');

  final String testo;
  const _Passo(this.testo);
}

class SchermataSalvaFoto extends StatefulWidget {
  final Sessione sessione;
  const SchermataSalvaFoto({super.key, required this.sessione});

  @override
  State<SchermataSalvaFoto> createState() => _SchermataSalvaFotoState();
}

class _SchermataSalvaFotoState extends State<SchermataSalvaFoto> {
  _Passo? _passo;
  String? _errore;

  /// La foto riletta e confrontata, nella cartella di lavoro.
  String? _pronta;
  int _voci = 0;
  bool _salvataggio = false;
  EsitoSalvaFoto? _esito;

  @override
  void dispose() {
    // Dentro c'è anche una copia della foto scelta: non deve restare in giro.
    // Mentre si salva no, o si toglierebbe la foto da sotto a chi la copia: ci
    // pensa la volta dopo, che la cartella la svuota sempre.
    if (!_salvataggio) cartellaFoto().ignore();
    super.dispose();
  }

  /// Con [disegno] l'immagine la si disegna qui, altrimenti si sceglie.
  Future<void> _lavora({required bool disegno}) async {
    setState(() => _errore = null);
    try {
      final dir = await cartellaFoto();
      final scelta = disegno ? null : await scegliFoto();
      if ((scelta == null && !disegno) || !mounted) return; // annullato
      setState(() => _passo = _Passo.prepara);

      final s = widget.sessione;
      final voci = s.vault.credenziali.length;
      final corpo = await imballaVault(await s.testoCifrato(), s.chiave);
      // Una foto quadrata porta quasi il doppio di una panoramica: prima di
      // dire «non ci sta» si prova quella.
      final quadrata = misureFoto(1000, 1000, corpo.length);
      final m = misureFoto(scelta?.w ?? 4032, scelta?.h ?? 3024, corpo.length) ??
          (scelta == null ? quadrata : null);
      if (m == null) {
        _sbagliato(quadrata != null
            ? 'In questa foto il tuo vault non ci sta: è troppo allungata. '
                'Scegline una più quadrata, oppure usa «Creane una tu».'
            : 'Questo vault è troppo grande per stare in una foto. Usa '
            '«Salva un backup», che non ha limiti.');
        return;
      }
      final pixel = '$dir/pixel', riletti = '$dir/riletti';
      if (scelta == null) {
        await disegnaCielo(m, Random().nextInt(1 << 31), (f) => accoda(pixel, f));
      } else {
        await pixelDellaFoto(scelta.percorso, pixel, w: m.w, h: m.h);
      }
      if (!mounted) return;

      setState(() => _passo = _Passo.scrive);
      // Il nome cambia ogni volta: Flutter ricorda le immagini per percorso, e
      // alla seconda foto mostrerebbe ancora la prima.
      final foto = '$dir/foto-${DateTime.now().millisecondsSinceEpoch}.jpg';
      await scriviNelFile(pixel, m, corpo, grana: scelta == null);
      await jpegDaiPixel(pixel, m.w, m.h, foto);
      await buttaFile(pixel); // sono decine di MB
      if (!mounted) return;

      setState(() => _passo = _Passo.rilegge);
      final r = await pixelDellaFoto(foto, riletti);
      final letto = await leggiDalFile(riletti, r.w, r.h);
      await buttaFile(riletti);
      if (!mounted) return;
      if (!listEquals(letto.corpo, corpo)) {
        _sbagliato(scelta == null
            ? 'Ho riletto la foto e il backup non tornava, quindi l\'ho '
                'scartata. Riprova.'
            : 'Ho riletto la foto e il backup non tornava, quindi l\'ho '
                'scartata. Provane un\'altra, oppure usa «Creane una tu».');
        return;
      }
      setState(() {
        _passo = null;
        _pronta = foto;
        _voci = voci;
        _esito = null;
      });
    } on ErroreFoto catch (e) {
      _sbagliato('$e');
    } catch (_) {
      _sbagliato('Non sono riuscito a preparare la foto. Controlla che sul '
          'telefono ci sia ancora spazio libero, e riprova.');
    }
  }

  void _sbagliato(String testo) {
    if (!mounted) return;
    setState(() {
      _passo = null;
      _errore = testo;
    });
  }

  Future<void> _salva() async {
    setState(() => _salvataggio = true);
    final q = DateTime.now();
    String due(int n) => n.toString().padLeft(2, '0');
    final esito = await salvaFoto(
        _pronta!,
        'vaultmind-foto-${q.year}${due(q.month)}${due(q.day)}'
        '-${due(q.hour)}${due(q.minute)}.jpg');
    if (!mounted) return;
    setState(() {
      _salvataggio = false;
      if (esito != EsitoSalvaFoto.annullato) _esito = esito;
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !_salvataggio,
      child: Scaffold(
        appBar: AppBar(title: const Text('Salva in una foto')),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
            children: _passo != null
                ? _lavoro(context)
                : _pronta != null
                    ? _fatta(context)
                    : _inizio(context),
          ),
        ),
      ));

  List<Widget> _inizio(BuildContext context) => [
        Text(
          'Nascondo il vault, cifrato, nei colori di una foto. Chi la guarda '
          'vede solo una foto; con VaultMind e la tua master password torna '
          'il vault.',
          style: TextStyle(fontSize: 14, color: context.cTesto, height: 1.5),
        ),
        const SizedBox(height: 22),
        FilledButton.icon(
          onPressed: () => _lavora(disegno: false),
          icon: const IconaVM(Icone.immagine),
          label: const Text('Scegli una foto',
              style: TextStyle(fontWeight: FontWeight.w600)),
          style: _pieno(context),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => _lavora(disegno: true),
          icon: IconaVM(Icone.scintilla, color: context.cAccento),
          label: Text('Creane una tu', style: TextStyle(color: context.cAccento)),
          style: OutlinedButton.styleFrom(
            side: BorderSide(color: context.cBordo),
            padding: const EdgeInsets.symmetric(vertical: 13),
          ),
        ),
        if (_errore != null) RigaAvviso(_errore!, errore: true),
        const SizedBox(height: 26),
        ..._consigli(context),
      ];

  List<Widget> _lavoro(BuildContext context) => [
        const SizedBox(height: 40),
        Center(child: CircularProgressIndicator(color: context.cAccento)),
        const SizedBox(height: 28),
        for (final p in _Passo.values)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  child: p.index < _passo!.index
                      ? IconaVM(Icone.spunta, size: 18, color: context.cAccento)
                      : null,
                ),
                Expanded(
                  child: Text(p.testo,
                      style: TextStyle(
                          fontSize: 14,
                          color: p == _passo ? context.cTesto : context.cTenue,
                          fontWeight: p == _passo ? FontWeight.w600 : null)),
                ),
              ],
            ),
          ),
        const SizedBox(height: 18),
        Text('Ci vuole qualche secondo: lascia VaultMind aperto.',
            style: TextStyle(fontSize: 13, color: context.cTenue, height: 1.5)),
      ];

  List<Widget> _fatta(BuildContext context) => [
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: Image(
              // Rimpicciolita mentre si apre: intera sarebbero altri 49 MB.
              image: ResizeImage(immagineDalFile(_pronta!),
                  width: 900, policy: ResizeImagePolicy.fit),
              width: double.infinity,
              fit: BoxFit.cover,
              semanticLabel: 'La foto con dentro il backup',
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
        const SizedBox(height: 18),
        switch (_esito) {
          EsitoSalvaFoto.controllata => RigaAvviso(
              'Salvata. L\'ho riletta da dove l\'hai messa: dentro ci sono '
              '${_quante(_voci)}.',
              icona: Icone.spunta),
          EsitoSalvaFoto.scritta => const RigaAvviso(
              'Salvata, ma da lì non riesco a rileggerla per controllarla. '
              'Provala tu: blocca il vault e aprila con «Da una foto».'),
          EsitoSalvaFoto.diversa => const RigaAvviso(
              'La foto non è arrivata intera dove l\'hai salvata: quel file '
              'non usarlo. Controlla lo spazio libero, o scegli un altro posto.',
              errore: true),
          _ => Text(
              'La foto è pronta: l\'ho riletta e dentro ci sono '
              '${_quante(_voci)}. Ora scegli dove salvarla.',
              style: TextStyle(fontSize: 14, color: context.cTesto, height: 1.5)),
        },
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: _salvataggio ? null : _salva,
          icon: const IconaVM(Icone.backup),
          label: Text(
              _salvataggio
                  ? 'Salvo e controllo…'
                  : _esito == null
                      ? 'Salva la foto'
                      : 'Salvala in un altro posto',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          style: _pieno(context),
        ),
        TextButton(
          onPressed: _salvataggio
              ? null
              : () => setState(() {
                    _pronta = null;
                    _esito = null;
                  }),
          child: Text('Usa un\'altra foto', style: TextStyle(color: context.cTenue)),
        ),
        const SizedBox(height: 16),
        ..._consigli(context),
      ];

  static String _quante(int n) => n == 1 ? 'la tua voce' : 'tutte le $n voci';

  ButtonStyle _pieno(BuildContext context) => FilledButton.styleFrom(
        backgroundColor: context.cAccento,
        foregroundColor: context.cSuAccento,
        padding: const EdgeInsets.symmetric(vertical: 14),
      );

  List<Widget> _consigli(BuildContext context) => [
        Text('Da sapere', style: TextStyle(fontSize: 13, color: context.cAccento)),
        for (final (titolo, testo) in const [
          (
            'Su WhatsApp mandala come documento, non come foto.',
            'Come foto WhatsApp la rimpicciolisce, e rimpicciolirla cancella il backup.'
          ),
          (
            'Non stamparla, non ritagliarla, non modificarla.',
            'Il backup sta nei colori del file, non in quello che si vede.'
          ),
          (
            'Non si aggiorna da sola.',
            'È il vault di questo momento: quando aggiungi o cambi delle password, fanne un\'altra.'
          ),
          (
            'Si riapre dalla schermata di sblocco, con «Da una foto».',
            'Serve la master password che usi adesso, anche se un giorno la cambi.'
          ),
        ])
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: '$titolo ',
                    style: TextStyle(
                        color: context.cTesto, fontWeight: FontWeight.w600)),
                TextSpan(text: testo),
              ]),
              style: TextStyle(fontSize: 13, color: context.cTenue, height: 1.5),
            ),
          ),
      ];
}

/// Una riga con l'icona davanti: com'è andata, o cosa non va.
class RigaAvviso extends StatelessWidget {
  final String testo;
  final bool errore;
  final String icona;
  const RigaAvviso(this.testo,
      {super.key, this.errore = false, this.icona = Icone.avviso});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Semantics(
          liveRegion: true, // compare da sola: chi non vede deve sentirla
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: IconaVM(icona,
                    size: 17, color: errore ? context.cErrore : context.cAccento),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(testo,
                    style: TextStyle(
                        fontSize: 13.5,
                        color: errore ? context.cErrore : context.cTesto,
                        height: 1.45)),
              ),
            ],
          ),
        ),
      );
}
