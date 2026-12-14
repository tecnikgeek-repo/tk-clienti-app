// Sincronizzazione con Google Drive: lo stesso motore di tk-note. Ogni dispositivo scrive il SUO file
// («clienti-dati-<dispositivo>.json») con tutti i suoi dati e legge quelli degli altri, così due dispositivi non si
// cancellano a vicenda. Di ogni cosa vale l'ultima modifica (updatedAt), cosa per cosa, mai il file intero.
// Le cancellazioni restano fra gli «eliminati», così un altro dispositivo non le fa ricomparire.
//
// Chi è chi su tutti i dispositivi: clienti, preventivi e movimenti col loro uid; gli articoli col codice (è già unico).
// Lo spazio su Drive è comune con tk-note (stesso progetto Google): si leggono e si cancellano SOLO i file «clienti-».
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'archivio.dart';
import 'formati.dart';
import 'modelli.dart';

class FileNuvola {
  FileNuvola(this.id, this.nome, this.cambiato);
  final String id, nome;
  final DateTime cambiato;
}

/// Lo spazio online (Google Drive; nelle prove uno finto).
abstract class Nuvola {
  Future<List<FileNuvola>> elenco();
  Future<String> leggiTesto(FileNuvola f);

  /// Scrive un file; [esistente] = quello da sostituire.
  Future<void> carica(String nome, File f, {FileNuvola? esistente});
  Future<void> elimina(FileNuvola f);
}

/// Quello che la sincronizzazione legge e scrive fuori dal database (nell'app: le Impostazioni).
abstract class MemoriaSincro {
  Intestazione get intestazione;
  ConfigCommissione get commissione;
  int get aggIntestazione;
  int get aggCommissione;
  Future<void> salvaIntestazione(Intestazione i, {int? agg});
  Future<void> salvaCommissione(ConfigCommissione c, {int? agg});

  /// I dati degli articoli scelti e le colonne in più dei listini (Impostazioni › Dati degli articoli).
  List<String> get campiListino;
  List<String> get colonneListino;
  int get aggListino;
  Future<void> salvaListinoDaAltri(List<String> campi, List<String> colonne, int agg);
  Map<String, int> get driveLetti;
  String get driveImpronta;
  Future<void> salvaDriveLetti(Map<String, int> letti, String impronta);
}

const prefissoFile = 'clienti-dati-';
const _app = 'tk-clienti';
const _formato = 1;

class SincroClienti {
  SincroClienti(this.a, this.imp, this.nuvola, this.dispositivo, this.temp);

  final Archivio a;
  final MemoriaSincro imp;
  final Nuvola nuvola;
  final String dispositivo;
  final Directory temp;

  String get mioFile => '$prefissoFile$dispositivo.json';

  /// Dopo [esegui]: quanti altri dispositivi scrivono su questo spazio e quando l'ultimo l'ha fatto.
  int altri = 0;
  DateTime? ultimoAltri;

  static Map<String, Object?> _senza(Map<String, Object?> r, List<String> via) =>
      Map<String, Object?>.of(r)..removeWhere((k, _) => via.contains(k));

