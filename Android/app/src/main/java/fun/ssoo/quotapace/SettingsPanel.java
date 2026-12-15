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
import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Supplier;

/** The editor and its response live only while the settings screen is open. */
final class SettingsPanel {
    private static final String[] TABS = {"来源", "账号", "刷新", "本机"};
    private final MainActivity a;
    final Api.Session owner;
    int section;
    String provider;
    private Settings data;
    private Settings.Source original;
    private String accountId;
    private boolean editing, pending;
    private TextView scope, status;
    private LinearLayout tabs;
    private String message = "";
    private boolean error;

    SettingsPanel(MainActivity activity, Api.Session owner, int section, String provider) {
        a = activity;
        this.owner = owner;
        this.section = section;
        this.provider = provider;
    }

    void start() {
        scope = a.text(a.actions, "", 13, a.MUTED);
        a.gap(a.actions, 8);
        a.button(a.actions, "完成", () -> a.go(0, ""));
        tabs = a.box(a.root, false);
        a.pad(tabs, a.narrow() ? 15 : 22, 13);
        a.content();
        draw();
        if (section != 3) request(null);
    }

    private void page(int index) {
        if (pending && data != null) return;
        section = index;
        editing = false;
        original = null;
        accountId = null;
        if (data != null) message = "";
        draw();
        if (index != 3 && data == null && !pending && message.isEmpty()) request(null);
    }

