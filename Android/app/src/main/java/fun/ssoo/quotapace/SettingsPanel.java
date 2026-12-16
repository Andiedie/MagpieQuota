package fun.ssoo.quotapace;

import android.app.AlertDialog;
import android.content.res.ColorStateList;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.Switch;
import android.widget.TextView;
import com.google.gson.JsonObject;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Supplier;

/** The editor and its response live only while the settings screen is open. */
final class SettingsPanel {
    private static final String[] TABS = {"来源", "自动刷新", "本机显示"};
    private static final int SOURCES = 0, REFRESH = 1, DEVICE = 2;
    private final MainActivity a;
    final Api.Session owner;
    AlertDialog removal;
    int section;
    private Settings data;
    private Settings.Source original;
    private boolean editing, pending;
    private TextView scope, status;
    private LinearLayout tabs;
    private String message = "";
    private boolean error;

    SettingsPanel(MainActivity activity, Api.Session owner, int section) {
        a = activity;
        this.owner = owner;
        this.section = section >= 0 && section < TABS.length ? section : SOURCES;
    }

    void start() {
        scope = a.text(a.actions, "", 13, a.MUTED);
        a.gap(a.actions, 8);
        a.button(a.actions, "完成", a::closeSettings);
        tabs = a.box(a.root, false);
        a.pad(tabs, a.narrow() ? 15 : 22, 13);
        a.content();
        draw();
        if (section != DEVICE) request(null);
    }

    private void page(int index) {
        if (pending && data != null) return;
        section = index;
        editing = false;
        original = null;
        if (data != null) message = "";
        draw();
        if (index != DEVICE && data == null && !pending && message.isEmpty()) request(null);
    }

    private void draw() {
        scope.setText(section == DEVICE ? "此设备" : "服务器");
        tabs.removeAllViews();
        a.segments(tabs, TABS, section, this::page);
        a.body.removeAllViews();
        a.scroll.scrollTo(0, 0);
        status = a.text(a.body, "", 14, a.MUTED);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        status.setVisibility(View.GONE);
        if (section == DEVICE) { device(); return; }
        showStatus(pending ? "正在读取共享设置…" : message, !pending && error);
        if (data == null) {
            if (!pending && !message.isEmpty()) a.button(a.body, "重新加载", () -> request(null));
            return;
        }
        if (section == SOURCES) {
            if (editing) sourceForm(); else sources();
        } else refresh();
        if (!editing) {
            a.note(a.body, "共享设置");
            LinearLayout group = a.card();
            pair(group, "保存到", owner.base);
            a.rule(group);
            pair(group, "生效范围", "所有连接的设备");
        }
    }

    private void showStatus(String text, boolean bad) {
        status.setText(text);
        status.setTextColor(bad ? a.RED : a.GREEN);
        status.setVisibility(text.isEmpty() ? View.GONE : View.VISIBLE);
    }
    private void alert(String text) {
        showStatus(text, true);
        a.scroll.smoothScrollTo(0, 0);
    }
    private void submit(Supplier<JsonObject> action) {
        if (pending) return;
        try { request(action.get()); }
        catch (NumberFormatException e) { alert("请填写有效数字"); }
        catch (IllegalArgumentException e) { alert(e.getMessage() == null ? "请核对输入" : e.getMessage()); }
    }
    private static void disable(ViewGroup group, List<View> disabled) {
        for (int i = 0; i < group.getChildCount(); i++) {
            View v = group.getChildAt(i);
            if (v instanceof ViewGroup nested) disable(nested, disabled);
            if (v.isEnabled()) { v.setEnabled(false); disabled.add(v); }
        }
    }
    private void request(JsonObject command) {
        if (pending) return;
        pending = true;
        boolean test = command != null && "test".equals(command.get("action").getAsString());
        List<View> disabled = new ArrayList<>();
        disable(a.body, disabled);
        if (command != null) disable(tabs, disabled);
        showStatus(command == null ? "正在读取共享设置…" : test ? "正在检测连接…" : "正在保存…", false);
        Sync.settings(a, owner, command, result -> {
            if (a.panel != this || a.isDestroyed() || a.isFinishing()) return;
            pending = false;
            for (View v : disabled) v.setEnabled(true);
            message = result.message;
            error = result.status != 200;
            if (result.page != null) data = result.page;
            if (result.status == 403 || result.status == 404) data = null;
            if (section == DEVICE) return;
            // Testing must leave all unsaved inputs intact, including a just-entered replacement key.
            if (result.status != 409 && editing && data != null && (test || error)) {
                showStatus(message, error);
                a.scroll.smoothScrollTo(0, 0);
                return;
            }
            if (error && result.status != 409 && section != SOURCES && data != null) { alert(message); return; }
            editing = false;
            original = null;
            draw();
        });
    }

