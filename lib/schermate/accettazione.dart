// Accettazione: arriva un cliente (la macchina entra in officina). Nome, contatti, i suoi dati (Vettura, Targa, Km…)
// e i lavori richiesti: il cliente nasce o si aggiorna, il PDF da far firmare ha l'intestazione della tua attività e
// va da solo nella cartella del cliente in tk-note. Come l'accettazione di tk-note, nei due sensi.
// Qui anche i dati del cliente da compilare (EditorCampi) e la scelta del settore al primo avvio.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../dati/campi_cliente.dart';
import '../dati/coppia.dart';
import '../dati/file_collegati.dart';
import '../dati/modelli.dart';
import '../dati/pdf_preventivo.dart';
import '../tema.dart';
import 'clienti.dart';
import 'coppia.dart';

IconData iconaSettore(String i) => switch (i) {
      'auto' => Icons.directions_car_rounded,
      'moto' => Icons.two_wheeler_rounded,
      'camion' => Icons.local_shipping_rounded,
      'barca' => Icons.directions_boat_rounded,
      'bici' => Icons.pedal_bike_rounded,
      'magazzino' => Icons.inventory_2_rounded,
      'edilizia' => Icons.foundation_rounded,
      'idraulica' => Icons.plumbing_rounded,
      'elettrico' => Icons.electrical_services_rounded,
      'clima' => Icons.ac_unit_rounded,
      'pittura' => Icons.format_paint_rounded,
      'falegname' => Icons.carpenter_rounded,
      'verde' => Icons.yard_rounded,
      'pulizie' => Icons.cleaning_services_rounded,
      'pc' => Icons.computer_rounded,
      'telefono' => Icons.smartphone_rounded,
      'elettrodomestico' => Icons.kitchen_rounded,
      'spesa' => Icons.shopping_basket_rounded,
      'cibo' => Icons.restaurant_rounded,
      'estetica' => Icons.content_cut_rounded,
      'animali' => Icons.pets_rounded,
      'noleggio' => Icons.key_rounded,
      _ => Icons.handyman_rounded,
    };

/// Il settore scelto nelle Impostazioni (null = non ancora scelto).
Settore? get settoreScelto => settoreDa(impostazioni.settore);

/// «Di cosa ti occupi?»: dice quali dati chiedere per ogni cliente (per l'officina la vettura, la targa, i km).
Future<Settore?> scegliSettore(BuildContext context, {bool primoAvvio = false}) async {
  final s = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: bianco,
    showDragHandle: true,
    isScrollControlled: true,
    isDismissible: !primoAvvio,
    constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .88),
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text('Di cosa ti occupi?', style: TextStyle(color: navy, fontSize: 18, fontWeight: FontWeight.w800)),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
              'Ogni cliente avrà i dati giusti per il tuo lavoro (per l\'officina: vettura, targa, km). '
              'Puoi aggiungerne altri a ogni cliente e cambiare settore quando vuoi.',
              textAlign: TextAlign.center,
              style: TextStyle(color: grigio500, fontSize: 13.5, height: 1.35)),
        ),
        Flexible(
          child: ListView(shrinkWrap: true, children: [
            for (final x in settori)
              ListTile(
                leading: Icon(iconaSettore(x.icona), color: x.id == impostazioni.settore ? accento : grigio500),
                title: Text(x.nome, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: x.campi.isEmpty
                    ? null
                    : Text(x.campi.join(' · '),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: grigio500)),
                trailing: x.id == impostazioni.settore ? const Icon(Icons.check_rounded, color: accento) : null,
                onTap: () => Navigator.pop(c, x.id),
              ),
            const SizedBox(height: 8),
          ]),
        ),
      ]),
    ),
  );
  if (primoAvvio) await impostazioni.segnaSettoreChiesto();
  if (s == null) return null;
  await impostazioni.impostaSettore(s);
  return settoreScelto;
}

/// I dati del cliente da compilare: un campo per ogni dato, «Aggiungi un dato», nome cambiato o tolto dal menu.
/// Lavora sulla lista che riceve.
class EditorCampi extends StatefulWidget {
  const EditorCampi(this.campi, {super.key});

  final List<Campo> campi;

  @override
  State<EditorCampi> createState() => _EditorCampiState();
}

class _EditorCampiState extends State<EditorCampi> {
  final _testi = <Campo, TextEditingController>{};

  TextEditingController _testo(Campo c) => _testi.putIfAbsent(c, () {
        final t = TextEditingController(text: c.valore);
        t.addListener(() => c.valore = t.text);
        return t;
      });

