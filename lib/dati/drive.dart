// Google Drive dell'utente: tk-clienti usa solo lo spazio riservato alle app (appDataFolder), lo stesso di tk-note
// (stesso progetto Google). Non vede gli altri file dell'utente.
import 'dart:convert';
import 'dart:io';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../app.dart';
import 'coppia.dart';
import 'coppia_nuvola.dart';
import 'modelli.dart';
import 'sincro_drive.dart';

const _permesso = ['https://www.googleapis.com/auth/drive.appdata'];
// in più, per la cartella scelta nel Drive: il permesso leggero vede solo i file e le cartelle create da
// tk-note e tk-clienti (stesso progetto Google), mai gli altri file dell'utente
const _permessoCartella = [..._permesso, 'https://www.googleapis.com/auth/drive.file'];
const _tipoCartella = 'application/vnd.google-apps.folder';
// client «Web» del progetto comune (serve ad Android) e client iPhone di tk-clienti
const _web = '745771690031-vg4pp9ulm09r7tcj3klp2aupig44up0p.apps.googleusercontent.com';
const _iphone = '745771690031-0so5tc7slnbnh4umkqn1g4u43dorgo2j.apps.googleusercontent.com';

SincroClienti sincroDrive(Directory temp, [Drive? d]) =>
    SincroClienti(archivio, impostazioni, d ?? Drive.scelta(), impostazioni.dispositivo, temp);

String? _nome, _versione;

/// La coppia con tk-note attraverso lo stesso spazio Google.
Future<CoppiaNuvola> coppiaNuvola([Drive? d]) async {
  _nome ??= await Coppia.nomeDispositivo();
  _versione ??= (await PackageInfo.fromPlatform()).version;
  return CoppiaNuvola(d ?? Drive(), impostazioni,
      app: 'tk-clienti',
      dispositivo: impostazioni.dispositivo,
      nome: _nome!,
      piattaforma: Coppia.piattaforma,
      versione: _versione!,
      temp: await getTemporaryDirectory());
}

/// Prima di ogni sincronizzazione: se su un altro dispositivo è stata scelta un'altra cartella, la si segue.
Future<void> seguiCartella() async {
  final c = await Drive().leggiScelta('tk-clienti');
  if (c != null && c.id != impostazioni.driveCartella) {
    await impostazioni.impostaDriveCartella(c.id, c.nome);
  }
}

/// Quello che il regista esegue quando Drive è collegato: i dati, poi la coppia (presenza e messaggi da tk-note).
Future<void> sincronizzaDrive() async {
  await seguiCartella();
  final s = sincroDrive(await getTemporaryDirectory());
  await s.esegui();
  await unisciDoppioniCoppia(archivio);
  await (await coppiaNuvola(s.nuvola as Drive)).giro((m) => arrivoDaNuvola(archivio, impostazioni, m), rubrica: rubricaTkClienti(archivio,
          // l'intestazione dell'attività è la stessa in tk-note: passa da sola, vince la più recente
          intestazione: () => {
                for (final e in impostazioni.intestazione.perJson().entries) e.key: '${e.value ?? ''}',
                'agg': '${impostazioni.aggIntestazione}',
              },
          nuovaIntestazione: (m) => impostazioni.salvaIntestazione(Intestazione.daJson(m),
              agg: int.tryParse(m['agg'] ?? '') ?? DateTime.now().millisecondsSinceEpoch)));
  await impostazioni.impostaEsitoDrive(
      DateTime.now().millisecondsSinceEpoch, s.altri, s.ultimoAltri?.millisecondsSinceEpoch ?? 0);
  if (impostazioni.driveAccount.isEmpty) {
    try {
      final a = await (s.nuvola as Drive).account();
      if (a.isNotEmpty) await impostazioni.impostaDriveAccount(a);
    } catch (_) {}
  }
}

class AccessoGoogle {
  static Future<void>? _pronto;

