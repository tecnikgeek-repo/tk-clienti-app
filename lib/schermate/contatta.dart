// Il numero di telefono di un cliente: toccandolo si sceglie se chiamare, scrivere su WhatsApp o mandare un SMS.
// FILE IDENTICO in tk-clienti-app e tk-note-app (stessa funzione nei programmi per computer).
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../tema.dart';

/// Solo cifre col prefisso, per WhatsApp: «333 1234567» → «393331234567», «+41 79…» resta svizzero.
String numeroWhatsapp(String tel) {
  final t = tel.trim();
  final d = t.replaceAll(RegExp(r'\D'), '');
  if (d.isEmpty) return '';
  if (t.startsWith('+')) return d;
  if (d.startsWith('00')) return d.substring(2);
  if (d.startsWith('39') && d.length >= 11) return d;
  if (d.startsWith('3') || d.startsWith('0')) return '39$d';
  return d;
}

/// Il numero per chiamare e per gli SMS: cifre e «+».
String numeroChiamata(String tel) => tel.replaceAll(RegExp(r'[^\d+]'), '');

/// Foglio dal basso: Chiama, WhatsApp, SMS.
Future<void> contatta(BuildContext context, String telefono) async {
  final scelta = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (d) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(telefono, style: const TextStyle(color: navy, fontSize: 16, fontWeight: FontWeight.w800)),
        ),
        for (final (k, icona, testo, colore) in const [
          ('tel', Icons.call_rounded, 'Chiama', accento),
          ('wa', Icons.chat_rounded, 'Scrivi su WhatsApp', Color(0xFF128C4A)),
          ('sms', Icons.sms_rounded, 'Manda un SMS', navy),
        ])
          ListTile(
            leading: Icon(icona, color: colore),
            title: Text(testo, style: const TextStyle(color: navy, fontWeight: FontWeight.w700)),
            onTap: () => Navigator.pop(d, k),
          ),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (scelta == null) return;
  final n = numeroChiamata(telefono);
  final uri = switch (scelta) {
    'tel' => Uri.parse('tel:$n'),
    'sms' => Uri.parse('sms:$n'),
    _ => Uri.parse('https://wa.me/${numeroWhatsapp(telefono)}'),
  };
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!ok && context.mounted) {
    avviso(context, scelta == 'wa'
        ? 'Non sono riuscito ad aprire WhatsApp: controlla che sia installato.'
        : 'Non sono riuscito ad aprire il telefono.');
  }
}