  @override
  void dispose() {
    for (final t in _testi.values) {
      t.dispose();
    }
    super.dispose();
  }

  Future<void> _aggiungi() async {
    final n = await chiediTesto(context, 'Nuovo dato del cliente', suggerimento: 'es. Telaio, Colore, Matricola', ok: 'Aggiungi');
    if (n == null || n.trim().isEmpty || !mounted) return;
    setState(() => widget.campi.add(Campo(n.trim().replaceAll(':', ' '))));
  }

  Future<void> _cambia(Campo c) async {
    final s = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: bianco,
      showDragHandle: true,
      builder: (b) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: Text(c.nome, style: const TextStyle(color: navy, fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          ListTile(
              leading: const Icon(Icons.edit_rounded, color: accento),
              title: const Text('Cambia il nome', style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: () => Navigator.pop(b, 'nome')),
          ListTile(
              leading: const Icon(Icons.delete_rounded, color: rosso),
              title: const Text('Togli questo dato', style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: () => Navigator.pop(b, 'togli')),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (s == null || !mounted) return;
    if (s == 'togli') {
      setState(() => widget.campi.remove(c));
      return;
    }
    final n = await chiediTesto(context, 'Nome del dato', iniziale: c.nome);
    if (n == null || n.trim().isEmpty || !mounted) return;
    setState(() => c.nome = n.trim().replaceAll(':', ' '));
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final c in widget.campi)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              controller: _testo(c),
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: c.nome,
                suffixIcon: IconButton(
                    tooltip: 'Cambia o togli', icon: const Icon(Icons.more_vert_rounded), onPressed: () => _cambia(c)),
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _aggiungi,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Aggiungi un dato'),
          ),
        ),
      ]);
}

/// Il titolo del riquadro dei dati del cliente: «Vettura» per l'officina.
String get titoloDatiCliente => settoreScelto?.titoloDati ?? 'Altri dati';

class SchermataAccettazione extends StatefulWidget {
  const SchermataAccettazione({super.key, this.cliente});

  /// Il cliente già scelto (accettazione aperta dalla sua scheda).
  final Cliente? cliente;

  @override
  State<SchermataAccettazione> createState() => _SchermataAccettazioneState();
}

class _SchermataAccettazioneState extends State<SchermataAccettazione> {
  late Cliente? _cliente = widget.cliente;
  final _nome = TextEditingController();
  final _cognome = TextEditingController();
  final _telefono = TextEditingController();
  final _email = TextEditingController();
  final _indirizzo = TextEditingController();
  final _citta = TextEditingController();
  final _problema = TextEditingController();
  final _lavori = TextEditingController();
  final _fuoco = FocusNode();
  // le vetture del cliente (nascoste nella sua scheda): se ne sceglie una, o se ne scrive una nuova
  late List<List<Campo>> _mezzi = leggiMezzi(widget.cliente?.campi ?? '');
  late int? _scelto = _mezzi.isEmpty ? null : 0;
  late List<Campo> _campi = _datiDel(_scelto);
  int _versione = 0; // cambia quando si sceglie un cliente: i dati si ridisegnano con i suoi valori
  bool _salvando = false;
  String? _errore;

  @override
  void initState() {
    super.initState();
    if (_cliente != null) _riempi(_cliente!);
  }

  @override
  void dispose() {
    for (final c in [_nome, _cognome, _telefono, _email, _indirizzo, _citta, _problema, _lavori]) {
      c.dispose();
    }
    _fuoco.dispose();
    super.dispose();
  }

  void _riempi(Cliente c) {
    _cliente = c;
    _nome.text = c.nome;
    _cognome.text = c.cognome;
    _telefono.text = c.telefono;
    _email.text = c.email;
    _indirizzo.text = c.indirizzo;
    _citta.text = c.citta;
    _mezzi = leggiMezzi(c.campi);
    _scelto = _mezzi.isEmpty ? null : 0;
    _campi = _datiDel(_scelto);
    _versione++;
  }

  /// I dati da compilare: quelli della vettura scelta (più quelli del settore che mancano), o vuoti per una nuova.
  List<Campo> _datiDel(int? i) => campiDaMostrare(i == null ? '' : scriviCampi(_mezzi[i]), settoreScelto);

  void _scegli(int? i) => setState(() {
        _scelto = i;
        _campi = _datiDel(i);
        _versione++;
      });

