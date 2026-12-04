// tk-clienti e tk-note in coppia: la richiesta arrivata da tk-note, i pulsanti che mandano preventivo,
// conto e cliente nella cartella del cliente in tk-note, e l'invito a installare l'altra app.
import 'package:flutter/material.dart';

import '../app.dart';
import '../dati/coppia.dart';
import '../dati/modelli.dart';
import '../tema.dart';
import 'clienti.dart';
import 'preventivo_modulo.dart';

/// Da tk-note: «preventivo» apre il modulo nuovo per quel cliente, «cliente» la sua scheda.
Future<void> arrivoDaTkNote(BuildContext context, Map<String, dynamic> m) async {
  try {
    final id = await clienteDaCoppia(archivio, ClienteCoppia.daJson(m['cliente'] as String?));
    if (!context.mounted) return;
    if (m['cosa'] == 'preventivo') {
      await vai(context, SchermataModuloPreventivo(clienteId: id));
    } else {
      await vai(context, SchermataCliente(id));
    }
  } catch (e) {
    if (context.mounted) avviso(context, fraseErrore('Non sono riuscito ad aprire il cliente arrivato da tk-note.', e));
  }
}

Future<bool> _pronta(BuildContext context) async {
  if (await Coppia.tkNoteInstallata()) return true;
  if (context.mounted) await consigliaTkNote(context);
  return false;
}

Future<void> _manda(BuildContext context, Map<String, String> dati) async {
  if (!await Coppia.mandaATkNote(dati) && context.mounted) {
    avviso(context, 'Non sono riuscito ad aprire tk-note. Riprova.');
  }
}

/// Il PDF del preventivo nella cartella del cliente in tk-note (se c'è già, si aggiorna).
Future<void> mandaPdfATkNote(BuildContext context, Future<String?> Function() pdf, Cliente c) async {
  if (!await _pronta(context)) return;
  final percorso = await pdf();
  if (percorso == null || !context.mounted) return;
  await _manda(context, {
    'cosa': 'documento',
    'cliente': ClienteCoppia.daCliente(c).json,
    'percorso': percorso,
    'nome': percorso.split(RegExp(r'[\\/]')).last,
  });
}

/// Il conto da incassare in tk-note, con l'importo del preventivo: lì si segnano gli acconti.
Future<void> mandaContoATkNote(BuildContext context, Preventivo p, Cliente c) async {
  if (!await _pronta(context) || !context.mounted) return;
  await _manda(context, {
    'cosa': 'conto',
    'cliente': ClienteCoppia.daCliente(c).json,
    'titolo': 'Preventivo ${p.numero}',
    'importo': '${(p.totale * 100).round()}',
  });
}

/// Apre (o crea) la cartella del cliente in tk-note.
Future<void> apriInTkNote(BuildContext context, Cliente c) async {
  if (!await _pronta(context) || !context.mounted) return;
  await _manda(context, {'cosa': 'cliente', 'cliente': ClienteCoppia.daCliente(c).json});
}

Future<void> consigliaTkNote(BuildContext context) async {
  final si = await conferma(
      context,
      'Ti serve tk-note',
      'tk-note tiene una cartella per ogni cliente con note, PDF ed Excel, e i conti da incassare con gli acconti. '
          'Con tutte e due installate il preventivo va da solo nella cartella del cliente.',
      si: 'Installala',
      pericolo: false);
  if (si) await Coppia.store();
}

/// Nel dettaglio del preventivo: manda PDF e conto a tk-note (solo dove tk-note esiste: Android).
class CardTkNote extends StatelessWidget {
  const CardTkNote({super.key, required this.preventivo, required this.cliente, required this.pdf, this.occupato = false});

  final Preventivo preventivo;
  final Cliente? cliente;
  final Future<String?> Function() pdf;
  final bool occupato;

  @override
  Widget build(BuildContext context) {
    final c = cliente;
    if (!Coppia.possibile || c == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(children: [
        Expanded(
            child: TastoSecondario('PDF in tk-note', Icons.folder_shared_rounded,
                occupato ? null : () => mandaPdfATkNote(context, pdf, c))),
        const SizedBox(width: 8),
        Expanded(
            child: TastoSecondario('Conto in tk-note', Icons.payments_rounded,
                occupato ? null : () => mandaContoATkNote(context, preventivo, c),
                colore: const Color(0xFFEA580C))),
      ]),
    );
  }
}