  /// Tutti i dati di questo dispositivo, sempre nello stesso ordine (stesso contenuto = stesso file).
  Future<Map<String, Object?>> stato() async {
    final db = a.db;
    final clienti = await db.query('clienti', orderBy: 'uid');
    final uidCliente = {for (final r in clienti) r['id']: r['uid']};
    final articoli = await db.query('articoli', orderBy: 'codice');
    final codiceArticolo = {for (final r in articoli) r['id']: r['codice']};
    final righe = <Object?, List<Map<String, Object?>>>{};
    for (final r in await db.query('righe_preventivo', orderBy: 'preventivoId, ordine')) {
      (righe[r['preventivoId']] ??= []).add({
        ..._senza(r, ['id', 'preventivoId', 'articoloId']),
        'articolo': codiceArticolo[r['articoloId']],
      });
    }
    final elim = Map.fromEntries(a.eliminati.entries.toList()..sort((x, y) => x.key.compareTo(y.key)));
    return {
      'app': _app,
      'formato': _formato,
      'clienti': [for (final r in clienti) _senza(r, ['id'])],
      // «campi» (le colonne in più del listino) solo se ci sono: il file resta quello di prima per chi non le ha
      'articoli': [
        for (final r in articoli) _senza(r, ['id', if ('${r['campi'] ?? ''}'.isEmpty) 'campi']),
      ],
      'preventivi': [
        for (final r in await db.query('preventivi', orderBy: 'uid'))
          {
            ..._senza(r, ['id', 'clienteId']),
            'cliente': uidCliente[r['clienteId']],
            'righe': righe[r['id']] ?? const [],
          }
      ],
      'movimenti': [
        for (final r in await db.query('movimenti_magazzino', orderBy: 'uid'))
          {..._senza(r, ['id', 'articoloId']), 'articolo': codiceArticolo[r['articoloId']]}
      ],
      'intestazione': {...imp.intestazione.perJson(), 'agg': imp.aggIntestazione},
      'commissione': {
        'percentuale': imp.commissione.percentualeDefault,
        'base': imp.commissione.baseCalcolo,
        'agg': imp.aggCommissione,
      },
      // la scelta dei dati degli articoli: solo da quando qualcuno l'ha toccata (il file resta quello di prima)
      if (imp.aggListino > 0)
        'listino': {'campi': imp.campiListino, 'colonne': imp.colonneListino, 'agg': imp.aggListino},
      'eliminati': elim,
    };
  }

  Future<void> esegui() async {
    final files = await nuvola.elenco();
    final degliAltri = files.where((f) => f.nome.startsWith(prefissoFile) && f.nome != mioFile).toList();
    altri = degliAltri.length;
    ultimoAltri = degliAltri.isEmpty ? null : degliAltri.map((f) => f.cambiato).reduce((x, y) => x.isAfter(y) ? x : y);
    final letti = imp.driveLetti;
    final stati = <Map<String, dynamic>>[];
    for (final f in degliAltri) {
      // già unito così com'è: non serve rileggerlo
      if (letti[f.nome] == f.cambiato.millisecondsSinceEpoch) continue;
      final m = jsonDecode(await nuvola.leggiTesto(f)) as Map<String, dynamic>;
      // una versione futura dell'app: non la capisco, quindi non tocco niente
      if (m['app'] != _app || m['formato'] != _formato) {
        throw 'Aggiorna tk-clienti: un altro dispositivo ha una versione più nuova.';
      }
      stati.add(m);
    }
    for (final m in stati) {
      await unisci(m);
    }
    if (stati.isNotEmpty) await a.ricarica();

    final testo = jsonEncode(await stato());
    final impronta = sha256.convert(utf8.encode(testo)).toString();
    final esistente = files.where((f) => f.nome == mioFile).firstOrNull;
    if (esistente == null || impronta != imp.driveImpronta) {
      final mio = File(p.join(temp.path, mioFile));
      await mio.writeAsString(testo, flush: true);
      try {
        await nuvola.carica(mioFile, mio, esistente: esistente);
      } finally {
        await mio.delete();
      }
    }
    await imp.salvaDriveLetti({for (final f in degliAltri) f.nome: f.cambiato.millisecondsSinceEpoch}, impronta);
  }

  /// Elimina quello che tk-clienti tiene online (solo i suoi file: lo spazio è comune con tk-note).
  Future<void> svuota() async {
    for (final f in await nuvola.elenco()) {
      if (f.nome.startsWith(prefissoFile)) await nuvola.elimina(f);
    }
    await imp.salvaDriveLetti(const {}, '');
  }

  // ───────────────────────── unione ─────────────────────────

  static int _n(Object? v) => v is num ? v.toInt() : 0;

