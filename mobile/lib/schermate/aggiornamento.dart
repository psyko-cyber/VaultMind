/// «C'è la versione nuova»: la domanda, il download, l'installer di Android.
///
/// Quattro regole, e sono il motivo per cui questo file esiste invece di una
/// riga nelle Impostazioni:
///
/// 1. **Si chiede, non si fa.** Un gestore di password che si aggiorna da solo
///    mentre guardi una credenziale è l'ultima cosa che vuoi vedere.
/// 2. **«Più tardi» vale 20 ore**, non dieci minuti: altrimenti chi l'ha detto
///    se lo sente richiedere al prossimo sblocco.
/// 3. **Niente può restare in mezzo.** Se il download non riesce, la via a mano
///    (la pagina delle release) è sempre a un tocco: è la stessa logica del
///    «Apri con» per i backup — una strada che funziona anche quando quella
///    comoda non funziona.
/// 4. **Le note si leggono tutte.** Prima si fermavano a dodici righe con dei
///    puntini, e chi ha solo il telefono non arrivava mai a «Sul telefono».
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../aggiornamenti.dart';
import '../ponte_file.dart';
import '../tema.dart';
import '../versione.dart';
import 'dialoghi.dart';

/// Propone la [novita]. Con [chiedi] falso scarica subito (si arriva già da un
/// pulsante toccato in Impostazioni: chiedere due volte la stessa cosa).
Future<void> offriAggiornamento(BuildContext context, Novita novita,
    {bool chiedi = true}) async {
  // Una alla volta: uscendo e rientrando durante lo scarico il controllo
  // riparte, e una seconda finestra sopra la prima confonde chi chiude cosa.
  if (_aperto) return;
  _aperto = true;
  try {
    await _offri(context, novita, chiedi: chiedi);
  } finally {
    _aperto = false;
  }
}

var _aperto = false;

Future<void> _offri(BuildContext context, Novita novita,
    {required bool chiedi}) async {
  if (chiedi) {
    final vai = await showDialog<bool>(
      context: context,
      builder: (c) => Finestra(
        titolo: 'C\'è VaultMind ${novita.versione}',
        corpo: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Hai la $versioneApp. Si installa sopra quella attuale: '
              'il vault, le impostazioni e i dispositivi abbinati restano dove sono.',
            ),
            if (novita.note.trim().isNotEmpty) ...[
              const SizedBox(height: 14),
              Divider(height: 1, color: c.cBordo),
              const SizedBox(height: 4),
              NoteVersione(novita.note),
            ],
          ],
        ),
        annulla: 'Più tardi',
        suAnnulla: () => Navigator.pop(c, false),
        conferma: novita.scaricabile ? 'Aggiorna' : 'Apri la pagina',
        suConferma: () => Navigator.pop(c, true),
      ),
    );
    if (vai != true) {
      await rinvia(novita);
      avvisoAggiornamento.value = null;
      return;
    }
  }
  if (!context.mounted) return;
  // Release senza APK allegato (o senza SHA256SUMS.txt): si manda alla pagina
  // invece di fingere che un pulsante possa funzionare.
  if (!novita.scaricabile) {
    await apriNelBrowser(novita.pagina);
    return;
  }
  await _scaricaEInstalla(context, novita);
}

Future<void> _scaricaEInstalla(BuildContext context, Novita novita) async {
  // Senza `dispose`: la finestra si disegna ancora mentre sfuma, e nessuno li
  // tiene in vita dopo di lei.
  final avanzamento = ValueNotifier<double>(0);
  final annullato = ValueNotifier<bool>(false);
  final navigatore = Navigator.of(context, rootNavigator: true);

  // Il blocco automatico chiude tutte le finestre: se scatta durante lo
  // scarico, un `pop` alla fine toglierebbe la schermata di sblocco e
  // resterebbe lo schermo vuoto.
  var aperta = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => PopScope(
      // Niente uscita col tasto indietro: il download sta scrivendo un file, e
      // "Annulla" lo ferma per davvero (cancellando quello che c'era).
      canPop: false,
      child: ListenableBuilder(
        listenable: Listenable.merge([avanzamento, annullato]),
        builder: (c, _) {
          final v = avanzamento.value;
          return Finestra(
            titolo: 'Scarico la ${novita.versione}',
            corpo: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 4),
                // Senza Content-Length la barra gira senza percentuale: dire
                // "0%" quando non lo sappiamo sarebbe una bugia piccola e
                // fastidiosa.
                LinearProgressIndicator(
                    value: v > 0 ? v : null,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3)),
                const SizedBox(height: 12),
                Text(
                    annullato.value
                        ? 'Mi fermo…'
                        : v >= 1
                            ? 'Scaricato. Lo controllo e lo passo ad Android, '
                                'che chiederà conferma.'
                            : v > 0
                                ? '${(v * 100).round()}%'
                                : 'Avvio del download…',
                    style: TextStyle(color: c.cTenue)),
              ],
            ),
            annulla: 'Annulla',
            // Con la rete ferma ci vuole un po' perché lo scarico se ne
            // accorga: il pulsante si spegne, così si vede che ha sentito.
            suAnnulla: annullato.value ? null : () => annullato.value = true,
          );
        },
      ),
    ),
  ).whenComplete(() => aperta = false);

  String? percorso;
  String? errore;
  try {
    percorso = await scarica(
      novita,
      suProgresso: (v) => avanzamento.value = v,
      annullato: () => annullato.value,
    );
  } on FormatException catch (e) {
    errore = e.message;
  } catch (_) {
    errore = 'Download non riuscito: controlla la connessione.';
  }
  final fermato = annullato.value;
  if (aperta) navigatore.pop();
  if (fermato || !context.mounted) return;

  if (percorso != null) {
    try {
      await installa(percorso);
      return;   // da qui parla Android: la sua schermata chiede conferma
    } on PlatformException catch (e) {
      // Il caso vero: «installa app sconosciute» negato per VaultMind. Il
      // messaggio dice cosa è successo, non cosa ci aspettavamo.
      errore = 'Android non ha aperto l\'installazione'
          '${e.message == null ? '' : ' (${e.message})'}. '
          'Puoi installare l\'APK a mano dalla pagina delle release.';
    }
  }

  if (!context.mounted) return;
  final apri = await showDialog<bool>(
    context: context,
    builder: (c) => Finestra(
      titolo: 'Aggiornamento non riuscito',
      corpo: Text(errore ?? 'Qualcosa non è andato.'),
      annulla: 'Chiudi',
      suAnnulla: () => Navigator.pop(c, false),
      conferma: 'Apri la pagina',
      suConferma: () => Navigator.pop(c, true),
    ),
  );
  if (apri == true) await apriNelBrowser(novita.pagina);
}

