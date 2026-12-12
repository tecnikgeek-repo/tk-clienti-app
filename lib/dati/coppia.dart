// tk-clienti e tk-note in coppia. Sullo stesso telefono: Android (TkCoppia.kt) e iPhone (TkCoppia in
// AppDelegate.swift). Su un altro dispositivo con lo stesso account Google: messaggi nello spazio comune
// (coppia_nuvola.dart). Da qui il PDF del preventivo, il conto da incassare e i dati del cliente vanno nella cartella
// del cliente in tk-note; da tk-note arriva la richiesta di fare un preventivo. Se l'altra app non c'è si consiglia.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'archivio.dart';
import 'campi_cliente.dart';
import 'coppia_nuvola.dart';
import 'modelli.dart';

/// Il cliente come lo passano le due app (stessi nomi dei campi in tk-note).
/// [uid] = il cliente qui, [rif] = la sua cartella in tk-note, se si conosce già.
class ClienteCoppia {
  ClienteCoppia(
      {this.uid = '',
      this.rif = '',
      this.nome = '',
      this.telefono = '',
      this.email = '',
      this.indirizzo = '',
      this.campi = '',
      this.agg = ''});

  String uid, rif, nome, telefono, email, indirizzo;

  /// Gli altri dati del cliente (righe «Nome: valore») e quando sono cambiati l'ultima volta (ms, per la rubrica).
  String campi, agg;

  factory ClienteCoppia.daJson(String? t) {
    try {
      final m = jsonDecode(t ?? '') as Map<String, dynamic>;
      String s(String k) => '${m[k] ?? ''}'.trim();
      return ClienteCoppia(
          uid: s('uid'),
          rif: s('rif'),
          nome: s('nome'),
          telefono: s('telefono'),
          email: s('email'),
          indirizzo: s('indirizzo'),
          // le vetture viaggiano in «mezzi» (dalla 3.6.12); le versioni di prima mandavano una vettura sola in «campi»
          campi: s('mezzi').isNotEmpty ? s('mezzi') : s('campi'),
          agg: s('agg'));
    } catch (_) {
      return ClienteCoppia();
    }
  }

  factory ClienteCoppia.daCliente(Cliente c) => ClienteCoppia(
      uid: c.uid,
      rif: c.rifNote,
      nome: c.nominativo,
      telefono: c.telefono,
      email: c.email,
      indirizzo: c.indirizzoCompleto,
      campi: c.campi,
      agg: '${c.updatedAt}');

  factory ClienteCoppia.daMappa(Map<String, String> m) => ClienteCoppia(
      uid: m['uid'] ?? '',
      rif: m['rif'] ?? '',
      nome: m['nome'] ?? '',
      telefono: m['telefono'] ?? '',
      email: m['email'] ?? '',
      indirizzo: m['indirizzo'] ?? '',
      campi: (m['mezzi'] ?? '').isNotEmpty ? m['mezzi']! : m['campi'] ?? '',
      agg: m['agg'] ?? '');

  Map<String, String> get mappa => {
        'uid': uid,
        'rif': rif,
        'nome': nome,
        'telefono': telefono,
        'email': email,
        'indirizzo': indirizzo,
        // «campi» vuoto: le versioni di prima lo leggevano come una vettura sola e avrebbero mischiato le vetture
        'campi': '',
        'mezzi': campi,
        'agg': agg
      };

  String get json => jsonEncode(mappa);
}

