/// La sessione aperta: il vault decifrato, la chiave per riscriverlo, e tutte
/// le modifiche.
///
/// Esiste da quando il telefono **scrive** il vault e non si limita più a
/// leggerlo (04/08/2026). Prima bastava passare il [Vault] alla schermata: per
/// riscriverlo serve anche la chiave, che l'app buttava via subito dopo lo
/// sblocco.
///
/// La chiave vive **solo qui, solo in RAM, solo per questa sessione**: non
/// viene mai scritta da nessuna parte. L'unico posto in cui sopravvive è il
/// Keystore di Android, e solo se l'utente ha attivato l'impronta.
///
/// Ogni modifica passa da un metodo di questa classe, e ogni metodo salva
/// **prima** su disco e aggiorna la memoria **dopo**: se il salvataggio
/// fallisce, l'interfaccia non deve mostrare una modifica che sul vault non
/// c'è. Il contrario è il modo migliore per far credere a qualcuno di aver
/// salvato una password che non è mai stata scritta.
library;

import 'package:flutter/foundation.dart';

import 'archivio.dart';
import 'totp.dart';
import 'vault.dart';

/// Una modifica rifiutata per una ragione che ha senso spiegare all'utente
/// (nome vuoto, categoria che non esiste, doppione).
class ModificaRifiutata implements Exception {
  final String messaggio;
  const ModificaRifiutata(this.messaggio);
  @override
  String toString() => messaggio;
}

class Sessione extends ValueNotifier<Vault> {
  final Uint8List chiave;

  /// Dove finisce il vault cifrato. A parametro solo per i test: in
  /// `flutter test` la cartella dell'app non c'è, e il sync va provato con la
  /// sessione vera, non con una finta.
  final Future<void> Function(String cifrato) _scrivi;

  /// La copia prima di un sync. Coi test che scrivono altrove, niente.
  final Future<void> Function() _copia;

  Sessione(super.vault, this.chiave, {Future<void> Function(String cifrato)? scrivi})
      : _scrivi = scrivi ?? salvaVaultCifrato,
        _copia = scrivi == null ? copiaPrimaDelSync : (() async {});

  Vault get vault => value;

  // ------------------------------------------------------------ salvataggio

  /// Le modifiche si fanno **una alla volta**. Ognuna parte da [value], ci
  /// mette un attimo a cifrare e scrivere, e solo alla fine lo sostituisce: due
  /// insieme partirebbero dallo stesso vault, e la seconda cancellerebbe la
  /// prima. Succedeva salvando una voce mentre arrivava un sync: la voce
  /// risultava salvata e spariva (pentest del 22/12/2026).
  Future<void> _coda = Future.value();
  bool _chiusa = false;

  Future<T> _inFila<T>(Future<T> Function() lavoro) {
    if (_chiusa) {
      return Future.error(const ModificaRifiutata('Il vault è stato chiuso.'));
    }
    final fatto = _coda.then((_) => lavoro());
    _coda = fatto.then<void>((_) {}, onError: (_) {});
    return fatto;
  }

  /// Da qui in poi questa sessione non scrive più; quello che era già in fila
  /// finisce, e il Future torna quando ha finito.
  ///
  /// Va chiamata prima di eliminare o sostituire il vault: senza, un sync a
  /// metà lo riscriverebbe da capo — un vault cancellato che ricompare.
  Future<void> chiudi() {
    _chiusa = true;
    return _coda;
  }

  Future<void> _salva(Vault nuovo) async {
    await _scrivi(await cifraVault(nuovo, chiave));
    value = nuovo; // solo a disco a posto
  }

  /// Il testo cifrato del vault, per il backup da condividere.
  /// Non tocca il file: è la stessa cifratura, con un nonce suo.
  Future<String> testoCifrato() => cifraVault(value, chiave);

