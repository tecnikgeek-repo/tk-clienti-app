// «Dove salvare i dati»: la cartella del Google Drive dove l'app sincronizza, da creare o da scegliere fra quelle
// create da tk-note e tk-clienti. FILE IDENTICO in tk-note-app e tk-clienti-app (cambia solo [app]); i programmi per
// computer fanno lo stesso (cartella_drive in tknote/ e tkclienti/), con la stessa scelta comune nello spazio Google.
import 'package:flutter/material.dart';

import '../app.dart';
import '../dati/drive.dart';
import '../tema.dart';

/// Il nome della cartella da mostrare: quella scelta o lo spazio nascosto.
String nomeCartellaDrive() =>
    impostazioni.driveCartella.isEmpty ? 'nascosta, riservata alle app' : impostazioni.driveCartellaNome;

/// Apre la scelta. [svuota] toglie i file di questa app dal posto di prima (dopo che sono arrivati nel nuovo).
Future<void> scegliCartellaDrive(BuildContext context,
    {required String app, required Future<void> Function(Drive prima) svuota}) async {
  if (regista.inCorso) {
    avviso(context, 'Sto sincronizzando: riprova fra poco.');
    return;
  }
  try {
    if (!await AccessoGoogle.permessoCartella()) return;
  } catch (e) {
    if (context.mounted) avviso(context, fraseErrore('Non sono riuscito a chiedere il permesso a Google.', e));
    return;
  }
  if (!context.mounted) return;
  final scelta = await showModalBottomSheet<CartellaDrive>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _Scelta(app: app),
  );
  if (scelta == null || scelta.id == impostazioni.driveCartella || !context.mounted) return;
  final dove = scelta.id.isEmpty ? 'nello spazio nascosto delle app' : 'nella cartella «${scelta.nome}»';
  if (!await conferma(
      context,
      'Spostare i dati?',
      'Questo dispositivo carica tutto $dove e poi toglie i file dal posto di prima. Gli altri telefoni e computer '
          'collegati la seguono da soli alla prossima sincronizzazione: tienili aggiornati all\'ultima versione.',
      si: 'Sposta',
      pericolo: false)) {
    return;
  }
  if (!context.mounted) return;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 3)),
          const SizedBox(width: 18),
          Expanded(child: Text('Sposto i dati $dove…')),
        ]),
      ),
    ),
  );
  String? errore;
  final prima = impostazioni.driveCartella, primaNome = impostazioni.driveCartellaNome;
  try {
    await Drive().scriviScelta(app, scelta);
    await impostazioni.impostaDriveCartella(scelta.id, scelta.nome);
    await regista.subito();
    if (regista.esito != 'Tutto OK') {
      errore = regista.esito;
      await Drive().scriviScelta(app, CartellaDrive(prima, primaNome));
      await impostazioni.impostaDriveCartella(prima, primaNome);
    } else {
      await svuota(Drive(cartella: prima.isEmpty ? null : prima, perCartelle: true));
    }
  } catch (e) {
    errore ??= fraseErrore('Non sono riuscito a spostare i dati.', e);
  }
  if (!context.mounted) return;
  Navigator.of(context).pop();
  avviso(context, errore ?? 'Fatto: i dati ora sono $dove.');
}

/// Subito dopo «Collega Google Drive» (il permesso per le cartelle c'è già): la scelta si apre SEMPRE, con già
/// spuntata la cartella scelta prima (anche da un altro dispositivo), così si conferma o si cambia. Chiudendo la
/// scelta resta quella di prima (o lo spazio nascosto, se non c'era).
Future<CartellaDrive> chiediCartellaAlCollegamento(BuildContext context, {required String app}) async {
  final gia = await Drive().leggiScelta(app) ?? CartellaDrive('', '');
  await impostazioni.impostaDriveCartella(gia.id, gia.nome);
  if (!context.mounted) return gia;
  final scelta = await showModalBottomSheet<CartellaDrive>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _Scelta(app: app),
  );
  return scelta ?? gia;
}

