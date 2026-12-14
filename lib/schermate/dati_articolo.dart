// I dati di un articolo come li ha scelti l'utente nelle Impostazioni (Magazzino e ricerca nel preventivo):
// quelli corti in testa (codice, prezzi, giacenza…) stanno in fila nella prima riga, gli altri sotto, uno per riga,
// sempre nell'ordine scelto.
import 'package:flutter/material.dart';

import '../app.dart';
import '../dati/campi_listino.dart';
import '../dati/formati.dart';
import '../dati/modelli.dart';
import '../tema.dart';

const _corti = {'codice', 'prezzo', 'prezzo_listino', 'prezzo_rivenditore', 'giacenza', 'unita_misura', 'pagina', 'ean13'};

class DatiArticolo extends StatelessWidget {
  const DatiArticolo(this.a, {super.key, this.pille = const [], this.scelti});

  final Articolo a;

  /// In fondo alla prima riga (per esempio «a mano» o il nome di un altro listino).
  final List<Widget> pille;

  /// Di serie quelli delle Impostazioni (le prove li passano).
  final List<String>? scelti;

  Widget _corto(String k) {
    const piccolo = TextStyle(color: grigio500, fontSize: 12.5, fontWeight: FontWeight.w700);
    const prezzo = TextStyle(color: accentoScuro, fontSize: 14, fontWeight: FontWeight.w800);
    return switch (k) {
      'codice' => CodiceArticolo(a.codice),
      'prezzo' => Text(euro(a.prezzoVendita), style: prezzo),
      'prezzo_listino' => Text('Listino ${euro(a.prezzoListino)}', style: prezzo),
      'prezzo_rivenditore' => Text('Riv. ${euro(a.prezzoRivenditore)}', style: prezzo),
      'giacenza' => Pilla('${numero(a.giacenza)} ${a.unitaMisura}', a.giacenza > 0 ? verde : rosso, piena: false),
      'pagina' => Text('Pag. ${a.pagina}', style: piccolo),
      'ean13' => Text('EAN ${a.ean13}', style: piccolo),
      _ => Text(valoreCampoListino(a, k), style: piccolo),
    };
  }

  Widget _riga(String k, String v) => k == 'descrizione'
      ? Text(v,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: grigio500, fontSize: 13, fontWeight: FontWeight.w600))
      : Text.rich(
          TextSpan(children: [
            TextSpan(
                text: '${nomeCampoListino(k)}: ',
                style: const TextStyle(color: grigio500, fontSize: 12.5, fontWeight: FontWeight.w600)),
            TextSpan(text: v, style: const TextStyle(color: navy, fontSize: 13, fontWeight: FontWeight.w700)),
          ]),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        );

  @override
  Widget build(BuildContext context) {
    final dati = datiArticolo(a, scelti ?? campiScelti(impostazioni.campiListino));
    var n = 0;
    while (n < dati.length && _corti.contains(dati[n].$1)) {
      n++;
    }
    final inFila = [for (final d in dati.take(n)) _corto(d.$1)];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (inFila.isNotEmpty || pille.isNotEmpty)
        Row(children: [
          Expanded(
            child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: inFila),
          ),
          // a destra, come prima; il nome di un listino lungo non si mangia la riga
          for (final p in pille) ...[
            const SizedBox(width: 6),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 140), child: p),
          ],
        ]),
      for (final (k, _, v) in dati.skip(n)) ...[const SizedBox(height: 4), _riga(k, v)],
    ]);
  }
}