  Future<void> _togli(int i) async {
    final c = _cliente == null ? null : archivio.cliente(_cliente!.id)?.copia();
    if (c == null) return;
    if (!await conferma(context, 'Togliere ${nomeMezzo(_mezzi[i])}?',
        'Non compare più fra quelli di ${c.nominativo}.', si: 'Togli')) {
      return;
    }
    _mezzi.removeAt(i);
    c.campi = scriviMezzi(_mezzi);
    await archivio.salvaCliente(c);
    _cliente = archivio.cliente(c.id) ?? c;
    if (mounted) _scegli(_mezzi.isEmpty ? null : 0);
  }

  List<Cliente> _cerca(String testo) {
    final t = testo.toLowerCase().trim();
    if (t.length < 2 || widget.cliente != null) return const [];
    return archivio.clienti
        .where((c) =>
            c.nominativo.toLowerCase().contains(t) ||
            '${c.cognome} ${c.nome}'.toLowerCase().contains(t) ||
            (t.length >= 4 && c.telefono.replaceAll(' ', '').contains(t)))
        .take(6)
        .toList();
  }

  Future<void> _salva() async {
    if (_salvando) return;
    final nome = _nome.text.trim(), cognome = _cognome.text.trim();
    if (nome.isEmpty && cognome.isEmpty) {
      setState(() => _errore = 'Scrivi il nome del cliente');
      return;
    }
    setState(() => _salvando = true);
    try {
      // il cliente: quello scelto, altrimenti si cerca per nome o telefono, altrimenti nasce
      final chi = [nome, cognome].where((s) => s.isNotEmpty).join(' ');
      var c = _cliente != null && _cliente!.nominativo.toLowerCase() == chi.toLowerCase()
          ? archivio.cliente(_cliente!.id)?.copia()
          : trovaClienteDaCoppia(archivio, ClienteCoppia(nome: chi, telefono: _telefono.text.trim()))?.copia();
      c ??= Cliente();
      if (c.id == 0) {
        c
          ..nome = nome
          ..cognome = cognome;
      } else if (c.nominativo.toLowerCase() != chi.toLowerCase()) {
        c
          ..nome = nome
          ..cognome = cognome;
      }
      // quello scritto qui è il dato di oggi: sostituisce quello di prima (i km cambiano)
      void metti(TextEditingController t, void Function(String) f) {
        if (t.text.trim().isNotEmpty) f(t.text.trim());
      }

      metti(_telefono, (v) => c!.telefono = v);
      metti(_email, (v) => c!.email = v);
      metti(_indirizzo, (v) => c!.indirizzo = v);
      metti(_citta, (v) => c!.citta = v);
      // la vettura: quella scelta si aggiorna (i km cambiano), una nuova si aggiunge all'archivio del cliente
      c.campi = salvaMezzo(c.campi, _cliente != null && c.id == _cliente!.id ? _scelto : null, _campi);
      final id = await archivio.salvaCliente(c);
      final salvato = archivio.cliente(id) ?? c;
      final lavori = _lavori.text.split('\n').map((r) => r.trim()).where((r) => r.isNotEmpty).toList();
      final dati = [for (final x in _campi) if (x.valore.trim().isNotEmpty) Campo(x.nome, x.valore.trim())];
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
          builder: (_) => SchermataAccettazioneFatta(
              cliente: salvato, dati: dati, problema: _problema.text.trim(), lavori: lavori, data: DateTime.now())));
    } catch (e) {
      if (mounted) avviso(context, fraseErrore('Non sono riuscito a salvare l\'accettazione.', e));
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          TestataSemplice(titolo: 'Accettazione', indietro: () => Navigator.maybePop(context)),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(14, 14, 14, spazioFondo(context)),
              children: [
                CardTk(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const TitoloCard('Cliente', icona: Icons.person_rounded),
                    // il nome cerca fra i clienti che ci sono già: toccandone uno si riempie tutto
                    RawAutocomplete<Cliente>(
                      textEditingController: _nome,
                      focusNode: _fuoco,
                      displayStringForOption: (c) => c.nome,
                      optionsBuilder: (v) => _cerca(v.text),
                      onSelected: (c) => setState(() => _riempi(c)),
                      fieldViewBuilder: (context, controller, focus, _) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextField(
                          controller: controller,
                          focusNode: focus,
                          autofocus: widget.cliente == null,
                          textCapitalization: TextCapitalization.words,
                          onChanged: (_) => _errore == null ? null : setState(() => _errore = null),
                          decoration: InputDecoration(
                              labelText: 'Nome',
                              helperText: widget.cliente == null ? 'Se è già un tuo cliente, sceglilo dall\'elenco' : null,
                              errorText: _errore),
                        ),
                      ),
                      optionsViewBuilder: (context, scelto, opzioni) => Align(
                        alignment: Alignment.topLeft,
                        child: Material(
                          elevation: 6,
                          borderRadius: BorderRadius.circular(14),
                          child: ConstrainedBox(
                            constraints:
                                BoxConstraints(maxHeight: 280, maxWidth: MediaQuery.of(context).size.width - 60),
                            child: ListView(padding: EdgeInsets.zero, shrinkWrap: true, children: [
                              for (final c in opzioni)
                                ListTile(
                                  leading: const Icon(Icons.person_rounded, color: accento),
                                  title: Text(c.nominativo, style: const TextStyle(fontWeight: FontWeight.w700)),
                                  subtitle: c.telefono.isEmpty ? null : Text(c.telefono),
                                  onTap: () => scelto(c),
                                ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                    campo('Cognome / Ragione sociale', _cognome, maiuscole: true),
                    campo('Telefono', _telefono, tastiera: TextInputType.phone),
                    campo('Email', _email, tastiera: TextInputType.emailAddress),
                    campo('Via e numero civico', _indirizzo, maiuscole: true),
                    campo('Città', _citta, maiuscole: true, sotto: 0),
                  ]),
                ),
                const SizedBox(height: 12),
                CardTk(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    TitoloCard(titoloDatiCliente, icona: iconaSettore(settoreScelto?.icona ?? '')),
                    if (_mezzi.isNotEmpty) ...[
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (var i = 0; i < _mezzi.length; i++)
                          // tocco lungo: si toglie dall'archivio del cliente (venduta, rottamata…)
                          GestureDetector(
                            onLongPress: () => _togli(i),
                            child: ChoiceChip(
                              label: Text(nomeMezzo(_mezzi[i])),
                              selected: _scelto == i,
                              onSelected: (_) => _scegli(i),
                            ),
                          ),
                        ChoiceChip(
                          avatar: _scelto == null ? null : const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Aggiungi'),
                          selected: _scelto == null,
                          onSelected: (_) => _scegli(null),
                        ),
                      ]),
                      const SizedBox(height: 6),
                      const Text('Tocca per scegliere; tieni premuto per toglierla dall\'elenco.',
                          style: TextStyle(color: grigio500, fontSize: 12)),
                      const SizedBox(height: 8),
                    ],
                    EditorCampi(_campi, key: ValueKey(_versione)),
                  ]),
                ),
                const SizedBox(height: 12),
                CardTk(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const TitoloCard('Problema riferito dal cliente', icona: Icons.record_voice_over_rounded),
                    TextField(
                      controller: _problema,
                      minLines: 2,
                      maxLines: 8,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'Cosa ha notato il cliente, es. rumore quando frena'),
                    ),
                  ]),
                ),
                const SizedBox(height: 12),
                CardTk(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const TitoloCard('Lavori da fare', icona: Icons.build_rounded),
                    TextField(
                      controller: _lavori,
                      minLines: 3,
                      maxLines: 8,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'Uno per riga, es. Tagliando, Controllo freni'),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                        'Sul foglio stampato ci sono le righe vuote per scrivere a penna ricambi, lavori fatti e prezzi.',
                        style: TextStyle(color: grigio500, fontSize: 12.5, height: 1.35)),
                  ]),
                ),
                const SizedBox(height: 16),
                BottoneTk(
                    testo: 'Salva l\'accettazione', icona: Icons.check_rounded, onTap: _salvando ? null : _salva),
                const SizedBox(height: 8),
                const Text(
                  'Il cliente si aggiorna con i dati di oggi; il PDF da far firmare ha l\'intestazione della tua attività '
                  'e va nella cartella del cliente in tk-note.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: grigio500, fontSize: 12.5),
                ),
              ],
            ),
          ),
        ]),
      );
}