  /// Sostituisce il contenuto con quello arrivato dal PC, in **una sola
  /// scrittura**: non deve esistere un momento in cui il vault è mezzo
  /// aggiornato. Le chiavi sconosciute della radice restano dove sono.
  ///
  /// [attesa] è il vault che era stato mandato al PC: se nel frattempo è
  /// cambiato non si scrive niente e torna `false`, perché il risultato non
  /// contiene la modifica appena fatta qui.
  Future<bool> applicaFusione(
    List<Credenziale> voci,
    List<Lapide> lapidi,
    List<String> categorie, {
    Vault? attesa,
  }) =>
      _inFila(() async {
        if (attesa != null && !identical(value, attesa)) return false;
        await _copia(); // se non riesce, non si sovrascrive niente
        await _salva(value.con(credenziali: voci, lapidi: lapidi, categorie: categorie));
        return true;
      });

  /// Scrive (o toglie, con `null`) una chiave della radice del vault che non è
  /// una voce: è dove il sync tiene i PC collegati, cifrati come le password.
  Future<void> impostaRadice(String nome, Object? valore) => _inFila(() {
    if (const {'credentials', 'categories', 'deleted'}.contains(nome)) {
      throw ArgumentError('«$nome» non è una chiave libera della radice.');
    }
    final r = Map<String, dynamic>.from(value.extraRadice);
    if (valore == null) {
      r.remove(nome);
    } else {
      r[nome] = valore;
    }
    return _salva(value.con(extraRadice: r));
  });

  // -------------------------------------------------------------- categorie

  String? _registrata(String nome) {
    final n = normalizzaCategoria(nome).toLowerCase();
    if (n.isEmpty) return null;
    for (final c in value.categorie) {
      if (c.toLowerCase() == n) return c;
    }
    return null;
  }

  /// Crea una categoria vuota. Se esiste già (anche con altre maiuscole) non
  /// la duplica: restituisce quella.
  Future<String> creaCategoria(String nome) => _inFila(() async {
    final pulito = normalizzaCategoria(nome);
    if (pulito.isEmpty) {
      throw const ModificaRifiutata('Il nome della categoria non può essere vuoto.');
    }
    final esistente = _registrata(pulito);
    if (esistente != null) return esistente;
    await _salva(value.con(categorie: [...value.categorie, pulito]));
    return pulito;
  });

  Future<String> rinominaCategoria(String vecchia, String nuova) => _inFila(() async {
    final da = _registrata(vecchia);
    if (da == null) throw ModificaRifiutata('La categoria «$vecchia» non esiste.');
    final a = normalizzaCategoria(nuova);
    if (a.isEmpty) {
      throw const ModificaRifiutata('Il nome della categoria non può essere vuoto.');
    }
    final altra = _registrata(a);
    if (altra != null && altra != da) {
      throw ModificaRifiutata('Esiste già una categoria «$altra».');
    }
    await _salva(value.con(
      categorie: value.categorie.map((c) => c == da ? a : c).toList(),
      credenziali:
          value.credenziali.map((c) => c.categoria == da ? c.conCategoria(a) : c).toList(),
    ));
    return a;
  });

  /// Elimina la categoria. Le voci che ci stavano dentro **restano nel vault**,
  /// solo senza categoria: cancellare un raggruppamento non può cancellare le
  /// password che raggruppava.
  Future<int> eliminaCategoria(String nome) => _inFila(() async {
    final da = _registrata(nome);
    if (da == null) return 0;
    final liberate = value.credenziali.where((c) => c.categoria == da).length;
    await _salva(value.con(
      categorie: value.categorie.where((c) => c != da).toList(),
      credenziali:
          value.credenziali.map((c) => c.categoria == da ? c.conCategoria('') : c).toList(),
    ));
    return liberate;
  });

  /// Assegna la categoria a più voci in un colpo solo; nome vuoto la toglie.
  /// Una sola riscrittura del vault: cifrarlo per intero una volta per voce
  /// costerebbe come l'import quadratico che sul PC costava minuti.
  Future<int> assegnaCategoria(Iterable<int> ids, String nome) => _inFila(() async {
    final String cat;
    if (normalizzaCategoria(nome).isEmpty) {
      cat = '';
    } else {
      final trovata = _registrata(nome);
      if (trovata == null) {
        // Crearla al volo trasformerebbe un errore di battitura in una
        // categoria nuova, ed è proprio l'automatismo che non vogliamo.
        throw ModificaRifiutata('La categoria «$nome» non esiste.');
      }
      cat = trovata;
    }
    final voluti = ids.toSet();
    var toccate = 0;
    final nuove = value.credenziali.map((c) {
      if (voluti.contains(c.id) && c.categoria != cat) {
        toccate++;
        return c.conCategoria(cat);
      }
      return c;
    }).toList();
    if (toccate == 0) return 0; // niente da cambiare, niente da ri-cifrare
    await _salva(value.con(credenziali: nuove));
    return toccate;
  });

