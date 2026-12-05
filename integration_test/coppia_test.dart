// Prova vera della coppia su un telefono Android (emulatore su GitHub, workflow prova-coppia.yml):
// tk-clienti manda a tk-note il PDF di un preventivo e un conto, come i pulsanti del preventivo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tkclienti/dati/coppia.dart';

const _cliente = '{"nome":"Mario Rossi","telefono":"333 1234567","email":"mario@esempio.it","indirizzo":"Via Roma 1"}';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tk-note installata', (t) async {
    final si = await Coppia.tkNoteInstallata();
    // ignore: avoid_print
    print('PROVA installata=$si');
    expect(si, isTrue);
  });

  testWidgets('PDF del preventivo a tk-note', (t) async {
    final cartella = Directory('${(await getTemporaryDirectory()).path}/preventivi')..createSync(recursive: true);
    final f = File('${cartella.path}/Preventivo_PROVA-001_Rossi.pdf')
      ..writeAsStringSync('%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n');
    var esito = 'nessuno';
    try {
      final ok = await Coppia.mandaATkNote({
        'cosa': 'documento',
        'cliente': _cliente,
        'percorso': f.path,
        'nome': 'Preventivo_PROVA-001_Rossi.pdf',
      });
      esito = '$ok';
    } catch (e) {
      esito = 'eccezione $e';
    }
    // ignore: avoid_print
    print('PROVA pdf=$esito percorso=${f.path}');
    // il conto parte mentre tk-note si sta ancora avviando: prima si perdeva
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(esito, 'true');
  });

  testWidgets('conto a tk-note', (t) async {
    var esito = 'nessuno';
    try {
      esito = '${await Coppia.mandaATkNote({'cosa': 'conto', 'cliente': _cliente, 'titolo': 'Preventivo PROVA-001', 'importo': '12345'})}';
    } catch (e) {
      esito = 'eccezione $e';
    }
    // ignore: avoid_print
    print('PROVA conto=$esito');
    await Future<void>.delayed(const Duration(seconds: 8));
    expect(esito, 'true');
  });
}
