// tk-clienti e tk-note in coppia attraverso lo spazio Google comune (stesso progetto, stesso appDataFolder).
// FILE IDENTICO nelle due app (tk-clienti-app e tk-note-app); tk_coppia_nuvola.py dei programmi fa le stesse cose
// con gli stessi file, così telefoni e computer si parlano.
//
// - presenza-<app>-<dispositivo>.json: chi c'è e dove (app, versione, piattaforma, nome del dispositivo, quando).
// - coppia-<app destinataria>-<id>.json, col PDF accanto (.pdf): un messaggio da eseguire una volta sola.
// - coppia-rubrica-<app>.json: i clienti di quell'app (uno per app, lo scrivono tutti i suoi dispositivi), così
//   compaiono da soli anche nell'altra; «visti» = i clienti dell'altra app già passati di qui.
//
// Ogni app cancella solo i file suoi: la sua presenza e i messaggi indirizzati a lei. Un messaggio lo prende chi
// riesce a cancellarne il file: se lo stanno leggendo due dispositivi insieme, uno solo lo esegue.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

class FileCoppia {
  FileCoppia(this.id, this.nome, this.cambiato);
  final String id, nome;
  final DateTime cambiato;
}

/// Lo spazio online visto dalla coppia (Google Drive; nelle prove uno finto).
abstract class CasellaCoppia {
  /// I file che cominciano con «presenza-» o «coppia-».
  Future<List<FileCoppia>> elencoCoppia();
  Future<List<int>> leggiCoppia(FileCoppia f);
  Future<void> caricaCoppia(String nome, List<int> dati, {FileCoppia? esistente});

  /// Falso se il file non c'era più (l'ha già preso un altro dispositivo).
  Future<bool> eliminaCoppia(FileCoppia f);
}

/// Dove l'app tiene i suoi appunti sulla coppia (nelle app: SharedPreferences).
abstract class MemoriaCoppia {
  String coppiaLeggi(String chiave);
  Future<void> coppiaScrivi(String chiave, String valore);
}

const giorniPresenza = 60, giorniMessaggi = 30;
const _giorno = 24 * 3600 * 1000;
const _rinnovaPresenza = 20 * 3600 * 1000;

String altraApp(String app) => app == 'tk-clienti' ? 'tk-note' : 'tk-clienti';

String nuovoIdMessaggio() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

/// I campi di un cliente nella rubrica e nei messaggi: uid (qui), rif (nell'altra app, se si sa), i contatti,
/// gli altri dati del cliente (`campi`: righe «Nome: valore», es. «Targa: AB123CD») e `agg`, l'ultima modifica del
/// cliente (ms): gli altri dati più recenti sostituiscono quelli vecchi dell'altra app (i km cambiano). Dal 12/12 le
/// vetture del cliente (più d'una, separate da una riga vuota) viaggiano in `mezzi`; `campi` resta vuoto.
const campiRubrica = ['uid', 'rif', 'nome', 'telefono', 'email', 'indirizzo', 'campi', 'mezzi', 'agg'];

/// I campi dell'intestazione dell'attività (stampe e PDF), uguali in tk-clienti e tk-note. Viaggia nella rubrica
/// con `agg` (ultima modifica): vince la più recente, fra le due app e fra i dispositivi.
const campiIntestazione = [
  'ragioneSociale', 'indirizzo', 'cap', 'citta', 'provincia', 'piva', 'codiceFiscale',
  'telefono', 'email', 'pec', 'sito', 'iban', 'noteFooter',
];

/// Impronta corta di un testo (FNV-1a 32 bit), per sapere se la rubrica è cambiata.
String improntaCoppia(String testo) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(testo)) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

/// La rubrica di un'app per il giro: i suoi clienti e cosa fare con quelli dell'altra.
class RubricaCoppia {
  RubricaCoppia({required this.mia, required this.arriva, this.intestazione, this.nuovaIntestazione});

  /// La mia intestazione dell'attività: i [campiIntestazione] più `agg` (ms dell'ultima modifica, «0» = mai scritta).
  final Map<String, String> Function()? intestazione;

  /// Ne è arrivata una più recente (dall'altra app o da un altro mio dispositivo): si salva così com'è.
  final Future<void> Function(Map<String, String> intestazione)? nuovaIntestazione;

  /// I miei clienti, con i [campiRubrica].
  final List<Map<String, String>> Function() mia;

  /// Un cliente dell'altra app. [nuovo] = mai visto qui: si crea se manca. Già visto: si collega e si completa
  /// solo se c'è ancora (se l'utente l'ha cancellato qui non torna).
  final Future<void> Function(Map<String, String> cliente, {required bool nuovo}) arriva;
}