    boolean cancelEdit() {
        if (!editing) return false;
        if (!pending) page(SOURCES);
        return true;
    }
    private LinearLayout title(String label) {
        LinearLayout row = a.box(a.body, true);
        row.setMinimumHeight(a.dp(48));
        a.stretch(a.strong(row, label, 17, a.TEXT));
        return row;
    }
    private LinearLayout row(LinearLayout parent, String label) {
        LinearLayout row = a.box(parent, true);
        row.setMinimumHeight(a.dp(48));
        a.stretch(a.text(row, label, 14, a.TEXT));
        return row;
    }
    private void pair(LinearLayout parent, String label, String value) {
        LinearLayout row = a.box(parent, true);
        row.setMinimumHeight(a.dp(46));
        a.text(row, label, 14, a.TEXT);
        a.gap(row, 12);
        TextView v = a.text(row, value, 14, a.MUTED);
        a.stretch(v);
        v.setGravity(Gravity.END);
    }
    private Switch toggle(LinearLayout row, String name, boolean selected) {
        Switch sw = new Switch(a);
        sw.setChecked(selected);
        sw.setContentDescription(name);
        sw.setMinHeight(a.dp(48));
        sw.setMinWidth(a.dp(48));
        int[][] states = {{android.R.attr.state_checked}, {}};
        sw.setThumbTintList(new ColorStateList(states, new int[]{a.getColor(R.color.enabled), a.MUTED}));
        row.addView(sw, Screen.WRAP, Screen.WRAP);
        return sw;
    }
    private EditText field(LinearLayout parent, String label, String value, String hint, int type) {
        LinearLayout line = a.box(parent, true);
        line.setMinimumHeight(a.dp(52));
        TextView title = a.text(line, label, 14, a.TEXT);
        title.setMinWidth(a.dp(a.narrow() ? 78 : 103));
        EditText field = a.input(line, hint, type);
        field.setContentDescription(label);
        field.setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
        field.setText(value);
        a.stretch(field);
        return field;
    }
    private void saveBar(Runnable cancel, Runnable save) {
        LinearLayout bar = a.box(a.body, true);
        a.pad(bar, 0, 12);
        a.stretch(a.text(bar, "所有设备", 14, a.MUTED));
        a.button(bar, "取消", cancel);
        a.gap(bar, 10);
        Button apply = a.button(bar, "保存", save);
        a.primary(apply);
        apply.setLayoutParams(new LinearLayout.LayoutParams(Screen.WRAP, Screen.WRAP));
        a.pad(apply, 15, 5);
    }
    private void confirm(String prompt, String action, Runnable run) {
        new AlertDialog.Builder(a).setTitle(prompt).setNegativeButton("取消", null)
                .setPositiveButton(action, (dialog, which) -> run.run()).show();
    }
    private void chip(LinearLayout parent, String id, boolean enabled) {
        if (!Arrays.asList(Quota.IDS).contains(id)) return;
        LinearLayout chip = a.box(parent, true);
        chip.setLayoutParams(new LinearLayout.LayoutParams(Screen.WRAP, Screen.WRAP));
        chip.setBackground(a.round(a.CARD, 8));
        a.pad(chip, 8, 5);
        a.logo(chip, id, 16);
        a.text(chip, Quota.label(id), 14, a.TEXT);
        if (enabled) a.text(chip, " ✓", 13, a.BLUE);
        a.gap(parent, 6);
    }
    private void edit(Settings.Source source) {
        original = source;
        editing = true;
        message = "";
        draw();
    }
    private void sources() {
        LinearLayout header = title("Magpie 来源");
        if (data.sources.size() < 8) a.button(header, "＋ 添加来源", () -> edit(null));
        for (Settings.Source s : data.sources) {
            LinearLayout group = a.card();
            LinearLayout top = a.box(group, true);
            LinearLayout address = a.box(top, false);
            a.stretch(address);
            a.strong(address, s.name, 16, a.TEXT);
            a.note(address, s.url.replaceFirst("^https://", "") + (s.prefix.isEmpty() ? "" : " / " + s.prefix));
            a.button(top, "编辑", () -> edit(s));
            Switch active = toggle(top, s.name, s.enabled);
            active.setOnCheckedChangeListener((v, checked) -> submit(() -> data.source(s, s.name, s.url, s.prefix,
                    checked, s.providers, "", false, false)));
            LinearLayout line = a.box(group, true);
            for (String id : s.providers) chip(line, id, s.enabled);
            a.stretch(a.text(line, "", 12, a.MUTED));
            a.button(line, "检测", () -> submit(() -> data.source(s, s.name, s.url, s.prefix, s.enabled,
                    s.providers, "", false, true))).setTextSize(13);
        }
        a.note(a.body, "独立采集");
        LinearLayout group = a.card();
        LinearLayout top = a.box(group, true);
        a.stretch(a.strong(top, "Gemini CLI", 16, a.TEXT));
        Switch enabled = toggle(top, "Gemini CLI", data.geminiEnabled);
        enabled.setOnCheckedChangeListener((v, checked) -> submit(() -> data.gemini(checked)));
        a.note(group, "服务器本机");
        LinearLayout line = a.box(group, true);
        chip(line, "gemini", data.geminiEnabled);
    }
    private void sourceForm() {
        Settings.Source s = original;
        boolean add = s == null;
        LinearLayout header = title(add ? "添加来源" : "编辑来源");
        if (!add && !s.local()) a.button(header, "移除来源", () -> confirm("移除「" + s.name + "」？", "移除",
                () -> submit(() -> data.remove(s)))).setTextColor(a.RED);
        LinearLayout form = a.card();
        EditText name = field(form, "显示名称", add ? "" : s.name, "来源名称", 0);
        EditText url = field(form, "网关地址", add ? "" : s.url, "https://", InputType.TYPE_TEXT_VARIATION_URI);
        if (!add && s.local()) url.setEnabled(false);
        EditText key = field(form, "网关密钥", "", !add && s.hasKey ? "已配置 · 留空保留" : "可选",
                InputType.TYPE_TEXT_VARIATION_PASSWORD);
        Switch clear = !add && s.hasKey ? toggle(row(form, "清除密钥"), "清除密钥", false) : null;
        if (clear != null) clear.setOnCheckedChangeListener((v, checked) -> {
            if (checked) key.setText("");
            key.setEnabled(!checked);
        });
        EditText prefix = field(form, "转发前缀", add ? "" : s.prefix, "可选", 0);
        Switch active = toggle(row(form, "启用来源"), "启用来源", add || s.enabled);
        a.note(a.body, "供应商");
        LinearLayout options = a.box(a.body, true);
        Map<String, CheckBox> choices = new LinkedHashMap<>();
        for (String id : new String[]{"claude", "codex"}) {
            a.logo(options, id, 17);
            CheckBox check = new CheckBox(a);
            check.setChecked(add || s.providers.contains(id));
            check.setText(Quota.label(id));
            check.setTextColor(a.TEXT);
            check.setMinHeight(a.dp(48));
            options.addView(check);
            a.stretch(check);
            choices.put(id, check);
        }
        java.util.function.Function<Boolean, JsonObject> draft = test -> {
            List<String> providers = new ArrayList<>();
            choices.forEach((id, option) -> { if (option.isChecked()) providers.add(id); });
            return data.source(s, value(name), value(url), value(prefix), active.isChecked(), providers,
                    value(key), clear != null && clear.isChecked(), test);
        };
        a.button(a.body, "测试连接", () -> submit(() -> draft.apply(true)));
        saveBar(this::cancelEdit, () -> submit(() -> draft.apply(false)));
    }
    private String value(EditText input) { return input.getText().toString().trim(); }