/// Dopo il collegamento: la prima sincronizzazione nella cartella scelta. Se si è cambiato posto e in quello di prima
/// c'erano già dati (di prima o di altri dispositivi), prima si prendono da lì, poi si spostano nella cartella nuova.
Future<void> sincronizzaNellaCartella(String app, CartellaDrive scelta,
    {required Future<void> Function(Drive prima) svuota}) async {
  final prima = impostazioni.driveCartella, primaNome = impostazioni.driveCartellaNome;
  Drive posto(String id) => Drive(cartella: id.isEmpty ? null : id, perCartelle: id.isNotEmpty);
  if (scelta.id == prima) {
    await Drive().scriviScelta(app, scelta);
    await regista.subito();
    return;
  }
  final vecchi = (await posto(prima).elenco()).isNotEmpty;
  if (vecchi) {
    await regista.subito();
    if (regista.esito != 'Tutto OK') return;
  }
  await Drive().scriviScelta(app, scelta);
  await impostazioni.impostaDriveCartella(scelta.id, scelta.nome);
  await regista.subito();
  if (!vecchi) return;
  if (regista.esito == 'Tutto OK') {
    await svuota(posto(prima));
  } else {
    await Drive().scriviScelta(app, CartellaDrive(prima, primaNome));
    await impostazioni.impostaDriveCartella(prima, primaNome);
  }
}

class _Scelta extends StatefulWidget {
  const _Scelta({required this.app});
  final String app;

  @override
  State<_Scelta> createState() => _SceltaState();
}

class _SceltaState extends State<_Scelta> {
  List<CartellaDrive>? _cartelle;
  String? _errore;

  @override
  void initState() {
    super.initState();
    _carica();
  }

  Future<void> _carica() async {
    try {
      final c = await Drive(perCartelle: true).cartelle();
      if (mounted) setState(() => _cartelle = c);
    } catch (e) {
      if (mounted) setState(() => _errore = fraseErrore('Non riesco a leggere le cartelle di Google Drive.', e));
    }
  }

  Future<void> _nuova() async {
    final nome = await chiediTesto(context, 'Nome della cartella nuova', iniziale: widget.app, ok: 'Crea');
    if (nome == null || nome.trim().isEmpty || !mounted) return;
    try {
      final c = await Drive(perCartelle: true).creaCartella(nome.trim());
      if (mounted) Navigator.pop(context, c);
    } catch (e) {
      if (mounted) avviso(context, fraseErrore('Non sono riuscito a creare la cartella.', e));
    }
  }

  Widget _voce(CartellaDrive c, IconData icona, String titolo, String? sotto) {
    final attuale = c.id == impostazioni.driveCartella;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: accento.withValues(alpha: .13), borderRadius: BorderRadius.circular(11)),
        child: Icon(icona, color: accento, size: 21),
      ),
      title: Text(titolo, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: sotto == null ? null : Text(sotto, style: const TextStyle(color: grigio500, fontSize: 12.5)),
      trailing: attuale ? Icon(Icons.check_circle_rounded, color: accento) : null,
      onTap: () => Navigator.pop(context, c),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _cartelle;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .75),
          child: ListView(shrinkWrap: true, children: [
            const Text('Dove salvare i dati', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(
                'Una cartella del tuo Google Drive, la stessa su tutti i telefoni e i computer collegati. '
                '${widget.app} vede solo le cartelle create da tk-note e tk-clienti, mai gli altri tuoi file.',
                style: const TextStyle(color: grigio500, fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            BottoneTk(testo: 'Crea una cartella nuova', icona: Icons.create_new_folder_rounded, onTap: _nuova),
            const SizedBox(height: 10),
            if (_errore != null)
              Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(_errore!))
            else if (c == null)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else ...[
              for (final x in c) _voce(x, Icons.folder_rounded, x.nome, 'Nel tuo Google Drive'),
              _voce(CartellaDrive('', ''), Icons.lock_rounded, 'Nascosta, riservata alle app',
                  'Non si vede in Google Drive'),
            ],
          ]),
        ),
      ),
    );
  }
}