class Presenza {
  Presenza({
    required this.app,
    required this.dispositivo,
    required this.nome,
    required this.piattaforma,
    required this.versione,
    required this.quando,
  });

  final String app, dispositivo, nome, piattaforma, versione;
  final int quando;

  Map<String, Object?> get json => {
        'app': app,
        'formato': 1,
        'dispositivo': dispositivo,
        'nome': nome,
        'piattaforma': piattaforma,
        'versione': versione,
        'quando': quando,
      };

  static Presenza? da(Object? m) {
    if (m is! Map || m['app'] is! String || m['dispositivo'] is! String) return null;
    String s(String k) => '${m[k] ?? ''}';
    final q = m['quando'];
    return Presenza(
        app: s('app'),
        dispositivo: s('dispositivo'),
        nome: s('nome'),
        piattaforma: s('piattaforma'),
        versione: s('versione'),
        quando: q is num ? q.toInt() : 0);
  }
}

/// «oggi», «ieri», «3 giorni fa».
String quandoFa(int ms, int ora) {
  final oggi = DateTime.fromMillisecondsSinceEpoch(ora);
  final allora = DateTime.fromMillisecondsSinceEpoch(ms);
  final giorni = DateTime(oggi.year, oggi.month, oggi.day).difference(DateTime(allora.year, allora.month, allora.day)).inDays;
  return giorni <= 0 ? 'oggi' : giorni == 1 ? 'ieri' : '$giorni giorni fa';
}

const _mesiCoppia = ['gen', 'feb', 'mar', 'apr', 'mag', 'giu', 'lug', 'ago', 'set', 'ott', 'nov', 'dic'];

/// «5 dic 2026, 20:49»: la stessa data nelle card «Google Drive» e «In coppia» di tutte le app.
String dataOraCoppia(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String due(int n) => n.toString().padLeft(2, '0');
  return '${d.day} ${_mesiCoppia[d.month - 1]} ${d.year}, ${due(d.hour)}:${due(d.minute)}';
}

/// «PC ufficio (oggi), iPhone (3 giorni fa)».
String descriviPresenze(List<Presenza> p, int ora) =>
    p.map((x) => '${x.nome.isEmpty ? x.piattaforma : x.nome} (${quandoFa(x.quando, ora)})').join(', ');

class CoppiaNuvola {
  CoppiaNuvola(
    this.casella,
    this.memoria, {
    required this.app,
    required this.dispositivo,
    required this.nome,
    required this.piattaforma,
    required this.versione,
    required this.temp,
    int Function()? ora,
  }) : ora = ora ?? (() => DateTime.now().millisecondsSinceEpoch);

  final CasellaCoppia casella;
  final MemoriaCoppia memoria;
  final String app, dispositivo, nome, piattaforma, versione;
  final Directory temp;
  final int Function() ora;

  String get altra => altraApp(app);
  String get _miaPresenza => 'presenza-$app-$dispositivo.json';
  String get _miaRubrica => 'coppia-rubrica-$app.json';

  /// Le presenze dell'altra app negli ultimi 60 giorni, dalla più recente (senza chiedere a Internet).
  static List<Presenza> presenze(MemoriaCoppia m, {int? ora}) {
    final adesso = ora ?? DateTime.now().millisecondsSinceEpoch;
    // l'altra app su questo stesso dispositivo non è «altrove» (stesso nome e stessa piattaforma)
    List<String>? io;
    try {
      final j = jsonDecode(m.coppiaLeggi('coppia_presenza').split('\n').first);
      if (j is List && j.length >= 2) io = ['${j[0]}', '${j[1]}'];
    } catch (_) {}
    final out = <Presenza>[];
    for (final v in _mappa(m.coppiaLeggi('coppia_altre')).values) {
      final p = v is Map ? Presenza.da(v['p']) : null;
      if (p != null && io != null && p.nome == io[0] && p.piattaforma == io[1]) continue;
      if (p != null && adesso - p.quando <= giorniPresenza * _giorno) out.add(p);
    }
    return out..sort((a, b) => b.quando.compareTo(a.quando));
  }

  static Map<String, Object?> _mappa(String t) {
    try {
      final j = jsonDecode(t);
      return j is Map ? j.cast<String, Object?>() : {};
    } catch (_) {
      return {};
    }
  }

  static List<String> _elenco(String t) {
    try {
      final j = jsonDecode(t);
      return j is List ? [for (final x in j) '$x'] : [];
    } catch (_) {
      return [];
    }
  }

