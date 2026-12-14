// Impostazioni: Google Drive, commissione agente, listino, clienti, preventivi e intestazione del PDF.
// Con Google Drive collegato tutti i dati restano uguali su tutti i dispositivi dello stesso account; i file di
// clienti e preventivi diventano Importa / Esporta. Senza Drive restano i file collegati di prima (Android).
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../dati/campi_listino.dart';
import '../dati/coppia_nuvola.dart';
import '../dati/coppia.dart';
import '../dati/drive.dart';
import 'cartella_drive.dart';
import '../dati/file_collegati.dart';
import '../dati/formati.dart';
import '../dati/impostazioni.dart';
import '../dati/modelli.dart';
import '../dati/sincronia.dart';
import '../tema.dart';
import 'coppia.dart';

class SchermataImpostazioni extends StatefulWidget {
  const SchermataImpostazioni({super.key});

  @override
  State<SchermataImpostazioni> createState() => _SchermataImpostazioniState();
}

class _SchermataImpostazioniState extends State<SchermataImpostazioni> {
  late final _perc = TextEditingController(
      text: impostazioni.commissione.percentualeDefault > 0 ? percentuale(impostazioni.commissione.percentualeDefault) : '');
  late String _base = impostazioni.commissione.baseCalcolo;
  late final Intestazione _it = impostazioni.intestazione.copia();
  late final Map<String, TextEditingController> _campi = {
    for (final e in _it.perJson().entries) e.key: TextEditingController(text: '${e.value ?? ''}'),
  };

