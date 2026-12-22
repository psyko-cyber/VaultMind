/// Dove sta il vault sul dispositivo, e come ci arriva.
///
/// Sul telefono è un file nella cartella privata dell'app; nel browser è la
/// memoria del sito. Il *dove* lo decide `deposito.dart`; qui restano le
/// regole, uguali ovunque. Il vault è comunque cifrato: quel testo, da solo,
/// non serve a nulla.
library;

import 'dart:convert';

import 'deposito.dart';

/// Il vault sul dispositivo. Nome fisso: ce n'è uno solo.
const _vault = 'vault.json';

Future<bool> esisteVault() => esisteDeposito(_vault);

Future<String> leggiVault() async {
  final c = await leggiDeposito(_vault);
  // Chi chiama ha già controllato che ci sia: se manca, per l'utente è un
  // vault che non si legge, e VaultCorrupted dice la cosa giusta da fare.
  if (c == null) throw const FormatException('Il vault non c\'è più.');
  return c;
}

/// Segnalibro che ricorda se il vault è stato modificato QUI dopo l'ultimo
/// import. Un file che c'è o non c'è, invece di confrontare le date: gli
/// orologi si spostano, un file no.
///
/// Serve perché da quando il telefono scrive, reimportare un backup dal PC
/// può cancellare del lavoro fatto qui — ed è l'unico modo di perdere dati
/// prima che esista il sync (TODO §2).
const _segnalibro = 'modificato-in-locale';

Future<bool> modificatoInLocale() => esisteDeposito(_segnalibro);

/// Salva il vault cifrato **in modo atomico** (vedi `scriviDeposito`): se il
/// telefono muore a metà scrittura resta il vault vecchio, intero — mai mezzo
/// vault, che non si aprirebbe più e sarebbe l'unica copia.
Future<void> salvaVaultCifrato(String contenuto) async {
  if (!sembraUnVault(contenuto)) {
    // Difesa dell'ultimo istante: qui passa solo roba prodotta da cifraVault(),
    // ma sovrascrivere il vault con qualcosa che non è un vault è l'errore da
    // cui non si torna indietro.
    throw const FormatException('Rifiuto di salvare: non ha la forma di un vault.');
  }
  await scriviDeposito(_vault, contenuto);
  await scriviDeposito(_segnalibro, '');
}

/// Scrive il vault di un dispositivo che non ne aveva: la strada di chi usa
/// VaultMind **senza un PC**.
///
/// Si rifiuta se un vault c'è già. La schermata lo ha controllato prima, ma
/// nel frattempo può arrivare un backup da «Apri con», e un vault vuoto scritto
/// sopra uno pieno è la perdita da cui non si torna.
///
/// Niente segnalibro [modificatoInLocale]: un vault vuoto non ha lavoro da
/// proteggere, e importare un backup subito dopo non deve chiedere conferma.
/// Lo mette la prima voce salvata.
Future<void> creaVault(String contenuto) async {
  if (!sembraUnVault(contenuto)) {
    throw const FormatException('Rifiuto di salvare: non ha la forma di un vault.');
  }
  if (await esisteVault()) {
    throw const FormatException('Su questo dispositivo c\'è già un vault.');
  }
  await scriviDeposito(_vault, contenuto);
}

/// Verifica che il testo sia davvero un vault prima di salvarlo.
///
/// Senza questo controllo si potrebbe sovrascrivere il vault buono con un
/// file qualsiasi scelto per sbaglio — e sul telefono i file si scelgono da
/// elenchi in cui i nomi si somigliano tutti.
///
/// Guarda anche le misure, come `controlla_blob` del PC: fino alla 7.4 qui
/// passava `{"kdf":{"salt":1},"nonce":1,"ciphertext":1}`.
bool sembraUnVault(String contenuto) {
  try {
    final j = jsonDecode(contenuto) as Map;
    int misura(Object? b64) => base64.decode(b64 as String).length;
    return misura((j['kdf'] as Map)['salt']) >= 8 &&
        misura(j['nonce']) == 12 && // il nonce di GCM
        misura(j['ciphertext']) >= 16; // almeno il tag
  } catch (_) {
    return false;
  }
}

const _prefissoCopie = 'vault-precedente-';
const _prefissoSync = 'vault-sync-';

String _marca(DateTime q) {
  String d(int n, [int cifre = 2]) => n.toString().padLeft(cifre, '0');
  return '${q.year}${d(q.month)}${d(q.day)}-'
      '${d(q.hour)}${d(q.minute)}${d(q.second)}${d(q.millisecond, 3)}';
}