  static Future<void> _avvia() => _pronto ??= GoogleSignIn.instance
      .initialize(clientId: Platform.isIOS ? _iphone : null, serverClientId: Platform.isAndroid ? _web : null);

  /// Chiede l'accesso a Drive. Restituisce l'email, null se l'utente annulla.
  static Future<String?> collega() async {
    await _avvia();
    try {
      final utente = await GoogleSignIn.instance.authenticate(scopeHint: _permessoCartella);
      await utente.authorizationClient.authorizeScopes(_permessoCartella);
      return utente.email;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
  }

  /// Chiede (una volta) il permesso per le cartelle create dalle app. Falso se l'utente annulla.
  static Future<bool> permessoCartella() async {
    await _avvia();
    try {
      if (Platform.isIOS) await GoogleSignIn.instance.attemptLightweightAuthentication();
      final c = GoogleSignIn.instance.authorizationClient;
      if (await c.authorizationForScopes(_permessoCartella) != null) return true;
      await c.authorizeScopes(_permessoCartella);
      return true;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return false;
      rethrow;
    }
  }

  static Future<void> scollega() async {
    await _avvia();
    await GoogleSignIn.instance.disconnect();
  }

  /// Chiave del momento, senza finestre. Lancia una frase se bisogna ricollegarsi.
  static Future<String> chiave({String? scaduta, bool cartella = false}) async {
    final permesso = cartella ? _permessoCartella : _permesso;
    await _avvia();
    final c = GoogleSignIn.instance.authorizationClient;
    if (scaduta != null) await c.clearAuthorizationToken(accessToken: scaduta);
    if (Platform.isIOS) await GoogleSignIn.instance.attemptLightweightAuthentication();
    var a = await c.authorizationForScopes(permesso);
    if (a == null && !Platform.isIOS) {
      // all'apertura l'account può non essere ancora pronto: lo si richiama senza finestre e si riprova
      try {
        await GoogleSignIn.instance.attemptLightweightAuthentication();
      } catch (_) {}
      a = await c.authorizationForScopes(permesso);
    }
    if (a == null) {
      throw cartella
          ? 'Ricollega Google Drive dalle Impostazioni: serve il permesso per la cartella scelta.'
          : 'Ricollega Google Drive dalle Impostazioni.';
    }
    return a.accessToken;
  }
}

/// Una cartella del Drive dell'utente creata da tk-note o tk-clienti.
class CartellaDrive {
  CartellaDrive(this.id, this.nome);
  final String id, nome;
}

class Drive implements Nuvola, CasellaCoppia {
  /// [cartella] = id della cartella scelta per i dati (null = lo spazio nascosto delle app);
  /// [perCartelle] = serve il permesso delle cartelle anche senza una cartella scelta (per sceglierla).
  Drive({this.cartella, this.perCartelle = false});

  /// Quella scelta nelle Impostazioni (la stessa su tutti i dispositivi, vedi [seguiCartella]).
  factory Drive.scelta() => Drive(cartella: impostazioni.driveCartella.isEmpty ? null : impostazioni.driveCartella);

  final String? cartella;
  final bool perCartelle;
  bool get _conCartella => perCartelle || cartella != null;
  final _c = http.Client();
  String? _chiave;
  static const _api = 'https://www.googleapis.com/drive/v3/files';
  static const _invio = 'https://www.googleapis.com/upload/drive/v3/files';

  /// Una richiesta; se la chiave è scaduta ne prende un'altra e riprova una volta.
  Future<http.StreamedResponse> _manda(http.BaseRequest Function() crea) async {
    for (var volta = 0;; volta++) {
      _chiave ??= await AccessoGoogle.chiave(cartella: _conCartella);
      final r = crea()..headers['Authorization'] = 'Bearer $_chiave';
      final s = await _c.send(r).timeout(const Duration(minutes: 5));
      if (s.statusCode < 300) return s;
      final testo = await s.stream.bytesToString();
      if (s.statusCode == 401 && volta == 0) {
        _chiave = await AccessoGoogle.chiave(scaduta: _chiave, cartella: _conCartella);
        continue;
      }
      if (testo.contains('storageQuotaExceeded')) throw 'Lo spazio su Google Drive è finito.';
      throw HttpException('Drive ${s.statusCode}');
    }
  }

