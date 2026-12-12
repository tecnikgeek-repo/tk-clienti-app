// tk-clienti e tk-note in coppia: la richiesta arrivata da tk-note, i pulsanti che mandano preventivo,
// conto e cliente nella cartella del cliente in tk-note, il riquadro «In coppia» delle Impostazioni, quello
// «Arrivato da tk-note» in Home e l'invito a installare l'altra app.
//
// Strada: tk-note su questo telefono → passaggio diretto, si apre subito; su un altro dispositivo con lo stesso
// account Google → messaggio nello spazio Google, lo prende alla sua sincronizzazione; da nessuna parte → «Ti serve».
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../app.dart';
import '../dati/coppia.dart';
import '../dati/coppia_nuvola.dart';
import '../dati/drive.dart';
import '../dati/modelli.dart';
import '../tema.dart';
import 'clienti.dart';
import 'preventivo_modulo.dart';

/// Da tk-note sullo stesso telefono: «preventivo» apre il modulo nuovo per quel cliente, «cliente» la sua scheda.
Future<void> arrivoDaTkNote(BuildContext context, Map<String, dynamic> m) async {
  try {
    final id = await clienteDaCoppia(archivio, ClienteCoppia.daJson(m['cliente'] as String?));
    final c = archivio.clienti.where((c) => c.id == id).firstOrNull;
    await ricordaCoppia(impostazioni, 'coppia_ricevuto',
        m['cosa'] == 'preventivo' ? 'Preventivo per ${c?.nominativo ?? ''}' : 'Cliente ${c?.nominativo ?? ''}');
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

enum _Strada { qui, altrove, niente }

Future<_Strada> _strada() async {
  if (await Coppia.tkNoteInstallata()) return _Strada.qui;
  if (impostazioni.drive && CoppiaNuvola.presenze(impostazioni).isNotEmpty) return _Strada.altrove;
  return _Strada.niente;
}

/// Manda a tk-note per la strada giusta e dice com'è andata. [cosa] = come lo ricorda il riquadro «In coppia».
Future<void> _manda(BuildContext context, _Strada strada, Map<String, String> dati, String cosa) async {
  if (strada == _Strada.qui) {
    if (await Coppia.mandaATkNote(dati)) {
      await ricordaCoppia(impostazioni, 'coppia_mandato', cosa);
    } else if (context.mounted) {
      avviso(context, 'Non sono riuscito ad aprire tk-note. Riprova.');
    }
    return;
  }
  final dove = CoppiaNuvola.presenze(impostazioni).first;
  final nomeDove = dove.nome.isEmpty ? 'un altro dispositivo' : dove.nome;
  if (context.mounted) avviso(context, 'Mando a tk-note su $nomeDove…');
  try {
    final c = await coppiaNuvola();
    final p = dati['percorso'];
    await c.manda(dati, pdf: p == null ? null : File(p));
    await ricordaCoppia(impostazioni, 'coppia_mandato', '$cosa → $nomeDove');
    if (context.mounted) avviso(context, 'Mandato a tk-note: lo trovi su $nomeDove');
  } catch (e) {
    if (context.mounted) avviso(context, fraseErrore('Non sono riuscito a mandarlo a tk-note.', e));
  }
}

/// Il PDF del preventivo nella cartella del cliente in tk-note (se c'è già, si aggiorna).
Future<void> mandaPdfATkNote(BuildContext context, Future<String?> Function() pdf, Cliente c) async {
  final strada = await _strada();
  if (strada == _Strada.niente) {
    if (context.mounted) await consigliaTkNote(context);
    return;
  }
  final percorso = await pdf();
  if (percorso == null || !context.mounted) return;
  final nome = percorso.split(RegExp(r'[\\/]')).last;
  await _manda(
      context,
      strada,
      {'cosa': 'documento', 'cliente': ClienteCoppia.daCliente(c).json, 'percorso': percorso, 'nome': nome},
      'PDF di ${c.nominativo}');
}

/// Il PDF dell'accettazione da solo nella cartella del cliente in tk-note, senza domande: sullo stesso telefono si
/// apre tk-note con la cartella, su un altro dispositivo va nello spazio Google. Restituisce la frase da mostrare
/// (vuota se tk-note non c'è).
Future<String> mandaAccettazioneATkNote(BuildContext context, String percorso, Cliente c) async {
  final strada = await _strada();
  if (strada == _Strada.niente) return '';
  final dati = {
    'cosa': 'documento',
    'cliente': ClienteCoppia.daCliente(c).json,
    'percorso': percorso,
    'nome': percorso.split(RegExp(r'[\\/]')).last,
  };
  if (strada == _Strada.qui) {
    if (await Coppia.mandaATkNote(dati)) {
      await ricordaCoppia(impostazioni, 'coppia_mandato', 'Accettazione di ${c.nominativo}');
      return 'Messa nella cartella del cliente in tk-note.';
    }
    return 'Non sono riuscito ad aprire tk-note: riprova dalla scheda del cliente.';
  }
  final dove = CoppiaNuvola.presenze(impostazioni).first;
  final nomeDove = dove.nome.isEmpty ? 'un altro dispositivo' : dove.nome;
  try {
    await (await coppiaNuvola()).manda(dati, pdf: File(percorso));
    await ricordaCoppia(impostazioni, 'coppia_mandato', 'Accettazione di ${c.nominativo} → $nomeDove');
    return 'Mandata nella cartella del cliente in tk-note su $nomeDove.';
  } catch (e) {
    return fraseErrore('Non sono riuscito a mandarla a tk-note.', e);
  }
}

/// Il conto da incassare in tk-note, con l'importo del preventivo: lì si segnano gli acconti.
Future<void> mandaContoATkNote(BuildContext context, Preventivo p, Cliente c) async {
  final strada = await _strada();
  if (!context.mounted) return;
  if (strada == _Strada.niente) return consigliaTkNote(context);
  await _manda(
      context,
      strada,
      {
        'cosa': 'conto',
        'cliente': ClienteCoppia.daCliente(c).json,
        'titolo': 'Preventivo ${p.numero}',
        'importo': '${(p.totale * 100).round()}',
      },
      'Conto del preventivo ${p.numero} di ${c.nominativo}');
}

/// Apre (o crea) la cartella del cliente in tk-note.
Future<void> apriInTkNote(BuildContext context, Cliente c) async {
  final strada = await _strada();
  if (!context.mounted) return;
  if (strada == _Strada.niente) return consigliaTkNote(context);
  await _manda(context, strada, {'cosa': 'cliente', 'cliente': ClienteCoppia.daCliente(c).json},
      'Cartella di ${c.nominativo}');
}

Future<void> consigliaTkNote(BuildContext context) async {
  final si = await conferma(
      context,
      'Ti serve tk-note',
      'tk-note tiene una cartella per ogni cliente con note, PDF ed Excel, e i conti da incassare con gli acconti. '
          'Con tutte e due installate il preventivo va da solo nella cartella del cliente.\n\n'
          'Se ce l\'hai su un altro dispositivo, collega Google Drive con la stessa email in tutte e due le app.',
      si: 'Installala',
      pericolo: false);
  if (si) await Coppia.store();
}

/// Nel dettaglio del preventivo: manda PDF e conto a tk-note.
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

/// Impostazioni: dov'è tk-note, l'ultimo messaggio mandato e ricevuto, «Scaricala» se manca.
class CardInCoppia extends StatelessWidget {
  const CardInCoppia({super.key});

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
        future: Coppia.tkNoteInstallata(),
        builder: (context, s) {
          final qui = s.data ?? false;
          final ora = DateTime.now().millisecondsSinceEpoch;
          final altrove = impostazioni.drive ? CoppiaNuvola.presenze(impostazioni, ora: ora) : <Presenza>[];
          final accoppiate = qui || altrove.isNotEmpty;
          final mandato = ricordoCoppia(impostazioni, 'coppia_mandato');
          final ricevuto = ricordoCoppia(impostazioni, 'coppia_ricevuto');
          const grigio = TextStyle(color: grigio500, fontSize: 12.5, fontWeight: FontWeight.w600);
          final colore = accoppiate ? verde : grigio500;
          final card = CardTk(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const TitoloCard('In coppia con tk-note', icona: Icons.swap_horiz_rounded),
              const Text(
                  'Il PDF del preventivo va nella cartella del cliente in tk-note e diventa un conto da incassare. '
                  'I clienti creati in una compaiono da soli anche nell\'altra, con Google Drive collegato alla stessa email.',
                  style: grigio),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: colore.withValues(alpha: .10), borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  Icon(accoppiate ? Icons.check_circle_rounded : Icons.link_off_rounded, color: colore, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(accoppiate ? 'Accoppiate' : 'Non ancora accoppiate',
                        style: TextStyle(color: colore, fontSize: 15, fontWeight: FontWeight.w800)),
                  ),
                ]),
              ),
              const SizedBox(height: 8),
              InfoRiga('Account', impostazioni.drive ? impostazioni.driveAccount : 'Google Drive non collegato'),
              InfoRiga('Su questo telefono', qui ? 'installata' : 'non installata'),
              InfoRiga(
                  'Altri dispositivi',
                  !impostazioni.drive
                      ? '—'
                      : altrove.isEmpty
                          ? 'nessuno con questo account'
                          : descriviPresenze(altrove, ora)),
              if (mandato != null) InfoRiga('Ultimo mandato', '${mandato.$1}, ${dataOraCoppia(mandato.$2)}'),
              if (ricevuto != null) InfoRiga('Ultimo ricevuto', '${ricevuto.$1}, ${dataOraCoppia(ricevuto.$2)}'),
              const SizedBox(height: 6),
              const Text(
                  'Come si accoppiano: sullo stesso telefono basta averle tutte e due; su dispositivi diversi collega '
                  'Google Drive con la stessa email in tk-note e in tk-clienti.',
                  style: grigio),
              if (!accoppiate) ...[
                const SizedBox(height: 10),
                BottoneTk(testo: 'Scaricala', icona: Icons.download_rounded, onTap: Coppia.store),
              ],
            ]),
          );
          return card;
        },
      );
}