/// Mette da parte il vault prima che il sync ne prenda il posto, come fa il PC
/// (`copia_di_sicurezza`): se la fusione fa vincere la versione sbagliata —
/// basta un PC con l'orologio avanti — quella di qui non resterebbe da
/// nessuna parte. Una all'ora al massimo, e se ne tengono cinque: con un PC
/// collegato si adotta a ogni modifica.
Future<void> copiaPrimaDelSync({DateTime? adesso}) async {
  final ora = adesso ?? DateTime.now();
  final mie = (await copiePrecedenti())
      .where((c) => c.nome.startsWith(_prefissoSync))
      .toList();
  if (mie.isNotEmpty) {
    final eta = ora.difference(mie.first.quando);
    // `isNegative`: un orologio tornato indietro non deve bloccare le copie.
    if (!eta.isNegative && eta < const Duration(hours: 1)) return;
  }
  final attuale = await leggiDeposito(_vault);
  if (attuale == null) return;
  await scriviDeposito('$_prefissoSync${_marca(ora)}.json', attuale);
  for (final vecchia in mie.skip(4)) {
    try {
      await eliminaDeposito(vecchia.nome);
    } catch (_) {} // una copia in più non è un problema
  }
}

/// Una copia messa da parte da [importaVault] o da [copiaPrimaDelSync].
class CopiaVault {
  final String nome;
  final DateTime quando;
  const CopiaVault(this.nome, this.quando);

  /// Perché esiste, per chi deve scegliere.
  String get motivo =>
      nome.startsWith(_prefissoSync) ? 'prima di un sync' : 'prima di un import';
}

/// Le copie che ci sono, la più recente per prima.
Future<List<CopiaVault>> copiePrecedenti() async {
  final forma = RegExp('^(?:$_prefissoCopie|$_prefissoSync)'
      r'(\d{4})(\d\d)(\d\d)-(\d\d)(\d\d)(\d\d)?(\d{3})?\.json$');
  final copie = <CopiaVault>[];
  for (final nome in await nomiDeposito()) {
    final m = forma.firstMatch(nome);
    if (m == null) continue;
    int n(int i) => int.parse(m.group(i) ?? '0');
    copie.add(CopiaVault(nome, DateTime(n(1), n(2), n(3), n(4), n(5), n(6), n(7))));
  }
  return copie..sort((a, b) => b.quando.compareTo(a.quando));
}

/// Rimette al suo posto una copia. È un import come gli altri: anche il vault
/// di adesso viene messo da parte, quindi si può tornare indietro due volte.
Future<void> ripristinaCopia(CopiaVault copia) async {
  final c = await leggiDeposito(copia.nome);
  if (c == null) throw const FormatException('Quella copia non c\'è più.');
  await importaVault(c);
}

/// Salva un backup importato come vault del dispositivo.
///
/// Se ce n'era già uno, viene conservato di fianco con la data: sostituire il
/// vault è l'operazione più pericolosa dell'app, e senza una copia un import
/// sbagliato cancellerebbe l'unica cosa che conta.
Future<void> importaVault(String contenuto) async {
  if (!sembraUnVault(contenuto)) {
    throw const FormatException('Il file scelto non è un backup di VaultMind.');
  }
  final attuale = await leggiDeposito(_vault);
  if (attuale == contenuto) return; // è già lui: niente da mettere da parte
  if (attuale != null) {
    // Coi millesimi, e mai sopra una copia che c'è già: col solo minuto due
    // import di fila lasciavano come «copia» il primo file importato, e il
    // vault buono non c'era più da nessuna parte (pentest del 22/12/2026).
    var quando = DateTime.now();
    String nome() => '$_prefissoCopie${_marca(quando)}.json';

    while (await esisteDeposito(nome())) {
      quando = quando.add(const Duration(milliseconds: 1));
    }
    await scriviDeposito(nome(), attuale);
  }
  await scriviDeposito(_vault, contenuto);
  // Il vault arriva da fuori: quello che c'era di modificato qui è stato
  // sostituito, e il segnalibro riparte da zero.
  await eliminaDeposito(_segnalibro);
}

/// Toglie il vault da questo dispositivo, comprese le copie di sicurezza degli
/// import precedenti: lasciarne una in giro vanificherebbe la scelta.
/// Se il vault è nato qui e non esiste un backup, è la fine delle password:
/// lo deve dire la schermata, non questa funzione.
Future<void> eliminaVault() async {
  for (final nome in await nomiDeposito()) {
    if (nome.startsWith('vault')) {
      try {
        await eliminaDeposito(nome);
      } catch (_) {}
    }
  }
  // Senza vault il segnalibro non significa più niente, e lasciarlo farebbe
  // avvisare di modifiche locali al primo import del prossimo backup.
  try {
    await eliminaDeposito(_segnalibro);
  } catch (_) {}
}
