package it.pietrodefilippis.tkclienti

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * tk-clienti e tk-note lavorano in coppia quando sono installate tutte e due: da qui il PDF del preventivo,
 * il conto da incassare e i dati del cliente vanno nella cartella del cliente in tk-note; da tk-note arriva
 * la richiesta di fare un preventivo a un cliente. Se l'altra app non c'è, si consiglia di installarla.
 * Gemello di TkCoppia.kt di tk-note: stessi nomi delle azioni e dei campi.
 */
object TkCoppia {
    const val QUI = "it.pietrodefilippis.tkclienti.DA_TKNOTE"
    const val LA = "it.pietrodefilippis.tknote.DA_TKCLIENTI"
    const val TKNOTE = "it.pietrodefilippis.tknote"

    private var canale: MethodChannel? = null

    /** Arrivati prima che l'app fosse pronta: in fila, mai uno al posto dell'altro. */
    private val coda = mutableListOf<Map<String, Any?>>()
    private var pronto = false

    fun registra(engine: FlutterEngine, a: Activity) {
        pronto = false
        leggi(a.intent)?.let { coda.add(it) }
        canale = MethodChannel(engine.dartExecutor.binaryMessenger, "tk-clienti/coppia").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "installata" -> result.success(installata(a, call.argument<String>("pacchetto") ?: TKNOTE))
                    "iniziale" -> { result.success(coda.toList()); coda.clear(); pronto = true }
                    "manda" -> result.success(manda(a, call.argument<Map<String, Any?>>("dati") ?: emptyMap()))
                    "store" -> { store(a, call.argument<String>("pacchetto") ?: TKNOTE); result.success(true) }
                    "dispositivo" -> result.success(nomeDispositivo())
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** Arrivato mentre l'app era già aperta. */
    fun nuovo(i: Intent) {
        val m = leggi(i) ?: return
        val c = canale
        if (c != null && pronto) c.invokeMethod("arrivato", m) else coda.add(m)
    }

    fun installata(a: Activity, pacchetto: String) =
        try { a.packageManager.getPackageInfo(pacchetto, 0); true } catch (_: Exception) { false }

    private fun leggi(i: Intent?): Map<String, Any?>? {
        if (i == null || i.action != QUI) return null
        i.action = null // letto una volta sola, anche se l'attività si ricrea
        // tutti i campi di testo arrivati: un elenco fisso perde quelli nuovi
        val m = mutableMapOf<String, Any?>()
        i.extras?.keySet()?.forEach { k -> i.getStringExtra(k)?.let { m[k] = it } }
        return m
    }

    /** Manda a tk-note: «percorso» (il PDF) diventa un file condiviso solo con tk-note. */
    private fun manda(a: Activity, dati: Map<String, Any?>): Boolean {
        val i = Intent(LA).setPackage(TKNOTE).addFlags(
            Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        for ((k, v) in dati) if (v != null && k != "percorso") i.putExtra(k, v.toString())
        (dati["percorso"] as? String)?.let { percorso ->
            // un file fuori dalle cartelle condivise (file_paths.xml) non si può dare a tk-note
            val uri = try {
                FileProvider.getUriForFile(a, "${a.packageName}.fileprovider", File(percorso))
            } catch (_: IllegalArgumentException) {
                return false
            }
            i.putExtra(Intent.EXTRA_STREAM, uri)
            i.clipData = ClipData.newRawUri("preventivo", uri)
            i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            a.grantUriPermission(TKNOTE, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return try { a.startActivity(i); true } catch (_: ActivityNotFoundException) { false }
    }

    fun store(a: Activity, pacchetto: String) {
        try {
            a.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$pacchetto"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: ActivityNotFoundException) {
            a.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$pacchetto"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    /** «Samsung SM-A536B»: il nome con cui gli altri dispositivi vedono questo telefono. */
    private fun nomeDispositivo(): String {
        val marca = android.os.Build.MANUFACTURER.orEmpty().replaceFirstChar { it.uppercase() }
        val modello = android.os.Build.MODEL.orEmpty()
        return if (modello.lowercase().startsWith(marca.lowercase())) modello else "$marca $modello".trim()
    }
}
