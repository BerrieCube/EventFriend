package nl.eventfriend.eventfriend

import android.content.Context
import org.json.JSONObject
import java.io.File

/**
 * Inhoud die vanuit een andere app is gedeeld (zie ShareActivity, alleen in
 * NoteFriend). Staat op schijf tot de gebruiker hem bewaart of weggooit, dus
 * ook als de app tussendoor wordt afgesloten.
 */
object ShareInbox {
    const val EXTRA = "notefriend.shared"
    const val META = "meta.json"
    private val validId = Regex("[0-9a-f-]{36}")

    fun root(context: Context) = File(context.noBackupFilesDir, "shared")

    private fun dir(context: Context, id: String?): File? =
        id?.takeIf { validId.matches(it) }?.let { File(root(context), it) }

    /** Oudste eerst. Mappen zonder meta.json zijn nog niet compleet. */
    fun pending(context: Context): List<Map<String, Any?>> {
        val now = System.currentTimeMillis()
        return (root(context).listFiles() ?: emptyArray())
            .filter {
                val ready = File(it, META).exists()
                // Halverwege afgebroken: na een uur opruimen.
                if (!ready && now - it.lastModified() > 3_600_000) it.deleteRecursively()
                ready
            }
            .sortedBy { File(it, META).lastModified() }
            .mapNotNull { d ->
                try {
                    val m = JSONObject(File(d, META).readText())
                    mapOf(
                        "id" to d.name,
                        "title" to m.optString("title"),
                        "text" to m.optString("text"),
                        "images" to m.optInt("images"),
                        "failed" to m.optInt("failed"),
                    )
                } catch (e: Exception) {
                    d.deleteRecursively()
                    null
                }
            }
    }

    fun image(context: Context, id: String?, index: Int): ByteArray? =
        dir(context, id)?.let { File(it, "$index.jpg") }?.takeIf { it.exists() }?.readBytes()

    fun done(context: Context, id: String?) {
        dir(context, id)?.deleteRecursively()
    }
}
