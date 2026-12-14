// Prove del motore di sincronizzazione con Google Drive su uno spazio finto: due e tre dispositivi, modifiche
// incrociate, cancellazioni, numeri di preventivo doppi, versione futura, file di tk-note che non si toccano.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tkclienti/dati/archivio.dart';
import 'package:tkclienti/dati/database.dart';
import 'package:tkclienti/dati/modelli.dart';
import 'package:tkclienti/dati/sincro_drive.dart';

class NuvolaFinta implements Nuvola {
  final file = <String, (String, DateTime)>{};
  var _orologio = DateTime.utc(2026, 12, 5);
  var caricati = 0;

  @override
  Future<List<FileNuvola>> elenco() async => [for (final e in file.entries) FileNuvola(e.key, e.key, e.value.$2)];

  @override
  Future<String> leggiTesto(FileNuvola f) async => file[f.nome]!.$1;

  @override
  Future<void> carica(String nome, File f, {FileNuvola? esistente}) async {
    caricati++;
    _orologio = _orologio.add(const Duration(seconds: 1));
    file[nome] = (await f.readAsString(), _orologio);
  }

  @override
  Future<void> elimina(FileNuvola f) async => file.remove(f.nome);
}

class MemoriaFinta implements MemoriaSincro {
  @override
  Intestazione intestazione = Intestazione();
  @override
  ConfigCommissione commissione = const ConfigCommissione();
  @override
  int aggIntestazione = 0, aggCommissione = 0;
  @override
  Map<String, int> driveLetti = {};
  @override
  String driveImpronta = '';
  @override
  List<String> campiListino = [], colonneListino = [];
  @override
  int aggListino = 0;

  @override
  Future<void> salvaListinoDaAltri(List<String> campi, List<String> colonne, int agg) async {
    campiListino = campi;
    colonneListino = colonne;
    aggListino = agg;
  }

  @override
  Future<void> salvaIntestazione(Intestazione i, {int? agg}) async {
    intestazione = i;
    aggIntestazione = agg ?? DateTime.now().millisecondsSinceEpoch;
  }

  @override
  Future<void> salvaCommissione(ConfigCommissione c, {int? agg}) async {
    commissione = c;
    aggCommissione = agg ?? DateTime.now().millisecondsSinceEpoch;
  }

  @override
  Future<void> salvaDriveLetti(Map<String, int> letti, String impronta) async {
    driveLetti = letti;
    driveImpronta = impronta;
  }
}

var _n = 0;

class Dispositivo {
  Dispositivo._(this.a, this.m, this.s);
  final Archivio a;
  final MemoriaFinta m;
  final SincroClienti s;

  static Future<Dispositivo> nuovo(NuvolaFinta n, String nome) async {
    final f = '${Directory.systemTemp.path}/tkclienti_sync_${DateTime.now().microsecondsSinceEpoch}_${_n++}.db';
    final a = Archivio(await apriDatabase(percorso: f, fabbrica: databaseFactoryFfiNoIsolate));
    await a.ricarica();
    final m = MemoriaFinta();
    return Dispositivo._(a, m, SincroClienti(a, m, n, nome, Directory.systemTemp));
  }

  Future<void> sync() => s.esegui();

  /// I dati, senza gli id locali: devono essere uguali su tutti i dispositivi.
  Future<String> dati() async {
    final x = await s.stato();
    return jsonEncode({for (final k in ['clienti', 'articoli', 'preventivi', 'movimenti', 'intestazione']) k: x[k]});
  }
}

Future<void> pausa() => Future<void>.delayed(const Duration(milliseconds: 3));

Future<int> nuovoPreventivo(Archivio a, int clienteId, {String codice = 'A1'}) async {
  final art = await a.articoloPerCodice(codice);
  return a.salvaPreventivo(Preventivo(clienteId: clienteId), [
    RigaPreventivo(codice: codice, descrizione: 'Filtro', quantita: 2, prezzoUnitario: 10, articoloId: art?.id),
  ]);
}

