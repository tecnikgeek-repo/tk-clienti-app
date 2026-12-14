// Listino prodotti da file Excel (.xlsx) o CSV, e riscrittura del file Excel con anche gli articoli
// aggiunti a mano. Stesse regole della versione Kotlin (XlsxImporter, CsvImporter, XlsxWriter, XlsxAutoSync).
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import 'campi_cliente.dart';
import 'campi_listino.dart';
import 'formati.dart';
import 'json_android.dart';
import 'modelli.dart';
import '../kit_tk.dart';

class LetturaListino {
  LetturaListino(this.articoli, this.codiciVisti, this.totali, this.errori, [this.colonne = const []]);

  /// Articoli da scrivere (id > 0 = aggiorna quello che c'è); quelli «manuali» sono già esclusi.
  final List<Articolo> articoli;

  /// Tutti i codici presenti nel file (servono a togliere quelli spariti).
  final Set<String> codiciVisti;
  final int totali;
  final List<String> errori;

  /// Le colonne in più del file (Marca, Modello…), nell'ordine del file: finiscono nei «campi» dell'articolo.
  final List<String> colonne;
}

/// Colonne che non sono dati dell'articolo: «origine» la scrive l'app quando riscrive il file.
const _nonColonne = {'origine'};

/// Le colonne in più: tutte quelle con un titolo che non sono già un dato fisso. Indice → nome.
Map<int, String> _colonneInPiu(List<String> titoli, Set<int> usate) {
  final out = <int, String>{};
  final visti = <String>{};
  for (var i = 0; i < titoli.length; i++) {
    final nome = nomeColonna(titoli[i]);
    if (usate.contains(i) || nome.isEmpty || _nonColonne.contains(nome.toLowerCase())) continue;
    if (visti.add(chiaveConfronto(nome))) out[i] = nome;
  }
  return out;
}

/// Le colonne in più di una riga, in testo «Nome: valore» (le vuote non si scrivono).
String _campiRiga(Map<int, String> colonne, String Function(int) cella) => scriviCampi([
      for (final e in colonne.entries)
        if (cella(e.key).trim().isNotEmpty) Campo(e.value, cella(e.key).trim()),
    ]);

/// Legge il file del listino in base all'estensione. [esistenti] = articoli attuali per codice.
/// [origine] = di quale listino sono gli articoli (quello principale o un listino in più).
LetturaListino leggiListino(Uint8List dati, String nomeFile, Map<String, Articolo> esistenti,
    {String origine = origineListino}) {
  final nome = nomeFile.toLowerCase();
  if (nome.endsWith('.xlsx')) return leggiXlsx(dati, esistenti, origine: origine);
  if (nome.endsWith('.csv')) return leggiCsv(dati, esistenti, origine: origine);
  return LetturaListino(const [], const {}, 0, ['Estensione non riconosciuta (serve .xlsx o .csv)']);
}

double _numero(String s, double predefinito) {
  if (s.trim().isEmpty) return predefinito;
  final t = s.trim().replaceAll('€', '').replaceAll(' ', '');
  // nel foglio Excel i numeri sono già col punto («12.5», «1.2E-3»); a mano possono avere la virgola
  return double.tryParse(t) ?? (RegExp(r'\d').hasMatch(t) ? leggiNumero(t) : predefinito);
}

/// Un articolo che questo listino non deve toccare: quello aggiunto a mano, e per il listino principale
/// quello che arriva da un listino in più (l'ultimo listino importato vince).
bool _salta(Articolo? e, String origine) =>
    e != null && (e.origine == origineManuale || (origine == origineListino && daAltroListino(e.origine)));

Articolo _componi({
  required String origine,
  required String codice,
  required Articolo? e,
  required String descrizione,
  required double listino,
  required double rivenditore,
  required String ean,
  required int? pagina,
  required double giacenza,
  required String campi,
}) =>
    Articolo(
      id: e?.id ?? 0,
      codice: codice,
      descrizione: descrizione,
      prezzoListino: listino,
      prezzoRivenditore: rivenditore,
      ean13: ean,
      pagina: pagina,
      giacenza: giacenza,
      unitaMisura: e?.unitaMisura ?? 'PZ',
      categoria: e?.categoria ?? '',
      note: e?.note ?? '',
      origine: origine,
      campi: campi,
      createdAt: e?.createdAt ?? adesso(),
      updatedAt: adesso(),
    );

// ───────────────────────── Excel ─────────────────────────

/// «A1» → 0, «B7» → 1, «AA3» → 26
int _colonna(String? rif) {
  if (rif == null || rif.isEmpty) return -1;
  var n = 0;
  for (final c in rif.codeUnits) {
    if (c >= 65 && c <= 90) {
      n = n * 26 + (c - 64);
    } else {
      break;
    }
  }
  return n - 1;
}