  /// L'email dell'account Google a cui appartiene lo spazio.
  Future<String> account() async {
    final j = jsonDecode(await (await _manda(() => http.Request(
            'GET', Uri.parse('https://www.googleapis.com/drive/v3/about?fields=user(emailAddress)'))))
        .stream
        .bytesToString()) as Map;
    return '${(j['user'] as Map?)?['emailAddress'] ?? ''}';
  }

  @override
  Future<List<FileNuvola>> elenco() async {
    final out = <FileNuvola>[];
    String? pagina;
    do {
      final u = Uri.parse(_api).replace(queryParameters: {
        'spaces': cartella == null ? 'appDataFolder' : 'drive',
        'pageSize': '1000',
        'q': "name contains '$prefissoFile'${cartella == null ? '' : " and '$cartella' in parents and trashed = false"}",
        'fields': 'nextPageToken,files(id,name,modifiedTime)',
        'pageToken': ?pagina,
      });
      final j = jsonDecode(await (await _manda(() => http.Request('GET', u))).stream.bytesToString()) as Map;
      for (final f in j['files'] as List) {
        out.add(FileNuvola(f['id'] as String, f['name'] as String, DateTime.parse(f['modifiedTime'] as String)));
      }
      pagina = j['nextPageToken'] as String?;
    } while (pagina != null);
    return out;
  }

  @override
  Future<String> leggiTesto(FileNuvola f) async =>
      utf8.decode(await (await _manda(() => http.Request('GET', Uri.parse('$_api/${f.id}?alt=media')))).stream.toBytes());

  @override
  Future<void> carica(String nome, File f, {FileNuvola? esistente}) =>
      _carica(nome, f, esistente, cartella ?? 'appDataFolder');

  Future<void> _carica(String nome, File f, FileNuvola? esistente, String genitore) async {
    final peso = await f.length();
    final u = Uri.parse(
        esistente == null ? '$_invio?uploadType=resumable' : '$_invio/${esistente.id}?uploadType=resumable');
    final inizio = await _manda(() => http.Request(esistente == null ? 'POST' : 'PATCH', u)
      ..headers['Content-Type'] = 'application/json; charset=UTF-8'
      ..headers['X-Upload-Content-Length'] = '$peso'
      ..body = jsonEncode({
        'name': nome,
        if (esistente == null) 'parents': [genitore],
      }));
    final dove = inizio.headers['location'];
    if (dove == null) throw const HttpException('Drive: invio non iniziato');
    final s = await _manda(() {
      final r = http.StreamedRequest('PUT', Uri.parse(dove))..contentLength = peso;
      r.sink.addStream(f.openRead()).whenComplete(r.sink.close).ignore();
      return r;
    });
    await s.stream.drain<void>();
  }

  @override
  Future<void> elimina(FileNuvola f) async =>
      (await _manda(() => http.Request('DELETE', Uri.parse('$_api/${f.id}')))).stream.drain<void>();

  // ── coppia con tk-note: presenze e messaggi ──
  @override
  Future<List<FileCoppia>> elencoCoppia() async {
    final out = <FileCoppia>[];
    String? pagina;
    do {
      final u = Uri.parse(_api).replace(queryParameters: {
        'spaces': 'appDataFolder',
        'pageSize': '1000',
        'q': "name contains 'presenza-' or name contains 'coppia-'",
        'fields': 'nextPageToken,files(id,name,modifiedTime)',
        'pageToken': ?pagina,
      });
      final j = jsonDecode(await (await _manda(() => http.Request('GET', u))).stream.bytesToString()) as Map;
      for (final f in j['files'] as List) {
        final nome = f['name'] as String;
        if (nome.startsWith('presenza-') || nome.startsWith('coppia-')) {
          out.add(FileCoppia(f['id'] as String, nome, DateTime.parse(f['modifiedTime'] as String)));
        }
      }
      pagina = j['nextPageToken'] as String?;
    } while (pagina != null);
    return out;
  }