  /// A ogni sincronizzazione: la mia presenza, quelle dell'altra app e i messaggi arrivati.
  /// [esegui] riceve il messaggio (col «percorso» del PDF scaricato, se c'è) e gestisce da sé i suoi errori.
  /// Restituisce quanti messaggi sono stati eseguiti.
  /// Con [rubrica] i clienti delle due app si scambiano da soli.
  Future<int> giro(Future<void> Function(Map<String, String> m) esegui, {RubricaCoppia? rubrica}) async {
    final files = await casella.elencoCoppia();
    final adesso = ora();
    int t(FileCoppia f) => f.cambiato.millisecondsSinceEpoch;

    // 1. dove c'è l'altra app (un file si rilegge solo se è cambiato)
    final vecchie = _mappa(memoria.coppiaLeggi('coppia_altre'));
    final nuove = <String, Object?>{};
    for (final f in files.where((f) => f.nome.startsWith('presenza-$altra-') && f.nome.endsWith('.json'))) {
      final gia = vecchie[f.nome];
      if (gia is Map && gia['t'] == t(f)) {
        nuove[f.nome] = gia;
        continue;
      }
      if (adesso - t(f) > giorniPresenza * _giorno) continue;
      try {
        final p = Presenza.da(jsonDecode(utf8.decode(await casella.leggiCoppia(f))));
        if (p != null && p.app == altra) nuove[f.nome] = {'t': t(f), 'p': p.json};
      } catch (_) {}
    }
    await memoria.coppiaScrivi('coppia_altre', jsonEncode(nuove));

    // 2. la mia presenza: si riscrive se è cambiata, se manca o una volta al giorno
    final mia = files.where((f) => f.nome == _miaPresenza).firstOrNull;
    final firma = jsonEncode([nome, piattaforma, versione]);
    final scritta = memoria.coppiaLeggi('coppia_presenza').split('\n');
    final quando = scritta.length == 2 ? int.tryParse(scritta[1]) ?? 0 : 0;
    if (mia == null || scritta.first != firma || adesso - quando > _rinnovaPresenza) {
      final p = Presenza(
          app: app, dispositivo: dispositivo, nome: nome, piattaforma: piattaforma, versione: versione, quando: adesso);
      await casella.caricaCoppia(_miaPresenza, utf8.encode(jsonEncode(p.json)), esistente: mia);
      await memoria.coppiaScrivi('coppia_presenza', '$firma\n$adesso');
    }
    // dispositivi della mia app spariti da più di 60 giorni
    for (final f in files.where((f) => f.nome.startsWith('presenza-$app-') && f.nome != _miaPresenza)) {
      if (adesso - t(f) > giorniPresenza * _giorno) await casella.eliminaCoppia(f);
    }

    // 3. i messaggi per me, dal più vecchio
    final prefisso = 'coppia-$app-';
    final pdf = {for (final f in files) if (f.nome.startsWith(prefisso) && f.nome.endsWith('.pdf')) f.nome: f};
    final fatti = _elenco(memoria.coppiaLeggi('coppia_fatti'));
    final messaggi = files.where((f) => f.nome.startsWith(prefisso) && f.nome.endsWith('.json')).toList()
      ..sort((a, b) => a.cambiato.compareTo(b.cambiato));
    var eseguiti = 0;
    for (final f in messaggi) {
      final id = f.nome.substring(prefisso.length, f.nome.length - 5);
      final allegato = pdf.remove('$prefisso$id.pdf');
      if (adesso - t(f) > giorniMessaggi * _giorno || fatti.contains(id)) {
        await casella.eliminaCoppia(f);
        if (allegato != null) await casella.eliminaCoppia(allegato);
        continue;
      }
      Map<String, String> m;
      try {
        final j = jsonDecode(utf8.decode(await casella.leggiCoppia(f))) as Map;
        m = {for (final e in j.entries) '${e.key}': '${e.value ?? ''}'};
      } catch (_) {
        await casella.eliminaCoppia(f); // illeggibile: non si potrà mai eseguire
        if (allegato != null) await casella.eliminaCoppia(allegato);
        continue;
      }
      if (m['formato'] != '1') continue; // di una versione più nuova: lo prenderà un dispositivo aggiornato
      File? scaricato;
      if (allegato != null) {
        await temp.create(recursive: true);
        scaricato = File('${temp.path}${Platform.pathSeparator}coppia-$id.pdf');
        await scaricato.writeAsBytes(await casella.leggiCoppia(allegato), flush: true);
      }
      // lo prende chi riesce a cancellarlo
      if (!await casella.eliminaCoppia(f)) {
        if (scaricato != null && scaricato.existsSync()) await scaricato.delete();
        continue;
      }
      fatti.add(id);
      await memoria.coppiaScrivi(
          'coppia_fatti', jsonEncode(fatti.length > 300 ? fatti.sublist(fatti.length - 300) : fatti));
      try {
        await esegui({...m, 'percorso': ?scaricato?.path});
        eseguiti++;
      } catch (_) {
        // chi esegue avvisa da sé
      } finally {
        if (allegato != null) await casella.eliminaCoppia(allegato);
        if (scaricato != null && scaricato.existsSync()) await scaricato.delete();
      }
    }
    // PDF rimasti senza messaggio da più di un giorno
    for (final f in pdf.values) {
      if (adesso - t(f) > _giorno) await casella.eliminaCoppia(f);
    }

    // 4. la rubrica: i clienti dell'altra app compaiono qui, i miei là
    if (rubrica != null) await _rubrica(files, rubrica);
    return eseguiti;
  }