/// Accettazione salvata: il PDF da stampare o mandare, e da solo nella cartella del cliente in tk-note.
class SchermataAccettazioneFatta extends StatefulWidget {
  const SchermataAccettazioneFatta(
      {super.key,
      required this.cliente,
      required this.dati,
      this.problema = '',
      required this.lavori,
      required this.data});

  final Cliente cliente;
  final List<Campo> dati;
  final String problema;
  final List<String> lavori;
  final DateTime data;

  @override
  State<SchermataAccettazioneFatta> createState() => _SchermataAccettazioneFattaState();
}

class _SchermataAccettazioneFattaState extends State<SchermataAccettazioneFatta> {
  String? _percorso;
  String _tkNote = '';
  bool _occupato = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final p = await _pdf();
      if (p == null || !mounted) return;
      // da sola nella cartella del cliente in tk-note (stesso telefono o altro dispositivo con Google Drive)
      final esito = await mandaAccettazioneATkNote(context, p, widget.cliente);
      if (mounted) setState(() => _tkNote = esito);
    });
  }

  Future<String?> _pdf() async {
    if (_percorso != null && File(_percorso!).existsSync()) return _percorso;
    setState(() => _occupato = true);
    try {
      final byte = await creaPdfAccettazione(widget.cliente, widget.dati, widget.lavori, impostazioni.intestazione,
          data: widget.data,
          problema: widget.problema,
          titoloDati: titoloDatiCliente,
          fontNormale: await rootBundle.load('assets/font/Roboto-Regular.ttf'),
          fontGrassetto: await rootBundle.load('assets/font/Roboto-Bold.ttf'));
      final cartella = Directory('${(await getTemporaryDirectory()).path}/accettazioni')..createSync(recursive: true);
      final f = File('${cartella.path}/${nomeFileAccettazione(widget.cliente, widget.data)}');
      await f.writeAsBytes(byte, flush: true);
      _percorso = f.path;
      return f.path;
    } catch (e) {
      if (mounted) avviso(context, fraseErrore('PDF non creato.', e));
      return null;
    } finally {
      if (mounted) setState(() => _occupato = false);
    }
  }

  Future<void> _apri() async {
    final p = await _pdf();
    if (p == null) return;
    try {
      if (Platform.isAndroid) {
        await apriFileLocale(p);
      } else {
        await OpenFilex.open(p, type: 'application/pdf');
      }
    } catch (e) {
      if (mounted) avviso(context, fraseErrore('Non riesco ad aprire il PDF.', e));
    }
  }

  Future<void> _condividi() async {
    final p = await _pdf();
    if (p == null || !mounted) return;
    try {
      if (Platform.isAndroid) {
        await condividiFile(p, oggetto: 'Accettazione', titolo: 'Condividi l\'accettazione');
      } else {
        await SharePlus.instance
            .share(ShareParams(files: [XFile(p, mimeType: 'application/pdf')], subject: 'Accettazione'));
      }
    } catch (e) {
      if (mounted) avviso(context, fraseErrore('Condivisione non riuscita.', e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.cliente;
    return Scaffold(
      body: Column(children: [
        TestataSemplice(titolo: 'Accettazione salvata', indietro: () => Navigator.maybePop(context)),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(14, 14, 14, spazioFondo(context)),
            children: [
              CardTk(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TitoloCard(c.nominativo.isEmpty ? 'Cliente' : c.nominativo, icona: Icons.check_circle_rounded, colore: verde),
                  for (final d in widget.dati) InfoRiga(d.nome, d.valore),
                  if (widget.problema.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    const Text('Problema riferito dal cliente',
                        style: TextStyle(color: grigio500, fontSize: 12, fontWeight: FontWeight.w800)),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(widget.problema,
                          style: const TextStyle(color: navy, fontSize: 14, fontWeight: FontWeight.w600)),
                    ),
                  ],
                  if (widget.lavori.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    const Text('Lavori da fare',
                        style: TextStyle(color: grigio500, fontSize: 12, fontWeight: FontWeight.w800)),
                    for (final l in widget.lavori)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('• $l', style: const TextStyle(color: navy, fontSize: 14, fontWeight: FontWeight.w600)),
                      ),
                  ],
                  if (_tkNote.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(children: [
                      const Icon(Icons.folder_shared_rounded, color: accento, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(_tkNote,
                              style: const TextStyle(color: grigio500, fontSize: 12.5, fontWeight: FontWeight.w600))),
                    ]),
                  ],
                ]),
              ),
              const SizedBox(height: 16),
              BottoneTk(testo: 'Apri e stampa il PDF', icona: Icons.print_rounded, onTap: _occupato ? null : _apri),
              const SizedBox(height: 10),
              BottoneTk(
                  testo: 'Condividi il PDF', icona: Icons.share_rounded, chiaro: true, onTap: _occupato ? null : _condividi),
              const SizedBox(height: 10),
              BottoneTk(
                  testo: 'Scheda del cliente',
                  icona: Icons.person_rounded,
                  chiaro: true,
                  onTap: () => Navigator.pushReplacement(
                      context, MaterialPageRoute<void>(builder: (_) => SchermataCliente(c.id)))),
            ],
          ),
        ),
      ]),
    );
  }
}
