package nl.eventfriend.eventfriend

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FragmentActivity: nodig voor het venster met vinger of gezicht.
class MainActivity : FlutterFragmentActivity() {
    private var channel: MethodChannel? = null
    private var shares: MethodChannel? = null
    private var quick: MethodChannel? = null

    /** Snelle keuze die de app nog moet uitvoeren; hooguit één keer. */
    private var quickAction: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Teruggehaald uit "recente apps" of na opruimen door Android: dezelfde
        // start komt dan opnieuw binnen, maar is al uitgevoerd.
        val again = savedInstanceState != null ||
            intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (!again) quickAction = quickOf(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onStart() {
        super.onStart()
        try {
            QuickNote.update(this)
        } catch (e: Exception) {
            Log.w("QuickNote", "Snelkoppelingen bijwerken mislukt", e)
        }
    }

    private fun quickOf(i: Intent?): String? =
        i?.getStringExtra(QuickNote.EXTRA)?.takeIf { it in QuickNote.ACTIONS }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "eventfriend/window")
        channel!!.setMethodCallHandler { call, result ->
                if (call.method == "link") {
                    // Link waarmee de app is gestart; hooguit één keer doorgeven.
                    result.success(jobLink(intent))
                    intent?.data = null
                } else if (call.method == "secure") {
                    // Privénotities niet tonen in "recente apps".
                    if (call.arguments == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        // Gedeelde inhoud; alleen NoteFriend vraagt hierom.
        shares = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "notefriend/share")
        shares!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "pending" -> result.success(ShareInbox.pending(this))
                "image" -> result.success(ShareInbox.image(this, call.argument("id"), call.argument<Int>("index") ?: 0))
                "done" -> {
                    ShareInbox.done(this, call.argument("id"))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "eventfriend/biometric")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "remember" -> result.success(BiometricGuard.remember())
                    "changed" -> result.success(BiometricGuard.changed())
                    else -> result.notImplemented()
                }
            }
        quick = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "eventfriend/quick")
        quick!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "take" -> {
                    result.success(quickAction)
                    quickAction = null
                }
                "info" -> result.success(
                    mapOf("here" to QuickNote.wanted(this), "addTile" to (Build.VERSION.SDK_INT >= 33))
                )
                "addTile" -> QuickNote.addTile(this) { result.success(it) }
                else -> result.notImplemented()
            }
        }
    }

    /** eventfriend://klus/<sleutel>, of null voor elke andere start. */
    private fun jobLink(i: Intent?): String? =
        i?.data?.takeIf { it.scheme == "eventfriend" && it.host == "klus" }?.lastPathSegment

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        jobLink(intent)?.let { channel?.invokeMethod("link", it) }
        quickOf(intent)?.let {
            quickAction = it
            quick?.invokeMethod("quick", null)
        }
        if (intent.getBooleanExtra(ShareInbox.EXTRA, false)) shares?.invokeMethod("shared", null)
    }
}
