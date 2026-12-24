/// Il database: tutte le voci, con ricerca, voci fissate in cima e modifica.
///
/// Fino al 04/08/2026 era la home dell'app (`elenco.dart`) ed era di sola
/// lettura. Ora è la seconda sezione — la prima è la chat — e da qui le voci
/// si aggiungono, si modificano e si eliminano.
///
/// Dalla 7.1 l'elenco è raggruppato per categoria, con un filtro per
/// categoria sopra, e una voce non si apre più sul posto: il tocco porta alla
/// sua schermata (`voce.dart`), come il dettaglio accanto all'elenco sul PC.
///
/// Dalla 7.6, quando le voci sono molte e in un solo ordine alfabetico, sul
/// bordo destro ci sono le lettere ([LettereLaterali]).
library;

import 'dart:async';
import 'dart:math' show max, min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../impostazioni.dart';
import '../ricerca.dart';
import '../sessione.dart';
import '../tema.dart';
import '../vault.dart';
import 'modulo_voce.dart';
import 'scheda_voce.dart';
import '../icone.dart';

class SezioneDatabase extends StatefulWidget {
  final Sessione sessione;

  /// Costruito e tenuto aggiornato dalla casa. Quando le voci cambiano arriva
  /// un indice diverso, ed è quello il segnale per rifare la ricerca.
  final IndiceRicerca indice;

  const SezioneDatabase(
      {super.key, required this.sessione, required this.indice});

  @override
  State<SezioneDatabase> createState() => _SezioneDatabaseState();
}

class _SezioneDatabaseState extends State<SezioneDatabase> {
  final _ricerca = TextEditingController();
  final _scorri = ScrollController();
  List<Credenziale> _trovate = const [];
  Timer? _attesa;

  @override
  void initState() {
    super.initState();
    _aggiornaTrovate();
    _ricerca.addListener(_programmaRicerca);
  }

  /// Aggiungere o modificare una voce cambia anche l'indice: senza questo,
  /// una voce appena creata non si troverebbe cercandola.
  @override
  void didUpdateWidget(SezioneDatabase vecchio) {
    super.didUpdateWidget(vecchio);
    // Siamo già dentro un ridisegno: aggiornare il campo basta, un setState
    // qui ne chiederebbe un secondo per niente.
    if (!identical(widget.indice, vecchio.indice)) _aggiornaTrovate();
  }

  @override
  void dispose() {
    _attesa?.cancel();
    _ricerca.dispose();
    _scorri.dispose();
    super.dispose();
  }

  /// Con 800 voci una ricerca costa qualche decina di millisecondi: farla a
  /// ogni singolo tasto premuto renderebbe la digitazione a scatti. Si aspetta
  /// che l'utente smetta di scrivere per un attimo.
  void _programmaRicerca() {
    _attesa?.cancel();
    _attesa = Timer(const Duration(milliseconds: 120), _cerca);
  }

  void _aggiornaTrovate() {
    final q = _ricerca.text.trim();
    _trovate = q.isEmpty
        ? widget.sessione.vault.credenziali
        : widget.indice.cerca(q).map((r) => r.voce).toList();
  }

  void _cerca() {
    if (!mounted) return;
    setState(_aggiornaTrovate);
    _inCima();
  }

  /// Un elenco diverso si guarda dall'inizio: cercando, la voce giusta è la
  /// prima, e restava nascosta sopra lo schermo se si era già scesi.
  void _inCima() {
    if (_scorri.hasClients) _scorri.jumpTo(0);
  }

  void _filtra(String? categoria) {
    setState(() => _filtro = categoria);
    _inCima();
  }

  /// Il filtro di categoria: `null` = tutte.
  String? _filtro;