  Future<void> _rubrica(List<FileCoppia> files, RubricaCoppia r) async {
    int t(FileCoppia f) => f.cambiato.millisecondsSinceEpoch;
    final visti = _elenco(memoria.coppiaLeggi('coppia_rubrica_visti')).toSet();
    // l'intestazione più recente fra la mia, quella degli altri miei dispositivi e quella dell'altra app
    final arrivate = <Map<String, String>>[];
    void prendiIntestazione(Object? j) {
      final x = j is Map ? j['intestazione'] : null;
      if (x is Map) arrivate.add({for (final k in [...campiIntestazione, 'agg']) k: '${x[k] ?? ''}'.trim()});
    }

    // i «visti» degli altri miei dispositivi
    final mio = files.where((f) => f.nome == _miaRubrica).firstOrNull;
    if (mio != null && '${t(mio)}' != memoria.coppiaLeggi('coppia_rubrica_mia_t')) {
      try {
        final j = jsonDecode(utf8.decode(await casella.leggiCoppia(mio)));
        prendiIntestazione(j);
        if (j is Map && j['visti'] is List) visti.addAll([for (final x in j['visti'] as List) '$x']);
        await memoria.coppiaScrivi('coppia_rubrica_mia_t', '${t(mio)}');
      } catch (_) {}
    }
    // i clienti dell'altra app (solo se il file è cambiato)
    final sua = files.where((f) => f.nome == 'coppia-rubrica-$altra.json').firstOrNull;
    if (sua != null && '${t(sua)}' != memoria.coppiaLeggi('coppia_rubrica_sua_t')) {
      var tutto = true;
      try {
        final j = jsonDecode(utf8.decode(await casella.leggiCoppia(sua)));
        prendiIntestazione(j);
        final clienti = j is Map && '${j['formato']}' == '1' && j['clienti'] is List ? j['clienti'] as List : const [];
        for (final c in clienti) {
          if (c is! Map) continue;
          final m = {for (final k in campiRubrica) k: '${c[k] ?? ''}'.trim()};
          final uid = m['uid']!;
          if (uid.isEmpty) continue;
          try {
            await r.arriva(m, nuovo: !visti.contains(uid));
            visti.add(uid);
          } catch (_) {
            tutto = false;
          }
        }
      } catch (_) {
        tutto = false;
      }
      if (tutto) await memoria.coppiaScrivi('coppia_rubrica_sua_t', '${t(sua)}');
    }
    final elencoVisti = visti.toList()..sort();
    await memoria.coppiaScrivi('coppia_rubrica_visti', jsonEncode(elencoVisti));
    if (r.intestazione != null && r.nuovaIntestazione != null) {
      final miaAgg = int.tryParse(r.intestazione!()['agg'] ?? '') ?? 0;
      Map<String, String>? nuova;
      for (final x in arrivate) {
        final agg = int.tryParse(x['agg'] ?? '') ?? 0;
        if (agg > (int.tryParse(nuova?['agg'] ?? '') ?? miaAgg)) nuova = x;
      }
      if (nuova != null) {
        try {
          await r.nuovaIntestazione!(nuova);
        } catch (_) {}
      }
    }
    // la mia rubrica: si riscrive solo se è cambiata
    final intestazione = r.intestazione?.call();
    final contenuto = jsonEncode({
      'formato': 1,
      'app': app,
      'clienti': [
        for (final c in r.mia()) {for (final k in campiRubrica) k: c[k] ?? ''}
      ],
      'visti': elencoVisti,
      if (intestazione != null && (int.tryParse(intestazione['agg'] ?? '') ?? 0) > 0)
        'intestazione': {for (final k in [...campiIntestazione, 'agg']) k: intestazione[k] ?? ''},
    });
    final firma = improntaCoppia(contenuto);
    if (mio == null || memoria.coppiaLeggi('coppia_rubrica_firma') != firma) {
      await casella.caricaCoppia(_miaRubrica, utf8.encode(contenuto), esistente: mio);
      await memoria.coppiaScrivi('coppia_rubrica_firma', firma);
    }
  }