  /// Unisce i dati di un altro dispositivo in quelli di questo (in una transazione: o tutto o niente).
  Future<void> unisci(Map<String, dynamic> m) async {
    final tolti = {for (final e in (m['eliminati'] as Map? ?? const {}).entries) '${e.key}': _n(e.value)};
    final remClienti = [for (final r in m['clienti'] as List? ?? const []) (r as Map).cast<String, Object?>()];
    final remArticoli = [for (final r in m['articoli'] as List? ?? const []) (r as Map).cast<String, Object?>()];
    final remPrev = [for (final r in m['preventivi'] as List? ?? const []) (r as Map).cast<String, Object?>()];
    final remMov = [for (final r in m['movimenti'] as List? ?? const []) (r as Map).cast<String, Object?>()];

    await a.db.transaction((t) async {
      final elim = {
        for (final r in await t.query('eliminati')) r['uid'] as String: _n(r['quando']),
      };
      Future<void> segna(String uid, int quando) async {
        await Archivio.segnaEliminato(t, uid, quando);
        if ((elim[uid] ?? -1) < quando) elim[uid] = quando;
      }

      bool morto(String uid, int agg) => (elim[uid] ?? -1) >= agg;

      // ── 1. cancellazioni dell'altro: prima preventivi e articoli, poi i clienti (che i preventivi tengono in vita)
      final prevLoc = {for (final r in await t.query('preventivi', columns: ['id', 'uid', 'updatedAt'])) r['uid'] as String: r};
      final artLoc = {for (final r in await t.query('articoli', columns: ['id', 'codice', 'updatedAt'])) r['codice'] as String: r};
      final cliLoc = {for (final r in await t.query('clienti', columns: ['id', 'uid', 'updatedAt'])) r['uid'] as String: r};
      for (final MapEntry(key: uid, value: quando) in tolti.entries) {
        if (uid.startsWith('art:')) {
          final r = artLoc[uid.substring(4)];
          if (r != null && _n(r['updatedAt']) <= quando) {
            await t.delete('articoli', where: 'id = ?', whereArgs: [r['id']]); // i movimenti vanno via con lui
            artLoc.remove(uid.substring(4));
          }
        } else {
          final r = prevLoc[uid];
          if (r != null && _n(r['updatedAt']) <= quando) {
            await t.delete('preventivi', where: 'id = ?', whereArgs: [r['id']]); // le righe vanno via con lui
            prevLoc.remove(uid);
          }
        }
        if (!cliLoc.containsKey(uid)) await segna(uid, quando);
      }
      // un cliente con dei preventivi vivi (qui o di là) non si cancella: altrimenti i preventivi resterebbero orfani
      final servono = <String>{
        for (final r in await t.rawQuery('SELECT DISTINCT c.uid FROM preventivi p JOIN clienti c ON c.id = p.clienteId'))
          r['uid'] as String,
        for (final r in remPrev)
          if (!morto('${r['uid']}', _n(r['updatedAt']))) '${r['cliente']}',
      };
      for (final MapEntry(key: uid, value: quando) in tolti.entries) {
        final r = cliLoc[uid];
        if (r == null) continue;
        if (servono.contains(uid)) continue;
        if (_n(r['updatedAt']) <= quando) {
          await t.delete('clienti', where: 'id = ?', whereArgs: [r['id']]);
          cliLoc.remove(uid);
        }
        await segna(uid, quando);
      }

      // ── 2. clienti
      for (final r in remClienti) {
        final uid = '${r['uid']}';
        final agg = _n(r['updatedAt']);
        if (uid.isEmpty) continue;
        if (morto(uid, agg)) {
          if (!servono.contains(uid)) continue;
          // torna in vita perché un preventivo vivo ne ha bisogno
          await t.delete('eliminati', where: 'uid = ?', whereArgs: [uid]);
          elim.remove(uid);
        }
        final loc = cliLoc[uid];
        if (loc != null && _n(loc['updatedAt']) >= agg) continue;
        final c = Cliente.daRiga(r);
        if (loc != null) {
          await t.update('clienti', c.perDb(conId: false), where: 'id = ?', whereArgs: [loc['id']]);
        } else {
          final id = await t.insert('clienti', c.perDb(conId: false));
          cliLoc[uid] = {'id': id, 'uid': uid, 'updatedAt': agg};
        }
      }

      // ── 3. articoli (si riconoscono dal codice)
      for (final r in remArticoli) {
        final codice = '${r['codice']}';
        final agg = _n(r['updatedAt']);
        if (codice.isEmpty || morto(Archivio.chiaveArticolo(codice), agg)) continue;
        final loc = artLoc[codice];
        if (loc != null && _n(loc['updatedAt']) >= agg) continue;
        final x = Articolo.daRiga(r);
        if (loc != null) {
          await t.update('articoli', x.perDb(conId: false), where: 'id = ?', whereArgs: [loc['id']]);
        } else {
          final id = await t.insert('articoli', x.perDb(conId: false));
          artLoc[codice] = {'id': id, 'codice': codice, 'updatedAt': agg};
        }
      }

      // ── 4. preventivi con le loro righe
      for (final r in remPrev) {
        final uid = '${r['uid']}';
        var agg = _n(r['updatedAt']);
        if (uid.isEmpty || morto(uid, agg)) continue;
        final loc = prevLoc[uid];
        if (loc != null && _n(loc['updatedAt']) >= agg) continue;
        final cliente = cliLoc['${r['cliente']}'];
        if (cliente == null) continue; // il cliente non è arrivato: alla prossima
        final x = Preventivo.daRiga({...r, 'clienteId': cliente['id']});
        // stesso numero, preventivi diversi (fatti su due dispositivi senza Internet): il numero resta a chi ha
        // l'uid più piccolo, l'altro prende il primo libero. Lo stesso su tutti i dispositivi.
        final doppio = await t.query('preventivi',
            columns: ['id', 'uid', 'numero'], where: 'numero = ? AND uid != ?', whereArgs: [x.numero, uid]);
        if (doppio.isNotEmpty) {
          final ora = adesso();
          if (uid.compareTo('${doppio.first['uid']}') < 0) {
            await t.update('preventivi', {'numero': await _numeroLibero(t, x.numero), 'updatedAt': ora},
                where: 'id = ?', whereArgs: [doppio.first['id']]);
          } else {
            x.numero = await _numeroLibero(t, x.numero);
            x.updatedAt = agg = ora;
          }
        }
        late final int id;
        if (loc != null) {
          id = loc['id'] as int;
          await t.update('preventivi', x.perDb(conId: false), where: 'id = ?', whereArgs: [id]);
          await t.delete('righe_preventivo', where: 'preventivoId = ?', whereArgs: [id]);
        } else {
          id = await t.insert('preventivi', x.perDb(conId: false));
        }
        prevLoc[uid] = {'id': id, 'uid': uid, 'updatedAt': agg};
        var ordine = 0;
        for (final rr in r['righe'] as List? ?? const []) {
          final riga = (rr as Map).cast<String, Object?>();
          final art = artLoc['${riga['articolo']}'];
          await t.insert(
              'righe_preventivo',
              RigaPreventivo.daRiga({...riga, 'preventivoId': id, 'ordine': ordine++, 'articoloId': art?['id']})
                  .perDb(conId: false));
        }
      }

      // ── 5. movimenti di magazzino (non cambiano mai: si aggiungono quelli che mancano)
      final movLoc = {for (final r in await t.query('movimenti_magazzino', columns: ['uid'])) r['uid'] as String};
      for (final r in remMov) {
        final uid = '${r['uid']}';
        if (uid.isEmpty || movLoc.contains(uid)) continue;
        final art = artLoc['${r['articolo']}'];
        if (art == null) continue;
        await t.insert('movimenti_magazzino', Movimento.daRiga({...r, 'articoloId': art['id']}).perDb(conId: false));
        movLoc.add(uid);
      }
    });

    // ── 6. intestazione del PDF, commissione e dati degli articoli: vale l'ultima modifica
    final it = (m['intestazione'] as Map?)?.cast<String, Object?>();
    if (it != null && _n(it['agg']) > imp.aggIntestazione) {
      await imp.salvaIntestazione(Intestazione.daJson(it), agg: _n(it['agg']));
    }
    final co = (m['commissione'] as Map?)?.cast<String, Object?>();
    if (co != null && _n(co['agg']) > imp.aggCommissione) {
      await imp.salvaCommissione(
          ConfigCommissione(
              percentualeDefault: (co['percentuale'] as num?)?.toDouble() ?? 0, baseCalcolo: '${co['base'] ?? baseImponibile}'),
          agg: _n(co['agg']));
    }
    final li = (m['listino'] as Map?)?.cast<String, Object?>();
    if (li != null && _n(li['agg']) > imp.aggListino) {
      List<String> lista(Object? v) => [for (final x in v as List? ?? const []) '$x'];
      await imp.salvaListinoDaAltri(lista(li['campi']), lista(li['colonne']), _n(li['agg']));
    }
  }