  /// Cosa si disegna, in una lista sola: intestazioni di gruppo ([_Testata])
  /// e voci. Un solo `ListView.builder`, perché 800 righe non si costruiscono
  /// tutte insieme.
  ///
  /// Cercando, l'ordine giusto è quello della pertinenza, e i gruppi lo
  /// romperebbero: niente intestazioni. Senza ricerca, prima le fissate
  /// (nell'ordine in cui sono state fissate), poi una categoria alla volta
  /// nell'ordine scelto dall'utente, e dentro in ordine di nome.
  List<Object> _elementi(Vault vault) {
    bool passa(Credenziale c) => _filtro == null || c.categoria == _filtro;
    if (_ricerca.text.trim().isNotEmpty) return _trovate.where(passa).toList();

    final out = <Object>[];
    final fissate = _filtro == null ? impostazioni.value.pinnate : const <int>[];
    final inCima = <Credenziale>[];
    for (final id in fissate) {
      // Un pin che punta a una voce cancellata altrove si ignora in silenzio.
      for (final c in vault.credenziali) {
        if (c.id == id) {
          inCima.add(c);
          break;
        }
      }
    }
    if (inCima.isNotEmpty) {
      out
        ..add(_Testata('Fissate', inCima.length, fissate: true))
        ..addAll(inCima);
    }

    final gruppi = <String, List<Credenziale>>{};
    for (final c in vault.credenziali) {
      if (!passa(c) || (_filtro == null && fissate.contains(c.id))) continue;
      final g = vault.categorie.contains(c.categoria) ? c.categoria : '';
      (gruppi[g] ??= []).add(c);
    }
    for (final g in [...vault.categorie, '']) {
      final voci = gruppi[g];
      if (voci == null) continue;
      final chiavi = {for (final c in voci) c: chiaveAlfabetica(c.title)};
      voci.sort((a, b) => chiavi[a]!.compareTo(chiavi[b]!));
      // Senza nessuna categoria nel vault, un'intestazione «Senza
      // categoria» sopra tutto direbbe solo una cosa ovvia.
      if (g.isNotEmpty || gruppi.length > 1 || inCima.isNotEmpty) {
        out.add(_Testata(g.isEmpty ? 'Senza categoria' : g, voci.length));
      }
      out.addAll(voci);
    }
    return out;
  }

  /// L'elenco pronto da disegnare. Si rifà solo se è cambiato qualcosa da cui
  /// dipende: ordinare 800 voci a ogni ridisegno della casa non serve.
  (Object, _Elenco)? _pronto;

  _Elenco _elenco(BuildContext context, Vault vault) {
    final misure = MisureRiga.di(context);
    final testata = _IntestazioneGruppo.altezza(context);
    final da = (vault, _filtro, impostazioni.value.pinnate, _trovate,
        _ricerca.text.trim().isEmpty, misure, testata);
    if (_pronto case (final Object prima, final e) when prima == da) return e;
    final elementi = _elementi(vault);
    final e = _Elenco(
        elementi,
        [for (final x in elementi) x is Credenziale ? misure.di(x) : testata],
        _ricerca.text.trim().isEmpty ? lettereDi(elementi) : const {});
    _pronto = (da, e);
    return e;
  }

  Future<void> _nuova() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ModuloVoce(sessione: widget.sessione),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final vault = widget.sessione.vault;
    // Solo le categorie che hanno almeno una voce: un filtro che dà un
    // elenco vuoto è un tocco sprecato.
    final usate = {for (final c in vault.credenziali) c.categoria};
    final filtri = vault.categorie.where(usate.contains).toList();
    if (_filtro != null && !filtri.contains(_filtro)) _filtro = null;