LetturaListino leggiXlsx(Uint8List dati, Map<String, Articolo> esistenti, {String origine = origineListino}) {
  final List<List<String>> righe;
  try {
    final zip = ZipDecoder().decodeBytes(dati);
    String? testo(String nome) {
      final f = zip.findFile(nome);
      return f == null ? null : utf8.decode(f.content, allowMalformed: true);
    }

    final condivise = <String>[];
    final ss = testo('xl/sharedStrings.xml');
    if (ss != null) {
      for (final si in XmlDocument.parse(ss).findAllElements('si')) {
        condivise.add(si.findAllElements('t').map((t) => t.innerText).join());
      }
    }
    final foglio = testo('xl/worksheets/sheet1.xml');
    if (foglio == null) {
      return LetturaListino(const [], const {}, 0, ['File XLSX non valido: foglio principale non trovato']);
    }
    righe = [];
    for (final row in XmlDocument.parse(foglio).findAllElements('row')) {
      final riga = <String>[];
      for (final c in row.findElements('c')) {
        final tipo = c.getAttribute('t');
        String valore;
        if (tipo == 'inlineStr') {
          valore = c.findAllElements('t').map((t) => t.innerText).join();
        } else {
          final v = c.getElement('v')?.innerText ?? '';
          valore = switch (tipo) {
            's' => () {
                final i = int.tryParse(v);
                return i != null && i >= 0 && i < condivise.length ? condivise[i] : '';
              }(),
            'b' => v == '1' ? 'TRUE' : 'FALSE',
            _ => v,
          };
        }
        final col = _colonna(c.getAttribute('r'));
        if (col >= 0) {
          while (riga.length <= col) {
            riga.add('');
          }
          riga[col] = valore;
        } else {
          riga.add(valore);
        }
      }
      righe.add(riga);
    }
  } catch (e) {
    return LetturaListino(const [], const {}, 0, [fraseErrore('Il foglio di calcolo non si legge.', e)]);
  }
  if (righe.isEmpty) return LetturaListino(const [], const {}, 0, ['Foglio vuoto']);

  final titoli = righe.first;
  final intestazione = [for (final h in titoli) h.toLowerCase().trim()];
  int indice(List<String> nomi) {
    for (final n in nomi) {
      final i = intestazione.indexOf(n);
      if (i >= 0) return i;
    }
    return -1;
  }

  final iCodice = indice(['codice']);
  final iDescr = indice(['descrizione', 'denominazione']);
  final iListino = indice(['prezzo_listino', 'listino', 'prezzo listino', 'listino €', 'listino euro', 'prezzo']);
  final iRiv = indice(['prezzo_rivenditore', 'rivenditore', 'prezzo rivenditore', 'netto']);
  final iEan = indice(['ean13', 'ean', 'barcode']);
  final iPag = indice(['pagina', 'pagina_catalogo', 'pagina catalogo', 'pag.']);
  final iGia = indice(['giacenza', 'stock', 'qta', 'quantita']);
  if (iCodice < 0) {
    return LetturaListino(const [], const {}, righe.length - 1, ["Colonna 'codice' non trovata nell'intestazione"]);
  }
  final colonne = _colonneInPiu(titoli, {iCodice, iDescr, iListino, iRiv, iEan, iPag, iGia});

  String cella(List<String> r, int i) => i < 0 || i >= r.length ? '' : r[i];
  final perCodice = <String, Articolo>{};
  final visti = <String>{};
  for (final r in righe.skip(1)) {
    final codice = cella(r, iCodice).trim();
    if (codice.isEmpty) continue;
    visti.add(codice);
    final e = esistenti[codice];
    if (_salta(e, origine)) continue; // aggiunto a mano (o di un altro listino): resta il suo
    final listino = iListino >= 0 ? _numero(cella(r, iListino), e?.prezzoListino ?? 0) : (e?.prezzoListino ?? 0);
    perCodice[codice] = _componi(
      origine: origine,
      codice: codice,
      e: e,
      descrizione: iDescr >= 0 ? cella(r, iDescr).trim() : (e?.descrizione ?? ''),
      listino: listino,
      rivenditore: iRiv >= 0 ? _numero(cella(r, iRiv), listino) : listino,
      ean: iEan >= 0 ? cella(r, iEan).trim() : (e?.ean13 ?? ''),
      pagina: iPag >= 0 ? int.tryParse(cella(r, iPag).trim()) : e?.pagina,
      giacenza: iGia >= 0 ? _numero(cella(r, iGia), e?.giacenza ?? 0) : (e?.giacenza ?? 0),
      campi: _campiRiga(colonne, (i) => cella(r, i)),
    );
  }
  return LetturaListino(perCodice.values.toList(), visti, righe.length - 1, const [], colonne.values.toList());
}

