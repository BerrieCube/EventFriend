package nl.eventfriend.eventfriend

import android.app.StatusBarManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build

/**
 * Snel vastleggen: de knop in de snelle instellingen en de keuzes bij lang
 * drukken op het app-pictogram.
 *
 * NoteFriend heeft ze altijd. EventFriend alleen als NoteFriend niet op de
 * telefoon staat; anders zie je alles dubbel.
 */
object QuickNote {
    const val EXTRA = "eventfriend.quick"
    val ACTIONS = listOf("note", "checklist", "photo")
    private const val NOTE_FRIEND = "nl.eventfriend.notefriend"

    fun wanted(context: Context): Boolean {
        if (context.packageName == NOTE_FRIEND) return true
        return try {
            context.packageManager.getPackageInfo(NOTE_FRIEND, 0)
            false
        } catch (e: PackageManager.NameNotFoundException) {
            true
        }
    }

    /**
     * Gelijk aan de start via het app-pictogram, met alleen iets extra's erbij.
     * Zo hoort Android hem bij de bestaande taak en draait de app nooit dubbel.
     */
    fun intent(context: Context, action: String): Intent =
        Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setClass(context, MainActivity::class.java)
            .addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            )
            .putExtra(EXTRA, action)

    /** Bij elke start: NoteFriend kan er intussen bij gekomen of af zijn. */
    fun update(context: Context) {
        val on = wanted(context)
        context.packageManager.setComponentEnabledSetting(
            ComponentName(context, NoteTile::class.java),
            if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.DONT_KILL_APP
        )
        if (Build.VERSION.SDK_INT < 25) return
        val manager = context.getSystemService(ShortcutManager::class.java) ?: return
        // Bewust geen vaste snelkoppelingen in het manifest: die sluiten eerst de
        // hele app, en dan kan net getypte tekst verloren gaan.
        if (!on) {
            manager.removeAllDynamicShortcuts()
            return
        }
        fun item(action: String, rank: Int, short: Int, long: Int, icon: Int) =
            ShortcutInfo.Builder(context, "quick_$action")
                .setShortLabel(context.getString(short))
                .setLongLabel(context.getString(long))
                .setIcon(Icon.createWithResource(context, icon))
                .setIntent(intent(context, action))
                .setRank(rank)
                .build()
        manager.dynamicShortcuts = listOf(
            item("note", 0, R.string.quick_note, R.string.quick_note, R.drawable.quick_note),
            item("checklist", 1, R.string.quick_checklist, R.string.quick_checklist_long, R.drawable.quick_checklist),
            item("photo", 2, R.string.quick_photo, R.string.quick_photo_long, R.drawable.quick_photo),
        )
    }

    /** Vraagt Android 13+ om de knop toe te voegen. [done]: staat hij erop? */
    fun addTile(context: Context, done: (Boolean) -> Unit) {
        if (Build.VERSION.SDK_INT < 33) return done(false)
        context.getSystemService(StatusBarManager::class.java).requestAddTileService(
            ComponentName(context, NoteTile::class.java),
            context.getString(R.string.quick_note),
            Icon.createWithResource(context, R.drawable.ic_quick_tile),
            context.mainExecutor
        ) {
            done(
                it == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED ||
                    it == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED
            )
        }
    }
}