    return Scaffold(
      // Trasparente: lo sfondo è quello dello Scaffold della casa.
      backgroundColor: Colors.transparent,
      floatingActionButton: sottoNeon(
        context,
        FloatingActionButton(
          onPressed: _nuova,
          backgroundColor: Colors.transparent,
          foregroundColor: context.cSuAccento,
          tooltip: 'Nuova voce',
          child: const IconaVM(Icone.piu),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: TextField(
              controller: _ricerca,
              decoration: InputDecoration(
                hintText: 'Cerca una voce',
                prefixIcon: IconaVM(Icone.cerca, color: context.cTenue),
                suffixIcon: _ricerca.text.isEmpty
                    ? null
                    : IconButton(
                        icon: IconaVM(Icone.chiudi, color: context.cTenue),
                        tooltip: 'Cancella la ricerca',
                        onPressed: () => _ricerca.clear(),
                      ),
              ),
            ),
          ),
          if (filtri.isNotEmpty)
            SizedBox(
              // 14 px di margini più il filtro, che cresce col testo.
              height: 14 +
                  max(34, MediaQuery.textScalerOf(context).scale(13) * 1.43 + 6),
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
                children: [
                  _Filtro(
                    testo: 'Tutte · ${vault.credenziali.length}',
                    scelto: _filtro == null,
                    onTocco: () => _filtra(null),
                  ),
                  for (final f in filtri)
                    _Filtro(
                      testo: f,
                      scelto: _filtro == f,
                      onTocco: () => _filtra(f),
                    ),
                ],
              ),
            )
          else
            const SizedBox(height: 10),
          Expanded(
            child: ValueListenableBuilder<Impostazioni>(
              valueListenable: impostazioni,
              builder: (context, _, _) {
                final elenco = _elenco(context, vault);
                final elementi = elenco.elementi;
                if (elementi.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        vault.credenziali.isEmpty
                            ? 'Il vault è vuoto. Il + qui sotto aggiunge la prima voce.'
                            : 'Nessuna voce corrisponde.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: context.cTenue),
                      ),
                    ),
                  );
                }
                // Un pannello solo sotto tutto l'elenco, non una scheda per
                // voce: le righe si leggono sopra un colore fermo invece che
                // sopra il cielo, e 800 bordi in meno da disegnare.
                return Container(
                  margin: const EdgeInsets.fromLTRB(10, 0, 10, 0),
                  decoration: BoxDecoration(
                    color: context.cPannello.withValues(alpha: .86),
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(22)),
                    border: Border.all(color: context.cBordo),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: LayoutBuilder(builder: (context, spazio) {
                    // Le lettere si fermano sopra il «+» (56 px e i suoi
                    // margini). In orizzontale, o con la tastiera aperta, non
                    // resta posto per toccarne una: allora niente.
                    const sottoIlPiu = 84.0;
                    final lettere = elenco.lettere.isNotEmpty &&
                        spazio.maxHeight - sottoIlPiu >= 150;
                    return Stack(
                      children: [
                        ListView.builder(
                          controller: _scorri,
                          padding: EdgeInsets.fromLTRB(_Elenco.sopra, _Elenco.sopra,
                              lettere ? LettereLaterali.larghezza : 6, 90),
                          itemCount: elementi.length,
                          // Le altezze si sanno già: Flutter non deve
                          // costruire tutte le righe in mezzo per sapere dove
                          // comincia la «S».
                          itemExtentBuilder: (i, _) =>
                              i < elenco.altezze.length ? elenco.altezze[i] : null,
                          itemBuilder: (_, i) {
                            final e = elementi[i];
                            if (e is _Testata) return _IntestazioneGruppo(e);
                            final c = e as Credenziale;
                            return RigaVoce(
                                key: ValueKey(c.id),
                                credenziale: c,
                                sessione: widget.sessione);
                          },
                        ),
                        if (lettere)
                          Positioned(
                            top: 10,
                            right: 0,
                            bottom: sottoIlPiu,
                            child: LettereLaterali(
                              lettere: elenco.lettere.keys.toList(),
                              onLettera: (l) => _scorri.jumpTo(min(
                                  elenco.inizio(elenco.lettere[l]!),
                                  _scorri.position.maxScrollExtent)),
                            ),
                          ),
                      ],
                    );
                  }),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// L'elenco pronto: cosa c'è, quanto è alto ogni pezzo, dove comincia ogni
/// lettera (vuoto se l'ordine non è uno solo).
class _Elenco {
  final List<Object> elementi;
  final List<double> altezze;
  final Map<String, int> lettere;
  const _Elenco(this.elementi, this.altezze, this.lettere);

  /// Il margine sopra la prima riga.
  static const sopra = 6.0;

  /// A che punto dello scorrimento sta l'elemento [i]. La prima riga di un
  /// gruppo porta con sé la sua intestazione.
  double inizio(int i) {
    if (i > 0 && elementi[i - 1] is _Testata) i--;
    if (i == 0) return 0;
    var y = sopra;
    for (var j = 0; j < i; j++) {
      y += altezze[j];
    }
    return y;
  }
}

/// Sotto queste voci si scorre col dito e si fa prima.
const _minimoPerLettere = 40;

const _accenti = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
  'ç': 'c', 'ñ': 'n',
};
final _accentata = RegExp('[${_accenti.keys.join()}]');

/// Come si ordina un titolo: senza maiuscole né accenti, o «Èlite» finirebbe
/// dopo la Z e la sua lettera porterebbe nel posto sbagliato.
String chiaveAlfabetica(String titolo) => titolo
    .trim()
    .toLowerCase()
    .replaceAllMapped(_accentata, (m) => _accenti[m[0]]!);

/// Da che elemento comincia ogni lettera, nell'ordine dell'elenco. Cifre e
/// simboli stanno sotto «#». Vuoto quando le lettere non servirebbero: poche
/// voci, o più gruppi — ognuno ricomincia dalla A, e una «M» ne avrebbe sei.
Map<String, int> lettereDi(List<Object> elementi) {
  var da = 0;
  final testate = [
    for (var i = 0; i < elementi.length; i++)
      if (elementi[i] is _Testata) i
  ];
  // Le fissate stanno in cima nell'ordine in cui sono state fissate: le
  // lettere parlano del gruppo che viene dopo.
  if (testate.isNotEmpty) {
    final fissate = (elementi[testate.first] as _Testata).fissate;
    if (testate.length > (fissate ? 2 : 1)) return const {};
    if (fissate && testate.length < 2) return const {};
    da = testate.last + 1;
  }
  if (elementi.length - da < _minimoPerLettere) return const {};
  final out = <String, int>{};
  for (var i = da; i < elementi.length; i++) {
    final k = chiaveAlfabetica((elementi[i] as Credenziale).title);
    final prima = k.isEmpty ? 0 : k.codeUnitAt(0);
    final l = prima >= 97 && prima <= 122 ? k[0].toUpperCase() : '#';
    out.putIfAbsent(l, () => i);
  }
  return out.length < 4 ? const {} : out;
}

/// Le lettere sul bordo destro: si tocca o si trascina, l'elenco ci va e la
/// lettera compare grande accanto al dito, che altrimenti la copre.
///
/// Hanno una colonna loro, che l'elenco lascia libera: nessuna riga perde un
/// pezzo dove toccarla. Se lo schermo è basso se ne scrive una ogni due o tre,
/// ma col dito ci si ferma su tutte.
class LettereLaterali extends StatefulWidget {
  final List<String> lettere;
  final void Function(String) onLettera;
  const LettereLaterali(
      {super.key, required this.lettere, required this.onLettera});

  static const larghezza = 30.0;

  @override
  State<LettereLaterali> createState() => _LettereLateraliState();
}

class _LettereLateraliState extends State<LettereLaterali> {
  /// La lettera sotto il dito, e l'ultima a cui si è andati (per chi usa un
  /// lettore di schermo, che le percorre una alla volta).
  int? _dito;
  int _ultima = 0;
  Timer? _spegni;

  @override
  void didUpdateWidget(LettereLaterali v) {
    super.didUpdateWidget(v);
    final fine = widget.lettere.length - 1;
    if (_ultima > fine) _ultima = fine;
    if (_dito != null && _dito! > fine) _dito = null;
  }

  @override
  void dispose() {
    _spegni?.cancel();
    super.dispose();
  }

  void _vai(int i) {
    _spegni?.cancel();
    if (i == _dito) return;
    HapticFeedback.selectionClick();
    setState(() => _dito = _ultima = i);
    widget.onLettera(widget.lettere[i]);
  }

  /// Dopo un tocco secco la lettera grande resta un attimo, o non la si vede.
  void _lascia() {
    _spegni?.cancel();
    _spegni = Timer(const Duration(milliseconds: 450), () {
      if (mounted) setState(() => _dito = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final quante = widget.lettere.length;
    final k = context.cristallo;
    return LayoutBuilder(builder: (context, spazio) {
      final passo = min(spazio.maxHeight / quante, 22.0);
      final alto = passo * quante;
      // Quante righe di testo ci stanno senza toccarsi.
      final ogni = (13 / passo).ceil();
      final sopra = (spazio.maxHeight - alto) / 2;
      int quale(double y) => (y / passo).floor().clamp(0, quante - 1);
      final dito = _dito;
      const lente = 60.0;

      Widget lettera(int i) => Positioned(
            top: passo * i + passo / 2 - 8,
            left: 0,
            right: 0,
            height: 16,
            child: Center(
              child: Text(widget.lettere[i],
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                      fontSize: 11,
                      height: 1,
                      fontWeight: FontWeight.w600,
                      color: i == dito ? context.cAccento : context.cTenue)),
            ),
          );

      return SizedBox(
        // Largo quanto la lente, ma si tocca solo la colonna delle lettere:
        // il resto lascia passare il dito alle righe.
        width: LettereLaterali.larghezza + 14 + lente,
        child: Stack(
          children: [
            Positioned(
              right: 0,
              top: sopra,
              width: LettereLaterali.larghezza,
              height: alto,
              child: Semantics(
                slider: true,
                label: 'Vai alla lettera',
                value: widget.lettere[_ultima],
                increasedValue: widget.lettere[min(_ultima + 1, quante - 1)],
                decreasedValue: widget.lettere[max(_ultima - 1, 0)],
                onIncrease: () {
                  _vai(min(_ultima + 1, quante - 1));
                  _lascia();
                },
                onDecrease: () {
                  _vai(max(_ultima - 1, 0));
                  _lascia();
                },
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragDown: (d) => _vai(quale(d.localPosition.dy)),
                  onVerticalDragUpdate: (d) => _vai(quale(d.localPosition.dy)),
                  onVerticalDragEnd: (_) => _lascia(),
                  onVerticalDragCancel: _lascia,
                  child: Stack(
                    children: [
                      for (var i = 0; i < quante; i += ogni) lettera(i),
                    ],
                  ),
                ),
              ),
            ),
            if (dito != null)
              Positioned(
                left: 0,
                top: (sopra + passo * dito + passo / 2 - lente / 2)
                    .clamp(0.0, max(0.0, spazio.maxHeight - lente)),
                width: lente,
                height: lente,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                          gradient: k.sfumatura,
                          borderRadius: BorderRadius.circular(18)),
                      child: Center(
                        child: Text(widget.lettere[dito],
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                                fontFamily: 'Space Grotesk',
                                fontSize: 30,
                                height: 1,
                                fontWeight: FontWeight.w600,
                                color: k.suNeon)),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    });
  }
}

/// L'intestazione di un gruppo nell'elenco.
class _Testata {
  final String titolo;
  final int quante;

  /// Il gruppo in cima, che non è in ordine alfabetico.
  final bool fissate;
  const _Testata(this.titolo, this.quante, {this.fissate = false});
}

class _IntestazioneGruppo extends StatelessWidget {
  final _Testata t;
  const _IntestazioneGruppo(this.t);

  static TextStyle _titolo(BuildContext context) => Theme.of(context)
      .textTheme
      .bodyMedium!
      .merge(TextStyle(
          fontSize: 13, fontWeight: FontWeight.w600, color: context.cTenue));

  static TextStyle _numero(BuildContext context) => Theme.of(context)
      .textTheme
      .bodyMedium!
      .merge(TextStyle(
          fontFamily: 'JetBrains Mono', fontSize: 12, color: context.cTenue));

  /// Quanto è alta, saputo prima di disegnarla (vedi [MisureRiga]).
  static double altezza(BuildContext context) => (18 +
          max(MisureRiga.altezzaTesto(context, _titolo(context)),
              MisureRiga.altezzaTesto(context, _numero(context))))
      .ceilToDouble();

  @override
  Widget build(BuildContext context) {
    final titolo = _titolo(context), numero = _numero(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 4),
      child: Semantics(
        header: true,
        child: Row(
          children: [
            Flexible(
              child: Text(t.titolo,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  strutStyle: MisureRiga.strut(titolo),
                  style: titolo),
            ),
            const SizedBox(width: 8),
            Text('${t.quante}',
                strutStyle: MisureRiga.strut(numero), style: numero),
          ],
        ),
      ),
    );
  }
}

/// Un filtro di categoria. Acceso ha il neon pieno, come sul PC.
class _Filtro extends StatelessWidget {
  final String testo;
  final bool scelto;
  final VoidCallback onTocco;
  const _Filtro({required this.testo, required this.scelto, required this.onTocco});

  @override
  Widget build(BuildContext context) {
    final k = context.cristallo;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Semantics(
        selected: scelto,
        button: true,
        child: Material(
          color: scelto ? k.neon2 : context.cPannello.withValues(alpha: .7),
          shape: StadiumBorder(
              side: BorderSide(color: scelto ? Colors.transparent : context.cBordo)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTocco,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13),
              child: Center(
                widthFactor: 1,
                child: Text(testo,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: scelto ? k.suNeon : context.cTesto)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
