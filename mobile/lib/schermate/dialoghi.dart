/// Le finestre dell'app: la forma comune ([Finestra]) e le conferme condivise
/// fra più schermate.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../ponte_file.dart';
import '../tema.dart';

/// Una finestra: titolo in cima, pulsanti in fondo, e **scorre solo il testo**
/// in mezzo, sfumato finché ce n'è altro.
///
/// Non è l'`AlertDialog` di Material perché quello, con un telefono stretto o
/// il testo di sistema ingrandito, tagliava le righe a metà senza dire che si
/// poteva scorrere, spezzava le parole del titolo e si mangiava i margini
/// proprio quando le lettere erano più grandi (24/12/2026).
class Finestra extends StatefulWidget {
  final String titolo;
  final Widget corpo;

  /// Il pulsante che non fa niente (Annulla, Più tardi). Vuoto = non c'è.
  final String annulla;
  final VoidCallback? suAnnulla;

  /// Il pulsante che fa la cosa. Vuoto = non c'è.
  final String conferma;
  final VoidCallback? suConferma;

  /// La cosa distrugge qualcosa: il pulsante è rosso, senza sfumatura.
  final bool distrugge;

  const Finestra({
    super.key,
    required this.titolo,
    required this.corpo,
    this.annulla = '',
    this.suAnnulla,
    this.conferma = '',
    this.suConferma,
    this.distrugge = false,
  });

  @override
  State<Finestra> createState() => _FinestraState();
}

class _FinestraState extends State<Finestra> {
  final _scorri = ScrollController();
  bool _altro = false;

  @override
  void dispose() {
    _scorri.dispose();
    super.dispose();
  }

  bool _guarda(ScrollMetrics m) {
    final altro = m.extentAfter > 1;
    if (altro != _altro) setState(() => _altro = altro);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final fondo = context.cPannello;
    // Titolo e pulsanti crescono col testo di sistema, ma fino a un certo
    // punto: sono già grandi, e a 2x «Aggiornamento» non entra in un telefono
    // stretto. Il testo da leggere invece cresce quanto è stato chiesto.
    Widget contenuto(double massimo, Widget figlio) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: massimo, child: figlio);

