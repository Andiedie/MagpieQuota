package fun.ssoo.quotapace;

import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.widget.RadioButton;
import android.widget.RadioGroup;

public final class WidgetSettings extends Screen {
    private RadioGroup choices(String[] labels, int selected) {
        RadioGroup group = new RadioGroup(this);
        body.addView(group, MATCH, WRAP);
        for (int i = 0; i < labels.length; i++) {
            RadioButton option = new RadioButton(this);
            option.setText(labels[i]);
            option.setMinimumHeight(dp(48));
            group.addView(option);
            if (i == selected) option.setChecked(true);
        }
        return group;
    }
    private int index(RadioGroup g) { return g.indexOfChild(g.findViewById(g.getCheckedRadioButtonId())); }

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        setResult(RESULT_CANCELED);
        int id = getIntent().getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID);
        android.appwidget.AppWidgetProviderInfo info = AppWidgetManager.getInstance(this).getAppWidgetInfo(id);
        if (info == null || !new ComponentName(this, QuotaWidget.class).equals(info.provider)) { finish(); return; }
        content();
        heading("QuotaPace · 小组件");
        note(body, "只更改当前组件。缩小时，自动模式显示排在首位的供应商。");
        heading("供应商");
        String fixed = Prefs.fixed(this, id);
        int selected = 0;
        for (int i = 0; i < Quota.IDS.length; i++) if (Quota.IDS[i].equals(fixed)) selected = i + 1;
        RadioGroup provider = choices(new String[]{"按服务顺序显示前三家", "Claude", "Codex", "Gemini"}, selected);
        heading("周额度");
        SharedPreferences p = Prefs.prefs(this);
        RadioGroup mode = choices(new String[]{"跟随应用 · " + Prefs.mode(Prefs.left(this)), "已用", "剩余"},
                !p.contains("left" + id) ? 0 : Prefs.left(this, id) ? 2 : 1);
        primary(button(body, "保存", () -> {
            int providerIndex = index(provider), perspective = index(mode);
            SharedPreferences.Editor editor = p.edit().putString("fixed" + id,
                    providerIndex <= 0 ? "" : Quota.IDS[providerIndex - 1]);
            if (perspective <= 0) editor.remove("left" + id);
            else editor.putBoolean("left" + id, perspective == 2);
            editor.apply();
            Sync.load(this, () -> {
                QuotaWidget.updateAll(this);
                SyncJob.start(this);
                setResult(RESULT_OK, new Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id));
                finish();
            });
        }));
    }
}
