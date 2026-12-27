package nl.eventfriend.eventfriend;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.os.Bundle;
import android.text.Layout;
import android.text.StaticLayout;
import android.text.TextPaint;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.widget.RemoteViews;

/**
 * Bepaalt per formaat wat er in de startscherm-widgets past. Klein: alleen het
 * belangrijkste. Groot: meer regels, en bij de klussen ook wat er daarna komt.
 *
 * Bewust in Java en los van de Flutter-code: zo is dit met alleen de
 * Android-SDK te bouwen en op de emulator te proberen.
 */
final class WidgetViews {
    private WidgetViews() {}

    private interface Builder {
        RemoteViews build(float width, float height);
    }

    static RemoteViews nextJob(
            Context c, AppWidgetManager manager, int id, SharedPreferences data,
            PendingIntent open) {
        return perOrientation(manager, id, open, (w, h) -> buildNextJob(c, data, w, h));
    }

    static RemoteViews note(
            Context c, AppWidgetManager manager, int id, SharedPreferences data,
            PendingIntent open) {
        return perOrientation(manager, id, open, (w, h) -> buildNote(c, data, w, h));
    }

    /** Het startscherm geeft staand en liggend een eigen formaat door (in dp). */
    private static RemoteViews perOrientation(
            AppWidgetManager manager, int id, PendingIntent open, Builder builder) {
        Builder b = (w, h) -> {
            RemoteViews v = builder.build(w, h);
            v.setOnClickPendingIntent(R.id.widget_root, open);
            return v;
        };
        Bundle o = manager.getAppWidgetOptions(id);
        int minW = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH);
        int maxW = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH);
        int minH = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT);
        int maxH = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT);
        // Nog geen formaat bekend: ga uit van de beginmaat.
        if (minW <= 0 || maxH <= 0) return b.build(180, 110);
        RemoteViews portrait = b.build(minW, maxH);
        if (maxW <= 0 || minH <= 0 || (maxW == minW && maxH == minH)) return portrait;
        return new RemoteViews(b.build(maxW, minH), portrait);
    }

    /** Voor één formaat, in dp. */
    static RemoteViews buildNextJob(
            Context c, SharedPreferences data, float width, float height) {
        String title = data.getString("next_title", "Open EventFriend");
        String time = data.getString("next_time", "");
        String loc = data.getString("next_loc", "");
        String more = data.getString("next_more", "");

        RemoteViews v = new RemoteViews(c.getPackageName(), R.layout.widget_next_job);
        boolean low = height < 90;
        int pad = px(c, height < 60 ? 6 : low || width < 150 ? 10 : 14);
        int w = px(c, width) - 2 * pad, h = px(c, height) - 2 * pad;
        boolean large = width >= 250 && height >= 180;

        // Titel en tijd staan er altijd; past dat niet, dan een maatje kleiner.
        float titleSp = large ? 18 : low || width < 150 ? 14 : 16;
        float timeSp = large ? 16 : low || width < 150 ? 13 : 15;
        while (titleSp > 9 && line(c, titleSp, true) + (time.isEmpty() ? 0 : line(c, timeSp, true)) > h) {
            titleSp--;
            timeSp--;
        }
        // Geen afgebroken woorden zolang een iets kleinere letter helpt.
        String words = title.trim().replaceAll("\\s+", "\n");
        titleSp = fit(c, words, titleSp, 12, true, w);
        int titleLine = line(c, titleSp, true);
        int left = h - titleLine;
        if (!time.isEmpty()) {
            // Eerst iets kleiner, dan datum en tijden onder elkaar, dan nog kleiner:
            // de tijd moet altijd helemaal te lezen zijn.
            float smaller = fit(c, time, timeSp, timeSp - 2, true, w);
            if (textWidth(c, time, smaller, true) <= w) {
                timeSp = smaller;
            } else {
                if (left >= 2 * line(c, timeSp, true)) {
                    int cut = time.lastIndexOf(' ');
                    if (cut > 0) {
                        String day = time.substring(0, cut);
                        if (day.endsWith(" ·")) day = day.substring(0, day.length() - 2);
                        time = day + "\n" + time.substring(cut + 1);
                    }
                }
                timeSp = fit(c, time, timeSp, 7, true, w);
            }
            left -= lines(time) * line(c, timeSp, true);
        }

        int locLine = line(c, 13, false) + px(c, 2);
        boolean showLoc = !loc.isEmpty() && left >= locLine;
        if (showLoc) left -= locLine;

        int titleLines = 1, wanted = Math.min(3, wrapped(c, title, titleSp, true, w));
        while (titleLines < wanted && left >= titleLine) {
            titleLines++;
            left -= titleLine;
        }
        if (titleLines < wanted) {
            float smaller = fit(c, title, titleSp, 12, true, w);
            if (titleLines == 1 && textWidth(c, title, smaller, true) <= w) titleSp = smaller;
        }

        int labelLine = line(c, 12, false) + px(c, 2);
        boolean showLabel = left >= labelLine;
        if (showLabel) left -= labelLine;

        // Wat er overblijft is voor de klussen daarna.
        int rowHeight = line(c, 13, false) + line(c, 12, false) + px(c, 6);
        left -= line(c, 12, false) + px(c, 12);
        v.removeAllViews(R.id.next_more);
        int rows = 0;
        if (!more.isEmpty()) {
            for (String item : more.split("\n")) {
                if (left < rowHeight) break;
                String[] p = item.split("\t", 2);
                RemoteViews row = new RemoteViews(c.getPackageName(), R.layout.widget_next_job_row);
                row.setTextViewText(R.id.row_title, p[0]);
                String when = p.length > 1 ? p[1] : "";
                text(row, R.id.row_time, when, fit(c, when, 12, 7, false, w), 1);
                v.addView(R.id.next_more, row);
                left -= rowHeight;
                rows++;
            }
        }

        v.setViewPadding(R.id.widget_root, pad, pad, pad, pad);
        v.setInt(R.id.widget_root, "setGravity", low ? Gravity.CENTER_VERTICAL : Gravity.TOP);
        show(v, R.id.next_label, showLabel);
        text(v, R.id.next_title, title, titleSp, titleLines);
        show(v, R.id.next_time, !time.isEmpty());
        text(v, R.id.next_time, time, timeSp, lines(time));
        show(v, R.id.next_loc, showLoc);
        v.setTextViewText(R.id.next_loc, loc);
        show(v, R.id.next_more_label, rows > 0);
        show(v, R.id.next_more, rows > 0);
        return v;
    }

    /** Voor één formaat, in dp. */
    static RemoteViews buildNote(
            Context c, SharedPreferences data, float width, float height) {
        String title = data.getString("note_title", "Notitie");
        String body = data.getString("note_text", "Open een notitie en zet \"Op widget\" aan.");

        RemoteViews v = new RemoteViews(c.getPackageName(), R.layout.widget_note);
        boolean small = height < 90 || width < 150;
        int pad = px(c, height < 60 ? 6 : small ? 10 : 14);
        int h = px(c, height) - 2 * pad;
        float titleSp = small ? 12 : 13, bodySp = small ? 13 : 14;
        while (bodySp > 9 && line(c, titleSp, true) + line(c, bodySp, false) > h) {
            titleSp--;
            bodySp--;
        }
        int gap = height < 60 ? 0 : px(c, small ? 2 : 4);
        int room = h - line(c, titleSp, true) - gap;
        // Alleen hele regels: anders staat er onderaan een halve.
        int max = Math.max(1, room / line(c, bodySp, false));

        v.setViewPadding(R.id.widget_root, pad, pad, pad, pad);
        text(v, R.id.note_title, title, titleSp, 1);
        text(v, R.id.note_text, body, bodySp, max);
        v.setViewPadding(R.id.note_text, 0, gap, 0, 0);
        return v;
    }

    private static void show(RemoteViews v, int id, boolean on) {
        v.setViewVisibility(id, on ? View.VISIBLE : View.GONE);
    }

    private static void text(RemoteViews v, int id, String s, float sp, int maxLines) {
        v.setTextViewText(id, s);
        v.setTextViewTextSize(id, TypedValue.COMPLEX_UNIT_SP, sp);
        v.setInt(id, "setMaxLines", maxLines);
    }

    private static int px(Context c, float dp) {
        return Math.round(dp * c.getResources().getDisplayMetrics().density);
    }

    private static TextPaint paint(Context c, float sp, boolean bold) {
        TextPaint p = new TextPaint(Paint.ANTI_ALIAS_FLAG);
        p.setTextSize(TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_SP, sp, c.getResources().getDisplayMetrics()));
        if (bold) p.setTypeface(Typeface.DEFAULT_BOLD);
        return p;
    }

    /** Hoogte van één regel, met de letter en lettergrootte van de telefoon. */
    private static int line(Context c, float sp, boolean bold) {
        return paint(c, sp, bold).getFontMetricsInt(null) + 1;
    }

    /** Breedte van de langste regel. */
    private static int textWidth(Context c, String s, float sp, boolean bold) {
        TextPaint p = paint(c, sp, bold);
        float max = 0;
        for (String l : s.split("\n")) max = Math.max(max, p.measureText(l));
        return (int) Math.ceil(max) + 1;
    }

    /** De grootste letter tussen sp en min waarmee s in de breedte past. */
    private static float fit(Context c, String s, float sp, float min, boolean bold, int width) {
        while (sp > min && textWidth(c, s, sp, bold) > width) sp--;
        return sp;
    }

    private static int lines(String s) {
        return s.indexOf('\n') < 0 ? 1 : 2;
    }

    private static int wrapped(Context c, String s, float sp, boolean bold, int width) {
        return StaticLayout.Builder
                .obtain(s, 0, s.length(), paint(c, sp, bold), Math.max(1, width))
                .setBreakStrategy(Layout.BREAK_STRATEGY_HIGH_QUALITY)
                .build()
                .getLineCount();
    }
}