// ---------------------------------------------------------------- le note

enum TipoNota { titolo, punto, testo }

/// Il Markdown delle release, ridotto a quello che le note usano davvero:
/// titoli, punti elenco, paragrafi. Il resto dei segni si toglie: `## **` a
/// schermo sembra un difetto dell'app.
///
/// Le righe di un paragrafo mandate a capo nel testo si riuniscono: a capo ci
/// va lo schermo, che sa quanto è largo.
List<(TipoNota, String)> leggiNote(String md) {
  final out = <(TipoNota, String)>[];
  var nuova = true; // la prossima riga comincia un blocco
  for (final grezza in md.replaceAll('\r', '').split('\n')) {
    final riga = grezza.trim();
    if (riga.isEmpty || _filetto.hasMatch(riga)) {
      nuova = true;
      continue;
    }
    final titolo = _titolo.firstMatch(riga);
    if (titolo != null) {
      out.add((TipoNota.titolo, (titolo[1] ?? titolo[2])!.replaceAll('**', '').trim()));
      nuova = true;
      continue;
    }
    final punto = _punto.firstMatch(riga);
    if (punto != null) {
      out.add((TipoNota.punto, punto[1]!));
    } else if (nuova || out.isEmpty) {
      out.add((TipoNota.testo, riga));
    } else {
      out.last = (out.last.$1, '${out.last.$2} $riga');
    }
    nuova = false;
  }
  return out;
}

final _filetto = RegExp(r'^([-*_=]\s*){3,}$');
final _titolo = RegExp(r'^#{1,6}\s+(.+?)\s*#*$|^\*\*([^*]+)\*\*:?$');
final _punto = RegExp(r'^(?:[-*+•]|\d+[.)])\s+(.+)$');

final _segni = RegExp(
    r'\*\*(.+?)\*\*|`([^`]+)`|!?\[([^\]]*)\]\([^)]*\)|(?<![\w*])\*([^*\s][^*]*)\*(?![\w*])');

/// Il testo di un blocco: il grassetto resta grassetto, il codice prende il
/// carattere a spaziatura fissa, dei collegamenti resta la parola.
List<TextSpan> spezzoniNota(String testo) {
  final out = <TextSpan>[];
  var i = 0;
  for (final m in _segni.allMatches(testo)) {
    if (m.start > i) out.add(TextSpan(text: testo.substring(i, m.start)));
    if (m[1] != null) {
      out.add(TextSpan(
          text: m[1]!.replaceAll('`', ''),
          style: const TextStyle(fontWeight: FontWeight.w600)));
    } else if (m[2] != null) {
      out.add(TextSpan(
          text: m[2],
          style: const TextStyle(fontFamily: 'JetBrains Mono', fontSize: 13)));
    } else {
      out.add(TextSpan(text: m[3] ?? m[4]));
    }
    i = m.end;
  }
  if (i < testo.length) out.add(TextSpan(text: testo.substring(i)));
  return out;
}

/// Le note di una versione, intere e leggibili.
class NoteVersione extends StatelessWidget {
  final String markdown;
  const NoteVersione(this.markdown, {super.key});

  @override
  Widget build(BuildContext context) {
    final tenue = TextStyle(color: context.cTenue);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (tipo, testo) in leggiNote(markdown))
          switch (tipo) {
            TipoNota.titolo => Padding(
                padding: const EdgeInsets.only(top: 18),
                child: Semantics(
                  header: true,
                  child: Text.rich(TextSpan(children: spezzoniNota(testo)),
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600, height: 1.35)),
                ),
              ),
            TipoNota.punto => Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(
                        child: Text('•', style: TextStyle(color: context.cAccento))),
                    const SizedBox(width: 9),
                    Expanded(
                        child: Text.rich(TextSpan(children: spezzoniNota(testo)),
                            style: tenue)),
                  ],
                ),
              ),
            TipoNota.testo => Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text.rich(TextSpan(children: spezzoniNota(testo)), style: tenue),
              ),
          },
      ],
    );
  }
}
