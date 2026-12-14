// Impostazioni di tk-clienti: intestazione del PDF, commissione agente e i tre file collegati
// (listino, clienti, preventivi). Al primo avvio dopo l'aggiornamento recupera quelle salvate
// dalla versione Kotlin (Preferences DataStore), così non si deve ricollegare né reinserire niente.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'coppia_nuvola.dart';
import 'modelli.dart';
import 'sincro_drive.dart';

/// Un file collegato su Drive, Dropbox o nel telefono.
class ConfigFile {
  ConfigFile({
    this.uri = '',
    this.nome = '',
    this.abilitato = false,
    this.ultimo = 0,
    this.modificato = 0,
    this.dimensione = 0,
    this.hash = '',
  });

  /// content://… del file scelto (il permesso resta al pacchetto dell'app).
  String uri;
  String nome;

  /// Sincronizzazione automatica accesa.
  bool abilitato;

  /// Ultimo salvataggio (clienti, preventivi) o ultima importazione (listino).
  int ultimo;

  /// Data di modifica e dimensione del file l'ultima volta che lo si è letto o scritto.
  int modificato, dimensione;

  /// Impronta SHA-256 di quanto scritto l'ultima volta: se il contenuto non cambia non si riscrive
  /// (niente «copie in conflitto» su Dropbox/Drive).
  String hash;

  bool get collegato => uri.isNotEmpty;

  Map<String, Object?> perJson() => {
        'uri': uri,
        'nome': nome,
        'abilitato': abilitato,
        'ultimo': ultimo,
        'modificato': modificato,
        'dimensione': dimensione,
        'hash': hash,
      };

  factory ConfigFile.daJson(Map<String, Object?> j) => ConfigFile(
        uri: '${j['uri'] ?? ''}',
        nome: '${j['nome'] ?? ''}',
        abilitato: j['abilitato'] == true,
        ultimo: (j['ultimo'] as num?)?.toInt() ?? 0,
        modificato: (j['modificato'] as num?)?.toInt() ?? 0,
        dimensione: (j['dimensione'] as num?)?.toInt() ?? 0,
        hash: '${j['hash'] ?? ''}',
      );
}

enum Dominio {
  listino('file_listino'),
  clienti('file_clienti'),
  preventivi('file_preventivi');

  const Dominio(this.chiave);
  final String chiave;
}

class Impostazioni implements MemoriaSincro, MemoriaCoppia {
  Impostazioni._(this._p);

  final SharedPreferences _p;

  @override
  late Intestazione intestazione;
  @override
  late ConfigCommissione commissione;
  final Map<Dominio, ConfigFile> _file = {};

  // appunti della coppia con tk-note (presenze, messaggi già fatti, ultimo mandato e ricevuto)
  @override
  String coppiaLeggi(String chiave) => _p.getString(chiave) ?? '';
  @override
  Future<void> coppiaScrivi(String chiave, String valore) => _p.setString(chiave, valore);

  static Future<Impostazioni> carica() async {
    final i = Impostazioni._(await SharedPreferences.getInstance());
    if (!(i._p.getBool('migrato') ?? false)) await i._recuperaVecchie();
    i._leggi();
    return i;
  }

  void _leggi() {
    final t = _p.getString('intestazione');
    intestazione = t == null ? Intestazione() : Intestazione.daJson(jsonDecode(t) as Map<String, Object?>);
    commissione = ConfigCommissione(
      percentualeDefault: _p.getDouble('commissione_percentuale') ?? 0,
      baseCalcolo: _p.getString('commissione_base') ?? baseImponibile,
    );
    // scritte prima della sincronizzazione con Google: valgono più di quelle vuote di un dispositivo nuovo
    if (!_p.containsKey('agg_intestazione') && intestazione.perJson().values.any((v) => '$v'.trim().isNotEmpty)) {
      _p.setInt('agg_intestazione', 1);
    }
    if (!_p.containsKey('agg_commissione') && commissione.percentualeDefault > 0) _p.setInt('agg_commissione', 1);
    for (final d in Dominio.values) {
      final j = _p.getString(d.chiave);
      _file[d] = j == null
          ? ConfigFile(abilitato: d == Dominio.listino)
          : ConfigFile.daJson(jsonDecode(j) as Map<String, Object?>);
    }
  }

