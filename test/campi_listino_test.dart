// Dati degli articoli scelti nelle Impostazioni: le colonne in più dei listini (Marca, Modello…) si leggono,
// restano nel file riscritto, si scelgono e si ordinano, e finiscono nel Magazzino e nel PDF.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tkclienti/dati/archivio.dart';
import 'package:tkclienti/dati/campi_listino.dart';
import 'package:tkclienti/dati/database.dart';
import 'package:tkclienti/dati/formati.dart';
import 'package:tkclienti/dati/impostazioni.dart';
import 'package:tkclienti/dati/json_android.dart';
import 'package:tkclienti/dati/listino.dart';
import 'package:tkclienti/dati/modelli.dart';
import 'package:tkclienti/dati/pdf_preventivo.dart';
import 'package:tkclienti/schermate/dati_articolo.dart';

Uint8List _csv(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  test('le colonne in più del listino diventano dati dell\'articolo, anche dopo la riscrittura del file', () {
    final l = leggiListino(
        _csv('codice;descrizione;Marca;prezzo_listino;Modello;origine;Note vuote\n'
            'A1;Pompa;Bosch;12;X200;listino;\nB2;Tubo;;3;T1;listino;\n'),
        'fornitore.csv',
        {});
    expect(l.colonne, ['Marca', 'Modello', 'Note vuote']);
    final a1 = l.articoli.firstWhere((a) => a.codice == 'A1');
    final b2 = l.articoli.firstWhere((a) => a.codice == 'B2');
    expect(a1.campi, 'Marca: Bosch\nModello: X200');
    expect(b2.campi, 'Modello: T1'); // le celle vuote non si scrivono

    // il file Excel riscritto dall'app tiene le colonne, e rileggendolo tornano uguali
    final x = leggiXlsx(Uint8List.fromList(scriviXlsx(l.articoli)), {});
    expect(x.colonne, ['Marca', 'Modello']);
    expect(x.articoli.firstWhere((a) => a.codice == 'A1').campi, 'Marca: Bosch\nModello: X200');
    expect(x.articoli.firstWhere((a) => a.codice == 'B2').campi, 'Modello: T1');
  });

  test('impronta del listino: uguale a prima per gli articoli senza colonne in più', () {
    final a = Articolo(codice: 'A1', descrizione: 'Pompa', prezzoListino: 12, origine: origineListino);
    // codice|descrizione|listino|rivenditore|ean|pagina|giacenza|origine, come la versione Kotlin
    final vecchia =
        sha256.convert(utf8.encode('A1|Pompa|${doubleJava(12)}|${doubleJava(0)}|||${doubleJava(0)}|listino\n')).toString();
    expect(hashArticoli([a]), vecchia);
    expect(hashArticoli([a..campi = 'Marca: Bosch']), isNot(vecchia));
  });

  test('dati scelti: ordine deciso, vuoti saltati, PDF solo colonne, EAN e pagina', () {
    final a = Articolo(
        codice: 'A1', descrizione: 'Pompa', prezzoListino: 12, ean13: '800', pagina: 4, campi: 'Marca: Bosch\nModello: X200');
    // niente scelto = come prima
    expect(campiScelti(const []), campiPredefinitiListino);
    final scelti = ['col:Modello', 'codice', 'col:Colore', 'prezzo_listino', 'col:Marca', 'pagina', 'giacenza'];
    expect([for (final d in datiArticolo(a, scelti)) d.$2], ['Modello', 'Codice', 'Prezzo di listino', 'Marca', 'Pagina']);
    expect(dettagliPdfArticolo(a, scelti), 'Modello: X200 · Marca: Bosch · Pagina: 4');
    expect(dettagliPdfArticolo(a, campiPredefinitiListino), '');
    expect([for (final c in colonneArticolo(a, scelti)) c.nome], ['Modello', 'Marca']);
    // il nome della colonna si riconosce anche con maiuscole e spazi diversi
    expect(valoreCampoListino(a, 'col:  marca '), 'Bosch');
  });

  test('impostazioni: colonne viste, scelta e colonna tolta', () async {
    SharedPreferences.setMockInitialValues({});
    final i = await Impostazioni.carica();
    expect(i.campiListino, isEmpty);
    expect(await i.aggiungiColonneListino(['Marca', 'Modello']), ['Marca', 'Modello']);
    expect(await i.aggiungiColonneListino(['marca', 'Colore']), ['Colore']); // «marca» c'è già
    expect(i.colonneListino, ['Marca', 'Modello', 'Colore']);
    expect(fraseColonneNuove(['Colore']), contains('Colonna nuova: Colore'));
    expect(fraseColonneNuove(const []), '');
    await i.salvaCampiListino(['col:Modello', 'codice']);
    expect(i.campiListino, ['col:Modello', 'codice']);
    await i.togliColonnaListino('Modello');
    expect(i.colonneListino, ['Marca', 'Colore']);
    expect(i.campiListino, ['codice']);
    expect(i.aggListino, greaterThan(1)); // toccata adesso: va sugli altri dispositivi
    await i.salvaListinoDaAltri(['prezzo'], ['Marca'], 5);
    expect(i.campiListino, ['prezzo']);
    expect(i.colonneListino, ['Marca']);
    expect(i.aggListino, 5);
  });

  test('scelta fatta prima della sincronizzazione: vale poco, ma c\'è', () async {
    SharedPreferences.setMockInitialValues({'campi_listino': '["codice"]'});
    expect((await Impostazioni.carica()).aggListino, 1);
    SharedPreferences.setMockInitialValues({});
    expect((await Impostazioni.carica()).aggListino, 0);
  });

  test('database della versione 6: si aggiunge la colonna dei dati degli articoli', () async {
    final f = '${Directory.systemTemp.path}/tkc_v6_${DateTime.now().microsecondsSinceEpoch}.db';
    final vecchio = await apriDatabase(percorso: f, fabbrica: databaseFactoryFfiNoIsolate);
    await vecchio.insert('articoli', Articolo(codice: 'A1', descrizione: 'Pompa').perDb(conId: false)..remove('campi'));
    await vecchio.execute('ALTER TABLE articoli DROP COLUMN campi');
    await vecchio.setVersion(6);
    await vecchio.close();
    final a = Archivio(await apriDatabase(percorso: f, fabbrica: databaseFactoryFfiNoIsolate));
    await a.ricarica();
    final art = (await a.articoloPerCodice('A1'))!;
    expect(art.campi, '');
    await a.scriviListino([art..campi = 'Marca: Bosch']);
    expect((await a.articoloPerCodice('A1'))!.campi, 'Marca: Bosch');
  });

  test('PDF con i dati dell\'articolo sotto la descrizione', () async {
    final dir = '${Platform.environment['FLUTTER_ROOT'] ?? r'C:\dev\flutter'}/bin/cache/artifacts/material_fonts';
    ByteData font(String n) {
      final f = File('assets/font/$n');
      final b = f.existsSync() ? f.readAsBytesSync() : File('$dir/${n.toLowerCase()}').readAsBytesSync();
      return ByteData.view(Uint8List.fromList(b).buffer);
    }

    final p = Preventivo(numero: '2026-008', validita: 30, ivaPercentuale: 22, totale: 100);
    final righe = [
      for (var i = 0; i < 30; i++)
        RigaPreventivo(codice: 'C$i', descrizione: 'Pompa idraulica $i', quantita: 1, prezzoUnitario: 10),
    ];
    final dettagli = [for (var i = 0; i < 30; i++) i.isEven ? 'Marca: Bosch · Modello: X200 · Colore: rosso fuoco $i' : ''];
    final pdf = await creaPdfPreventivo(p, Cliente(nome: 'Mario', cognome: 'Rossi'), righe, Intestazione(),
        fontNormale: font('Roboto-Regular.ttf'), fontGrassetto: font('Roboto-Bold.ttf'), dettagli: dettagli);
    expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
    Directory('build/anteprime').createSync(recursive: true);
    File('build/anteprime/preventivo_dati_articolo.pdf').writeAsBytesSync(pdf);
  });

  testWidgets('Magazzino: si vedono solo i dati scelti, nell\'ordine scelto', (t) async {
    final a = Articolo(codice: 'A1', descrizione: 'Pompa', prezzoListino: 12, campi: 'Marca: Bosch\nModello: X200');
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: DatiArticolo(a, scelti: const ['codice', 'col:Modello', 'descrizione', 'col:Marca']))));
    expect(find.text('A1'), findsOneWidget);
    expect(find.text('Pompa'), findsOneWidget);
    expect(find.text(euro(12)), findsNothing); // il prezzo non è scelto
    final testi = [
      for (final w in t.widgetList<RichText>(find.byType(RichText)))
        if (w.text.toPlainText() case final s when s.startsWith('Mod') || s.startsWith('Marca') || s == 'Pompa') s,
    ];
    expect(testi, ['Modello: X200', 'Pompa', 'Marca: Bosch']);
  });
}