/// In Home: quello che è arrivato da tk-note su un altro dispositivo. Toccandolo si apre, la X lo chiude.
class RiquadroArrivo extends StatelessWidget {
  const RiquadroArrivo({super.key});

  Map<String, Object?> get _arrivo {
    try {
      final j = jsonDecode(impostazioni.coppiaLeggi('coppia_arrivo'));
      return j is Map ? j.cast<String, Object?>() : {};
    } catch (_) {
      return {};
    }
  }

  Future<void> _chiudi() async {
    await impostazioni.coppiaScrivi('coppia_arrivo', '');
    arrivoCoppia.value++;
  }

  Future<void> _apri(BuildContext context, Map<String, Object?> a) async {
    final c = archivio.clienti.where((c) => c.uid == a['cliente']).firstOrNull;
    await _chiudi();
    if (c == null || !context.mounted) return;
    if (a['cosa'] == 'preventivo') {
      await vai(context, SchermataModuloPreventivo(clienteId: c.id));
    } else {
      await vai(context, SchermataCliente(c.id));
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: arrivoCoppia,
        builder: (context, _, _) {
          final a = _arrivo;
          final testo = '${a['testo'] ?? ''}';
          if (testo.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Material(
              color: accento.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _apri(context, a),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
                  child: Row(children: [
                    const Icon(Icons.move_to_inbox_rounded, color: accento),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(testo,
                            style: const TextStyle(color: navy, fontSize: 13.5, fontWeight: FontWeight.w700))),
                    IconButton(
                        tooltip: 'Chiudi',
                        onPressed: _chiudi,
                        icon: const Icon(Icons.close_rounded, color: grigio500, size: 20)),
                  ]),
                ),
              ),
            ),
          );
        },
      );
}

