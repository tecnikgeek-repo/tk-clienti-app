// Prova vera della coppia su un telefono Android (emulatore su GitHub, workflow prova-coppia.yml):
// tk-clienti manda a tk-note un conto (tk-note si apre), poi con tk-note già aperta il PDF di un preventivo e quello
// di un'accettazione, come i pulsanti veri. Il cliente porta anche gli altri dati (vettura) e agg, come dalla 3.6.11.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tkclienti/dati/coppia.dart';

const _cliente = '{"uid":"c-prova-1","nome":"Mario Rossi","telefono":"333 1234567","email":"mario@esempio.it",'
    '"indirizzo":"Via Roma 1","campi":"Targa: EB210FR\\nModello: Opel Meriva\\nKm: 236000","agg":"1765540000000"}';

Future<String> _manda(Map<String, String> dati) async {
  try {
    return '${await Coppia.mandaATkNote(dati)}';
  } catch (e) {
    return 'eccezione $e';
  }
}

File _pdf(String cartella, String nome) {
  final d = Directory(cartella)..createSync(recursive: true);
  return File('${d.path}/$nome')..writeAsStringSync('%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n');
}

/// tk-clienti davanti (come a schermo diviso), con tk-note aperta dietro: il workflow la riporta davanti quando legge
/// «PROVA davanti» nel registro.
Future<void> _davanti(WidgetTester t) async {
  // ignore: avoid_print
  print('PROVA davanti');
  for (var i = 0; i < 60 && WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  await Future<void>.delayed(const Duration(seconds: 2));
  // ignore: avoid_print
  print('PROVA stato=${WidgetsBinding.instance.lifecycleState}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tk-note installata', (t) async {
    final si = await Coppia.tkNoteInstallata();
    // ignore: avoid_print
    print('PROVA installata=$si');
    expect(si, isTrue);
  });

  testWidgets('PDF del preventivo a tk-note chiusa (si apre)', (t) async {
    final tmp = (await getTemporaryDirectory()).path;
    final f = _pdf('$tmp/preventivi', 'Preventivo_PROVA-000_Rossi.pdf');
    final esito = await _manda(
        {'cosa': 'documento', 'cliente': _cliente, 'percorso': f.path, 'nome': 'Preventivo_PROVA-000_Rossi.pdf'});
    // ignore: avoid_print
    print('PROVA pdf-freddo=$esito');
    await Future<void>.delayed(const Duration(seconds: 12));
    expect(esito, 'true');
  });

  testWidgets('conto a tk-note', (t) async {
    await _davanti(t);
    final esito = await _manda({'cosa': 'conto', 'cliente': _cliente, 'titolo': 'Preventivo PROVA-001', 'importo': '6100'});
    // ignore: avoid_print
    print('PROVA conto=$esito');
    await Future<void>.delayed(const Duration(seconds: 8));
    expect(esito, 'true');
  });

  testWidgets('PDF del preventivo a tk-note già aperta', (t) async {
    await _davanti(t);
    final tmp = (await getTemporaryDirectory()).path;
    final f = _pdf('$tmp/preventivi', 'Preventivo_PROVA-001_Rossi.pdf');
    final esito = await _manda(
        {'cosa': 'documento', 'cliente': _cliente, 'percorso': f.path, 'nome': 'Preventivo_PROVA-001_Rossi.pdf'});
    // ignore: avoid_print
    print('PROVA pdf=$esito percorso=${f.path}');
    await Future<void>.delayed(const Duration(seconds: 8));
    expect(esito, 'true');
  });

  testWidgets('PDF dell\'accettazione a tk-note già aperta', (t) async {
    await _davanti(t);
    final tmp = (await getTemporaryDirectory()).path;
    final f = _pdf('$tmp/accettazioni', 'Accettazione_2026-12-12_Rossi.pdf');
    final esito = await _manda(
        {'cosa': 'documento', 'cliente': _cliente, 'percorso': f.path, 'nome': 'Accettazione_2026-12-12_Rossi.pdf'});
    // ignore: avoid_print
    print('PROVA accettazione=$esito percorso=${f.path}');
    await Future<void>.delayed(const Duration(seconds: 8));
    expect(esito, 'true');
  });
}
