package fun.ssoo.quotapace;

import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProviderInfo;
import android.content.ComponentName;
import android.view.View;
import android.view.ViewGroup;
import android.widget.BaseAdapter;
import android.widget.ImageView;
import android.widget.LinearLayout;
import java.util.HashMap;
import java.util.Map;

/** Use the same artwork as the launcher. No live quota or account data in previews. */
final class WidgetChoices extends BaseAdapter {
    private final Screen screen;
    private final Map<ComponentName, Integer> previews = new HashMap<>();

    WidgetChoices(Screen screen, AppWidgetManager manager) {
        this.screen = screen;
        for (AppWidgetProviderInfo provider : manager.getInstalledProviders()) {
            if (screen.getPackageName().equals(provider.provider.getPackageName()))
                previews.put(provider.provider, provider.previewImage);
        }
    }

    @Override public int getCount() { return QuotaWidget.PRESETS.length; }
    @Override public String getItem(int position) { return screen.getString(QuotaWidget.PRESETS[position].label); }
    @Override public long getItemId(int position) { return position; }

    @Override public View getView(int position, View recycled, ViewGroup parent) {
        QuotaWidget.Preset preset = QuotaWidget.PRESETS[position];
        LinearLayout row = screen.box(null, true);
        screen.pad(row, 18, 10);
        screen.feedback(row, 0, 10);
        row.setFocusable(false);
        ImageView art = new ImageView(screen);
        art.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        art.setScaleType(ImageView.ScaleType.FIT_CENTER);
        art.setImageResource(previews.getOrDefault(preset.component(screen), 0));
        row.addView(art, screen.dp(84), screen.dp(54));
        screen.gap(row, 16);
        LinearLayout words = screen.box(row, false);
        screen.stretch(words);
        String name = getItem(position);
        screen.strong(words, name.substring(name.lastIndexOf(' ') + 1), 16, screen.TEXT);
        int description = preset.height < 96 ? (preset.width >= 222 ? R.string.widget_strip : R.string.widget_small)
                : preset.height >= 245 ? R.string.widget_full : preset.height >= 180 ? R.string.widget_resets
                : preset.width < 176 ? R.string.widget_single : R.string.widget_description;
        screen.note(words, screen.getString(description));
        return row;
    }
}