/// In Home: «Lo sapevi che…» se tk-note non c'è da nessuna parte, dopo 3 giorni d'uso (regola in coppia_nuvola.dart).
class RiquadroSapevi extends StatefulWidget {
  const RiquadroSapevi({super.key});

  @override
  State<RiquadroSapevi> createState() => _RiquadroSapeviState();
}

class _RiquadroSapeviState extends State<RiquadroSapevi> {
  bool _mostra = false;

  @override
  void initState() {
    super.initState();
    _controlla();
  }

  Future<void> _controlla() async {
    if (!Coppia.possibile) return;
    final altraCe = await Coppia.tkNoteInstallata() ||
        (impostazioni.drive && CoppiaNuvola.presenze(impostazioni).isNotEmpty);
    final si = await sapeviDaMostrare(impostazioni, altraCe: altraCe);
    if (mounted && si) setState(() => _mostra = true);
  }

  Future<void> _chiudi({bool mai = false}) async {
    await sapeviChiuso(impostazioni, mai: mai);
    if (mounted) setState(() => _mostra = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!_mostra) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: CardTk(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.lightbulb_rounded, color: accento),
            const SizedBox(width: 10),
            const Expanded(
                child: Text(
                    'Lo sapevi che tk-clienti lavora in coppia con tk-note? Il PDF del preventivo finisce da solo '
                    'nella cartella del cliente e diventa un conto da incassare.',
                    style: TextStyle(color: navy, fontSize: 13.5, fontWeight: FontWeight.w700))),
            IconButton(
                tooltip: 'Chiudi',
                onPressed: _chiudi,
                icon: const Icon(Icons.close_rounded, color: grigio500, size: 20)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
                child: TastoSecondario('Scaricala', Icons.download_rounded, () async {
              await _chiudi();
              await Coppia.store();
            }, colore: accento)),
            const SizedBox(width: 8),
            Expanded(
                child: TastoSecondario('Non mostrarlo più', Icons.visibility_off_rounded, () => _chiudi(mai: true),
                    colore: grigio500)),
          ]),
        ]),
      ),
    );
  }
}
