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
import 'sincro_drive.dart';

const _permesso = ['https://www.googleapis.com/auth/drive.appdata'];
// client «Web» del progetto comune (serve ad Android) e client iPhone di tk-clienti
const _web = '745771690031-vg4pp9ulm09r7tcj3klp2aupig44up0p.apps.googleusercontent.com';
const _iphone = '745771690031-0so5tc7slnbnh4umkqn1g4u43dorgo2j.apps.googleusercontent.com';

SincroClienti sincroDrive(Directory temp) =>
    SincroClienti(archivio, impostazioni, Drive(), impostazioni.dispositivo, temp);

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

/// Quello che il regista esegue quando Drive è collegato: i dati, poi la coppia (presenza e messaggi da tk-note).
Future<void> sincronizzaDrive() async {
  final s = sincroDrive(await getTemporaryDirectory());
  await s.esegui();
  await (await coppiaNuvola(s.nuvola as Drive)).giro((m) => arrivoDaNuvola(archivio, impostazioni, m), rubrica: rubricaTkClienti(archivio));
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
      final utente = await GoogleSignIn.instance.authenticate(scopeHint: _permesso);
      await utente.authorizationClient.authorizeScopes(_permesso);
      return utente.email;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
  }

  static Future<void> scollega() async {
    await _avvia();
    await GoogleSignIn.instance.disconnect();
  }

  /// Chiave del momento, senza finestre. Lancia una frase se bisogna ricollegarsi.
  static Future<String> chiave({String? scaduta}) async {
    await _avvia();
    final c = GoogleSignIn.instance.authorizationClient;
    if (scaduta != null) await c.clearAuthorizationToken(accessToken: scaduta);
    if (Platform.isIOS) await GoogleSignIn.instance.attemptLightweightAuthentication();
    var a = await c.authorizationForScopes(_permesso);
    if (a == null && !Platform.isIOS) {
      // all'apertura l'account può non essere ancora pronto: lo si richiama senza finestre e si riprova
      try {
        await GoogleSignIn.instance.attemptLightweightAuthentication();
      } catch (_) {}
      a = await c.authorizationForScopes(_permesso);
    }
    if (a == null) throw 'Ricollega Google Drive dalle Impostazioni.';
    return a.accessToken;
  }
}

class Drive implements Nuvola, CasellaCoppia {
  final _c = http.Client();
  String? _chiave;
  static const _api = 'https://www.googleapis.com/drive/v3/files';
  static const _invio = 'https://www.googleapis.com/upload/drive/v3/files';

  /// Una richiesta; se la chiave è scaduta ne prende un'altra e riprova una volta.
  Future<http.StreamedResponse> _manda(http.BaseRequest Function() crea) async {
    for (var volta = 0;; volta++) {
      _chiave ??= await AccessoGoogle.chiave();
      final r = crea()..headers['Authorization'] = 'Bearer $_chiave';
      final s = await _c.send(r).timeout(const Duration(minutes: 5));
      if (s.statusCode < 300) return s;
      final testo = await s.stream.bytesToString();
      if (s.statusCode == 401 && volta == 0) {
        _chiave = await AccessoGoogle.chiave(scaduta: _chiave);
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
        'spaces': 'appDataFolder',
        'pageSize': '1000',
        'q': "name contains '$prefissoFile'",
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
  Future<void> carica(String nome, File f, {FileNuvola? esistente}) async {
    final peso = await f.length();
    final u = Uri.parse(
        esistente == null ? '$_invio?uploadType=resumable' : '$_invio/${esistente.id}?uploadType=resumable');
    final inizio = await _manda(() => http.Request(esistente == null ? 'POST' : 'PATCH', u)
      ..headers['Content-Type'] = 'application/json; charset=UTF-8'
      ..headers['X-Upload-Content-Length'] = '$peso'
      ..body = jsonEncode({
        'name': nome,
        if (esistente == null) 'parents': ['appDataFolder'],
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
      await carica(nome, t, esistente: esistente == null ? null : FileNuvola(esistente.id, nome, esistente.cambiato));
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
}