  ConfigFile file(Dominio d) => _file[d]!;

  Future<void> salvaFile(Dominio d, ConfigFile c) async {
    _file[d] = c;
    await _p.setString(d.chiave, jsonEncode(c.perJson()));
  }

  Future<void> scollega(Dominio d) => salvaFile(d, ConfigFile(abilitato: d == Dominio.listino));

  /// [agg] = momento della modifica (dalla sincronizzazione); di serie adesso.
  @override
  Future<void> salvaIntestazione(Intestazione i, {int? agg}) async {
    intestazione = i;
    await _p.setString('intestazione', jsonEncode(i.perJson()));
    await _p.setInt('agg_intestazione', agg ?? DateTime.now().millisecondsSinceEpoch);
  }

  @override
  Future<void> salvaCommissione(ConfigCommissione c, {int? agg}) async {
    commissione = c;
    await _p.setDouble('commissione_percentuale', c.percentualeDefault);
    await _p.setString('commissione_base', c.baseCalcolo);
    await _p.setInt('agg_commissione', agg ?? DateTime.now().millisecondsSinceEpoch);
  }

  /// Ultima modifica di intestazione e commissione (0 = mai cambiate qui: vince quella degli altri dispositivi).
  @override
  int get aggIntestazione => _p.getInt('agg_intestazione') ?? 0;
  @override
  int get aggCommissione => _p.getInt('agg_commissione') ?? 0;

  // ───────────────────────── Google Drive ─────────────────────────

