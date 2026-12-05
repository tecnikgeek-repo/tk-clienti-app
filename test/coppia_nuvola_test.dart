// Prove della coppia attraverso lo spazio Google (coppia_nuvola.dart, identico nelle due app): presenze, messaggi
// presi una volta sola, PDF accanto, pulizia, versioni future. FILE IDENTICO in tk-clienti-app e tk-note-app.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// ignore: avoid_relative_lib_imports
import '../lib/dati/coppia_nuvola.dart';

class _Spazio implements CasellaCoppia {
  final file = <String, (String nome, List<int> dati, int t)>{};
  var _n = 0, caricati = 0;
  int ora = DateTime(2026, 12, 5, 10).millisecondsSinceEpoch;

  /// Un elenco fermo, come quello letto da un altro dispositivo un attimo prima.
  List<FileCoppia>? fermo;

  @override
  Future<List<FileCoppia>> elencoCoppia() async =>
      fermo ??
      [
        for (final e in file.entries)
          if (e.value.$1.startsWith('presenza-') || e.value.$1.startsWith('coppia-'))
            FileCoppia(e.key, e.value.$1, DateTime.fromMillisecondsSinceEpoch(e.value.$3))
      ];

  @override
  Future<List<int>> leggiCoppia(FileCoppia f) async => file[f.id]?.$2 ?? (throw 'non c\'è');

  @override
  Future<void> caricaCoppia(String nome, List<int> dati, {FileCoppia? esistente}) async {
    caricati++;
    file[esistente?.id ?? 'f${_n++}'] = (nome, List.of(dati), ora);
  }

  @override
  Future<bool> eliminaCoppia(FileCoppia f) async => file.remove(f.id) != null;

  Iterable<String> get nomi => file.values.map((v) => v.$1);
}

class _Memoria implements MemoriaCoppia {
  final m = <String, String>{};
  @override
  String coppiaLeggi(String chiave) => m[chiave] ?? '';
  @override
  Future<void> coppiaScrivi(String chiave, String valore) async => m[chiave] = valore;
}

CoppiaNuvola _disp(_Spazio s, _Memoria m, String app, String id, String nome, {String versione = '1.0.0'}) =>
    CoppiaNuvola(s, m,
        app: app,
        dispositivo: id,
        nome: nome,
        piattaforma: app == 'tk-note' ? 'windows' : 'android',
        versione: versione,
        temp: Directory.systemTemp.createTempSync('coppia'),
        ora: () => s.ora);

const _giorno = 24 * 3600 * 1000;

