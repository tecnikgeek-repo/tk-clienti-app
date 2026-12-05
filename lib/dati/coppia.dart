// tk-clienti e tk-note in coppia su Android (TkCoppia.kt) e su iPhone (TkCoppia in AppDelegate.swift).
// Da qui il PDF del preventivo, il conto da incassare e i dati del cliente vanno nella cartella del cliente
// in tk-note; da tk-note arriva la richiesta di fare un preventivo. Se l'altra app non c'è si consiglia di installarla.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'archivio.dart';
import 'modelli.dart';

/// Il cliente come lo passano le due app (stessi nomi dei campi in tk-note).
class ClienteCoppia {
  ClienteCoppia({this.nome = '', this.telefono = '', this.email = '', this.indirizzo = ''});

  String nome, telefono, email, indirizzo;

  factory ClienteCoppia.daJson(String? t) {
    try {
      final m = jsonDecode(t ?? '') as Map<String, dynamic>;
      String s(String k) => '${m[k] ?? ''}'.trim();
      return ClienteCoppia(nome: s('nome'), telefono: s('telefono'), email: s('email'), indirizzo: s('indirizzo'));
    } catch (_) {
      return ClienteCoppia();
    }
  }

  factory ClienteCoppia.daCliente(Cliente c) =>
      ClienteCoppia(nome: c.nominativo, telefono: c.telefono, email: c.email, indirizzo: c.indirizzoCompleto);

  String get json => jsonEncode({'nome': nome, 'telefono': telefono, 'email': email, 'indirizzo': indirizzo});
}

String _normale(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

/// Le ultime 9 cifre del telefono: «+39 333 1234567» e «3331234567» sono lo stesso numero.
String _cifre(String s) {
  final d = s.replaceAll(RegExp(r'\D'), '');
  return d.length > 9 ? d.substring(d.length - 9) : d;
}

/// Il cliente in anagrafica con lo stesso nome (in tutti e due gli ordini) o lo stesso telefono, altrimenti
/// uno nuovo. I contatti che mancano si completano, quelli scritti qui non si toccano. Restituisce l'id.
Future<int> clienteDaCoppia(Archivio a, ClienteCoppia x) async {
  final nome = _normale(x.nome), tel = _cifre(x.telefono);
  Cliente? trovato;
  if (nome.isNotEmpty) {
    trovato = a.clienti
        .where((c) => _normale(c.nominativo) == nome || _normale('${c.cognome} ${c.nome}') == nome)
        .firstOrNull;
  }
  if (trovato == null && tel.length >= 6) trovato = a.clienti.where((c) => _cifre(c.telefono) == tel).firstOrNull;
  if (trovato == null) {
    return a.salvaCliente(Cliente(
        nome: x.nome.isEmpty ? 'Cliente' : x.nome, telefono: x.telefono, email: x.email, indirizzo: x.indirizzo));
  }
  var cambiato = false;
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