    void draw() {
        scope.setText(section == 3 ? "此设备" : "服务器");
        tabs.removeAllViews();
        a.segments(tabs, TABS, section, this::page);
        a.body.removeAllViews();
        a.scroll.scrollTo(0, 0);
        status = a.text(a.body, "", 14, a.MUTED);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        status.setVisibility(View.GONE);
        if (section == 3) { device(); return; }
        showStatus(pending ? "正在读取共享设置…" : message, !pending && error);
        if (data == null) {
            if (!pending && !message.isEmpty()) a.button(a.body, "重新加载", () -> request(null));
            return;
        }
        if (section == 0) {
            if (editing) sourceForm(); else sources();
        } else if (section == 1) accounts();
        else refresh();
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
            if (section == 3) return;
            // Testing must leave all unsaved inputs intact, including a just-entered replacement key.
            if (result.status != 409 && editing && data != null && (test || error)) {
                showStatus(message, error);
                a.scroll.smoothScrollTo(0, 0);
                return;
            }
            if (error && result.status != 409 && section != 0 && data != null) { alert(message); return; }
            editing = false;
            original = null;
            draw();
        });
    }

    boolean cancelEdit() {
        if (!editing) return false;
        if (!pending) page(0);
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
    private void jump(String id) {
        provider = id;
        page(1);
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
        chip.setOnClickListener(v -> jump(id));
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
        Settings.Refresh r = data.refresh;
        Switch enabled = toggle(top, "Gemini CLI", r.geminiEnabled);
        enabled.setOnCheckedChangeListener((v, checked) -> submit(() -> data.refresh(r.magpieMinutes, r.geminiMinutes,
                r.refreshStale, r.staleMinutes, checked)));
        a.note(group, "服务器本机");
        LinearLayout line = a.box(group, true);
        chip(line, "gemini", r.geminiEnabled);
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

    private String accountName(Settings.Account account) {
        String source = account.sourceId.equals("gemini") ? "Gemini CLI" : account.sourceId;
        for (Settings.Source s : data.sources) if (s.id.equals(account.sourceId)) source = s.name;
        return account.label + " · " + source;
    }
    private void accounts() {
        title("账号与额度");
        a.segments(a.body, new String[]{"Claude", "Codex", "Gemini"}, Arrays.asList(Quota.IDS).indexOf(provider),
                index -> jump(Quota.IDS[index]));
        a.gap(a.body, 12);
        List<Settings.Account> matches = new ArrayList<>();
        for (Settings.Account item : data.accounts) if (provider.equals(item.provider)) matches.add(item);
        if (matches.isEmpty()) { a.note(a.body, "暂无账号"); return; }
        int selected = 0;
        String[] names = new String[matches.size()];
        for (int i = 0; i < names.length; i++) {
            names[i] = accountName(matches.get(i));
            if (matches.get(i).id.equals(accountId)) selected = i;
        }
        int current = selected;
        Settings.Account item = matches.get(current);
        LinearLayout group = a.card();
        Button picker = a.button(group, names[current] + "  ›", () -> new AlertDialog.Builder(a).setTitle("当前账号")
                .setSingleChoiceItems(names, current, (dialog, which) -> {
                    accountId = matches.get(which).id;
                    dialog.dismiss();
                    message = "";
                    draw();
                }).show());
        picker.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        a.rule(group);
        Switch active = toggle(row(group, "计入额度"), "计入额度", item.enabled);
        pair(group, "套餐", item.plan == null || item.plan.isEmpty() ? "—" : item.plan);
        a.note(a.body, "计算上限与倍率");
        LinearLayout limits = a.card();
        Map<String, EditText> caps = new LinkedHashMap<>(), weights = new LinkedHashMap<>();
        LinearLayout columns = a.box(limits, true);
        for (String label : new String[]{"窗口", "上限 %", "倍率 ×"}) a.stretch(a.text(columns, label, 13, a.MUTED));
        for (String period : new String[]{"5h", "7d", "fable/7d"}) {
            if (period.equals("fable/7d") && !item.caps.containsKey(period) && !item.weights.containsKey(period)) continue;
            String title = period.equals("5h") ? "5 小时" : period.equals("7d") ? "7 天" : "Fable 周";
            LinearLayout line = a.box(limits, true);
            line.setMinimumHeight(a.dp(52));
            a.stretch(a.text(line, title, 14, a.TEXT));
            caps.put(period, amount(line, title + "上限", item.caps.get(period)));
            a.gap(line, 8);
            weights.put(period, amount(line, title + "倍率", item.weights.get(period)));
        }
        a.button(a.body, "恢复自动设置", () -> confirm("恢复此账号的自动设置？", "恢复",
                () -> submit(() -> data.reset(item))));
        saveBar(() -> page(1), () -> submit(() -> data.account(item, active.isChecked(),
                numbers(caps, item.caps), numbers(weights, item.weights))));
    }
    private EditText amount(LinearLayout row, String label, Double value) {
        EditText input = a.input(row, "自动", 0);
        input.setInputType(InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_FLAG_DECIMAL);
        input.setContentDescription(label);
        input.setGravity(Gravity.CENTER);
        if (value != null) input.setText(BigDecimal.valueOf(value).stripTrailingZeros().toPlainString());
        a.stretch(input);
        return input;
    }
    private Map<String, Double> numbers(Map<String, EditText> fields, Map<String, Double> existing) {
        Map<String, Double> values = new LinkedHashMap<>();
        for (Map.Entry<String, EditText> entry : fields.entrySet()) {
            String text = value(entry.getValue());
            if (text.isEmpty() && !existing.containsKey(entry.getKey())) continue;
            values.put(entry.getKey(), Double.valueOf(text.replace(',', '.')));
        }
        return values;
    }
    private EditText minutes(LinearLayout parent, String label, int n) {
        EditText field = field(parent, label, Integer.toString(n), "1–1440", 0);
        field.setInputType(InputType.TYPE_CLASS_NUMBER);
        return field;
    }
    private void refresh() {
        title("自动刷新");
        Settings.Refresh r = data.refresh;
        LinearLayout group = a.card();
        EditText magpie = minutes(group, "Magpie 缓存（分钟）", r.magpieMinutes);
        EditText gemini = minutes(group, "Gemini CLI（分钟）", r.geminiMinutes);
        Switch stale = toggle(row(group, "读数过旧时主动刷新"), "主动刷新", r.refreshStale);
        EditText age = minutes(group, "读数超过（分钟）", r.staleMinutes);
        age.setEnabled(stale.isChecked());
        stale.setOnCheckedChangeListener((v, checked) -> age.setEnabled(checked));
        saveBar(() -> page(2), () -> submit(() -> data.refresh(Integer.parseInt(value(magpie)),
                Integer.parseInt(value(gemini)), stale.isChecked(), stale.isChecked() ? Integer.parseInt(value(age)) : r.staleMinutes,
                r.geminiEnabled)));
        a.note(a.body, "上次实测");
        Quota.Summary summary = Sync.state.summary;
        if (summary != null) {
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
        title("本机显示");
        LinearLayout group = a.card();
        LinearLayout mode = row(group, "额度视角");
        a.modes(mode).setLayoutParams(new LinearLayout.LayoutParams(a.dp(125), Screen.WRAP));
        Switch counts = toggle(row(group, "显示账号数"), "显示账号数", Prefs.counts(a));
        counts.setOnCheckedChangeListener((v, checked) -> Prefs.prefs(a).edit().putBoolean("counts", checked).apply());
        a.note(group, "外观");
        a.segments(group, new String[]{"跟随系统", "浅色", "深色"}, Prefs.theme(a), index -> {
            if (index == Prefs.theme(a)) return;
            Prefs.prefs(a).edit().putInt("theme", index).apply();
            a.recreate();
        });
        a.gap(group, 8);
        a.note(group, "前台同步间隔");
        List<Integer> intervals = Arrays.asList(5, 10, 30);
        a.segments(group, new String[]{"5 分钟", "10 分钟", "30 分钟"}, intervals.indexOf(Prefs.interval(a)), index -> {
            Prefs.prefs(a).edit().putInt("syncMinutes", intervals.get(index)).apply();
            draw();
        });
        a.gap(group, 8);
        a.pin();
        a.heading("已连接服务");
        LinearLayout service = a.card();
        pair(service, "服务器", owner.base);
        pair(service, "标识", owner.serviceId);
        pair(service, "权限", "汇总 " + permission("summary") + "  明细 " + permission("detail") + "  钱包 " + permission("wallet"));
        Store store = Sync.state;
        pair(service, "最近同步", Quota.when(store.received));
        if (store.summary != null) {
            pair(service, "生成时间", Quota.when(store.summary.generatedAt));
            for (Quota.Pool p : store.summary.pools)
                pair(service, p.label, p.observation() + " · " + Quota.when(p.checkedAt) + " 检查");
        }
        a.button(a.body, "断开并清除本机数据", a::disconnect).setTextColor(a.RED);
    }
    private String permission(String scope) { return owner.has(scope) ? "✓" : "未授权"; }
}