  /// Nome di questo dispositivo nello spazio Google (a caso, creato la prima volta).
  String get dispositivo {
    var d = _p.getString('dispositivo') ?? '';
    if (d.isEmpty) {
      final r = Random.secure();
      d = [for (var i = 0; i < 8; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
      _p.setString('dispositivo', d);
    }
    return d;
  }

  /// Email dell'account Google collegato; vuota = Drive non collegato.
  String get driveAccount => _p.getString('drive_account') ?? '';

  /// La cartella scelta nel Drive (id e nome); vuota = lo spazio nascosto riservato alle app.
  String get driveCartella => _p.getString('drive_cartella') ?? '';
  String get driveCartellaNome => _p.getString('drive_cartella_nome') ?? '';
  Future<void> impostaDriveCartella(String id, String nome) async {
    await _p.setString('drive_cartella', id);
    await _p.setString('drive_cartella_nome', nome);
    await salvaDriveLetti(const {}, ''); // nella cartella nuova si riscrive e si rilegge tutto
  }
  bool get drive => _p.getBool('drive') ?? false;
  int get ultimaSync => _p.getInt('drive_ultima') ?? 0;
  int get altriDispositivi => _p.getInt('drive_altri') ?? 0;
  int get ultimoAltri => _p.getInt('drive_ultimo_altri') ?? 0;

  Future<void> impostaDrive(bool si, {String account = ''}) async {
    await _p.setBool('drive', si);
    await _p.setString('drive_account', si ? account : '');
    await salvaDriveLetti(const {}, '');
  }

  Future<void> impostaDriveAccount(String a) => _p.setString('drive_account', a);

  Future<void> impostaEsitoDrive(int ultima, int altri, int ultimoAltri) async {
    await _p.setInt('drive_ultima', ultima);
    await _p.setInt('drive_altri', altri);
    await _p.setInt('drive_ultimo_altri', ultimoAltri);
  }

  /// File degli altri dispositivi già uniti (nome → data di modifica) e impronta dell'ultimo file mandato.
  @override
  Map<String, int> get driveLetti {
    final t = _p.getString('drive_letti');
    if (t == null) return {};
    return {for (final e in (jsonDecode(t) as Map).entries) '${e.key}': (e.value as num).toInt()};
  }

  @override
  String get driveImpronta => _p.getString('drive_impronta') ?? '';

  @override
  Future<void> salvaDriveLetti(Map<String, int> letti, String impronta) async {
    await _p.setString('drive_letti', jsonEncode(letti));
    await _p.setString('drive_impronta', impronta);
  }

  // ───────────────────────── campi del listino ─────────────────────────

  List<String> _lista(String chiave) {
    final t = _p.getString(chiave);
    if (t == null) return const [];
    try {
      return [for (final v in jsonDecode(t) as List) '$v'];
    } catch (_) {
      return const [];
    }
  }

  /// I dati degli articoli da vedere, nell'ordine scelto (chiavi di campi_listino.dart); vuota = come sempre.
  @override
  List<String> get campiListino => _lista('campi_listino');
  Future<void> salvaCampiListino(List<String> chiavi) async {
    await _p.setString('campi_listino', jsonEncode(chiavi));
    await _toccatoListino();
  }

  /// Ultima modifica della scelta o delle colonne (va sugli altri dispositivi). Chi le aveva già prima della
  /// sincronizzazione parte da 1: vale più di un dispositivo nuovo, meno di qualunque modifica vera.
  @override
  int get aggListino =>
      _p.getInt('agg_listino') ?? (campiListino.isNotEmpty || colonneListino.isNotEmpty ? 1 : 0);
  Future<void> _toccatoListino() => _p.setInt('agg_listino', DateTime.now().millisecondsSinceEpoch);

  @override
  Future<void> salvaListinoDaAltri(List<String> campi, List<String> colonne, int agg) async {
    await _p.setString('campi_listino', jsonEncode(campi));
    await _p.setString('colonne_listino', jsonEncode(colonne));
    await _p.setInt('agg_listino', agg);
  }

  /// Le colonne in più trovate nei listini caricati (Marca, Modello…), fra cui scegliere.
  @override
  List<String> get colonneListino => _lista('colonne_listino');

  /// Aggiunge le colonne di un listino appena caricato; restituisce quelle mai viste prima.
  Future<List<String>> aggiungiColonneListino(Iterable<String> colonne) async {
    final l = [...colonneListino];
    final nuove = <String>[];
    for (final c in colonne) {
      final k = c.toLowerCase().trim();
      if (c.trim().isEmpty || l.any((x) => x.toLowerCase().trim() == k)) continue;
      l.add(c);
      nuove.add(c);
    }
    if (nuove.isNotEmpty) {
      await _p.setString('colonne_listino', jsonEncode(l));
      await _toccatoListino();
    }
    return nuove;
  }

  /// Toglie dall'elenco una colonna che non serve più (e dalla scelta).
  Future<void> togliColonnaListino(String colonna) async {
    await _p.setString('colonne_listino', jsonEncode([for (final c in colonneListino) if (c != colonna) c]));
    await salvaCampiListino([for (final k in campiListino) if (k != 'col:$colonna') k]);
  }

  /// Le cifre della home nascoste (come in un'app della banca).
  bool get cifreNascoste => _p.getBool('cifre_nascoste') ?? true;
  Future<void> nascondiCifre(bool si) => _p.setBool('cifre_nascoste', si);

  // ───────────────────────── recupero dalla versione Kotlin ─────────────────────────

  Future<void> _recuperaVecchie() async {
    try {
      if (Platform.isAndroid) {
        final files = await getApplicationSupportDirectory(); // /data/user/0/<pacchetto>/files
        Map<String, Object?> leggi(String nome) {
          final f = File('${files.path}/datastore/$nome.preferences_pb');
          return f.existsSync() ? leggiDataStore(f.readAsBytesSync()) : const {};
        }

        String s(Map<String, Object?> m, String k) => m[k] is String ? m[k] as String : '';
        int n(Map<String, Object?> m, String k) => m[k] is int ? m[k] as int : 0;

        final it = leggi('tk_intestazione');
        if (it.isNotEmpty) {
          await _p.setString(
              'intestazione',
              jsonEncode(Intestazione(
                ragioneSociale: s(it, 'ragione_sociale'),
                indirizzo: s(it, 'indirizzo'),
                cap: s(it, 'cap'),
                citta: s(it, 'citta'),
                provincia: s(it, 'provincia'),
                piva: s(it, 'piva'),
                codiceFiscale: s(it, 'cf'),
                telefono: s(it, 'telefono'),
                email: s(it, 'email'),
                pec: s(it, 'pec'),
                sito: s(it, 'sito'),
                iban: s(it, 'iban'),
                noteFooter: s(it, 'note_footer'),
              ).perJson()));
        }

        final co = leggi('tk_commissione');
        final perc = co['percentuale_default'];
        if (perc is num) await _p.setDouble('commissione_percentuale', perc.toDouble());
        if (s(co, 'base_calcolo').isNotEmpty) await _p.setString('commissione_base', s(co, 'base_calcolo'));

        final li = leggi('tk_listino_sync');
        if (s(li, 'uri').isNotEmpty) {
          await _p.setString(
              Dominio.listino.chiave,
              jsonEncode(ConfigFile(
                uri: s(li, 'uri'),
                nome: s(li, 'nome_file'),
                abilitato: li['abilitato'] != false, // di serie acceso
                ultimo: n(li, 'ultimo_import'),
                modificato: n(li, 'ultimo_file_modified'),
                dimensione: n(li, 'ultimo_file_size'),
                hash: s(li, 'ultimo_hash_scritto'),
              ).perJson()));
        }

        for (final (d, nome) in [(Dominio.clienti, 'tk_clienti_sync'), (Dominio.preventivi, 'tk_preventivi_sync')]) {
          final m = leggi(nome);
          if (s(m, 'file_uri').isEmpty) continue;
          await _p.setString(
              d.chiave,
              jsonEncode(ConfigFile(
                uri: s(m, 'file_uri'),
                nome: s(m, 'nome_visualizzato'),
                abilitato: m['abilitato'] == true,
                ultimo: n(m, 'ultimo_backup'),
                hash: s(m, 'ultimo_hash_scritto'),
              ).perJson()));
        }
      }
    } catch (_) {
      // se non si riescono a leggere si ricollegano a mano: i dati sono nel database
    }
    await _p.setBool('migrato', true);
  }
}

/// Legge un file Preferences DataStore (protobuf PreferenceMap): chiave → bool / int / double / testo.
Map<String, Object?> leggiDataStore(Uint8List dati) {
  var i = 0;
  late Uint8List b;

  int varint() {
    var risultato = 0, scorrimento = 0;
    while (true) {
      final x = b[i++];
      risultato |= (x & 0x7f) << scorrimento;
      if (x & 0x80 == 0) return risultato;
      scorrimento += 7;
    }
  }

  Uint8List pezzo() {
    final n = varint();
    final r = Uint8List.sublistView(b, i, i + n);
    i += n;
    return r;
  }

  void salta(int tipo) {
    switch (tipo) {
      case 0:
        varint();
      case 1:
        i += 8;
      case 2:
        pezzo();
      case 5:
        i += 4;
    }
  }

  // legge un messaggio annidato e poi torna al punto di prima
  T dentro<T>(Uint8List m, T Function() lettura) {
    final bPrima = b, iPrima = i;
    b = m;
    i = 0;
    try {
      return lettura();
    } finally {
      b = bPrima;
      i = iPrima;
    }
  }

  Object? valore(Uint8List v) => dentro(v, () {
        Object? r;
        while (i < b.length) {
          final t = varint();
          final campo = t >> 3, tipo = t & 7;
          if (campo == 1 && tipo == 0) {
            r = varint() != 0; // boolean
          } else if (campo == 2 && tipo == 5) {
            r = ByteData.sublistView(b, i, i + 4).getFloat32(0, Endian.little); // float
            i += 4;
          } else if ((campo == 3 || campo == 4) && tipo == 0) {
            r = varint(); // integer / long
          } else if (campo == 5 && tipo == 2) {
            r = utf8.decode(pezzo()); // string
          } else if (campo == 7 && tipo == 1) {
            r = ByteData.sublistView(b, i, i + 8).getFloat64(0, Endian.little); // double
            i += 8;
          } else {
            salta(tipo);
          }
        }
        return r;
      });

  final out = <String, Object?>{};
  b = dati;
  while (i < b.length) {
    final tag = varint();
    if (tag >> 3 == 1 && tag & 7 == 2) {
      final voce = pezzo();
      dentro(voce, () {
        String? chiave;
        Object? v;
        while (i < b.length) {
          final t = varint();
          if (t >> 3 == 1 && t & 7 == 2) {
            chiave = utf8.decode(pezzo());
          } else if (t >> 3 == 2 && t & 7 == 2) {
            v = valore(pezzo());
          } else {
            salta(t & 7);
          }
        }
        if (chiave != null) out[chiave] = v;
      });
    } else {
      salta(tag & 7);
    }
  }
  return out;
}