String _normale(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

/// Le ultime 9 cifre del telefono: «+39 333 1234567» e «3331234567» sono lo stesso numero.
String _cifre(String s) {
  final d = s.replaceAll(RegExp(r'\D'), '');
  return d.length > 9 ? d.substring(d.length - 9) : d;
}

/// Il cliente arrivato da tk-note: prima il legame (uid), poi lo stesso nome (in tutti e due gli ordini), poi lo
/// stesso telefono, altrimenti uno nuovo. Il legame con la cartella si ricorda. I contatti che mancano si
/// completano, quelli scritti qui non si toccano; gli altri dati (Targa, Km…) più recenti di quelli di qui, o
/// arrivati con un'accettazione ([aggiorna]), sostituiscono i vecchi. Restituisce l'id.
Future<int> clienteDaCoppia(Archivio a, ClienteCoppia x, {bool aggiorna = false}) async {
  final trovato = trovaClienteDaCoppia(a, x);
  if (trovato == null) {
    return a.salvaCliente(Cliente(
        uid: _uidDa(a, x.uid),
        nome: x.nome.isEmpty ? 'Cliente' : x.nome,
        telefono: x.telefono,
        email: x.email,
        indirizzo: x.indirizzo,
        campi: scriviMezzi(leggiMezzi(x.campi)),
        rifNote: x.uid));
  }
  return _completaCliente(a, trovato, x, aggiorna: aggiorna);
}

/// Il codice del cliente nuovo = quello della cartella di tk-note: se due dispositivi ricevono lo stesso cliente
/// insieme, creano lo stesso record e la sincronizzazione lo fonde (prima nascevano due clienti uguali).
String _uidDa(Archivio a, String uid) =>
    uid.isEmpty || a.clienti.any((c) => c.uid == uid) || a.eliminati.containsKey(uid) ? '' : uid;

/// I doppioni nati prima della 3.6.6, quando due dispositivi ricevevano lo stesso cliente da tk-note insieme: dei
/// clienti legati alla stessa cartella resta quello col codice della cartella, poi quello con preventivi, poi il
/// codice più piccolo (la stessa scelta su tutti i dispositivi); gli altri si tolgono, se non hanno preventivi.
Future<void> unisciDoppioniCoppia(Archivio a) async {
  final gruppi = <String, List<Cliente>>{};
  for (final c in a.clienti) {
    if (c.rifNote.isNotEmpty) (gruppi[c.rifNote] ??= []).add(c);
  }
  for (final e in gruppi.entries) {
    if (e.value.length < 2) continue;
    String chiave(Cliente c) => '${c.uid == e.key ? 0 : 1}${a.preventiviDi(c.id).isEmpty ? 1 : 0}${c.uid}';
    final l = e.value..sort((x, y) => chiave(x).compareTo(chiave(y)));
    for (final c in l.skip(1)) {
      await a.eliminaCliente(c);
    }
  }
}

/// Il cliente se c'è già (stesse regole di [clienteDaCoppia]), senza crearlo.
Cliente? trovaClienteDaCoppia(Archivio a, ClienteCoppia x) {
  final nome = _normale(x.nome), tel = _cifre(x.telefono);
  Cliente? trovato;
  if (x.rif.isNotEmpty) trovato = a.clienti.where((c) => c.uid == x.rif).firstOrNull;
  if (trovato == null && x.uid.isNotEmpty) trovato = a.clienti.where((c) => c.rifNote == x.uid).firstOrNull;
  if (trovato == null && nome.isNotEmpty) {
    trovato = a.clienti
        .where((c) => _normale(c.nominativo) == nome || _normale('${c.cognome} ${c.nome}') == nome)
        .firstOrNull;
  }
  if (trovato == null && tel.length >= 6) trovato = a.clienti.where((c) => _cifre(c.telefono) == tel).firstOrNull;
  return trovato;
}

Future<int> _completaCliente(Archivio a, Cliente trovato, ClienteCoppia x, {bool aggiorna = false}) async {
  var cambiato = false;
  final piuNuovo = aggiorna || (int.tryParse(x.agg) ?? 0) > trovato.updatedAt;
  // le vetture: quelle nuove si aggiungono; per le altre i dati più recenti sostituiscono, i vecchi riempiono i vuoti
  final campi = unisciMezzi(trovato.campi, x.campi, vinceArrivato: piuNuovo);
  if (campi != scriviMezzi(leggiMezzi(trovato.campi))) {
    trovato.campi = campi;
    cambiato = true;
  }
  if (x.uid.isNotEmpty && trovato.rifNote != x.uid) {
    trovato.rifNote = x.uid;
    cambiato = true;
  }
  if (trovato.telefono.trim().isEmpty && x.telefono.isNotEmpty) {
    trovato.telefono = x.telefono;
    cambiato = true;
  }
  if (trovato.email.trim().isEmpty && x.email.isNotEmpty) {
    trovato.email = x.email;
    cambiato = true;
  }
  if (trovato.indirizzoCompleto.isEmpty && x.indirizzo.isNotEmpty) {
    trovato.indirizzo = x.indirizzo;
    cambiato = true;
  }
  return cambiato ? a.salvaCliente(trovato) : trovato.id;
}

/// La rubrica di tk-clienti per il giro nello spazio Google: i clienti vanno in tk-note come cartelle, le cartelle
/// dei clienti di tk-note diventano clienti qui (quelli cancellati qui non tornano).
RubricaCoppia rubricaTkClienti(Archivio a,
        {Map<String, String> Function()? intestazione, Future<void> Function(Map<String, String>)? nuovaIntestazione}) =>
    RubricaCoppia(
      intestazione: intestazione,
      nuovaIntestazione: nuovaIntestazione,
      mia: () => [
        for (final c in a.clienti)
          if (c.uid.isNotEmpty) ClienteCoppia.daCliente(c).mappa
      ],
      arriva: (m, {required nuovo}) async {
        final x = ClienteCoppia.daMappa(m);
        if (nuovo || trovaClienteDaCoppia(a, x) != null) await clienteDaCoppia(a, x);
      },
    );

/// Arrivato da tk-note su un altro dispositivo, mentre qui si sincronizzava: il cliente si prepara subito,
/// il riquadro in Home dice cosa è arrivato e lo apre. Mai in silenzio, anche se qualcosa non va.
Future<void> arrivoDaNuvola(Archivio a, MemoriaCoppia mem, Map<String, String> m) async {
  final da = (m['dispositivo'] ?? '').isEmpty ? 'tk-note' : 'tk-note (${m['dispositivo']})';
  String testo;
  Map<String, String> apri;
  try {
    final x = ClienteCoppia.daJson(m['cliente']);
    final id = await clienteDaCoppia(a, x);
    final c = a.clienti.where((c) => c.id == id).firstOrNull;
    final chi = c?.nominativo ?? x.nome;
    if (m['cosa'] == 'preventivo') {
      testo = 'Da $da: fai un preventivo a $chi';
      apri = {'cosa': 'preventivo', 'cliente': c?.uid ?? ''};
    } else {
      testo = 'Da $da: il cliente $chi';
      apri = {'cosa': 'cliente', 'cliente': c?.uid ?? ''};
    }
  } catch (e) {
    debugPrint('coppia: $e');
    testo = 'Da $da è arrivato un cliente che non sono riuscito a leggere: rimandalo da tk-note.';
    apri = {};
  }
  await ricordaCoppia(mem, 'coppia_ricevuto', testo);
  await mem.coppiaScrivi('coppia_arrivo', jsonEncode({...apri, 'testo': testo}));
  arrivoCoppia.value++;
}

/// Cambia quando c'è un riquadro «arrivato» nuovo da mostrare in Home.
final arrivoCoppia = ValueNotifier<int>(0);

class Coppia {
  static const _canale = MethodChannel('tk-clienti/coppia');
  static const tkNote = 'it.pietrodefilippis.tknote';

  /// Le due app si trovano su Android e su iPhone.
  static bool get possibile =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static Future<bool> tkNoteInstallata() async {
    if (!possibile) return false;
    try {
      return await _canale.invokeMethod<bool>('installata', {'pacchetto': tkNote}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// «Samsung SM-A536B», «iPhone»: come gli altri dispositivi vedono questo.
  static Future<String> nomeDispositivo() async {
    try {
      final n = (await _canale.invokeMethod<String>('dispositivo'))?.trim() ?? '';
      if (n.isNotEmpty) return n;
    } catch (_) {}
    return defaultTargetPlatform == TargetPlatform.iOS ? 'iPhone' : 'Telefono Android';
  }

  static String get piattaforma => defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';

  /// [arrivo] = richiesta mandata da tk-note (all'avvio o con l'app già aperta).
  static Future<void> ascolta(void Function(Map<String, dynamic> dati) arrivo) async {
    if (!possibile) return;
    _canale.setMethodCallHandler((c) async {
      if (c.method == 'arrivato' && c.arguments is Map) arrivo(Map<String, dynamic>.from(c.arguments as Map));
    });
    try {
      // tutti quelli arrivati prima che l'app fosse pronta, in ordine (le versioni vecchie ne davano uno solo)
      final x = await _canale.invokeMethod<Object?>('iniziale');
      for (final m in x is List ? x : [x]) {
        if (m is Map) arrivo(Map<String, dynamic>.from(m));
      }
    } catch (_) {}
  }

  /// [dati]: cosa (documento, conto, cliente), cliente (json), percorso del PDF, nome, titolo, fattura, importo.
  static Future<bool> mandaATkNote(Map<String, String> dati) async {
    try {
      return await _canale.invokeMethod<bool>('manda', {'dati': dati}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> store() async {
    try {
      await _canale.invokeMethod<void>('store', {'pacchetto': tkNote});
    } catch (_) {}
  }
}
