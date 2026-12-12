// Accettazione e dati del cliente: campi «Nome: valore», coppia con tk-note (vince il dato più recente),
// database che si aggiorna, PDF da far firmare con l'intestazione dell'attività.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tkclienti/dati/archivio.dart';
import 'package:tkclienti/dati/campi_cliente.dart';
import 'package:tkclienti/dati/coppia.dart';
import 'package:tkclienti/dati/database.dart';
import 'package:tkclienti/dati/modelli.dart';
import 'package:tkclienti/dati/pdf_preventivo.dart';

Future<Archivio> _archivio() async {
  final f = '${Directory.systemTemp.path}/tkc_acc_${DateTime.now().microsecondsSinceEpoch}.db';
  final a = Archivio(await apriDatabase(percorso: f, fabbrica: databaseFactoryFfiNoIsolate));
  await a.ricarica();
  return a;
}

ByteData _font(String n) => ByteData.view(File('assets/font/$n').readAsBytesSync().buffer);

void main() {
  sqfliteFfiInit();

  test('campi: leggere, scrivere, completare, aggiornare', () {
    final l = leggiCampi('Targa: AB123CD\nKm:125.000\n\nNote');
    expect([for (final c in l) '${c.nome}=${c.valore}'], ['Targa=AB123CD', 'Km=125.000', 'Note=']);
    expect(scriviCampi([Campo('Tar:ga', 'X\nY'), Campo(' ', 'via')]), 'Tar ga: X Y');
    // completare: riempie solo i vuoti e aggiunge quelli che mancano
    expect(completaCampi('Targa: AB\nKm: ', 'Targa: ZZ\nKm: 10\nColore: rosso'), 'Targa: AB\nKm: 10\nColore: rosso');
    // aggiornare: i valori nuovi sostituiscono, i vuoti non cancellano
    expect(aggiornaCampi('Targa: AB\nKm: 10', [Campo('km', '20'), Campo('Targa', ''), Campo('Modello', 'Panda')]),
        'Targa: AB\nKm: 20\nModello: Panda');
    expect(campiCompilati('Targa: AB\nKm: ').map((c) => c.nome), ['Targa']);
  });

  test('settori: i dati del settore si aggiungono a quelli del cliente', () {
    final s = settoreDa('auto')!;
    expect(s.titoloDati, 'Vettura');
    expect(campiDaMostrare('Km: 5\nColore: blu', s).map((c) => c.nome), ['Km', 'Colore', 'Targa', 'Modello']);
    expect(settoreDa(''), isNull);
    expect(settoreDa('sconosciuto')!.id, 'generico');
  });

  test('database: i clienti hanno gli altri dati e si salvano', () async {
    final a = await _archivio();
    final id = await a.salvaCliente(Cliente(nome: 'Mario', campi: 'Targa: AB123CD'));
    expect(a.cliente(id)!.campi, 'Targa: AB123CD');
    expect(a.cliente(id)!.copia().campi, 'Targa: AB123CD');
  });

  test('database della versione 5: si aggiunge la colonna dei dati', () async {
    final f = '${Directory.systemTemp.path}/tkc_v5_${DateTime.now().microsecondsSinceEpoch}.db';
    // un database della versione 5: lo schema di oggi senza la colonna dei dati
    final vecchio = await apriDatabase(percorso: f, fabbrica: databaseFactoryFfiNoIsolate);
    await vecchio.insert('clienti', {
      'nome': 'Anna', 'cognome': '', 'telefono': '', 'email': '', 'piva': '', 'codiceFiscale': '', 'codiceSdi': '',
      'pec': '', 'indirizzo': '', 'cap': '', 'citta': '', 'provincia': '', 'note': '', 'tag': '',
      'commissionePerc': -1, 'createdAt': 1, 'updatedAt': 1, 'uid': 'u1',
    });
    await vecchio.execute('ALTER TABLE clienti DROP COLUMN campi');
    await vecchio.setVersion(5);
    await vecchio.close();
    final db = await apriDatabase(percorso: f, fabbrica: databaseFactoryFfiNoIsolate);
    final a = Archivio(db);
    await a.ricarica();
    expect(a.clienti.single.nome, 'Anna');
    expect(a.clienti.single.campi, '');
    await a.salvaCliente(a.clienti.single..campi = 'Km: 1');
    expect(a.clienti.single.campi, 'Km: 1');
  });

  test('coppia: i dati più recenti sostituiscono, quelli vecchi riempiono solo i vuoti', () async {
    final a = await _archivio();
    // dalla cartella di tk-note arriva un cliente nuovo con la vettura
    final id = await clienteDaCoppia(a, ClienteCoppia(uid: 'cart1', nome: 'Luca Verdi', campi: 'Targa: CD456EF\nKm: 80.000'));
    var c = a.cliente(id)!;
    expect(c.campi, 'Targa: CD456EF\nKm: 80.000');
    expect(ClienteCoppia.daCliente(c).agg, '${c.updatedAt}');
    // un dato vecchio (agg prima dell'ultima modifica qui) non cambia i km, ma aggiunge quello che manca
    await clienteDaCoppia(a, ClienteCoppia(uid: 'cart1', campi: 'Targa: CD 456 EF\nKm: 50.000\nColore: rosso', agg: '1'));
    c = a.cliente(id)!;
    expect(campiCompilati(c.campi).map((x) => '${x.nome}=${x.valore}'), ['Targa=CD456EF', 'Km=80.000', 'Colore=rosso']);
    // le vetture viaggiano in «mezzi»; una seconda vettura si aggiunge all'archivio del cliente
    expect(ClienteCoppia.daCliente(c).mappa['mezzi'], c.campi);
    expect(ClienteCoppia.daCliente(c).mappa['campi'], '');
    await clienteDaCoppia(a, ClienteCoppia.daMappa({'uid': 'cart1', 'mezzi': 'Targa: ZZ999ZZ\nModello: Fiat Panda', 'agg': '1'}));
    c = a.cliente(id)!;
    expect(leggiMezzi(c.campi).map(nomeMezzo), ['CD456EF · 80.000', 'ZZ999ZZ · Fiat Panda']);
    // un'accettazione più recente in tk-note: i km nuovi arrivano
    final dopo = c.updatedAt + 1000;
    await clienteDaCoppia(a, ClienteCoppia(uid: 'cart1', campi: 'Targa: CD456EF\nKm: 95.000', agg: '$dopo'));
    c = a.cliente(id)!;
    expect(leggiMezzi(c.campi).first.firstWhere((x) => x.nome == 'Km').valore, '95.000');
    // arriva di nuovo uguale: niente da salvare (niente rimbalzi fra le due app)
    final prima = c.updatedAt;
    await clienteDaCoppia(a, ClienteCoppia(uid: 'cart1', campi: 'Targa: CD456EF\nKm: 95.000', agg: '${prima + 5000}'));
    expect(a.cliente(id)!.updatedAt, prima);
  });

  test('PDF dell\'accettazione con intestazione, dati, lavori e firma', () async {
    final c = Cliente(nome: 'Luca', cognome: 'Verdi', telefono: '333 1111111', citta: 'Napoli');
    final it = Intestazione(ragioneSociale: 'Officina Bianchi', piva: '01234567890', citta: 'Napoli', telefono: '081 555');
    final byte = await creaPdfAccettazione(
        c, [Campo('Targa', 'CD456EF'), Campo('Modello', 'Fiat Panda'), Campo('Km', '95.000')], ['Tagliando', 'Controllo freni'], it,
        data: DateTime(2026, 12, 12),
        problema: 'Vibra in autostrada sopra i 100 all\'ora.\nSpia motore accesa a freddo.',
        titoloDati: 'Vettura',
        fontNormale: _font('Roboto-Regular.ttf'),
        fontGrassetto: _font('Roboto-Bold.ttf'));
    expect(String.fromCharCodes(byte.take(5)), '%PDF-');
    expect(byte.length, greaterThan(5000));
    expect(nomeFileAccettazione(c, DateTime(2026, 12, 12)), 'Accettazione_2026-12-12_Verdi.pdf');
    Directory('build/anteprime').createSync(recursive: true);
    File('build/anteprime/accettazione.pdf').writeAsBytesSync(byte);
    // tanti lavori: va su più pagine e la firma resta in fondo
    final lunga = await creaPdfAccettazione(c, const [], [for (var i = 1; i <= 40; i++) 'Lavoro numero $i'], it,
        data: DateTime(2026, 12, 12), fontNormale: _font('Roboto-Regular.ttf'), fontGrassetto: _font('Roboto-Bold.ttf'));
    File('build/anteprime/accettazione-lunga.pdf').writeAsBytesSync(lunga);
    expect(lunga.length, greaterThan(byte.length));
  });
}