    private void refresh() {
        LinearLayout threshold = a.box(a.card(), true);
        threshold.setMinimumHeight(a.dp(52));
        TextView before = a.text(threshold, "账号状态超过", 14, a.TEXT);
        a.stretch(before);
        before.setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
        a.gap(threshold, 8);
        EditText age = a.input(threshold, "30", 0);
        age.setInputType(InputType.TYPE_CLASS_NUMBER);
        age.setContentDescription("账号状态超过多少分钟时刷新");
        age.setText(String.format(java.util.Locale.ROOT, "%d", data.refresh.staleMinutes));
        age.setGravity(Gravity.CENTER);
        age.setEms(4);
        age.setLayoutParams(new LinearLayout.LayoutParams(Screen.WRAP, Screen.WRAP));
        a.gap(threshold, 8);
        a.stretch(a.text(threshold, "分钟时刷新", 14, a.TEXT));
        saveBar(() -> page(REFRESH), () -> submit(() -> data.refresh(Integer.parseInt(value(age)))));
        Quota.Summary summary = Sync.state.summary;
        if (summary != null && !summary.pools.isEmpty()) {
            a.note(a.body, "上次读数");
            LinearLayout reads = a.card();
            for (Quota.Pool p : summary.pools) {
                LinearLayout line = a.box(reads, true);
                line.setMinimumHeight(a.dp(44));
                a.logo(line, p.id, 17);
                a.stretch(a.text(line, p.label, 14, a.TEXT));
                a.note(line, Quota.when(p.observedAt));
            }
        }
    }
    private void device() {
        LinearLayout group = a.card();
        LinearLayout mode = a.narrow() ? group : row(group, "额度视角");
        if (a.narrow()) a.text(group, "额度视角", 14, a.TEXT);
        LinearLayout choices = a.segments(mode, new String[]{Prefs.mode(false), Prefs.mode(true)},
                Prefs.left(a) ? 1 : 0, index -> {
                    boolean left = index == 1;
                    if (left == Prefs.left(a)) return;
                    Prefs.prefs(a).edit().putBoolean("left", left).apply();
                    QuotaWidget.updateAll(a);
                    draw();
                });
        if (!a.narrow()) choices.setLayoutParams(new LinearLayout.LayoutParams(a.dp(136), Screen.WRAP));
        a.rule(group);
        Switch counts = toggle(row(group, "显示账号数"), "显示账号数", Prefs.counts(a));
        counts.setOnCheckedChangeListener((v, checked) -> Prefs.prefs(a).edit().putBoolean("counts", checked).apply());
        a.note(group, "外观");
        a.segments(group, new String[]{"跟随系统", "浅色", "深色"}, Prefs.theme(a), index -> {
            if (index == Prefs.theme(a)) return;
            Prefs.prefs(a).edit().putInt("theme", index).apply();
            a.recreate();
        });
        a.gap(group, 8);
        a.pin();
        a.heading("服务器");
        LinearLayout service = a.card();
        pair(service, "地址", owner.base);
        pair(service, "最近同步", Quota.when(Sync.state.received));
        a.rule(service);
        Button remove = a.button(service, "删除服务器", this::confirmRemoval);
        remove.setTextColor(a.RED);
        remove.setLayoutParams(new LinearLayout.LayoutParams(Screen.MATCH, Screen.WRAP));
    }

    private void confirmRemoval() {
        if (removal != null) return;
        removal = new AlertDialog.Builder(a).setTitle("删除服务器？")
                .setMessage("只从本机移除服务器连接、凭据和缓存，不影响服务器和其他设备。")
                .setNegativeButton("取消", null)
                .setPositiveButton("删除服务器", (dialog, which) -> {
                    if (a.panel == this && Sync.state.session == owner) Sync.disconnect(a);
                })
                .setOnDismissListener(dialog -> removal = null)
                .show();
        removal.getButton(AlertDialog.BUTTON_POSITIVE).setTextColor(a.RED);
    }
}