  /// Primo numero libero dello stesso anno («2026-007» → «2026-012»); per i numeri scritti a mano «X-2», «X-3»…
  static Future<String> _numeroLibero(DatabaseExecutor t, String numero) async {
    final usati = {for (final r in await t.query('preventivi', columns: ['numero'])) '${r['numero']}'};
    final m = RegExp(r'^(\d{4})-(\d+)$').firstMatch(numero);
    if (m != null) {
      var massimo = 0;
      for (final u in usati) {
        final x = RegExp('^${m[1]}-(\\d+)\$').firstMatch(u);
        if (x != null) massimo = massimo < int.parse(x[1]!) ? int.parse(x[1]!) : massimo;
      }
      return '${m[1]}-${(massimo + 1).toString().padLeft(3, '0')}';
    }
    for (var i = 2;; i++) {
      if (!usati.contains('$numero-$i')) return '$numero-$i';
    }
  }
}

/// Avvia la sincronizzazione al momento giusto, una alla volta (come in tk-note).
class Regista extends ChangeNotifier {
  Regista(this.lavoro);

  /// Il lavoro vero; null = non collegata.
  Future<void> Function()? lavoro;
  bool inCorso = false;
  String esito = '';
  Timer? _attesa;
  bool _ancora = false, _silenzio = false;

