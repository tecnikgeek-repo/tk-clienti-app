// Oggetti condivisi dell'app, creati in main.dart all'avvio.
import 'dati/archivio.dart';
import 'dati/impostazioni.dart';
import 'dati/sincro_drive.dart';
import 'dati/sincronia.dart';

late Archivio archivio;
late Impostazioni impostazioni;
late Sincronia sincronia;

/// Sincronizzazione con Google Drive (attiva solo se collegata).
final regista = Regista(null);
