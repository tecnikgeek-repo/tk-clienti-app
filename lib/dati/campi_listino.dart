// Quali dati degli articoli si vedono (Magazzino, scheda dell'articolo, ricerca nel preventivo) e in che ordine:
// si sceglie nelle Impostazioni fra quelli fissi e le colonne in più trovate nei listini caricati (Marca, Modello…).
// Le colonne in più stanno nel campo «campi» dell'articolo, in righe «Nome: valore» come i dati del cliente.
import 'campi_cliente.dart';
import 'formati.dart';
import 'modelli.dart';

/// I dati fissi dell'articolo: chiave → nome.
const campiFissiListino = {
  'codice': 'Codice',
  'descrizione': 'Descrizione',
  'prezzo': 'Prezzo del preventivo',
  'prezzo_listino': 'Prezzo di listino',
  'prezzo_rivenditore': 'Prezzo rivenditore',
  'giacenza': 'Giacenza',
  'unita_misura': 'U.M.',
  'ean13': 'EAN13',
  'pagina': 'Pagina',
};

/// Quelli che si vedono finché non si sceglie niente: come le versioni di prima.
const campiPredefinitiListino = ['codice', 'prezzo', 'giacenza', 'descrizione'];

/// I dati scelti nelle Impostazioni; se non si è scelto niente, quelli di sempre.
List<String> campiScelti(List<String> salvati) => salvati.isEmpty ? campiPredefinitiListino : salvati;

/// Nel PDF del preventivo, sotto la descrizione: le colonne in più scelte e l'EAN o la pagina se scelti.
/// Prezzi e giacenza no: sono dati interni (il prezzo della riga è già nella tabella).
String dettagliPdfArticolo(Articolo a, List<String> scelti) => [
      for (final k in scelti)
        if ((eColonna(k) || k == 'ean13' || k == 'pagina') && valoreCampoListino(a, k).trim().isNotEmpty)
          '${nomeCampoListino(k)}: ${valoreCampoListino(a, k).trim()}',
    ].join(' · ');

/// Le colonne in più hanno la chiave «col:Nome».
const prefissoColonna = 'col:';
String chiaveColonna(String nome) => '$prefissoColonna$nome';
bool eColonna(String chiave) => chiave.startsWith(prefissoColonna);

String nomeCampoListino(String chiave) =>
    campiFissiListino[chiave] ?? (eColonna(chiave) ? chiave.substring(prefissoColonna.length) : chiave);

/// Il titolo di una colonna come resta nei campi dell'articolo (niente a capo né «:»).
String nomeColonna(String titolo) => titolo.replaceAll(RegExp(r'[\r\n:]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

String chiaveConfronto(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

/// Il valore di un dato per un articolo ('' = vuoto).
String valoreCampoListino(Articolo a, String chiave) {
  switch (chiave) {
    case 'codice':
      return a.codice;
    case 'descrizione':
      return a.descrizione;
    case 'prezzo':
      return a.prezzoVendita != 0 ? euro(a.prezzoVendita) : '';
    case 'prezzo_listino':
      return a.prezzoListino != 0 ? euro(a.prezzoListino) : '';
    case 'prezzo_rivenditore':
      return a.prezzoRivenditore != 0 ? euro(a.prezzoRivenditore) : '';
    case 'ean13':
      return a.ean13;
    case 'pagina':
      return a.pagina?.toString() ?? '';
    case 'giacenza':
      return a.giacenza != 0 ? '${numero(a.giacenza)} ${a.unitaMisura}' : '';
    case 'unita_misura':
      return a.unitaMisura;
  }
  if (!eColonna(chiave) || a.campi.isEmpty) return '';
  final nome = chiaveConfronto(nomeCampoListino(chiave));
  return leggiCampi(a.campi).where((c) => chiaveConfronto(c.nome) == nome).firstOrNull?.valore ?? '';
}

/// Avviso dopo il caricamento di un listino con colonne mai viste ('' = nessuna).
String fraseColonneNuove(List<String> nuove) => nuove.isEmpty
    ? ''
    : '. ${nuove.length == 1 ? 'Colonna nuova' : 'Colonne nuove'}: ${nuove.take(6).join(', ')}'
        '${nuove.length > 6 ? '…' : ''} (per vederle: Impostazioni › Dati degli articoli)';

/// Tutti i dati fra cui scegliere: i fissi e le colonne in più viste nei listini.
List<String> campiDisponibili(List<String> colonne) =>
    [...campiFissiListino.keys, for (final c in colonne) chiaveColonna(c)];

/// I dati compilati da mostrare di un articolo, nell'ordine scelto: (chiave, nome, valore).
List<(String, String, String)> datiArticolo(Articolo a, List<String> scelti) => [
      for (final k in scelti)
        if (valoreCampoListino(a, k) case final v when v.trim().isNotEmpty) (k, nomeCampoListino(k), v),
    ];

/// Le colonne in più di un articolo nell'ordine scelto; senza scelta tutte, nell'ordine del file.
List<Campo> colonneArticolo(Articolo a, List<String> scelti) {
  final tutte = campiCompilati(a.campi);
  if (scelti.isEmpty) return tutte;
  return [
    for (final k in scelti)
      if (eColonna(k))
        ...tutte.where((c) => chiaveConfronto(c.nome) == chiaveConfronto(nomeCampoListino(k))).take(1),
  ];
}