// ───────────────────────── CSV ─────────────────────────

/// Riga CSV con le virgolette («"a;b"» è un campo solo, «""» è una virgoletta).
List<String> _campiCsv(String riga, String sep) {
  final out = <String>[];
  final b = StringBuffer();
  var tra = false;
  for (var i = 0; i < riga.length; i++) {
    final c = riga[i];
    if (c == '"' && tra && i + 1 < riga.length && riga[i + 1] == '"') {
      b.write('"');
      i++;
    } else if (c == '"') {
      tra = !tra;
    } else if (c == sep && !tra) {
      out.add(b.toString());
      b.clear();
    } else {
      b.write(c);
    }
  }
  out.add(b.toString());
  return out;
}

/// CSV con intestazione: codice;descrizione;prezzo_listino;prezzo_rivenditore;ean13;pagina;giacenza
/// (punto e virgola come Excel italiano, oppure virgola).
LetturaListino leggiCsv(Uint8List dati, Map<String, Articolo> esistenti, {String origine = origineListino}) {
  var testo = utf8.decode(dati, allowMalformed: true);
  if (testo.startsWith('﻿')) testo = testo.substring(1);
  final errori = <String>[];
  final perCodice = <String, Articolo>{};
  final visti = <String>{};
  List<String>? intestazione;
  var colonne = <int, String>{};
  var totali = 0;
  final righe = const LineSplitter().convert(testo);
  for (var n = 0; n < righe.length; n++) {
    final riga = righe[n].trim();
    if (riga.isEmpty) continue;
    final campi = _campiCsv(riga, riga.contains(';') ? ';' : ',');
    if (intestazione == null) {
      intestazione = [for (final c in campi) c.trim().toLowerCase()];
      colonne = _colonneInPiu(campi, {
        for (final n in ['codice', 'descrizione', 'prezzo_listino', 'prezzo_rivenditore', 'ean13', 'pagina', 'giacenza'])
          intestazione.indexOf(n),
      });
      continue;
    }
    totali++;
    final h = intestazione;
    String cella(String nome) {
      final i = h.indexOf(nome);
      return i < 0 || i >= campi.length ? '' : campi[i];
    }

    final codice = cella('codice').trim();
    if (codice.isEmpty) {
      errori.add('Riga ${n + 1}: codice mancante');
      continue;
    }
    visti.add(codice);
    final e = esistenti[codice];
    if (_salta(e, origine)) continue;
    String oppure(String v, String altro) => v.trim().isEmpty ? altro : v;
    perCodice[codice] = _componi(
      origine: origine,
      codice: codice,
      e: e,
      descrizione: oppure(cella('descrizione'), e?.descrizione ?? ''),
      listino: _numero(cella('prezzo_listino'), e?.prezzoListino ?? 0),
      rivenditore: _numero(cella('prezzo_rivenditore'), e?.prezzoRivenditore ?? 0),
      ean: oppure(cella('ean13'), e?.ean13 ?? ''),
      pagina: int.tryParse(cella('pagina').trim()) ?? e?.pagina,
      giacenza: _numero(cella('giacenza'), e?.giacenza ?? 0),
      campi: _campiRiga(colonne, (i) => i < campi.length ? campi[i] : ''),
    );
  }
  return LetturaListino(perCodice.values.toList(), visti, totali, errori, colonne.values.toList());
}

// ───────────────────────── riscrittura Excel ─────────────────────────

String _xml(String s) {
  final b = StringBuffer();
  for (final c in s.codeUnits) {
    switch (c) {
      case 0x26:
        b.write('&amp;');
      case 0x3C:
        b.write('&lt;');
      case 0x3E:
        b.write('&gt;');
      case 0x22:
        b.write('&quot;');
      case 0x27:
        b.write('&apos;');
      default:
        // i caratteri di controllo non sono ammessi in XML 1.0 (tranne tab, a capo)
        b.writeCharCode(c < 0x20 && c != 0x09 && c != 0x0A && c != 0x0D ? 0x20 : c);
    }
  }
  return b.toString();
}

String _lettera(int i) {
  var n = i;
  var s = '';
  while (n >= 0) {
    s = String.fromCharCode(65 + n % 26) + s;
    n = n ~/ 26 - 1;
  }
  return s;
}