void main() {
  late NuvolaFinta nuvola;
  late Dispositivo a, b;

  setUp(() async {
    nuvola = NuvolaFinta();
    a = await Dispositivo.nuovo(nuvola, 'aaaa');
    b = await Dispositivo.nuovo(nuvola, 'bbbb');
  });

  test('tutto quello che si fa su un dispositivo arriva sull\'altro, con i collegamenti giusti', () async {
    final idC = await a.a.salvaCliente(Cliente(nome: 'Mario', cognome: 'Rossi', telefono: '333 1234567'));
    final art = Articolo(codice: 'A1', descrizione: 'Filtro olio', prezzoListino: 12.5, giacenza: 5);
    await a.a.salvaArticolo(art);
    await a.a.movimentaGiacenza((await a.a.articoloPerCodice('A1'))!, -2, 'SCARICO', 'Vendita');
    await nuovoPreventivo(a.a, idC);
    await a.m.salvaIntestazione(Intestazione(ragioneSociale: 'Officina Esposito'));
    await a.sync();
    await b.sync();

    expect(b.a.clienti.single.nominativo, 'Mario Rossi');
    final p = b.a.preventivi.single;
    expect(b.a.cliente(p.clienteId)!.nominativo, 'Mario Rossi');
    final pr = (await b.a.preventivoConRighe(p.id))!;
    final artB = (await b.a.articoloPerCodice('A1'))!;
    expect(pr.righe.single.articoloId, artB.id);
    expect(artB.giacenza, 3);
    expect((await b.a.movimenti(artB.id)).single.quantita, -2);
    expect(b.m.intestazione.ragioneSociale, 'Officina Esposito');
    expect(await b.dati(), await a.dati());
  });

  test('modifiche incrociate: di ogni cosa vale l\'ultima', () async {
    final idA = await a.a.salvaCliente(Cliente(nome: 'Anna'));
    final idB = await a.a.salvaCliente(Cliente(nome: 'Bruno'));
    await a.sync();
    await b.sync();
    await pausa();
    // A cambia Anna, B cambia Bruno; poi tutti e due Anna, B per ultimo
    await a.a.salvaCliente(a.a.cliente(idA)!.copia()..telefono = '111');
    final brunoB = b.a.clienti.firstWhere((c) => c.nome == 'Bruno');
    await b.a.salvaCliente(brunoB.copia()..telefono = '222');
    await pausa();
    final annaB = b.a.clienti.firstWhere((c) => c.nome == 'Anna');
    await b.a.salvaCliente(annaB.copia()..email = 'anna@b.it');
    for (final d in [a, b, a]) {
      await d.sync();
    }
    expect(await b.dati(), await a.dati());
    final anna = a.a.cliente(idA)!;
    expect(anna.email, 'anna@b.it'); // vince B, che ha modificato per ultimo
    expect(anna.telefono, ''); // la modifica di A era più vecchia
    expect(a.a.cliente(idB)!.telefono, '222');
  });

  test('le cancellazioni arrivano e non ricompaiono', () async {
    final idC = await a.a.salvaCliente(Cliente(nome: 'Carla'));
    await a.a.salvaArticolo(Articolo(codice: 'A1', descrizione: 'Filtro'));
    final idP = await nuovoPreventivo(a.a, idC);
    await a.sync();
    await b.sync();
    expect(b.a.preventivi, hasLength(1));
    await pausa();
    await a.a.eliminaPreventivo(a.a.preventivi.firstWhere((p) => p.id == idP));
    await a.a.eliminaArticolo((await a.a.articoloPerCodice('A1'))!);
    await a.a.eliminaCliente(a.a.cliente(idC)!);
    for (final d in [a, b, a, b]) {
      await d.sync();
    }
    expect(b.a.preventivi, isEmpty);
    expect(b.a.clienti, isEmpty);
    expect(b.a.nArticoli, 0);
    expect(a.a.clienti, isEmpty);
    expect(await b.dati(), await a.dati());
  });

  test('un cliente cancellato di qua ma con un preventivo nuovo di là resta', () async {
    final idC = await a.a.salvaCliente(Cliente(nome: 'Dario'));
    await a.sync();
    await b.sync();
    await pausa();
    await a.a.eliminaCliente(a.a.cliente(idC)!);
    await pausa();
    await nuovoPreventivo(b.a, b.a.clienti.single.id);
    for (final d in [a, b, a, b]) {
      await d.sync();
    }
    expect(a.a.clienti.single.nome, 'Dario');
    expect(a.a.preventivi, hasLength(1));
    expect(await b.dati(), await a.dati());
  });

  test('stesso numero di preventivo fatto su due dispositivi: tutti e due restano, con numeri diversi', () async {
    final idC = await a.a.salvaCliente(Cliente(nome: 'Elena'));
    await a.sync();
    await b.sync();
    await nuovoPreventivo(a.a, idC);
    await nuovoPreventivo(b.a, b.a.clienti.single.id);
    expect(a.a.preventivi.single.numero, b.a.preventivi.single.numero);
    for (final d in [a, b, a, b]) {
      await d.sync();
    }
    final numeri = a.a.preventivi.map((p) => p.numero).toSet();
    expect(numeri, hasLength(2));
    expect(b.a.preventivi.map((p) => p.numero).toSet(), numeri);
    expect(await b.dati(), await a.dati());
  });

  test('articolo con il codice cambiato: il vecchio sparisce anche di là', () async {
    await a.a.salvaArticolo(Articolo(codice: 'VECCHIO', descrizione: 'Pastiglie'));
    await a.sync();
    await b.sync();
    await pausa();
    final x = (await a.a.articoloPerCodice('VECCHIO'))!;
    await a.a.salvaArticolo(x.copia()..codice = 'NUOVO');
    await a.sync();
    await b.sync();
    expect(await b.a.articoloPerCodice('VECCHIO'), isNull);
    expect((await b.a.articoloPerCodice('NUOVO'))!.descrizione, 'Pastiglie');
  });

  test('tre dispositivi arrivano agli stessi dati', () async {
    final c = await Dispositivo.nuovo(nuvola, 'cccc');
    await a.a.salvaCliente(Cliente(nome: 'Franco'));
    await b.a.salvaCliente(Cliente(nome: 'Gina'));
    await c.a.salvaArticolo(Articolo(codice: 'Z9', descrizione: 'Olio'));
    await c.m.salvaCommissione(const ConfigCommissione(percentualeDefault: 7));
    for (final d in [a, b, c, a, b, c]) {
      await d.sync();
    }
    expect(a.a.clienti.map((x) => x.nome).toSet(), {'Franco', 'Gina'});
    expect(await a.dati(), await b.dati());
    expect(await b.dati(), await c.dati());
    expect(a.m.commissione.percentualeDefault, 7);
  });

  test('la scelta dei dati degli articoli passa da un dispositivo all\'altro, vale l\'ultima', () async {
    await a.sync();
    expect(await a.s.stato(), isNot(contains('listino'))); // mai toccata: il file resta quello di prima
    a.m
      ..campiListino = ['codice', 'col:Marca', 'prezzo']
      ..colonneListino = ['Marca', 'Modello']
      ..aggListino = 100;
    await a.sync();
    await b.sync();
    expect(b.m.campiListino, ['codice', 'col:Marca', 'prezzo']);
    expect(b.m.colonneListino, ['Marca', 'Modello']);
    // B cambia dopo: arriva ad A; una scelta più vecchia non torna indietro
    b.m
      ..campiListino = ['col:Modello', 'codice']
      ..aggListino = 200;
    for (final d in [b, a, b]) {
      await d.sync();
    }
    expect(a.m.campiListino, ['col:Modello', 'codice']);
    expect(b.m.campiListino, ['col:Modello', 'codice']);
    expect(a.m.aggListino, 200);
  });

  test('senza modifiche non si rimanda il file', () async {
    await a.a.salvaCliente(Cliente(nome: 'Ugo'));
    await a.sync();
    final prima = nuvola.caricati;
    await a.sync();
    await a.sync();
    expect(nuvola.caricati, prima);
  });

  test('versione futura: non si tocca niente e si chiede di aggiornare', () async {
    nuvola.file['clienti-dati-futuro.json'] = (jsonEncode({'app': 'tk-clienti', 'formato': 2}), DateTime.utc(2027));
    await a.a.salvaCliente(Cliente(nome: 'Vera'));
    await expectLater(a.sync(), throwsA(contains('Aggiorna tk-clienti')));
    expect(nuvola.file.containsKey('clienti-dati-aaaa.json'), isFalse);
  });

  test('cancellare i dati online tocca solo i file di tk-clienti', () async {
    nuvola.file['dati-telefono.json'] = ('{}', DateTime.utc(2026));
    nuvola.file['doc-abc'] = ('x', DateTime.utc(2026));
    await a.a.salvaCliente(Cliente(nome: 'Zeno'));
    await a.sync();
    await a.s.svuota();
    expect(nuvola.file.keys.toSet(), {'dati-telefono.json', 'doc-abc'});
  });

  test('legge il file scritto dal programma per computer, e lo rimette uguale', () async {
    final testo = File('test/campioni/drive-dal-computer.json').readAsStringSync();
    nuvola.file['clienti-dati-computer.json'] = (testo, DateTime.utc(2026, 12, 5));
    await a.sync();
    expect(a.a.clienti.single.nominativo, 'Luca Bianchi');
    expect(a.a.clienti.single.campi, 'Targa: CD456EF\nKm: 80.000');
    final art = (await a.a.articoloPerCodice('B7'))!;
    expect(art.descrizione, 'Pastiglie «Brembo»');
    expect(art.giacenza, 3);
    expect(await a.a.movimenti(art.id), hasLength(1));
    final pr = (await a.a.preventivoConRighe(a.a.preventivi.single.id))!;
    expect(pr.righe.single.articoloId, art.id);
    expect(a.m.intestazione.ragioneSociale, 'Ricambi Bianchi');
    expect(a.m.campiListino, ['col:Modello', 'prezzo']);
    expect(a.m.colonneListino, ['Modello']);
    final pc = jsonDecode(testo) as Map<String, dynamic>;
    final mio = await a.s.stato();
    String ordinato(Object? x) => jsonEncode(_ordina(x));
    for (final k in ['clienti', 'articoli', 'preventivi', 'movimenti', 'eliminati']) {
      expect(ordinato(mio[k]), ordinato(pc[k]), reason: k);
    }
  });

  test('campione per il programma per computer (con CAMPIONE=percorso)', () async {
    final dove = Platform.environment['CAMPIONE'];
    if (dove == null) return;
    final idC = await a.a.salvaCliente(Cliente(
        nome: 'Mario', cognome: 'Rossi', telefono: '333 1234567', citta: 'Napoli', campi: 'Targa: AB123CD\nKm: 125.000'));
    await a.a.salvaArticolo(Articolo(codice: 'A1', descrizione: 'Filtro olio «Bosch»', prezzoListino: 12.5, giacenza: 5));
    await a.a.movimentaGiacenza((await a.a.articoloPerCodice('A1'))!, -2, 'SCARICO', 'Vendita');
    await nuovoPreventivo(a.a, idC);
    final via = await a.a.salvaCliente(Cliente(nome: 'Da', cognome: 'Cancellare'));
    await a.a.eliminaCliente(a.a.cliente(via)!);
    await a.m.salvaIntestazione(Intestazione(ragioneSociale: 'Officina Esposito', iban: 'IT00X'));
    await a.m.salvaCommissione(const ConfigCommissione(percentualeDefault: 5, baseCalcolo: baseTotale));
    await a.m.salvaListinoDaAltri(['codice', 'col:Marca', 'descrizione'], ['Marca'], 7);
    await a.sync();
    File(dove).writeAsStringSync(nuvola.file['clienti-dati-aaaa.json']!.$1);
  });

  test('chi aggiorna l\'app riceve un uid per ogni cliente, preventivo e movimento', () async {
    final idC = await a.a.salvaCliente(Cliente(nome: 'Ivo'));
    await a.a.db.update('clienti', {'uid': ''}, where: 'id = ?', whereArgs: [idC]);
    await assegnaUid(a.a.db);
    final r = await a.a.db.query('clienti');
    expect('${r.single['uid']}', hasLength(32));
  });
}

/// Chiavi in ordine e numeri interi scritti come decimali (Python e Dart scrivono 3.0 / 3 in modo diverso).
Object? _ordina(Object? x) => switch (x) {
      Map m => {for (final k in (m.keys.map((k) => '$k').toList()..sort())) k: _ordina(m[k])},
      List l => [for (final v in l) _ordina(v)],
      num n => n.toDouble(),
      _ => x,
    };