    final pulsanti = [
      if (w.annulla.isNotEmpty)
        TextButton(
          onPressed: w.suAnnulla,
          style: TextButton.styleFrom(
              foregroundColor: context.cTenue,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
          child: Text(w.annulla, textAlign: TextAlign.center),
        ),
      if (w.conferma.isNotEmpty)
        FilledButton(
          onPressed: w.suConferma,
          style: FilledButton.styleFrom(
            backgroundColor: w.distrugge ? context.cErrore : null,
            // Sul rosso chiaro dei temi scuri il bianco non si legge (2,5:1).
            foregroundColor:
                w.distrugge ? Theme.of(context).colorScheme.onError : null,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ).copyWith(backgroundBuilder: w.distrugge ? senzaNeon : null),
          child: Text(w.conferma, textAlign: TextAlign.center),
        ),
    ];

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
              child: contenuto(
                1.4,
                Semantics(
                  namesRoute: true,
                  header: true,
                  child: Text(w.titolo,
                      style: Theme.of(context).dialogTheme.titleTextStyle),
                ),
              ),
            ),
            Flexible(
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (n) => _guarda(n.metrics),
                child: NotificationListener<ScrollUpdateNotification>(
                  onNotification: (n) => _guarda(n.metrics),
                  child: Stack(
                    children: [
                      Scrollbar(
                        controller: _scorri,
                        child: SingleChildScrollView(
                          controller: _scorri,
                          padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
                          child: SizedBox(
                            width: double.infinity,
                            child: DefaultTextStyle.merge(
                              style: TextStyle(
                                  fontSize: 14, height: 1.5, color: context.cTesto),
                              child: w.corpo,
                            ),
                          ),
                        ),
                      ),
                      if (_altro)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: 52,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [fondo.withValues(alpha: 0), fondo],
                                  // Piena prima del fondo: l'ultima riga
                                  // svanisce, non si vede tagliata.
                                  stops: const [0, .7],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: contenuto(
                1.4,
                // In riga se ci stanno, altrimenti uno sopra l'altro con
                // quello che fa la cosa per primo: mai uno a metà.
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  overflowDirection: VerticalDirection.up,
                  spacing: 8,
                  overflowSpacing: 4,
                  children: pulsanti,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Propone l'impronta, una volta sola, subito dopo che la chiave è stata
/// ricavata: è il solo momento in cui c'è, e quindi il solo in cui la si può
/// mettere al sicuro nel Keystore.
///
/// Riceve la chiave già derivata. Prima lo sblocco se la ri-derivava da sé, e
/// faceva Argon2 **due volte**: coi parametri veri (64 MB, time cost 3) è quasi
/// un secondo di attesa regalato.
///
/// Sta qui e non nella schermata di sblocco da quando il vault può nascere sul
/// telefono: chi lo crea deve ricevere la stessa proposta di chi lo sblocca.
Future<void> proponiImpronta(BuildContext context, Uint8List chiave) async {
  if (!await impresaDisponibile() || await improntaAttiva()) return;
  if (!context.mounted) return;
  final vuole = await showDialog<bool>(
    context: context,
    builder: (c) => Finestra(
      titolo: 'Sbloccare con l\'impronta?',
      corpo: const Text(
        'La prossima volta ti basterà il dito, senza riscrivere la master password.\n\n'
        'La password non viene salvata: viene messa al sicuro la chiave del vault, '
        'e il telefono la restituisce solo dopo aver riconosciuto la tua impronta.',
      ),
      annulla: 'No, grazie',
      suAnnulla: () => Navigator.pop(c, false),
      conferma: 'Attiva',
      suConferma: () => Navigator.pop(c, true),
    ),
  );
  if (vuole != true) return;
  try {
    await improntaAttivaConChiave(base64.encode(chiave));
  } catch (e) {
    // Se non riesce non è grave: si continua con la master password.
  }
}

/// Chiede conferma prima di sostituire il vault del telefono con un backup.
///
/// Serve da quando il telefono **scrive**: prima un import poteva solo
/// rimpiazzare una copia di sola consultazione, adesso può cancellare
/// categorie assegnate e voci aggiunte qui. Finché il sync non esiste
/// (TODO §2) è l'unico modo in cui si perde davvero del lavoro, e un avviso
/// costa un tocco.
///
/// Dal 22/12/2026 si chiede **sempre**, quando un vault c'è già: con «Apri con
/// VaultMind» bastava toccare un allegato mandato da chiunque per trovarsi un
/// altro vault al posto del proprio. [daFuori] dice che è arrivato così.
Future<bool?> confermaSovrascrittura(BuildContext context,
        {required bool modificato, bool daFuori = false}) =>
    showDialog<bool>(
      context: context,
      builder: (c) => Finestra(
        titolo: 'Sostituire il vault di questo telefono?',
        corpo: Text(
          '${daFuori ? 'Un\'altra app ha aperto un backup con VaultMind. Se non sei '
              'stato tu, o non sai da chi arriva, annulla.\n\n' : ''}'
          '${modificato ? 'Il vault qui è stato modificato dopo l\'ultimo import: voci o '
              'categorie che hai sistemato sul telefono e che nel backup potrebbero '
              'non esserci.\n\n' : ''}'
          'Il backup prende il posto di tutte le voci di questo telefono. Una '
          'copia del vault attuale resta qui, e si rimette dalla schermata di sblocco.',
        ),
        annulla: 'Annulla',
        suAnnulla: () => Navigator.pop(c, false),
        conferma: 'Sostituisci',
        suConferma: () => Navigator.pop(c, true),
        distrugge: true,
      ),
    );

/// Conferma per un'azione che distrugge qualcosa. [dettaglio] spiega cosa
/// succede davvero, non "sei sicuro?".
Future<bool?> confermaDistruttiva(
  BuildContext context, {
  required String titolo,
  required String dettaglio,
  String conferma = 'Elimina',
}) =>
    showDialog<bool>(
      context: context,
      builder: (c) => Finestra(
        titolo: titolo,
        corpo: Text(dettaglio),
        annulla: 'Annulla',
        suAnnulla: () => Navigator.pop(c, false),
        conferma: conferma,
        suConferma: () => Navigator.pop(c, true),
        distrugge: true,
      ),
    );
