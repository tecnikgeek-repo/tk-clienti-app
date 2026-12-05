// Legame cliente ↔ cartella di tk-note: si ritrova anche dopo aver cambiato nome e telefono.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tkclienti/dati/archivio.dart';
import 'package:tkclienti/dati/coppia.dart';
import 'package:tkclienti/dati/database.dart';
import 'package:tkclienti/dati/modelli.dart';

Future<Archivio> _archivio() async {
  final f = '${Directory.systemTemp.path}/tkc_legame_${DateTime.now().microsecondsSinceEpoch}.db';
  final a = Archivio(await apriDatabase(percorso: f, fabbrica: databaseFactoryFfiNoIsolate));
  await a.ricarica();
  return a;
}

void main() {
  sqfliteFfiInit();

  test('il legame tiene anche se cambiano nome e telefono', () async {
    final a = await _archivio();
    // da tk-note arriva la cartella «Mario Rossi» (uid cart1): si crea il cliente e si ricorda il legame
    final id = await clienteDaCoppia(a, ClienteCoppia(uid: 'cart1', nome: 'Mario Rossi', telefono: '333 1234567'));
    var c = a.clienti.firstWhere((c) => c.id == id);
    expect(c.rifNote, 'cart1');
    expect(ClienteCoppia.daCliente(c).rif, 'cart1');
    expect(ClienteCoppia.daCliente(c).uid, c.uid);
    // qui cambiano nome e telefono: la cartella lo ritrova lo stesso
    c
      ..nome = 'Mario'
      ..cognome = 'Rossi Impianti'
      ..telefono = '081 555';
    await a.salvaCliente(c);
    expect(await clienteDaCoppia(a, ClienteCoppia(uid: 'cart1', nome: 'Mario Rossi', telefono: '333 1234567')), id);
    // e anche se arriva col solo uid del cliente
    expect(await clienteDaCoppia(a, ClienteCoppia(rif: c.uid, nome: 'Altro nome')), id);
    expect(a.clienti.length, 1);
    // i contatti arrivati riempiono solo i campi vuoti
    await clienteDaCoppia(a, ClienteCoppia(uid: 'cart1', telefono: '999', email: 'mario@rossi.it'));
    c = a.clienti.firstWhere((c) => c.id == id);
    expect(c.telefono, '081 555');
    expect(c.email, 'mario@rossi.it');
  });

  test('senza legame: nome, poi telefono, poi nuovo; il legame si aggiunge', () async {
    final a = await _archivio();
    final id = await a.salvaCliente(Cliente(nome: 'Anna', cognome: 'Bianchi', telefono: '+39 347 7654321'));
    expect(await clienteDaCoppia(a, ClienteCoppia(uid: 'x1', nome: 'bianchi anna')), id);
    expect(a.clienti.firstWhere((c) => c.id == id).rifNote, 'x1');
    final id2 = await a.salvaCliente(Cliente(nome: 'Luca', telefono: '3331112222'));
    expect(await clienteDaCoppia(a, ClienteCoppia(uid: 'x2', nome: 'Luca Verdi', telefono: '333 111 2222')), id2);
    final id3 = await clienteDaCoppia(a, ClienteCoppia(uid: 'x3', nome: 'Nuovo Cliente'));
    expect(id3, isNot(anyOf(id, id2)));
    expect(a.clienti.length, 3);
  });
}