  // ------------------------------------------------------------------- voci

  int get _prossimoId =>
      value.credenziali.fold<int>(0, (m, c) => c.id > m ? c.id : m) + 1;

  /// I campi del tutto vuoti si scartano, l'ordine scelto dall'utente resta:
  /// non è estetica, è come vede la voce. Stessa regola di `_clean_fields`.
  List<Campo> _ripulisci(List<Campo> campi) => campi
      .map((c) => Campo(c.label.trim(), c.value))
      .where((c) => c.label.isNotEmpty || c.value.trim().isNotEmpty)
      .toList();

  Future<Credenziale> aggiungiVoce({
    required String titolo,
    required List<Campo> campi,
    List<String> tags = const [],
    bool critica = false,
    String categoria = '',
  }) => _inFila(() async {
    final t = titolo.trim();
    if (t.isEmpty) throw const ModificaRifiutata('Il titolo non può essere vuoto.');
    if (categoria.isNotEmpty && _registrata(categoria) == null) {
      throw ModificaRifiutata('La categoria «$categoria» non esiste.');
    }
    final voce = Credenziale(
      id: _prossimoId,
      title: t,
      tags: tags.map((x) => x.trim().toLowerCase()).where((x) => x.isNotEmpty).toList(),
      critical: critica,
      fields: _ripulisci(campi),
      categoria: _registrata(categoria) ?? '',
      // uid casuale e non ricavato dall'id: due dispositivi scollegati che
      // aggiungono una voce prendono entrambi lo stesso `id` (max+1), e al
      // primo sync una delle due sparirebbe.
      uid: uidNuovo(),
      mod: oraOra(),
    );
    // In testa, come fa il PC: l'ultima aggiunta è quella che si cerca.
    await _salva(value.con(credenziali: [voce, ...value.credenziali]));
    return voce;
  });

  /// Tante voci con **una sola** scrittura: l'export di un altro gestore ne
  /// porta centinaia, e cifrare il vault intero a ogni voce (Argon2 no, ma
  /// AES su un file che cresce sì) renderebbe l'import quadratico. È
  /// `add_many()` del PC, e finiscono nello stesso ordine: in testa, l'ultima
  /// riga del file per prima, come se fossero entrate una alla volta.
  ///
  /// Le voci senza titolo si scartano invece di fermare tutto: chi importa
  /// 300 voci non deve perderle per una riga storta. Restituisce quante ne ha
  /// scritte.
  Future<int> aggiungiVoci(
      Iterable<({String titolo, List<Campo> campi, List<String> tags})> voci) => _inFila(() async {
    var id = _prossimoId;
    final adesso = oraOra();
    final nuove = <Credenziale>[];
    for (final v in voci) {
      final t = v.titolo.trim();
      final campi = _ripulisci(v.campi);
      if (t.isEmpty || campi.isEmpty) continue;
      nuove.add(Credenziale(
        id: id++,
        title: t,
        tags: v.tags.map((x) => x.trim().toLowerCase()).where((x) => x.isNotEmpty).toList(),
        critical: false,
        fields: campi,
        categoria: '',
        uid: uidNuovo(), // casuale: vedi aggiungiVoce()
        mod: adesso,
      ));
    }
    if (nuove.isEmpty) return 0;
    await _salva(value.con(
        credenziali: [...nuove.reversed, ...value.credenziali]));
    return nuove.length;
  });