  Future<void> _esito(Esito e, {bool finestra = false}) async {
    if (!mounted) return;
    if (finestra) {
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          icon: Icon(e.ok ? Icons.check_circle_rounded : Icons.error_rounded, color: e.ok ? verde : rosso, size: 40),
          title: Text(e.ok ? 'Fatto' : 'Non riuscito'),
          content: Text(e.messaggio),
          actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))],
        ),
      );
    } else {
      avviso(context, e.messaggio);
    }
    if (mounted) setState(() {});
  }

  Future<void> _prova(Future<Esito> Function() lavoro, {bool finestra = true}) async {
    try {
      await _esito(await lavoro(), finestra: finestra);
    } catch (e) {
      await _esito(Esito(false, fraseErrore('Operazione non riuscita.', e)), finestra: true);
    }
  }

  // ───────────────────────── commissione ─────────────────────────

  Future<void> _salvaCommissione() async {
    await impostazioni.salvaCommissione(
        ConfigCommissione(percentualeDefault: leggiNumero(_perc.text), baseCalcolo: _base));
    regista.fraPoco();
    if (mounted) avviso(context, 'Commissione salvata');
  }

  // ───────────────────────── intestazione ─────────────────────────

  Future<void> _salvaIntestazione() async {
    final j = {for (final e in _campi.entries) e.key: e.value.text.trim()};
    j['provincia'] = (j['provincia'] ?? '').toUpperCase();
    await impostazioni.salvaIntestazione(Intestazione.daJson(j));
    // l'intestazione viaggia nel file dei clienti e con Google Drive
    sincronia.pianifica(Dominio.clienti);
    regista.fraPoco();
    if (mounted) avviso(context, 'Intestazione salvata');
  }

  // ───────────────────────── Google Drive ─────────────────────────

  bool _driveOccupato = false;

  Future<void> _collegaDrive() async {
    final collegati = [Dominio.clienti, Dominio.preventivi].where((d) => impostazioni.file(d).collegato).toList();
    final si = await conferma(
        context,
        'Collegare Google Drive?',
        'Clienti, preventivi, listino e intestazione vengono salvati in una cartella del tuo Google Drive che crei o '
            'scegli subito dopo, e restano uguali su tutti i telefoni e i computer collegati allo stesso account. '
            'tk-clienti non vede gli altri tuoi file.${collegati.isEmpty ? '' : '\n\nI file collegati di clienti e preventivi non serviranno più: restano '
                'dove sono e potrai sempre importarli o esportarli.'}',
        si: 'Collega',
        pericolo: false);
    if (!si || !mounted) return;
    setState(() => _driveOccupato = true);
    try {
      // prima si salvano nei file le modifiche in attesa, così il file collegato resta completo
      await sincronia.salvaInAttesa();
      final email = await AccessoGoogle.collega();
      if (email == null || !mounted) return;
      final scelta = await chiediCartellaAlCollegamento(context, app: 'tk-clienti');
      await impostazioni.impostaDrive(true, account: email);
      for (final d in collegati) {
        await impostazioni.scollega(d);
      }
      regista.cambia(sincronizzaDrive);
      await sincronizzaNellaCartella('tk-clienti', scelta,
          svuota: (d) async => sincroDrive(await getTemporaryDirectory(), d).svuota());
      if (mounted) {
        await _esito(
            Esito(regista.esito == 'Tutto OK',
                regista.esito == 'Tutto OK'
                    ? 'Google Drive collegato: i dati sono al sicuro nella cartella «${nomeCartellaDrive()}» e arrivano '
                        'anche sugli altri dispositivi con $email.'
                        '${collegati.isEmpty ? '' : ' I file collegati di clienti e preventivi sono stati scollegati.'}'
                    : regista.esito),
            finestra: true);
      }
    } catch (e) {
      if (mounted) await _esito(Esito(false, fraseErrore('Non sono riuscito a collegare Google Drive.', e)), finestra: true);
    } finally {
      if (mounted) setState(() => _driveOccupato = false);
    }
  }

  Future<void> _scollegaDrive({required bool cancella}) async {
    final ok = await conferma(
        context,
        cancella ? 'Cancellare i dati su Google Drive?' : 'Scollegare Google Drive?',
        cancella
            ? 'Quello che c\'è su questo telefono resta. Gli altri dispositivi collegati li caricheranno di nuovo: scollega prima quelli.'
            : 'I dati restano su questo telefono e su Google Drive, ma non si sincronizzano più.',
        si: cancella ? 'Cancella' : 'Scollega');
    if (!ok || !mounted) return;
    if (regista.inCorso) {
      avviso(context, 'Sto sincronizzando: riprova fra poco.');
      return;
    }
    setState(() => _driveOccupato = true);
    try {
      regista.cambia(null);
      if (cancella) await sincroDrive(await getTemporaryDirectory()).svuota();
      final coppia = await coppiaNuvola();
      await (cancella ? coppia.svuota() : coppia.togliPresenza());
      await AccessoGoogle.scollega();
      await impostazioni.impostaDrive(false);
      await impostazioni.impostaDriveCartella('', '');
      await impostazioni.impostaEsitoDrive(0, 0, 0);
      if (mounted) avviso(context, 'Google Drive scollegato');
    } catch (e) {
      regista.cambia(sincronizzaDrive);
      if (mounted) await _esito(Esito(false, fraseErrore('Non sono riuscito a scollegare Google Drive.', e)), finestra: true);
    } finally {
      if (mounted) setState(() => _driveOccupato = false);
    }
  }

  Widget _cardDrive() {
    final occupato = _driveOccupato || regista.inCorso;
    if (!impostazioni.drive) {
      return CardTk(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _intestazioneCard(
              'Google Drive',
              'I tuoi dati uguali su tutti i telefoni e i computer, e al sicuro se cambi telefono. Si sincronizzano da soli.',
              Icons.cloud_rounded,
              accento,
              _driveOccupato),
          BottoneTk(testo: 'Collega Google Drive', icona: Icons.cloud_rounded, onTap: _driveOccupato ? null : _collegaDrive),
        ]),
      );
    }
    final altri = impostazioni.altriDispositivi;
    return CardTk(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _intestazioneCard('Google Drive', 'Clienti, preventivi, listino e intestazione si sincronizzano da soli.',
            Icons.cloud_done_rounded, accento, occupato),
        if (impostazioni.driveAccount.isNotEmpty) InfoRiga('Account', impostazioni.driveAccount),
        InfoRiga('Cartella', nomeCartellaDrive()),
        InfoRiga('Stato', regista.inCorso ? 'Sto sincronizzando…' : (regista.esito.isEmpty ? '—' : regista.esito)),
        InfoRiga('Ultima volta', impostazioni.ultimaSync > 0 ? dataOraCoppia(impostazioni.ultimaSync) : '—'),
        InfoRiga(
            'Altri dispositivi',
            altri == 0
                ? 'nessuno: collega gli altri con la stessa email'
                : '$altri${impostazioni.ultimoAltri > 0 ? ', ultimo invio ${dataOraCoppia(impostazioni.ultimoAltri)}' : ''}'),
        const SizedBox(height: 8),
        if (regista.esito.startsWith('Ricollega')) ...[
          BottoneTk(testo: 'Ricollega Google Drive', icona: Icons.login_rounded, onTap: occupato ? null : _collegaDrive),
          const SizedBox(height: 8),
        ],
        BottoneTk(
            testo: 'Sincronizza adesso', icona: Icons.sync_rounded, onTap: occupato ? null : () => regista.subito()),
        const SizedBox(height: 8),
        BottoneTk(
            testo: 'Scegli la cartella',
            icona: Icons.folder_open_rounded,
            chiaro: true,
            onTap: occupato
                ? null
                : () async {
                    await scegliCartellaDrive(context,
                        app: 'tk-clienti', svuota: (d) async => sincroDrive(await getTemporaryDirectory(), d).svuota());
                    if (mounted) setState(() {});
                  }),
        const SizedBox(height: 8),
        BottoneTk(
            testo: 'Scollega Google Drive',
            icona: Icons.link_off_rounded,
            chiaro: true,
            onTap: occupato ? null : () => _scollegaDrive(cancella: false)),
        Center(
          child: TextButton(
            onPressed: occupato ? null : () => _scollegaDrive(cancella: true),
            child: const Text('Scollega e cancella i dati su Google Drive', style: TextStyle(color: rosso)),
          ),
        ),
      ]),
    );
  }

  // ───────────────────────── listino ─────────────────────────

  static const _tipiListino = [
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'application/vnd.ms-excel',
    'text/csv',
    'text/comma-separated-values',
    'text/plain',
    '*/*',
  ];

  Future<void> _collegaListino() async {
    final f = await scegliFile(_tipiListino, scrittura: true);
    if (f == null) return;
    await _prova(() => sincronia.collegaListino(f));
  }

  Future<void> _svuotaMagazzino() async {
    if (!await conferma(
        context,
        'Svuotare il magazzino?',
        'Cancella tutti i ${archivio.nArticoli} articoli dal telefono. Clienti e preventivi non si toccano. '
            'Puoi ricaricare i prodotti dal file del listino.',
        si: 'Svuota')) {
      return;
    }
    await archivio.eliminaTuttiArticoli();
    if (mounted) avviso(context, 'Magazzino svuotato');
  }

  // ───────────────────────── clienti / preventivi ─────────────────────────

  Future<void> _collegaEsistente(Dominio d) async {
    final f = await scegliFile(const ['application/json', 'application/octet-stream', 'text/plain', '*/*'],
        scrittura: true);
    if (f == null) return;
    await _prova(() => sincronia.collegaEsistente(d, f));
  }

  Future<void> _creaNuovo(Dominio d) async {
    final f = await creaFile('${d.name}.json', 'application/json');
    if (f == null) return;
    await _prova(() => sincronia.collegaNuovo(d, f));
  }

  Future<void> _scarica(Dominio d) async {
    final cfg = impostazioni.file(d);
    final cosa = d == Dominio.clienti
        ? 'I clienti e l\'intestazione del PDF del telefono verranno SOSTITUITI. Articoli e preventivi restano.'
        : 'Preventivi, righe e movimenti del telefono verranno SOSTITUITI. Clienti e articoli restano.';
    if (!await conferma(context, 'Scaricare dal file?', 'Legge «${cfg.nome}» dal cloud. $cosa', si: 'Scarica', pericolo: false)) {
      return;
    }
    await _prova(() => sincronia.scarica(d));
  }

  /// iPhone: importa scegliendo il file (non resta collegato).
  Future<void> _importaIos(Dominio d) async {
    final f = await FilePicker.pickFile();
    if (f == null) return;
    final dati = await f.readAsBytes();
    if (d == Dominio.listino) {
      // ogni file importato è un listino a sé (col nome del file): i listini di prima restano
      await _prova(() => sincronia.importaAltroListino(dati, f.name));
      regista.fraPoco();
      if (mounted) setState(() => _giroListini++);
    } else {
      if (!mounted) return;
      if (!await conferma(context, 'Importare «${f.name}»?', 'I dati del telefono di questo tipo verranno sostituiti.',
          si: 'Importa', pericolo: false)) {
        return;
      }
      await _prova(() => sincronia.importaByte(d, dati));
    }
  }

  /// iPhone: esporta il file e lo condivide (Salva su File, iCloud, Dropbox…).
  Future<void> _esportaIos(Dominio d) async {
    final c = await sincronia.contenuto(d);
    final f = File('${(await getTemporaryDirectory()).path}/${d.name}.json');
    await f.writeAsBytes(c.byte, flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/json')]));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([archivio, sincronia, regista]),
        builder: (context, _) => Scaffold(
          body: Column(children: [
            TestataSemplice(titolo: 'Impostazioni', indietro: () => Navigator.pop(context)),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(14, 14, 14, spazioFondo(context)),
                children: [
                  _cardDrive(),
                  const SizedBox(height: 12),
                  if (Coppia.possibile) ...[const CardInCoppia(), const SizedBox(height: 12)],
                  _cardCommissione(),
                  const SizedBox(height: 12),
                  if (!fileCollegabili && !impostazioni.drive) ...[_avvisoIos(), const SizedBox(height: 12)],
                  _cardListino(),
                  const SizedBox(height: 12),
                  _cardCampiListino(),
                  const SizedBox(height: 12),
                  _cardDati(
                    Dominio.clienti,
                    titolo: 'Clienti',
                    descrizione: impostazioni.drive
                        ? 'Si sincronizzano da soli con Google Drive. Qui importi un file di clienti o ne esporti una copia.'
                        : 'File con la tua anagrafica clienti e l\'intestazione dei PDF. Cambiando telefono ritrovi tutto collegando lo stesso file.',
                    icona: Icons.people_alt_rounded,
                    colore: accento,
                    contatore: ('Clienti nel telefono', '${archivio.clienti.length}'),
                  ),
                  const SizedBox(height: 12),
                  _cardDati(
                    Dominio.preventivi,
                    titolo: 'Preventivi',
                    descrizione: impostazioni.drive
                        ? 'Si sincronizzano da soli con Google Drive, con le righe e i movimenti di magazzino. Qui importi un file o ne esporti una copia.'
                        : 'File con i tuoi preventivi, le righe e i movimenti di magazzino. Tienilo nel TUO spazio cloud personale.',
                    icona: Icons.receipt_long_rounded,
                    colore: verde,
                    contatore: ('Preventivi nel telefono', '${archivio.preventivi.length}'),
                  ),
                  const SizedBox(height: 12),
                  _cardIntestazione(),
                ],
              ),
            ),
          ]),
        ),
      );

  Widget _avvisoIos() => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: accentoChiaro, borderRadius: BorderRadius.circular(14)),
        child: const Row(children: [
          Icon(Icons.info_outline_rounded, color: accentoScuro),
          SizedBox(width: 10),
          Expanded(
            child: Text(
                'Su iPhone i file non restano collegati: importali scegliendoli dall\'app File ed esportali con «Esporta».',
                style: TextStyle(color: accentoScuro, fontSize: 12.5, fontWeight: FontWeight.w700)),
          ),
        ]),
      );

  Widget _cardCommissione() => CardTk(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const TitoloCard('Commissione agente', icona: Icons.percent_rounded, colore: verde),
          campo('Percentuale predefinita (%)', _perc, suggerimento: 'es. 5', tastiera: tastieraNumeri, sotto: 6),
          const Text(
              'Vale per tutti i clienti. Per un cliente con una percentuale diversa la imposti nella sua scheda.',
              style: TextStyle(color: grigio500, fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          const TitoloSezione('Calcola la commissione su'),
          const SizedBox(height: 8),
          Scelta<String>(
            voci: const [(baseImponibile, 'Imponibile netto'), (baseTotale, 'Totale IVA inclusa')],
            valore: _base,
            colore: accento,
            onCambia: (v) => setState(() => _base = v),
          ),
          const SizedBox(height: 12),
          BottoneTk(testo: 'Salva commissione', icona: Icons.check_rounded, onTap: _salvaCommissione),
        ]),
      );

  Widget _intestazioneCard(String titolo, String descrizione, IconData icona, Color colore, bool occupato) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (occupato) ...[
          LinearProgressIndicator(color: colore, backgroundColor: colore.withValues(alpha: .15)),
          const SizedBox(height: 10),
        ],
        TitoloCard(titolo, icona: icona, colore: colore),
        Text(descrizione, style: const TextStyle(color: grigio500, fontSize: 12.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
      ]);

  Widget _interruttore(ConfigFile cfg, Dominio d, Color colore) => Row(children: [
        const Expanded(
            child: Text('Sincronizzazione automatica',
                style: TextStyle(color: navy, fontSize: 13.5, fontWeight: FontWeight.w700))),
        Switch(
          value: cfg.abilitato,
          activeTrackColor: colore,
          onChanged: (v) async {
            cfg.abilitato = v;
            await impostazioni.salvaFile(d, cfg);
            setState(() {});
          },
        ),
      ]);

  /// Listini in più (per esempio i nuovi dei fornitori): ognuno coi suoi articoli, accanto al principale.
  Widget _altriListini(bool occupato) => FutureBuilder<List<(String, int)>>(
        key: ValueKey('altri-${archivio.nArticoli}-$_giroListini'),
        future: archivio.altriListini(),
        builder: (context, s) {
          final l = s.data ?? const [];
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 14),
            const Divider(height: 1),
            const SizedBox(height: 12),
            const TitoloSezione('Altri listini'),
            const SizedBox(height: 4),
            Text(
                l.isEmpty && !fileCollegabili
                    ? 'Ogni file importato resta un listino a sé: i suoi articoli si sommano a quelli che hai già.'
                    : l.isEmpty
                    ? 'Hai un altro listino (per esempio i prezzi nuovi di un fornitore)? Aggiungilo: i suoi articoli si sommano a quelli che hai già.'
                    : 'Per aggiornarne uno, aggiungi di nuovo il file con lo stesso nome.',
                style: const TextStyle(color: grigio500, fontSize: 12.5, fontWeight: FontWeight.w600)),
            for (final (origine, n) in l)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  const Icon(Icons.inventory_2_outlined, color: ambraScuro, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(nomeAltroListino(origine),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: navy, fontSize: 14, fontWeight: FontWeight.w700)),
                  ),
                  Text('$n articoli', style: const TextStyle(color: grigio500, fontSize: 12.5, fontWeight: FontWeight.w600)),
                  IconButton(
                    tooltip: 'Togli questo listino',
                    icon: const Icon(Icons.delete_outline_rounded, color: rosso),
                    onPressed: occupato ? null : () => _togliListino(origine, n),
                  ),
                ]),
              ),
            if (fileCollegabili) ...[
              const SizedBox(height: 8),
              TastoSecondario('Aggiungi un altro listino', Icons.playlist_add_rounded,
                  occupato ? null : _aggiungiListino,
                  colore: ambraScuro),
            ],
          ]);
        },
      );

  int _giroListini = 0;

  Future<void> _aggiungiListino() async {
    final f = await FilePicker.pickFile();
    if (f == null) return;
    final n = f.name.toLowerCase();
    if (!n.endsWith('.xlsx') && !n.endsWith('.csv')) {
      if (mounted) avviso(context, 'Scegli un foglio di calcolo .xlsx o un file CSV.');
      return;
    }
    final dati = await f.readAsBytes();
    await _prova(() => sincronia.importaAltroListino(dati, f.name));
    regista.fraPoco(); // anche sugli altri dispositivi
    if (mounted) setState(() => _giroListini++);
  }

  Future<void> _togliListino(String origine, int n) async {
    if (!await conferma(context, 'Togliere «${nomeAltroListino(origine)}»?',
        'Vanno via i suoi $n articoli. Gli altri listini e gli articoli aggiunti a mano restano. I preventivi già fatti non cambiano.',
        si: 'Togli')) {
      return;
    }
    final tolti = await archivio.togliAltroListino(origine);
    regista.fraPoco();
    if (!mounted) return;
    setState(() => _giroListini++);
    avviso(context, 'Listino tolto ($tolti articoli)');
  }

  Widget _cardListino() {
    final cfg = impostazioni.file(Dominio.listino);
    final occupato = sincronia.occupati.contains(Dominio.listino);
    return CardTk(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _intestazioneCard(
            'Listino prodotti',
            'Foglio di calcolo (.xlsx) o CSV nel tuo spazio cloud o nel telefono. Lo modifichi sul PC, l\'app lo rilegge da sola.',
            Icons.inventory_2_rounded,
            ambra,
            occupato),
        if (!fileCollegabili) ...[
          InfoRiga('Articoli nel telefono', '${archivio.nArticoli}'),
          const SizedBox(height: 10),
          BottoneTk(testo: 'Importa foglio di calcolo o CSV', icona: Icons.file_download_rounded, onTap: () => _importaIos(Dominio.listino)),
        ] else if (cfg.collegato) ...[
          InfoRiga('File', cfg.nome),
          InfoRiga('Ultimo aggiornamento', cfg.ultimo > 0 ? dataOra(cfg.ultimo) : '—'),
          InfoRiga('Articoli nel telefono', '${archivio.nArticoli}'),
          _interruttore(cfg, Dominio.listino, ambra),
          const SizedBox(height: 6),
          if (cfg.nome.toLowerCase().endsWith('.xlsx')) ...[
            BottoneTk(
                testo: 'Carica nel file ora',
                icona: Icons.cloud_upload_rounded,
                onTap: occupato ? null : () => _prova(() => sincronia.salva(Dominio.listino))),
            const SizedBox(height: 8),
          ],
          TastoSecondario('Scarica dal file', Icons.cloud_download_rounded,
              occupato ? null : () => _prova(() => sincronia.listinoDaFile()),
              colore: ambraScuro),
          const SizedBox(height: 8),
          TastoSecondario('Cambia file collegato', Icons.swap_horiz_rounded, occupato ? null : _collegaListino),
          TextButton(
            onPressed: occupato
                ? null
                : () async {
                    await impostazioni.scollega(Dominio.listino);
                    if (mounted) setState(() {});
                  },
            child: const Text('Scollega il file', style: TextStyle(color: rosso)),
          ),
        ] else
          BottoneTk(testo: 'Collega file esistente', icona: Icons.link_rounded, onTap: occupato ? null : _collegaListino),
        _altriListini(occupato),
        if (archivio.nArticoli > 0)
          Center(
            child: TextButton.icon(
              onPressed: occupato ? null : _svuotaMagazzino,
              icon: const Icon(Icons.delete_sweep_rounded, color: rosso),
              label: Text('Svuota magazzino (${archivio.nArticoli} articoli)', style: const TextStyle(color: rosso)),
            ),
          ),
      ]),
    );
  }

  // ───────────────────────── dati degli articoli ─────────────────────────

  /// Tutti i dati fra cui scegliere nell'ordine sullo schermo: prima quelli scelti (nel loro ordine), poi gli altri.
  late List<String> _ordineCampi = _campiInOrdine();
  late Set<String> _campiAccesi = {...campiScelti(impostazioni.campiListino)};

  /// La scelta che la card sta mostrando: se ne arriva una dall'altro dispositivo, la card si rifà.
  late int _aggCampi = impostazioni.aggListino;

  /// Dopo ogni modifica qui: va anche sugli altri dispositivi.
  void _campiCambiati() {
    _aggCampi = impostazioni.aggListino;
    regista.fraPoco();
  }

  List<String> _campiInOrdine() {
    final tutti = campiDisponibili(impostazioni.colonneListino);
    final scelti = campiScelti(impostazioni.campiListino);
    return [...scelti.where(tutti.contains), ...tutti.where((k) => !scelti.contains(k))];
  }

  Future<void> _salvaCampi() async {
    await impostazioni.salvaCampiListino([for (final k in _ordineCampi) if (_campiAccesi.contains(k)) k]);
    _campiCambiati();
    if (mounted) setState(() {});
  }

  Future<void> _togliColonna(String k) async {
    final nome = nomeCampoListino(k);
    if (!await conferma(context, 'Togliere «$nome» dall\'elenco?',
        'Torna da sola se la ritrovo in un listino che carichi. I dati degli articoli non cambiano.',
        si: 'Togli')) {
      return;
    }
    await impostazioni.togliColonnaListino(nome);
    _campiCambiati();
    _ordineCampi.remove(k);
    _campiAccesi.remove(k);
    if (mounted) setState(() {});
  }

  Widget _cardCampiListino() {
    if (impostazioni.aggListino != _aggCampi) {
      _aggCampi = impostazioni.aggListino;
      _ordineCampi = _campiInOrdine();
      _campiAccesi = {...campiScelti(impostazioni.campiListino)};
    }
    // le colonne nuove arrivate da un listino caricato mentre la pagina era aperta
    for (final k in campiDisponibili(impostazioni.colonneListino)) {
      if (!_ordineCampi.contains(k)) _ordineCampi.add(k);
    }
    return CardTk(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const TitoloCard('Dati degli articoli', icona: Icons.view_list_rounded, colore: ambra),
        const Text(
            'Scegli quali dati del listino vedere e in che ordine: valgono per il Magazzino, la scheda dell\'articolo, '
            'la ricerca nel preventivo e il PDF. Per cambiare l\'ordine trascina le righe dalla maniglia. '
            'Le colonne in più dei listini che carichi (Marca, Modello…) compaiono qui da sole.',
            style: TextStyle(color: grigio500, fontSize: 12.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (da, a) {
            setState(() => _ordineCampi.insert(a, _ordineCampi.removeAt(da)));
            _salvaCampi();
          },
          children: [
            for (var i = 0; i < _ordineCampi.length; i++)
              Material(
                key: ValueKey(_ordineCampi[i]),
                color: Colors.transparent,
                child: Row(children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                      child: Icon(Icons.drag_indicator_rounded, color: grigio500),
                    ),
                  ),
                  Checkbox(
                    value: _campiAccesi.contains(_ordineCampi[i]),
                    activeColor: ambraScuro,
                    onChanged: (si) {
                      final k = _ordineCampi[i];
                      if (si != true && _campiAccesi.length == 1) {
                        avviso(context, 'Lascia almeno un dato acceso');
                        return;
                      }
                      setState(() => si == true ? _campiAccesi.add(k) : _campiAccesi.remove(k));
                      _salvaCampi();
                    },
                  ),
                  Expanded(
                    child: Text(nomeCampoListino(_ordineCampi[i]),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: _campiAccesi.contains(_ordineCampi[i]) ? navy : grigio500,
                            fontSize: 14,
                            fontWeight: FontWeight.w700)),
                  ),
                  if (eColonna(_ordineCampi[i])) ...[
                    const Pilla('dal file', ambraScuro, piena: false),
                    IconButton(
                      tooltip: 'Togli dall\'elenco',
                      icon: const Icon(Icons.close_rounded, color: grigio500, size: 20),
                      onPressed: () => _togliColonna(_ordineCampi[i]),
                    ),
                  ],
                ]),
              ),
          ],
        ),
        TextButton(
          onPressed: () async {
            await impostazioni.salvaCampiListino(const []);
            _campiCambiati();
            setState(() {
              _ordineCampi = _campiInOrdine();
              _campiAccesi = {...campiPredefinitiListino};
            });
          },
          child: const Text('Torna a quelli di serie'),
        ),
      ]),
    );
  }

  Widget _cardDati(Dominio d,
      {required String titolo,
      required String descrizione,
      required IconData icona,
      required Color colore,
      required (String, String) contatore}) {
    final cfg = impostazioni.file(d);
    final occupato = sincronia.occupati.contains(d);
    return CardTk(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _intestazioneCard(titolo, descrizione, icona, colore, occupato),
        if (!fileCollegabili || impostazioni.drive) ...[
          InfoRiga(contatore.$1, contatore.$2),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: TastoSecondario('Importa', Icons.file_download_rounded, () => _importaIos(d))),
            const SizedBox(width: 8),
            Expanded(child: TastoSecondario('Esporta', Icons.ios_share_rounded, () => _esportaIos(d))),
          ]),
        ] else if (cfg.collegato) ...[
          InfoRiga('File', cfg.nome),
          InfoRiga('Ultimo salvataggio', cfg.ultimo > 0 ? dataOra(cfg.ultimo) : '—'),
          InfoRiga(contatore.$1, contatore.$2),
          _interruttore(cfg, d, colore),
          const SizedBox(height: 6),
          BottoneTk(
              testo: 'Carica nel file ora',
              icona: Icons.cloud_upload_rounded,
              onTap: occupato ? null : () => _prova(() => sincronia.salva(d))),
          const SizedBox(height: 8),
          TastoSecondario('Scarica dal file', Icons.cloud_download_rounded, occupato ? null : () => _scarica(d),
              colore: colore),
          const SizedBox(height: 8),
          TastoSecondario('Cambia file collegato', Icons.swap_horiz_rounded, occupato ? null : () => _collegaEsistente(d)),
          TextButton(
            onPressed: occupato
                ? null
                : () async {
                    await impostazioni.scollega(d);
                    if (mounted) setState(() {});
                  },
            child: const Text('Scollega il file', style: TextStyle(color: rosso)),
          ),
        ] else ...[
          BottoneTk(
              testo: 'Collega file esistente', icona: Icons.link_rounded, onTap: occupato ? null : () => _collegaEsistente(d)),
          const SizedBox(height: 8),
          TastoSecondario('Crea un file nuovo', Icons.note_add_rounded, occupato ? null : () => _creaNuovo(d),
              colore: colore),
        ],
      ]),
    );
  }

  Widget _cardIntestazione() {
    Widget c(String chiave, String etichetta, {TextInputType? tastiera, bool maiuscole = false, int righe = 1}) =>
        campo(etichetta, _campi[chiave]!, tastiera: tastiera, tuttoMaiuscolo: maiuscole, righe: righe);
    return CardTk(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const TitoloCard('La tua attività (intestazione dei PDF)', icona: Icons.picture_as_pdf_rounded, colore: rosso),
        const Text(
            'I dati della TUA attività: in cima e in fondo ai preventivi. Si sincronizzano con gli altri '
            'dispositivi e con tk-note, dove escono nelle stampe delle schede.',
            style: TextStyle(color: grigio500, fontSize: 12.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        c('ragioneSociale', 'Ragione sociale / Nome'),
        c('indirizzo', 'Indirizzo (via e civico)'),
        Row(children: [
          Expanded(child: c('cap', 'CAP', tastiera: TextInputType.number)),
          const SizedBox(width: 10),
          Expanded(child: c('provincia', 'Prov.', maiuscole: true)),
        ]),
        c('citta', 'Città'),
        c('piva', 'Partita IVA'),
        c('codiceFiscale', 'Codice fiscale', maiuscole: true),
        c('telefono', 'Telefono', tastiera: TextInputType.phone),
        c('email', 'Email', tastiera: TextInputType.emailAddress),
        c('pec', 'PEC', tastiera: TextInputType.emailAddress),
        c('sito', 'Sito web', tastiera: TextInputType.url),
        c('iban', 'IBAN (nel PDF, sotto «Pagamento»)', maiuscole: true),
        c('noteFooter', 'Nota in fondo al PDF (es. condizioni)', righe: 2),
        BottoneTk(testo: 'Salva intestazione', icona: Icons.check_rounded, onTap: _salvaIntestazione),
      ]),
    );
  }
}