  bool get attiva => lavoro != null;

  /// Fra poco (dopo una modifica). Le novità portate dalla sincronizzazione stessa non la fanno ripartire.
  void fraPoco() {
    if (lavoro == null || _silenzio) return;
    if (inCorso) {
      _ancora = true;
      return;
    }
    _attesa?.cancel();
    _attesa = Timer(const Duration(seconds: 3), subito);
  }

  Future<void> subito() async {
    final l = lavoro;
    if (l == null || inCorso) return;
    _attesa?.cancel();
    inCorso = true;
    _ancora = false;
    notifyListeners();
    try {
      await l();
      esito = 'Tutto OK';
    } on String catch (e) {
      esito = e;
    } catch (e) {
      debugPrint('Sincronizzazione: $e');
      esito = e is SocketException || e is TimeoutException
          ? 'Senza Internet: riprovo più tardi.'
          : 'Non riuscita: riprovo più tardi.';
    } finally {
      inCorso = false;
      notifyListeners();
    }
    if (_ancora) fraPoco();
  }

  bool get inAttesa => _attesa?.isActive ?? false;

  /// L'app va in secondo piano: quello che aspettava parte subito, prima che il telefono la fermi.
  void inUscita() {
    if (inAttesa || _ancora) subito().ignore();
  }

  void cambia(Future<void> Function()? nuovo) {
    lavoro = nuovo;
    esito = '';
    _attesa?.cancel();
    notifyListeners();
  }

  /// [f] avvisa l'archivio senza far ripartire la sincronizzazione.
  void inSilenzio(VoidCallback f) {
    _silenzio = true;
    try {
      f();
    } finally {
      _silenzio = false;
    }
  }
}