  /// [uid] dice quale voce si intendeva davvero. Gli `id` cambiano: il primo
  /// sync dà al telefono quelli del PC, e una scheda rimasta aperta in quel
  /// momento salvava il suo contenuto **sopra un'altra voce**.
  Future<void> modificaVoce(
    int id, {
    required String titolo,
    required List<Campo> campi,
    required List<String> tags,
    required bool critica,
    required String categoria,
    String? uid,
  }) => _inFila(() async {
    final t = titolo.trim();
    if (t.isEmpty) throw const ModificaRifiutata('Il titolo non può essere vuoto.');
    if (categoria.isNotEmpty && _registrata(categoria) == null) {
      throw ModificaRifiutata('La categoria «$categoria» non esiste.');
    }
    var trovata = false;
    final nuove = value.credenziali.map((c) {
      if (uid != null ? c.uid != uid : c.id != id) return c;
      trovata = true;
      // modificata() conserva uid e i campi sconosciuti, e fa avanzare il
      // contatore: senza, il sync non si accorgerebbe della modifica.
      return c.modificata(
        title: t,
        tags: tags.map((x) => x.trim().toLowerCase()).where((x) => x.isNotEmpty).toList(),
        critical: critica,
        fields: _ripulisci(campi),
        categoria: _registrata(categoria) ?? '',
      );
    }).toList();
    if (!trovata) throw const ModificaRifiutata('Voce non trovata.');
    await _salva(value.con(credenziali: nuove));
  });

  /// Toglie la voce e ne lascia la lapide: senza, l'altro dispositivo — che
  /// ce l'ha ancora — la rimanderebbe indietro al primo sync.
  /// [uid] come in [modificaVoce].
  Future<void> eliminaVoce(int id, {String? uid}) => _inFila(() async {
        final vero = uid == null
            ? id
            : value.credenziali.where((c) => c.uid == uid).firstOrNull?.id;
        if (vero == null) return; // l'ha già tolta l'altro dispositivo
        await _salva(value.senzaVoce(vero));
      });

  /// Le 2FA di un QR di esportazione, in **una** scrittura.
  ///
  /// Ogni secret va nella voce del suo conto solo se è chiaro qual è
  /// ([vocePerOtp]), altrimenti nasce una voce nuova. Non si toglie e non si
  /// sostituisce mai un campo: chi importa spesso subito dopo svuota
  /// l'autenticatore, e un secret sovrascritto non torna più.
  Future<({int accorpati, int creati, int gia, int saltati})> aggiungiOtp(
          Iterable<DatiOtp> conti) =>
      _inFila(() async {
        String nudo(String s) => s.toUpperCase().replaceAll(RegExp(r'[\s=-]'), '');
        var accorpati = 0, creati = 0, gia = 0, saltati = 0;
        var voci = value.credenziali;
        var id = _prossimoId;
        for (final d in conti) {
          if (!d.standard) {
            // Non si importa in silenzio una 2FA che darà codici sempre
            // rifiutati: in blocco non si può nemmeno chiedere venti volte.
            saltati++;
            continue;
          }
          if (voci.any((c) => c.fields.any((f) =>
              etichettaSembraOtp(f.label) && nudo(f.value) == nudo(d.secret)))) {
            gia++; // lo stesso QR letto due volte
            continue;
          }
          final campo = Campo('OTP (2FA)', d.secret);
          final sua = vocePerOtp(voci, d.issuer, d.nome);
          if (sua != null) {
            voci = [
              for (final c in voci)
                identical(c, sua)
                    ? c.modificata(
                        title: c.title,
                        tags: c.tags,
                        critical: c.critical,
                        fields: [...c.fields, campo],
                        categoria: c.categoria,
                      )
                    : c
            ];
            accorpati++;
          } else {
            voci = [
              Credenziale(
                id: id++,
                title: d.titoloProposto.isEmpty ? 'Account 2FA' : d.titoloProposto,
                tags: const [],
                critical: false,
                fields: [campo],
                uid: uidNuovo(),
                mod: oraOra(),
              ),
              ...voci
            ];
            creati++;
          }
        }
        if (accorpati + creati > 0) await _salva(value.con(credenziali: voci));
        return (accorpati: accorpati, creati: creati, gia: gia, saltati: saltati);
      });
}