  /// Manda un messaggio all'altra app su un altro dispositivo; [pdf] viaggia accanto. Restituisce l'id.
  Future<String> manda(Map<String, String> dati, {File? pdf}) async {
    final id = nuovoIdMessaggio();
    final m = {
      ...dati,
      'formato': '1',
      'id': id,
      'da': app,
      'a': altra,
      'creato': '${ora()}',
      'dispositivo': nome,
      if (pdf != null) 'pdf': '1',
    }..remove('percorso');
    // prima il PDF, poi il messaggio che ne parla
    if (pdf != null) await casella.caricaCoppia('coppia-$altra-$id.pdf', await pdf.readAsBytes());
    await casella.caricaCoppia('coppia-$altra-$id.json', utf8.encode(jsonEncode(m)));
    return id;
  }

  /// Scollegando Google: la mia presenza sparisce, così l'altra app non mi manda più niente qui.
  Future<void> togliPresenza() async {
    for (final f in await casella.elencoCoppia()) {
      if (f.nome == _miaPresenza) await casella.eliminaCoppia(f);
    }
    await memoria.coppiaScrivi('coppia_presenza', '');
  }

  /// «Scollega e cancella»: tutti i file della coppia che sono di questa app.
  Future<void> svuota() async {
    for (final f in await casella.elencoCoppia()) {
      if (f.nome.startsWith('presenza-$app-') || f.nome.startsWith('coppia-$app-') || f.nome == _miaRubrica) {
        await casella.eliminaCoppia(f);
      }
    }
    await memoria.coppiaScrivi('coppia_presenza', '');
    await memoria.coppiaScrivi('coppia_rubrica_firma', '');
  }
}

/// Ultimo messaggio mandato o ricevuto, per il riquadro «In coppia»: «testo\nquando».
Future<void> ricordaCoppia(MemoriaCoppia m, String chiave, String testo, {int? ora}) =>
    m.coppiaScrivi(chiave, '${testo.replaceAll('\n', ' ')}\n${ora ?? DateTime.now().millisecondsSinceEpoch}');

(String, int)? ricordoCoppia(MemoriaCoppia m, String chiave) {
  final v = m.coppiaLeggi(chiave).split('\n');
  if (v.length != 2 || v[0].isEmpty) return null;
  return (v[0], int.tryParse(v[1]) ?? 0);
}

/// «Lo sapevi che…»: in `coppia_sapevi` l'inizio dell'uso (ms), poi «inizio\nchiuso» dopo la prima chiusura, «mai» alla fine.
const giorniPrimaDelSapevi = 3, giorniPromemoriaSapevi = 30;

/// Se mostrare il riquadro: l'altra app non c'è da nessuna parte ([altraCe] falso), almeno 3 giorni d'uso,
/// e se è già stato chiuso una volta solo dopo 30 giorni. La prima volta segna l'inizio e non lo mostra.
Future<bool> sapeviDaMostrare(MemoriaCoppia m, {required bool altraCe, int? ora}) async {
  final adesso = ora ?? DateTime.now().millisecondsSinceEpoch;
  final v = m.coppiaLeggi('coppia_sapevi');
  if (v == 'mai') return false;
  final p = v.split('\n');
  final inizio = int.tryParse(p[0]);
  if (inizio == null) {
    await m.coppiaScrivi('coppia_sapevi', '$adesso');
    return false;
  }
  if (altraCe || adesso - inizio < giorniPrimaDelSapevi * _giorno) return false;
  if (p.length < 2) return true;
  return adesso - (int.tryParse(p[1]) ?? adesso) >= giorniPromemoriaSapevi * _giorno;
}

/// Chiuso con la X o con «Scaricala»: la prima volta torna dopo 30 giorni, la seconda mai più. [mai] = «Non mostrarlo più».
Future<void> sapeviChiuso(MemoriaCoppia m, {bool mai = false, int? ora}) {
  final adesso = ora ?? DateTime.now().millisecondsSinceEpoch;
  final p = m.coppiaLeggi('coppia_sapevi').split('\n');
  final inizio = int.tryParse(p[0]) ?? adesso;
  return m.coppiaScrivi('coppia_sapevi', mai || p.length > 1 ? 'mai' : '$inizio\n$adesso');
}