  @override
  Future<List<int>> leggiCoppia(FileCoppia f) async =>
      (await _manda(() => http.Request('GET', Uri.parse('$_api/${f.id}?alt=media')))).stream.toBytes();

  @override
  Future<void> caricaCoppia(String nome, List<int> dati, {FileCoppia? esistente}) async {
    final t = File('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}invio-${nuovoIdMessaggio()}');
    await t.writeAsBytes(dati, flush: true);
    try {
      await _carica(nome, t, esistente == null ? null : FileNuvola(esistente.id, nome, esistente.cambiato),
          'appDataFolder');
    } finally {
      if (t.existsSync()) await t.delete();
    }
  }

  @override
  Future<bool> eliminaCoppia(FileCoppia f) async {
    try {
      await (await _manda(() => http.Request('DELETE', Uri.parse('$_api/${f.id}')))).stream.drain<void>();
      return true;
    } on HttpException catch (e) {
      if (e.message.endsWith('404')) return false;
      rethrow;
    }
  }

  // ── la cartella dei dati nel Drive dell'utente ──

  /// Le cartelle create da tk-note e tk-clienti (col permesso leggero si vedono solo quelle), per nome.
  Future<List<CartellaDrive>> cartelle() async {
    final out = <CartellaDrive>[];
    String? pagina;
    do {
      final u = Uri.parse(_api).replace(queryParameters: {
        'spaces': 'drive',
        'pageSize': '1000',
        'orderBy': 'name',
        'q': "mimeType = '$_tipoCartella' and trashed = false",
        'fields': 'nextPageToken,files(id,name)',
        'pageToken': ?pagina,
      });
      final j = jsonDecode(await (await _manda(() => http.Request('GET', u))).stream.bytesToString()) as Map;
      for (final f in j['files'] as List) {
        out.add(CartellaDrive(f['id'] as String, f['name'] as String));
      }
      pagina = j['nextPageToken'] as String?;
    } while (pagina != null);
    return out;
  }

  /// Una cartella nuova in «Il mio Drive».
  Future<CartellaDrive> creaCartella(String nome) async {
    final r = await _manda(() => http.Request('POST', Uri.parse('$_api?fields=id,name'))
      ..headers['Content-Type'] = 'application/json; charset=UTF-8'
      ..body = jsonEncode({'name': nome, 'mimeType': _tipoCartella}));
    final j = jsonDecode(await r.stream.bytesToString()) as Map;
    return CartellaDrive(j['id'] as String, j['name'] as String);
  }

  /// La cartella scelta per [app], scritta nello spazio delle app (`coppia-cartella-<app>.json`) così la trovano
  /// da soli tutti i suoi dispositivi, telefoni e computer.
  Future<CartellaDrive?> leggiScelta(String app) async {
    final f = (await elencoCoppia()).where((f) => f.nome == 'coppia-cartella-$app.json').firstOrNull;
    if (f == null) return null;
    try {
      final j = jsonDecode(utf8.decode(await leggiCoppia(f))) as Map;
      return CartellaDrive('${j['id'] ?? ''}', '${j['nome'] ?? ''}');
    } catch (_) {
      return null;
    }
  }

  Future<void> scriviScelta(String app, CartellaDrive c) async {
    final f = (await elencoCoppia()).where((f) => f.nome == 'coppia-cartella-$app.json').firstOrNull;
    await caricaCoppia('coppia-cartella-$app.json',
        utf8.encode(jsonEncode({'formato': 1, 'id': c.id, 'nome': c.nome, 'quando': DateTime.now().millisecondsSinceEpoch})),
        esistente: f);
  }
}