void main() {
  test('presenze: ognuno vede l\'altra app, non la propria', () async {
    final s = _Spazio();
    final mc = _Memoria(), mn = _Memoria();
    final cl = _disp(s, mc, 'tk-clienti', 'aaa', 'Samsung SM-A536B');
    final no = _disp(s, mn, 'tk-note', 'bbb', 'PC ufficio');
    await cl.giro((_) async {});
    await no.giro((_) async {});
    await cl.giro((_) async {});
    expect(CoppiaNuvola.presenze(mc, ora: s.ora).map((p) => p.nome), ['PC ufficio']);
    expect(CoppiaNuvola.presenze(mn, ora: s.ora).map((p) => p.nome), ['Samsung SM-A536B']);
    expect(s.nomi.toSet(), {'presenza-tk-clienti-aaa.json', 'presenza-tk-note-bbb.json'});
    expect(descriviPresenze(CoppiaNuvola.presenze(mc, ora: s.ora), s.ora), 'PC ufficio (oggi)');
  });

  test('la presenza si riscrive solo se cambia o una volta al giorno', () async {
    final s = _Spazio();
    final m = _Memoria();
    await _disp(s, m, 'tk-clienti', 'aaa', 'iPhone').giro((_) async {});
    await _disp(s, m, 'tk-clienti', 'aaa', 'iPhone').giro((_) async {});
    expect(s.caricati, 1);
    await _disp(s, m, 'tk-clienti', 'aaa', 'iPhone', versione: '1.0.1').giro((_) async {});
    expect(s.caricati, 2);
    s.ora += _giorno;
    await _disp(s, m, 'tk-clienti', 'aaa', 'iPhone', versione: '1.0.1').giro((_) async {});
    expect(s.caricati, 3);
    expect(s.nomi.where((n) => n.startsWith('presenza-')).length, 1);
  });

  test('presenze vecchie: dopo 60 giorni l\'altra non c\'è più, quelle della mia app si tolgono', () async {
    final s = _Spazio();
    final mc = _Memoria(), mn = _Memoria();
    await _disp(s, mn, 'tk-note', 'vecchio', 'PC vecchio').giro((_) async {});
    await _disp(s, mc, 'tk-clienti', 'tel', 'iPhone').giro((_) async {});
    expect(CoppiaNuvola.presenze(mc, ora: s.ora).length, 1);
    s.ora += 61 * _giorno;
    await _disp(s, mc, 'tk-clienti', 'tel', 'iPhone').giro((_) async {});
    expect(CoppiaNuvola.presenze(mc, ora: s.ora), isEmpty);
    await _disp(s, _Memoria(), 'tk-note', 'nuovo', 'PC nuovo').giro((_) async {});
    expect(s.nomi.contains('presenza-tk-note-vecchio.json'), isFalse);
  });

  test('messaggio col PDF: arriva una volta, col PDF intero, e i file spariscono', () async {
    final s = _Spazio();
    final cl = _disp(s, _Memoria(), 'tk-clienti', 'tel', 'iPhone');
    final pdf = File('${Directory.systemTemp.createTempSync('pdf').path}/Preventivo-2026-001.pdf')
      ..writeAsBytesSync(List.generate(5000, (i) => i % 251));
    await cl.manda({
      'cosa': 'documento',
      'cliente': jsonEncode({'uid': 'u1', 'nome': 'Mario Rossi'}),
      'nome': 'Preventivo-2026-001.pdf',
      'percorso': pdf.path,
    }, pdf: pdf);
    expect(s.nomi.where((n) => n.startsWith('coppia-tk-note-')).length, 2);
    final arrivati = <Map<String, String>>[];
    List<int>? letto;
    final mn = _Memoria();
    final n = await _disp(s, mn, 'tk-note', 'pc', 'PC ufficio').giro((m) async {
      arrivati.add(m);
      letto = File(m['percorso']!).readAsBytesSync();
    });
    expect(n, 1);
    expect(arrivati.single['cosa'], 'documento');
    expect(arrivati.single['da'], 'tk-clienti');
    expect(arrivati.single['a'], 'tk-note');
    expect(arrivati.single['dispositivo'], 'iPhone');
    expect(arrivati.single['pdf'], '1');
    expect(jsonDecode(arrivati.single['cliente']!)['uid'], 'u1');
    expect(letto, pdf.readAsBytesSync());
    expect(File(arrivati.single['percorso']!).existsSync(), isFalse);
    expect(s.nomi.where((n) => n.startsWith('coppia-')), isEmpty);
    // un secondo giro non lo rifà
    expect(await _disp(s, mn, 'tk-note', 'pc', 'PC ufficio').giro((m) async => arrivati.add(m)), 0);
    expect(arrivati.length, 1);
  });

  test('due dispositivi lo vedono insieme: lo esegue uno solo', () async {
    final s = _Spazio();
    await _disp(s, _Memoria(), 'tk-note', 'pc', 'PC').manda({'cosa': 'preventivo', 'cliente': '{}'});
    final visto = await s.elencoCoppia();
    var volte = 0;
    await _disp(s, _Memoria(), 'tk-clienti', 'a', 'A').giro((_) async => volte++);
    s.fermo = visto; // il secondo aveva letto l'elenco prima che il primo lo prendesse
    await _disp(s, _Memoria(), 'tk-clienti', 'b', 'B').giro((_) async => volte++);
    expect(volte, 1);
  });

  test('i messaggi per l\'altra app non si toccano, quelli vecchi si buttano, quelli futuri si lasciano', () async {
    final s = _Spazio();
    await _disp(s, _Memoria(), 'tk-clienti', 'tel', 'iPhone').manda({'cosa': 'cliente', 'cliente': '{}'});
    var volte = 0;
    await _disp(s, _Memoria(), 'tk-clienti', 'tel2', 'iPad').giro((_) async => volte++);
    expect(volte, 0);
    expect(s.nomi.where((n) => n.startsWith('coppia-tk-note-')).length, 1);

    s.file['futuro'] = ('coppia-tk-note-ffff.json', utf8.encode(jsonEncode({'formato': '2', 'cosa': 'nuova'})), s.ora);
    s.ora += 31 * _giorno;
    s.file['futuro2'] = ('coppia-tk-note-eeee.json', utf8.encode(jsonEncode({'formato': '2', 'cosa': 'nuova'})), s.ora);
    s.file['orfano'] = ('coppia-tk-note-dddd.pdf', [1, 2, 3], s.ora - 2 * _giorno);
    await _disp(s, _Memoria(), 'tk-note', 'pc', 'PC').giro((_) async => volte++);
    expect(volte, 0);
    expect(s.nomi.where((n) => n.startsWith('coppia-')).toList(), ['coppia-tk-note-eeee.json']);
  });

  test('un errore di chi esegue non blocca gli altri messaggi', () async {
    final s = _Spazio();
    final cl = _disp(s, _Memoria(), 'tk-clienti', 'tel', 'iPhone');
    await cl.manda({'cosa': 'conto', 'titolo': 'uno'});
    s.ora += 1000;
    await cl.manda({'cosa': 'conto', 'titolo': 'due'});
    final titoli = <String>[];
    final n = await _disp(s, _Memoria(), 'tk-note', 'pc', 'PC').giro((m) async {
      if (m['titolo'] == 'uno') throw 'guasto';
      titoli.add(m['titolo']!);
    });
    expect(n, 1);
    expect(titoli, ['due']);
    expect(s.nomi.where((n) => n.startsWith('coppia-')), isEmpty);
  });

  test('svuota e togliPresenza toccano solo i file di questa app', () async {
    final s = _Spazio();
    final mc = _Memoria();
    final cl = _disp(s, mc, 'tk-clienti', 'tel', 'iPhone');
    final no = _disp(s, _Memoria(), 'tk-note', 'pc', 'PC');
    await cl.giro((_) async {});
    await no.giro((_) async {});
    await no.manda({'cosa': 'cliente'});
    await cl.manda({'cosa': 'cliente'});
    s.file['dati'] = ('dati-pc.json', [1], s.ora);
    s.file['clienti'] = ('clienti-dati-tel.json', [1], s.ora);
    await cl.togliPresenza();
    expect(s.nomi.contains('presenza-tk-clienti-tel.json'), isFalse);
    await cl.svuota();
    expect(s.nomi.toSet(), {'presenza-tk-note-pc.json', 'dati-pc.json', 'clienti-dati-tel.json'}
      ..add(s.nomi.firstWhere((n) => n.startsWith('coppia-tk-note-'))));
    expect(s.nomi.where((n) => n.startsWith('coppia-tk-clienti-')), isEmpty);
  });

  test('ultimo mandato e ricevuto', () async {
    final m = _Memoria();
    expect(ricordoCoppia(m, 'coppia_mandato'), isNull);
    await ricordaCoppia(m, 'coppia_mandato', 'PDF di Mario\nRossi', ora: 123);
    expect(ricordoCoppia(m, 'coppia_mandato'), ('PDF di Mario Rossi', 123));
    expect(quandoFa(DateTime(2026, 12, 3, 23).millisecondsSinceEpoch, DateTime(2026, 12, 5, 1).millisecondsSinceEpoch),
        '2 giorni fa');
  });

  test('lo sapevi: dopo 3 giorni, promemoria a 30, poi mai più', () async {
    final m = _Memoria();
    const g = 24 * 3600 * 1000;
    expect(await sapeviDaMostrare(m, altraCe: false, ora: 1000), isFalse);
    expect(await sapeviDaMostrare(m, altraCe: false, ora: 1000 + 2 * g), isFalse);
    expect(await sapeviDaMostrare(m, altraCe: true, ora: 1000 + 3 * g), isFalse);
    expect(await sapeviDaMostrare(m, altraCe: false, ora: 1000 + 3 * g), isTrue);
    await sapeviChiuso(m, ora: 1000 + 4 * g);
    expect(await sapeviDaMostrare(m, altraCe: false, ora: 1000 + 20 * g), isFalse);
    expect(await sapeviDaMostrare(m, altraCe: false, ora: 1000 + 34 * g), isTrue);
    await sapeviChiuso(m, ora: 1000 + 35 * g);
    expect(await sapeviDaMostrare(m, altraCe: false, ora: 1000 + 400 * g), isFalse);
    final m2 = _Memoria();
    await sapeviDaMostrare(m2, altraCe: false, ora: 1000);
    await sapeviChiuso(m2, mai: true, ora: 2000);
    expect(await sapeviDaMostrare(m2, altraCe: false, ora: 1000 + 400 * g), isFalse);
  });

  // Lo stesso formato fra telefono e computer: si legge il campione scritto dal programma Python
  // (tk_coppia_nuvola.py, «--campione») e si scrive quello che legge lui.
  test('campioni fra telefono e computer', () async {
    final f = File('test/campioni/coppia-dal-computer.json');
    if (f.existsSync()) {
      final j = jsonDecode(f.readAsStringSync()) as Map;
      final p = Presenza.da(j['presenza']);
      expect(p, isNotNull);
      expect(p!.app, 'tk-note');
      expect(p.nome, isNotEmpty);
      final m = (j['messaggio'] as Map).cast<String, Object?>();
      expect(m['formato'], '1');
      expect(m['da'], 'tk-note');
      expect(m['a'], 'tk-clienti');
      expect(jsonDecode(m['cliente'] as String)['uid'], isNotEmpty);
      // e il giro lo prende come se fosse arrivato da Google
      final s = _Spazio();
      s.file['p'] = ('presenza-tk-note-pc.json', utf8.encode(jsonEncode(j['presenza'])), s.ora);
      s.file['m'] = ('coppia-tk-clienti-${m['id']}.json', utf8.encode(jsonEncode(m)), s.ora);
      final arrivati = <Map<String, String>>[];
      final mem = _Memoria();
      await _disp(s, mem, 'tk-clienti', 'tel', 'iPhone').giro((x) async => arrivati.add(x));
      expect(arrivati.single['cosa'], m['cosa']);
      expect(CoppiaNuvola.presenze(mem, ora: p.quando).single.nome, p.nome);
    }
    // il campione per il computer
    final s = _Spazio();
    final mem = _Memoria();
    final cl = _disp(s, mem, 'tk-clienti', 'tel', 'Samsung SM-A536B', versione: '3.5.0');
    await cl.giro((_) async {});
    await cl.manda({
      'cosa': 'conto',
      'cliente': jsonEncode({'uid': 'c0ffee', 'rif': '', 'nome': 'Mario Rossi', 'telefono': '333 1234567', 'email': '', 'indirizzo': ''}),
      'titolo': 'Preventivo 2026-001',
      'importo': '163480',
    });
    Map<String, Object?> leggi(String inizio) =>
        jsonDecode(utf8.decode(s.file.values.firstWhere((v) => v.$1.startsWith(inizio)).$2)) as Map<String, Object?>;
    Directory('test/campioni').createSync(recursive: true);
    File('build/coppia-dal-telefono.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(const JsonEncoder.withIndent('  ')
          .convert({'presenza': leggi('presenza-tk-clienti-'), 'messaggio': leggi('coppia-tk-note-')}));
  });

  test('rubrica: i clienti passano da soli, si legano e quelli cancellati non tornano', () async {
    final s = _Spazio();
    final mc = _Memoria(), mn = _Memoria();
    // tk-clienti ha Mario, tk-note ha la cartella di Anna
    final clienti = <Map<String, String>>[
      {'uid': 'c1', 'rif': '', 'nome': 'Mario Rossi', 'telefono': '333', 'email': '', 'indirizzo': ''}
    ];
    final cartelle = <Map<String, String>>[
      {'uid': 'n1', 'rif': '', 'nome': 'Anna Bianchi', 'telefono': '', 'email': '', 'indirizzo': 'Via Roma 1'}
    ];
    // come fanno le app: prima il legame (rif/uid), poi crea solo se è nuovo
    RubricaCoppia rubrica(List<Map<String, String>> mie) => RubricaCoppia(
          mia: () => mie,
          arriva: (x, {required nuovo}) async {
            final c = mie.where((m) => m['uid'] == x['rif'] || m['rif'] == x['uid']).firstOrNull;
            if (c != null) {
              c['rif'] = x['uid']!;
            } else if (nuovo) {
              mie.add({...x, 'uid': 'nuovo-${x['uid']}', 'rif': x['uid']!});
            }
          },
        );
    Future<void> giro(String app) async {
      s.ora += 60000;
      await _disp(s, app == 'tk-clienti' ? mc : mn, app, app, app)
          .giro((_) async {}, rubrica: rubrica(app == 'tk-clienti' ? clienti : cartelle));
    }

    await giro('tk-clienti');
    await giro('tk-note');
    await giro('tk-clienti');
    await giro('tk-note');
    expect(cartelle.map((c) => c['nome']), ['Anna Bianchi', 'Mario Rossi']);
    expect(clienti.map((c) => c['nome']), ['Mario Rossi', 'Anna Bianchi']);
    expect(clienti.last['indirizzo'], 'Via Roma 1');
    // legati nei due sensi: niente doppioni ai giri dopo
    expect(cartelle.last['rif'], 'c1');
    expect(clienti.first['rif'], 'nuovo-c1');
    await giro('tk-clienti');
    await giro('tk-note');
    expect(cartelle.length, 2);
    expect(clienti.length, 2);
    // Anna cancellata in tk-clienti: non torna, anche se tk-note ce l'ha ancora
    clienti.removeLast();
    await giro('tk-clienti');
    cartelle.first['telefono'] = '081';
    await giro('tk-note');
    await giro('tk-clienti');
    expect(clienti.map((c) => c['nome']), ['Mario Rossi']);
    // un altro telefono con tk-clienti: impara i «visti» dal file comune, Anna non torna nemmeno lì
    s.ora += 60000;
    await _disp(s, _Memoria(), 'tk-clienti', 'altro', 'altro').giro((_) async {}, rubrica: rubrica(clienti));
    expect(clienti.map((c) => c['nome']), ['Mario Rossi']);
    expect(s.nomi.where((n) => n.startsWith('coppia-rubrica-')).toSet(),
        {'coppia-rubrica-tk-clienti.json', 'coppia-rubrica-tk-note.json'});
  });
}
