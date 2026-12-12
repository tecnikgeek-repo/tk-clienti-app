// Gli altri dati del cliente, oltre a quelli fissi: per un'officina Vettura, Targa, Km; per altri settori quello che
// serve, e se ne aggiungono altri a mano. Righe «Nome: valore» nel campo `campi` del cliente: viaggiano con la
// sincronizzazione e con la rubrica della coppia (uguali alla cartella del cliente in tk-note).
// Qui anche i settori: si sceglie al primo avvio e dice quali dati chiedere (gli stessi id di tk-note).

/// Un dato del cliente: «Targa» → «AB123CD».
class Campo {
  Campo(this.nome, [this.valore = '']);

  String nome, valore;
}

/// «Targa: AB123CD\nKm: 125.000» → [Campo('Targa','AB123CD'), Campo('Km','125.000')].
List<Campo> leggiCampi(String testo) => [
      for (final r in testo.split('\n'))
        if (r.trim().isNotEmpty)
          r.contains(':')
              ? Campo(r.substring(0, r.indexOf(':')).trim(), r.substring(r.indexOf(':') + 1).trim())
              : Campo(r.trim()),
    ];

String _pulito(String s) => s.replaceAll('\n', ' ').trim();

String _chiave(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

/// I campi in testo; i nomi vuoti si tolgono, i valori vuoti restano (il nome dice cosa chiedere).
String scriviCampi(List<Campo> campi) => [
      for (final c in campi)
        if (_pulito(c.nome).isNotEmpty) '${_pulito(c.nome).replaceAll(':', ' ')}: ${_pulito(c.valore)}',
    ].join('\n');

/// I dati arrivati dall'altra app riempiono solo quello che qui manca o è vuoto.
String completaCampi(String miei, String arrivati) {
  final l = leggiCampi(miei);
  for (final a in leggiCampi(arrivati)) {
    final c = l.where((x) => _chiave(x.nome) == _chiave(a.nome)).firstOrNull;
    if (c == null) {
      l.add(Campo(a.nome, a.valore));
    } else if (c.valore.trim().isEmpty) {
      c.valore = a.valore;
    }
  }
  return scriviCampi(l);
}

/// I valori nuovi (dall'accettazione: i km cambiano) sostituiscono quelli di prima; i vuoti non cancellano.
String aggiornaCampi(String miei, List<Campo> nuovi) {
  final l = leggiCampi(miei);
  for (final n in nuovi) {
    if (n.valore.trim().isEmpty) continue;
    final c = l.where((x) => _chiave(x.nome) == _chiave(n.nome)).firstOrNull;
    if (c == null) {
      l.add(Campo(n.nome, n.valore.trim()));
    } else {
      c.valore = n.valore.trim();
    }
  }
  return scriviCampi(l);
}

/// I dati compilati (quelli vuoti non si mostrano).
List<Campo> campiCompilati(String testo) => [for (final c in leggiCampi(testo)) if (c.valore.trim().isNotEmpty) c];

// ───────────────────────── settori ─────────────────────────

/// Di cosa si occupa chi usa l'app: dice quali dati chiedere per ogni cliente.
class Settore {
  const Settore(this.id, this.nome, this.campi, {this.icona = 'lavoro', this.titoloDati = 'Altri dati'});

  final String id, nome, icona;

  /// I dati del cliente da chiedere (Targa, Modello, Km per l'officina).
  final List<String> campi;

  /// Il titolo del riquadro dei dati («Vettura» per l'officina).
  final String titoloDati;
}

/// Gli stessi settori di tk-note (stessi id), con i dati che servono per ogni cliente.
const settori = [
  Settore('auto', 'Officina e autoricambi', ['Targa', 'Modello', 'Km'], icona: 'auto', titoloDati: 'Vettura'),
  Settore('moto', 'Moto e scooter', ['Targa', 'Modello', 'Km'], icona: 'moto', titoloDati: 'Moto'),
  Settore('gomme', 'Gommista', ['Targa', 'Modello', 'Km', 'Misura gomme'], icona: 'auto', titoloDati: 'Vettura'),
  Settore('carrozzeria', 'Carrozzeria', ['Targa', 'Modello', 'Colore'], icona: 'auto', titoloDati: 'Vettura'),
  Settore('mezzi', 'Mezzi pesanti e agricoli', ['Targa o matricola', 'Modello', 'Ore motore'],
      icona: 'camion', titoloDati: 'Mezzo'),
  Settore('nautica', 'Nautica', ['Nome barca', 'Motore', 'Ore motore'], icona: 'barca', titoloDati: 'Barca'),
  Settore('bici', 'Biciclette', ['Modello', 'Telaio'], icona: 'bici', titoloDati: 'Bici'),
  Settore('magazzino', 'Magazzino e vendita ricambi', ['Settore di attività'], icona: 'magazzino'),
  Settore('edilizia', 'Edilizia', ['Cantiere'], icona: 'edilizia'),
  Settore('idraulica', 'Idraulica', ['Impianto'], icona: 'idraulica'),
  Settore('elettrico', 'Impianti elettrici', ['Impianto'], icona: 'elettrico'),
  Settore('caldaie', 'Caldaie e climatizzatori', ['Marca e modello', 'Matricola'], icona: 'clima', titoloDati: 'Impianto'),
  Settore('imbianchino', 'Imbianchino e cartongesso', ['Locali'], icona: 'pittura'),
  Settore('falegname', 'Falegnameria e serramenti', ['Misure'], icona: 'falegname'),
  Settore('giardino', 'Giardinaggio', ['Superficie'], icona: 'verde'),
  Settore('pulizie', 'Pulizie', ['Locali'], icona: 'pulizie'),
  Settore('traslochi', 'Traslochi e trasporti', ['Mezzo'], icona: 'camion'),
  Settore('informatica', 'Informatica', ['Dispositivo', 'Numero di serie'], icona: 'pc', titoloDati: 'Dispositivo'),
  Settore('telefoni', 'Telefoni ed elettronica', ['Dispositivo', 'IMEI o seriale'], icona: 'telefono',
      titoloDati: 'Dispositivo'),
  Settore('elettrodomestici', 'Elettrodomestici', ['Apparecchio', 'Marca e modello', 'Matricola'],
      icona: 'elettrodomestico', titoloDati: 'Apparecchio'),
  Settore('alimentari', 'Alimentari e forniture', ['Giorno di consegna'], icona: 'spesa'),
  Settore('ristorazione', 'Ristorazione e catering', ['Evento'], icona: 'cibo'),
  Settore('estetica', 'Parrucchiere ed estetica', ['Trattamento'], icona: 'estetica'),
  Settore('animali', 'Animali (toelettatura, veterinario)', ['Nome', 'Razza', 'Peso'], icona: 'animali',
      titoloDati: 'Animale'),
  Settore('noleggio', 'Noleggio', ['Oggetto'], icona: 'noleggio'),
  Settore('generico', 'Altro (nessun dato in più)', []),
];

/// Il settore scelto; null = non ancora scelto.
Settore? settoreDa(String id) => id.isEmpty ? null : settori.where((s) => s.id == id).firstOrNull ?? settori.last;

/// I dati di un cliente da mostrare nel modulo: i suoi, più quelli del settore che non ha ancora.
List<Campo> campiDaMostrare(String campi, Settore? s) {
  final l = leggiCampi(campi);
  for (final n in s?.campi ?? const <String>[]) {
    if (!l.any((c) => _chiave(c.nome) == _chiave(n))) l.add(Campo(n));
  }
  return l;
}

// ── Le vetture del cliente (in generale gli oggetti su cui si lavora: vettura, caldaia, telefono…) ──
// Un cliente può averne più d'una: nel campo `campi` del cliente ogni vettura è un gruppo di righe «Nome: valore»,
// separato dagli altri da una riga vuota. Restano nascoste: si scelgono (o si aggiungono) nell'accettazione.
// Una vettura si riconosce dal primo valore scritto (la targa): stessa targa = stessa vettura, anche fra le due app.

/// «Targa: AB123CD\nKm: 1\n\nTarga: CD456EF» → due vetture. Quelle senza nessun valore si tolgono.
List<List<Campo>> leggiMezzi(String testo) => [
      for (final blocco in testo.replaceAll('\r', '').split(RegExp(r'\n\s*\n')))
        if (leggiCampi(blocco).any((c) => c.valore.trim().isNotEmpty)) leggiCampi(blocco),
    ];

String scriviMezzi(List<List<Campo>> mezzi) => [
      for (final m in mezzi)
        if (m.any((c) => c.valore.trim().isNotEmpty)) scriviCampi(m),
    ].join('\n\n');

/// Il segno di riconoscimento della vettura: il primo valore scritto, senza spazi, punti e trattini («AB 123 CD» =
/// «ab123cd»).
String chiaveMezzo(List<Campo> m) =>
    (m.where((c) => c.valore.trim().isNotEmpty).firstOrNull?.valore ?? '').toLowerCase().replaceAll(RegExp(r'[\s.\-]'), '');

/// «AB123CD · Fiat Panda»: i primi due valori scritti.
String nomeMezzo(List<Campo> m) => m.where((c) => c.valore.trim().isNotEmpty).take(2).map((c) => c.valore.trim()).join(' · ');

/// Le vetture arrivate dall'altra app: quelle nuove si aggiungono; per quelle che ci sono già (stessa targa)
/// [vinceArrivato] = i valori arrivati sostituiscono (sono più recenti), altrimenti riempiono solo i vuoti.
String unisciMezzi(String miei, String arrivati, {required bool vinceArrivato}) {
  final l = leggiMezzi(miei);
  for (final a in leggiMezzi(arrivati)) {
    final i = l.indexWhere((m) => chiaveMezzo(m) == chiaveMezzo(a));
    if (i < 0) {
      l.add(a);
    } else {
      l[i] = leggiCampi(vinceArrivato ? aggiornaCampi(scriviCampi(l[i]), a) : completaCampi(scriviCampi(l[i]), scriviCampi(a)));
    }
  }
  return scriviMezzi(l);
}

/// L'accettazione salva la vettura: [indice] = quella scelta (i valori nuovi sostituiscono: i km cambiano), null =
/// nuova (se la targa c'è già, si aggiorna quella).
String salvaMezzo(String testo, int? indice, List<Campo> nuovo) {
  final l = leggiMezzi(testo);
  var i = indice != null && indice >= 0 && indice < l.length ? indice : -1;
  if (i < 0 && chiaveMezzo(nuovo).isNotEmpty) i = l.indexWhere((m) => chiaveMezzo(m) == chiaveMezzo(nuovo));
  if (i < 0) {
    l.add([for (final c in nuovo) Campo(c.nome, c.valore.trim())]);
  } else {
    l[i] = leggiCampi(aggiornaCampi(scriviCampi(l[i]), nuovo));
  }
  return scriviMezzi(l);
}
