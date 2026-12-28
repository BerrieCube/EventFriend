package nl.eventfriend.eventfriend

import android.content.Intent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var shares: MethodChannel? = null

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
    }

    /** eventfriend://klus/<sleutel>, of null voor elke andere start. */
    private fun jobLink(i: Intent?): String? =
        i?.data?.takeIf { it.scheme == "eventfriend" && it.host == "klus" }?.lastPathSegment

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        jobLink(intent)?.let { channel?.invokeMethod("link", it) }
        if (intent.getBooleanExtra(ShareInbox.EXTRA, false)) shares?.invokeMethod("shared", null)
    }
}
