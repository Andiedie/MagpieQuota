package fun.ssoo.quotapace;

import android.app.AlertDialog;
import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.view.View;
import android.view.WindowManager;
import android.view.Gravity;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

public final class MainActivity extends Screen {
    private static final String[] TABS = {"概览", "重置", "设置"};
    private static final long DAY = 86_400_000L;
    private int tab, restoreY;
    private String pool = "";
    private boolean left, fable, needsDetails;
    private long lastSync;
    private int section;
    private String provider = "claude";
    SettingsPanel panel;
    private final Set<String> expanded = new HashSet<>();
    private final Handler clock = new Handler(Looper.getMainLooper());
    private final Runnable redraw = () -> render(true);
    private final Runnable tick = new Runnable() {
        @Override public void run() {
            if (Sync.state != null && Sync.state.session != null && tab != 2) {
                if (android.os.SystemClock.elapsedRealtime() - lastSync >= Prefs.interval(MainActivity.this) * 60_000L) refresh();
                else render(true);
            }
            clock.postDelayed(this, 60_000);
        }
    };
    private EditText address, tokenField;
    private TextView connectionStatus;
    private Button submit;

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        if (b == null) pool = route(getIntent());
        else {
            tab = b.getInt("tab");
            fable = b.getBoolean("fable");
            section = b.getInt("section");
            provider = b.getString("provider", "claude");
            pool = b.getString("pool", "");
            restoreY = b.getInt("y");
            expanded.addAll(b.getStringArrayList("expanded"));
        }
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(0, this::back);
        }
    }

    @Override protected void onSaveInstanceState(Bundle b) {
        super.onSaveInstanceState(b);
        b.putInt("tab", tab);
        b.putBoolean("fable", fable);
        b.putInt("section", panel == null ? section : panel.section);
        b.putString("provider", panel == null ? provider : panel.provider);
        b.putString("pool", pool);
        b.putInt("y", scroll == null ? 0 : scroll.getScrollY());
        b.putStringArrayList("expanded", new ArrayList<>(expanded));
    }

    private String route(Intent i) {
        String id = i.getStringExtra("pool");
        return Arrays.asList(Quota.IDS).contains(id) ? id : "";
    }
    @Override protected void onNewIntent(Intent i) { super.onNewIntent(i); setIntent(i); go(0, route(i)); }
    @Override protected void onResume() {
        super.onResume();
        Sync.listener = redraw;
        refresh();
        clock.postDelayed(tick, 60_000);
    }
    @Override protected void onPause() {
        clock.removeCallbacks(tick);
        if (Sync.listener == redraw) Sync.listener = null;
        super.onPause();
    }
    @Override public void onBackPressed() { back(); }
    void back() {
        if (panel != null && panel.cancelEdit()) return;
        if (!pool.isEmpty() || tab != 0) go(0, ""); else finish();
    }

    void go(int page, String id) { open(page, id, false, false); }
    private void open(int page, String id, boolean showFable, boolean cards) {
        boolean leavingSettings = tab == 2;
        panel = null;
        tab = page;
        pool = id;
        fable = showFable;
        section = 0;
        expanded.clear();
        if (cards) expanded.add("wallet");
        if (leavingSettings && page != 2) Sync.fetch(this, "summary", null);
        needsDetails = true;
        render(false);
    }
    private void extra(Store s) {
        if (!needsDetails || tab == 2 || s.session == null) return;
        if (pool.isEmpty() && tab == 0 && s.summary == null && !s.offline) return;
        needsDetails = false;
        if (s.permits("forecast")) Sync.fetch(this, "forecast", null);
        if (!pool.isEmpty()) Sync.fetch(this, "pools/" + pool, null);
        else if (tab == 0 && s.summary != null) {
            for (Quota.Pool p : s.summary.pools) {
                if (s.session.has("detail") || (p.id.equals("codex") && s.session.has("wallet")))
                    Sync.fetch(this, "pools/" + p.id, null);
            }
        }
    }
    private void refresh() {
        lastSync = android.os.SystemClock.elapsedRealtime();
        needsDetails = true;
        Sync.fetch(this, "summary", null);
        render(true);
    }

    private void render(boolean preserve) {
        Store s = Sync.state;
        if (s != null && s.session == null && address != null) {
            connectionStatus.setText(s.message == null ? "" : s.message);
            submit.setEnabled(!Sync.busy());
            submit.setText(Sync.busy() ? "正在连接…" : "连接并同步");
            return;
        }
        // Background widget updates and the minute clock must not replace an active editor.
        if (s != null && panel != null && panel.owner == s.session) return;
        int y = preserve && scroll != null ? scroll.getScrollY() : 0;
        root.removeAllViews();
        actions.removeAllViews();
        if (s == null) { content(); note(body, "正在读取本机缓存…"); return; }
        if (s.session == null) {
            panel = null;
            tab = 0;
            needsDetails = true;
            connectionForm(s);
            return;
        }
        address = tokenField = null;
        connectionStatus = submit = null;
        left = Prefs.left(this);
        extra(s);
        if (tab == 2) {
            panel = new SettingsPanel(this, s.session, section, provider);
            panel.start();
        } else {
            toolbar();
            content();
            if (s.message != null) text(body, s.message, 14, RED);
            if (s.offline) text(body, s.summary == null ? "同步失败 · 请检查网络后重试" :
                    "离线 · 保留 " + Quota.when(s.received) + " 同步的快照", 14, RED);
            if (!pool.isEmpty()) detail(s);
            else if (tab == 0) overview(s);
            else forecast(s, false);
        }
        rule(root);
        LinearLayout nav = box(root, true);
        int[] icons = {R.drawable.ic_overview, R.drawable.ic_calendar, R.drawable.ic_settings};
        for (int i = 0; i < TABS.length; i++) {
            int index = i, color = tab == i ? BLUE : MUTED;
            Button item = button(nav, TABS[i], () -> go(index, ""));
            item.setSelected(tab == i);
            item.setTextSize(12);
            item.setCompoundDrawablesWithIntrinsicBounds(null, icon(icons[i], color), null, null);
            item.setCompoundDrawablePadding(dp(3));
            item.setTextColor(color);
            pad(item, 2, 8);
            stretch(item);
        }
        int target = restoreY > 0 ? restoreY : y;
        restoreY = 0;
        android.widget.ScrollView page = scroll;
        if (target > 0) page.post(() -> page.scrollTo(0, target));
    }

    private void toolbar() {
        LinearLayout controls = actions;
        if (narrow()) {
            controls = box(root, true);
            pad(controls, 12, 4);
            if (pool.isEmpty()) stretch(strong(controls, tab == 0 ? "额度概览" : "重置日历", 16, TEXT));
            else stretch(button(controls, "‹  概览", this::back));
        } else if (!pool.isEmpty()) {
            button(actions, "‹", this::back).setContentDescription("返回概览");
        }
        LinearLayout mode = modes(controls);
        mode.setLayoutParams(new LinearLayout.LayoutParams(dp(116), WRAP));
        Button sync = button(actions, "", this::refresh);
        sync.setCompoundDrawablesWithIntrinsicBounds(null, icon(R.drawable.ic_sync, MUTED), null, null);
        sync.setContentDescription(Sync.busy() ? "同步中" : "同步读数");
        sync.setEnabled(!Sync.busy());
        sync.setAlpha(Sync.busy() ? .45f : 1f);
    }

    LinearLayout modes(LinearLayout row) {
        return segments(row, new String[]{Prefs.mode(false), Prefs.mode(true)}, left ? 1 : 0, index -> {
            if (left == (index == 1)) return;
            left = index == 1;
            Prefs.prefs(this).edit().putBoolean("left", left).apply();
            QuotaWidget.updateAll(this);
            if (panel != null) panel.draw(); else render(true);
        });
    }

    private void connectionForm(Store s) {
        content();
        heading("连接服务器");
        LinearLayout form = card();
        text(form, "服务器地址", 15, TEXT);
        address = input(form, "https://", InputType.TYPE_TEXT_VARIATION_URI);
        gap(form, 10);
        text(form, "服务器 Token", 15, TEXT);
        tokenField = input(form, "请输入服务器 Token", InputType.TYPE_TEXT_VARIATION_PASSWORD);
        connectionStatus = text(form, s.message, 14, RED);
        submit = button(form, "连接并同步", () -> {
            String base, token;
            try { base = Api.base(address.getText().toString()); }
            catch (IllegalArgumentException e) { address.setError("请输入完整 HTTPS 地址，不含账号、查询或片段"); return; }
            try { token = Api.serverToken(tokenField.getText().toString()); }
            catch (IllegalArgumentException e) {
                tokenField.setError("请输入 1 至 256 个可见 ASCII 字符，中间不能有空格");
                return;
            }
            tokenField.setText("");
            Sync.connect(this, base, token);
            render(true);
        });
        primary(submit);
    }

    void pin() {
        AppWidgetManager manager = AppWidgetManager.getInstance(this);
        if (manager.isRequestPinAppWidgetSupported()) button(body, "＋ 添加桌面小组件", () ->
                manager.requestPinAppWidget(new ComponentName(this, QuotaWidget.class), null, null));
        else note(body, "长按桌面空白处，从小组件列表添加 QuotaPace。");
    }

    private void overview(Store s) {
        if (!s.permits("summary") || s.denied.contains("summary")) { note(body, "当前设备没有汇总权限"); return; }
        if (s.summary == null || s.summary.pools.isEmpty()) {
            note(body, Sync.busy() ? "正在获取读数…" : "暂时没有额度读数，点右上角同步重试。");
            return;
        }
        for (Quota.Pool p : s.summary.pools) {
            Store.Detail d = s.detail(p.id, System.currentTimeMillis());
            LinearLayout group = box(body, false);
            pad(group, 0, 12);
            LinearLayout main = box(group, false);
            meter(main, p, p.id, p.label, d, true);
            main.setOnClickListener(v -> go(0, p.id));
            if (d != null) {
                if (p.id.equals("claude")) secondary(group, d);
                if (p.id.equals("codex") && d.wallet != null) wallet(group, d.wallet, true);
                if (s.failed.contains("pools/" + p.id)) note(group, "上次明细 · " + Quota.when(d.received));
            }
            rule(body);
        }
        forecast(s, true);
    }

    private void meter(LinearLayout parent, Quota.Pool p, String id, String label, Store.Detail d, boolean link) {
        LinearLayout top = box(parent, true);
        logo(top, id, 23);
        strong(top, label, 18, TEXT);
        if (link) pad(text(top, "›", 18, MUTED), 9, 0);
        String count = Prefs.counts(this) && d != null && d.accounts != null && link
                ? d.accounts.size() + " 个账号" : "";
        stretch(text(top, count, 13, MUTED));
        strong(top, p.amount(left), 26, TEXT);
        track(parent, p.usedPct, p.expectedUsedPct, null, 17);
        gap(parent, 4);
        LinearLayout meta = box(parent, true);
        pace(meta, p);
        gap(meta, 9);
        stretch(text(meta, p.observation(), 13, MUTED));
        long now = System.currentTimeMillis();
        TextView reset = text(narrow() ? parent : meta, p.reset(left, now), 13, TEXT);
        if (narrow()) reset.setGravity(Gravity.END);
        String state = p.state(now);
        if (!state.isEmpty() && !state.equals("重置待读")) {
            text(parent, state + (!link && p.reason != null ? " · " + p.reason : ""), 13,
                    state.equals("估算") ? MUTED : RED);
        }
    }
    private void pace(LinearLayout row, Quota.Pool p) {
        int color = p.paceUsedPp == null || Quota.rounded(p.paceUsedPp) == 0 ? MUTED : p.paceUsedPp > 0 ? RED : GREEN;
        TextView t = strong(row, Quota.pace(p.paceUsedPp, left), 14, color);
        t.setContentDescription(Quota.explain(p.paceUsedPp));
    }
    private void track(LinearLayout row, Double used, Double expected, Double cap, int height) {
        boolean inline = row.getOrientation() == LinearLayout.HORIZONTAL;
        row.addView(new Track(this, used, expected, cap), new LinearLayout.LayoutParams(
                inline ? 0 : MATCH, dp(height), inline ? 1 : 0));
    }
    private void secondary(LinearLayout parent, Store.Detail d) {
        if (d.fable == null && d.usableFablePct == null) return;
        LinearLayout line = box(parent, true);
        line.setMinimumHeight(dp(48));
        text(line, "Fable", 14, TEXT);
        gap(line, 8);
        if (d.fable != null) {
            track(line, d.fable.usedPct, d.fable.expectedUsedPct, null, 11);
            gap(line, 9);
            pace(line, d.fable);
            gap(line, 9);
            strong(line, d.fable.amount(left), 15, TEXT);
        } else stretch(newSpace(line));
        pad(text(line, d.usable(), 13, MUTED), 6, 0);
        line.setOnClickListener(v -> open(0, "claude", true, false));
    }
    private View newSpace(LinearLayout parent) {
        View space = new View(this);
        parent.addView(space);
        return space;
    }

    private void detail(Store s) {
        long now = System.currentTimeMillis();
        Store.Detail d = s.detail(pool, now);
        Quota.Pool common = s.summary == null ? null : s.summary.pool(pool);
        Quota.Pool shown = fable ? (d == null ? null : d.fable) : common;
        if (shown != null) {
            meter(body, shown, pool, fable ? "Fable" : Quota.label(pool), d, false);
            if (fable) strong(body, "Fable " + d.usable(), 15, TEXT);
            else if (d != null && pool.equals("claude")) secondary(body, d);
        } else if (fable && d != null) strong(body, "Fable " + d.usable(), 17, TEXT);
        else note(body, Sync.busy() ? "正在同步…" : "暂无该供应商的汇总");
        String path = "pools/" + pool;
        if (d != null && d.wallet != null) wallet(body, d.wallet, false);
        else if (pool.equals("codex") && !s.session.has("wallet")) note(body, "未授权钱包");
        LinearLayout title = box(body, true);
        stretch(strong(title, fable ? "Fable 周额度" : "账号用量", 17, TEXT));
        button(title, "管理账号", () -> {
            provider = pool;
            section = 1;
            pool = "";
            tab = 2;
            fable = false;
            expanded.clear();
            render(false);
        });
        if (!s.permits(path) || s.denied.contains(path)) note(body, "当前设备未获明细权限");
        else if (d == null) note(body, Sync.busy() ? "正在获取明细…" : "明细不可用，请同步重试");
        else {
            if (s.failed.contains(path)) note(body, "明细同步失败 · 上次同步 " + Quota.when(d.received));
            if (d.accounts == null) note(body, "未授权账号明细");
            else {
                int count = 0;
                for (Store.Account a : d.accounts) {
                    Store.Window selected = a.week();
                    if (fable) {
                        selected = null;
                        for (Store.Window w : a.windows) if ("fable/7d".equals(w.period)) selected = w;
                        if (selected == null) continue;
                    }
                    account(a, selected, count++);
                }
                if (count == 0) note(body, "暂无账号");
            }
        }
        if (!fable) forecast(s, false);
    }

    private void toggle(String key) {
        if (!expanded.add(key)) expanded.remove(key);
        render(true);
    }
    private void account(Store.Account a, Store.Window w, int index) {
        String key = "a" + index;
        boolean open = expanded.contains(key);
        rule(body);
        LinearLayout row = box(body, true);
        pad(row, 0, 8);
        LinearLayout name = box(row, false);
        stretch(name);
        strong(name, a.label == null ? "账号" : a.label, 15, TEXT);
        String plan = a.plan == null ? "" : a.plan;
        if (w != null && w.weight != null) plan += " · " + java.math.BigDecimal.valueOf(w.weight).stripTrailingZeros().toPlainString() + "×";
        if (!plan.isEmpty()) note(name, plan);
        if (w != null) track(row, w.rawUsedPct, w.rawExpected(), w.capPct, 13);
        pad(strong(row, w == null ? "—" : windowAmount(w), 15, TEXT), 9, 0);
        text(row, open ? "⌄" : "›", 17, MUTED);
        row.setOnClickListener(v -> toggle(key));
        if (!open) return;
        if (a.observedAt != null) note(body, Quota.when(a.observedAt) + " 实测");
        if (a.windows.isEmpty()) note(body, "暂无窗口");
        for (Store.Window window : a.windows) {
            LinearLayout line = box(body, true);
            pad(text(line, window.name(), 14, TEXT), 5, 2);
            track(line, window.rawUsedPct, window.rawExpected(), window.capPct, 13);
            pad(strong(line, windowAmount(window), 14, TEXT), 7, 0);
            text(line, Quota.when(window.resetAt), 13, MUTED);
            text(body, "上限 " + Quota.percent(window.capPct, false) + " · 原始已用 "
                    + Quota.percent(window.rawUsedPct, false) + (window.estimated ? " · 估算" : ""), 12, PURPLE);
        }
        gap(body, 8);
    }
    private String windowAmount(Store.Window w) {
        return (w.estimated && w.usedPct != null ? "≈" : "") + Quota.percent(w.usedPct, left);
    }
    private void wallet(LinearLayout parent, Store.Wallet w, boolean link) {
        gap(parent, 9);
        LinearLayout line = box(parent, true);
        line.setBackground(round(INSET, 10));
        line.setMinimumHeight(dp(45));
        pad(line, 12, 5);
        stretch(strong(line, w.amount(), 14, TEXT));
        boolean open = !link && expanded.contains("wallet");
        text(line, w.cards() + (open ? "  ⌄" : "  ›"), 14, TEXT);
        line.setOnClickListener(v -> { if (link) open(0, "codex", false, true); else toggle("wallet"); });
        if (w.partial) note(parent, "钱包数据不完整");
        if (!open) return;
        if (w.expiries == null || w.expiries.isEmpty()) { note(parent, "暂无到期日"); return; }
        int index = 0;
        for (String iso : w.expiries) {
            long delta = Quota.time(iso) - System.currentTimeMillis();
            String label = Quota.time(iso) == 0 ? "到期时间未知" : Quota.when(iso) + (delta <= 0 ? " 已到期" : " 到期");
            LinearLayout row = box(parent, true);
            stretch(text(row, "重置卡 " + ++index, 14, TEXT));
            text(row, label, 14, delta > 0 && delta <= 7 * DAY ? RED : MUTED);
        }
    }

    private void forecast(Store s, boolean preview) {
        gap(body, 10);
        LinearLayout heading = box(body, true);
        stretch(strong(heading, preview ? "近期重置" : "七天重置预测", 17, TEXT));
        if (preview) button(heading, "未来七天  ›", () -> go(1, ""));
        else note(heading, "按当前用量");
        if (!s.permits("forecast") || s.denied.contains("forecast")) { note(body, "未授权重置日历"); return; }
        if (s.failed.contains("forecast")) note(body, "重置日历同步失败 · 上次同步 " + Quota.when(s.forecastTime));
        if (s.forecast == null) { note(body, Sync.busy() ? "正在同步…" : "暂时没有预测"); return; }
        long now = System.currentTimeMillis();
        Map<String, Double> before = new HashMap<>();
        if (s.summary != null) for (Quota.Pool p : s.summary.pools) before.put(p.id, p.usedPct);
        int shown = 0;
        for (Store.Event e : s.forecast.events) {
            long time = Quota.time(e.at);
            if (time < now || time > now + 7 * DAY || (!pool.isEmpty() && !pool.equals(e.id))) continue;
            LinearLayout line = box(body, true);
            line.setMinimumHeight(dp(48));
            stretch(text(line, Quota.date(time), narrow() ? 12 : 14, MUTED));
            logo(line, e.id, 16);
            stretch(text(line, Quota.label(e.id), narrow() ? 12 : 14, TEXT));
            Double old = before.put(e.id, e.afterUsedPct);
            text(line, Quota.change(old, e.afterUsedPct, left), narrow() ? 13 : 15, TEXT);
            line.setOnClickListener(v -> go(0, e.id));
            if (++shown == 3 && preview) break;
        }
        if (shown == 0) note(body, "此期间没有重置事件");
    }

    void disconnect() {
        new AlertDialog.Builder(this).setTitle("断开连接？")
                .setMessage("将清除本机凭据和缓存。重新连接时，请输入服务器地址和服务器 Token。")
                .setNegativeButton("取消", null).setPositiveButton("断开", (d, w) -> {
                    tab = 0;
                    pool = "";
                    expanded.clear();
                    Sync.disconnect(this);
                }).show();
    }
}
