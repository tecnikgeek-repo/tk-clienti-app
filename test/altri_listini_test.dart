// Listini in più: ognuno tiene i suoi articoli, il principale non li tocca, quelli a mano restano.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tkclienti/dati/listino.dart';
import 'package:tkclienti/dati/modelli.dart';

Uint8List csv(String t) => Uint8List.fromList(utf8.encode(t));

void main() {
  test('un listino in più prende i suoi articoli, il principale non glieli ruba', () {
    final gennaio = origineAltroListino('Moa gennaio');
    final esistenti = {
      'A1': Articolo(id: 1, codice: 'A1', prezzoListino: 10, origine: origineListino),
      'M1': Articolo(id: 2, codice: 'M1', prezzoListino: 5, origine: origineManuale),
    };
    final l = leggiListino(csv('codice;descrizione;prezzo_listino\nA1;Pompa;12\nB2;Tubo;3\nM1;X;9\n'), 'moa.csv',
        esistenti, origine: gennaio);
    final per = {for (final a in l.articoli) a.codice: a};
    expect(per.keys.toSet(), {'A1', 'B2'}); // quello a mano resta il suo
    expect(per['A1']!.origine, gennaio);
    expect(per['A1']!.prezzoListino, 12);
    // il principale, riletto, non tocca gli articoli del listino in più
    final dopo = {'A1': Articolo(id: 1, codice: 'A1', prezzoListino: 12, origine: gennaio)};
    final p = leggiListino(csv('codice;prezzo_listino\nA1;10\nC3;1\n'), 'principale.csv', dopo);
    expect(p.articoli.map((a) => a.codice).toSet(), {'C3'});
    expect(nomeAltroListino(gennaio), 'Moa gennaio');
    expect(daListino(gennaio) && daListino(origineListino) && !daListino(origineManuale), isTrue);
  });
}