String _foglio(List<Articolo> articoli) {
  final b = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>');
  void testo(int col, int riga, String v) =>
      b.write('<c r="${_lettera(col)}$riga" t="inlineStr"><is><t xml:space="preserve">${_xml(v)}</t></is></c>');
  void num(int col, int riga, double v) =>
      b.write('<c r="${_lettera(col)}$riga"><v>${v == v.truncateToDouble() ? v.toInt() : doubleJava(v)}</v></c>');

  // le colonne in più degli articoli (Marca, Modello…) dopo quelle fisse, nell'ordine in cui si incontrano
  final colonne = <String, String>{};
  final campiDi = <List<Campo>>[];
  for (final a in articoli) {
    final c = leggiCampi(a.campi);
    campiDi.add(c);
    for (final x in c) {
      colonne.putIfAbsent(chiaveConfronto(x.nome), () => x.nome);
    }
  }
  b.write('<row r="1">');
  const fissi = ['codice', 'descrizione', 'prezzo_listino', 'prezzo_rivenditore', 'ean13', 'pagina', 'giacenza', 'origine'];
  final titoli = [...fissi, ...colonne.values];
  for (var i = 0; i < titoli.length; i++) {
    testo(i, 1, titoli[i]);
  }
  b.write('</row>');
  final chiavi = colonne.keys.toList();
  for (var i = 0; i < articoli.length; i++) {
    final a = articoli[i];
    final r = i + 2;
    b.write('<row r="$r">');
    testo(0, r, a.codice);
    testo(1, r, a.descrizione);
    num(2, r, a.prezzoListino);
    num(3, r, a.prezzoRivenditore);
    testo(4, r, a.ean13);
    if (a.pagina != null) {
      num(5, r, a.pagina!.toDouble());
    } else {
      testo(5, r, '');
    }
    num(6, r, a.giacenza);
    testo(7, r, a.origine);
    // Excel vuole le celle di una riga in ordine di colonna
    final celle = <(int, String)>[
      for (final c in campiDi[i])
        if (c.valore.isNotEmpty) (chiavi.indexOf(chiaveConfronto(c.nome)), c.valore),
    ]..sort((x, y) => x.$1.compareTo(y.$1));
    for (final (j, v) in celle) {
      if (j >= 0) testo(fissi.length + j, r, v);
    }
    b.write('</row>');
  }
  b.write('</sheetData></worksheet>');
  return b.toString();
}

const _tipi = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
    '<Default Extension="xml" ContentType="application/xml"/>'
    '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
    '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
    '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
    '</Types>';
const _relRadice = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
    '</Relationships>';
const _relCartella = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
    '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
    '</Relationships>';
const _cartella = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
    '<sheets><sheet name="Listino" sheetId="1" r:id="rId1"/></sheets></workbook>';
const _stili = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    '<fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>'
    '<fills count="1"><fill><patternFill patternType="none"/></fill></fills>'
    '<borders count="1"><border/></borders>'
    '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
    '<cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs>'
    '</styleSheet>';

/// File Excel del listino: codice | descrizione | prezzo_listino | prezzo_rivenditore | ean13 | pagina | giacenza | origine,
/// poi le colonne in più degli articoli (Marca, Modello…).
List<int> scriviXlsx(List<Articolo> articoli) {
  final a = Archive();
  void aggiungi(String nome, String testo) {
    final b = utf8.encode(testo);
    a.addFile(ArchiveFile(nome, b.length, b));
  }

  aggiungi('[Content_Types].xml', _tipi);
  aggiungi('_rels/.rels', _relRadice);
  aggiungi('xl/_rels/workbook.xml.rels', _relCartella);
  aggiungi('xl/workbook.xml', _cartella);
  aggiungi('xl/styles.xml', _stili);
  aggiungi('xl/worksheets/sheet1.xml', _foglio(articoli));
  return ZipEncoder().encode(a);
}

/// Impronta degli articoli come la calcolava la versione Kotlin (stessa stringa, stesso SHA-256):
/// così il file scritto dalla versione precedente risulta già aggiornato.
String hashArticoli(List<Articolo> articoli) {
  final b = StringBuffer();
  for (final a in articoli) {
    b
      ..write(a.codice)
      ..write('|')
      ..write(a.descrizione)
      ..write('|')
      ..write(doubleJava(a.prezzoListino))
      ..write('|')
      ..write(doubleJava(a.prezzoRivenditore))
      ..write('|')
      ..write(a.ean13)
      ..write('|')
      ..write(a.pagina ?? '')
      ..write('|')
      ..write(doubleJava(a.giacenza))
      ..write('|')
      ..write(a.origine);
    // le colonne in più solo se ci sono: per chi non le ha l'impronta resta quella di prima
    if (a.campi.isNotEmpty) b..write('|')..write(a.campi);
    b.write('\n');
  }
  return sha256.convert(utf8.encode(b.toString())).toString();
}
