package nl.eventfriend.eventfriend

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.os.Bundle
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/** Startscherm-widget: de notitie waarbij "Op widget" aan staat. */
class NoteWidget : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        for (id in appWidgetIds) {
            val open = HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java)
            val views = WidgetViews.note(context, appWidgetManager, id, widgetData, open)
            appWidgetManager.updateAppWidget(id, views)
        }
    }

    /** Versleept naar een ander formaat: opnieuw bepalen wat er past. */
    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        onUpdate(context, appWidgetManager, intArrayOf(appWidgetId))
    }
}
