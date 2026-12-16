package fun.ssoo.quotapace;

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
import java.util.HashSet;
import java.util.Set;

public final class MainActivity extends Screen {
    private static final String[] TABS = {"概览", "重置", "设置"};
    private static final long DAY = 86_400_000L;
    private static final long SYNC_INTERVAL = 10 * 60_000L;
    private static final int SETTINGS = 2;
    private int tab, restoreY, returnTab, returnY;
    private String pool = "";
    private boolean left, fable, needsDetails;
    private long lastSync;
    private int section;
    SettingsPanel panel;
    private final Set<String> expanded = new HashSet<>();
    private final Handler clock = new Handler(Looper.getMainLooper());
    private final Runnable redraw = () -> render(true);
    private final Runnable tick = new Runnable() {
        @Override public void run() {
            if (Sync.state != null && Sync.state.session != null && tab != SETTINGS) {
                if (android.os.SystemClock.elapsedRealtime() - lastSync >= SYNC_INTERVAL) refresh();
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
            returnTab = b.getInt("returnTab");
            returnY = b.getInt("returnY");
            fable = b.getBoolean("fable");
            section = b.getInt("section");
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
        b.putInt("returnTab", returnTab);
        b.putInt("returnY", returnY);
        b.putBoolean("fable", fable);
        b.putInt("section", panel == null ? section : panel.section);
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
    @Override protected void onDestroy() {
        clearPanel();
        super.onDestroy();
    }

    private void clearPanel() {
        if (panel != null && panel.removal != null) panel.removal.dismiss();
        panel = null;
    }

    @Override public void onBackPressed() { back(); }
    void back() {
        if (panel != null && panel.cancelEdit()) return;
        if (tab == SETTINGS) closeSettings();
        else if (!pool.isEmpty()) go(tab, "");
        else if (tab != 0) go(0, "");
        else finish();
    }

    void closeSettings() {
        clearPanel();
        tab = returnTab;
        restoreY = returnY;
        needsDetails = true;
        Sync.fetch(this, "summary", null);
        render(false);
    }

    void go(int page, String id) { open(page, id, false, false); }
    private void open(int page, String id, boolean showFable, boolean cards) {
        if (page == SETTINGS) {
            if (tab == SETTINGS) return;
            returnTab = tab;
            returnY = scroll.getScrollY();
            tab = SETTINGS;
            section = 0;
            render(false);
            return;
        }
        if (tab == SETTINGS) Sync.fetch(this, "summary", null);
        clearPanel();
        tab = page;
        pool = id;
        fable = showFable;
        expanded.clear();
        if (cards) expanded.add("wallet");
        needsDetails = true;
        render(false);
    }
    private void extra(Store s) {
        if (!needsDetails || tab == SETTINGS || s.session == null) return;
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
            updateForm(s);
            return;
        }
        // Background widget updates and the minute clock must not replace an active editor.
        if (s != null && panel != null && panel.owner == s.session) return;
        int y = preserve && scroll != null ? scroll.getScrollY() : 0;
        root.removeAllViews();
        actions.removeAllViews();
        if (s == null) { content(); note(body, "正在读取本机缓存…"); return; }
        if (s.session == null) {
            clearPanel();
            tab = 0;
            section = 0;
            restoreY = 0;
            pool = "";
            fable = false;
            expanded.clear();
            needsDetails = true;
            connectionForm(s);
            return;
        }
        address = tokenField = null;
        connectionStatus = submit = null;
        left = Prefs.left(this);
        extra(s);
        if (tab == SETTINGS) {
            panel = new SettingsPanel(this, s.session, section);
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
        if (!pool.isEmpty()) {
            button(actions, narrow() ? "‹" : "‹  " + TABS[tab], this::back)
                    .setContentDescription("返回" + TABS[tab]);
        }
        Button sync = button(actions, "", this::refresh);
        sync.setCompoundDrawablesWithIntrinsicBounds(null, icon(R.drawable.ic_sync, MUTED), null, null);
        sync.setContentDescription(Sync.busy() ? "同步中" : "同步读数");
        sync.setEnabled(!Sync.busy());
        sync.setAlpha(Sync.busy() ? .45f : 1f);
    }

    private void updateForm(Store s) {
        connectionStatus.setText(s.message);
        connectionStatus.setVisibility(s.message == null ? View.GONE : View.VISIBLE);
        boolean busy = Sync.busy();
        submit.setEnabled(!busy);
        submit.setText(busy ? "正在连接…" : "连接服务器");
    }

    private void connectionForm(Store s) {
        content();
        LinearLayout form = card();
        text(form, "服务器地址", 15, TEXT);
        address = input(form, "https://", InputType.TYPE_TEXT_VARIATION_URI);
        gap(form, 10);
        text(form, "服务器 Token", 15, TEXT);
        tokenField = input(form, "请输入服务器 Token", InputType.TYPE_TEXT_VARIATION_PASSWORD);
        connectionStatus = text(form, "", 14, RED);
        gap(form, 14);
        submit = button(form, "连接服务器", () -> {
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
        updateForm(s);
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
            group.setClipChildren(false);
            pad(group, 0, 6);
            LinearLayout main = box(group, false);
            meter(main, p, p.id, p.label, d, true);
            rowAction(main, 6, () -> go(0, p.id));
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
        reading(top, p, 26);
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
    private void reading(LinearLayout row, Quota.Pool p, int size) {
        text(row, Prefs.mode(left), 12, MUTED);
        gap(row, 5);
        strong(row, p.amount(left), size, TEXT);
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
        LinearLayout section = box(parent, false);
        rowAction(section, 6, () -> open(tab, "claude", true, false));
        LinearLayout top = box(section, true);
        strong(top, "Fable", 15, TEXT);
        pad(text(top, "›", 16, MUTED), 9, 0);
        stretch(text(top, d.usable(), 13, MUTED));
        if (d.fable == null) return;
        reading(top, d.fable, 18);
        track(section, d.fable.usedPct, d.fable.expectedUsedPct, null, 12);
        LinearLayout meta = box(section, true);
        pace(meta, d.fable);
        if (d.fable.nextResetAt != null) {
            TextView reset = text(meta, d.fable.reset(left, System.currentTimeMillis()), 13, MUTED);
            stretch(reset);
            reset.setGravity(Gravity.END);
        }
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
        heading(fable ? "Fable 周额度" : "账号用量");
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
        LinearLayout account = box(body, false);
        rowAction(account, 8, () -> toggle(key));
        TextView name = strong(account, a.label, 15, TEXT);
        name.setSaveEnabled(false);
        name.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        if (android.os.Build.VERSION.SDK_INT >= 30) name.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO);
        String plan = a.plan == null ? "" : a.plan.trim();
        if (w != null && w.weight != null) {
            String weight = java.math.BigDecimal.valueOf(w.weight).stripTrailingZeros().toPlainString() + "×";
            plan = plan.isEmpty() ? weight : plan + " · " + weight;
        }
        if (!plan.isEmpty()) note(account, plan);
        LinearLayout row = box(account, true);
        if (w != null) track(row, w.rawUsedPct, w.rawExpected(), w.capPct, 13);
        else stretch(newSpace(row));
        windowReading(row, w, 15);
        text(row, open ? "⌄" : "›", 17, MUTED);
        if (!open) return;
        if (a.observedAt != null) note(body, Quota.when(a.observedAt));
        if (a.windows.isEmpty()) note(body, "暂无窗口");
        for (Store.Window window : a.windows) {
            LinearLayout line = box(body, true);
            pad(text(line, window.name(), 14, TEXT), 5, 2);
            track(line, window.rawUsedPct, window.rawExpected(), window.capPct, 13);
            windowReading(line, window, 14);
            if (!narrow()) text(line, Quota.when(window.resetAt), 13, MUTED);
            else note(body, "重置 " + Quota.when(window.resetAt));
            text(body, "上限 " + Quota.percent(window.capPct, false) + " · 原始已用 "
                    + Quota.percent(window.rawUsedPct, false) + (window.estimated ? " · 估算" : ""), 12, PURPLE);
        }
        gap(body, 8);
    }
    private void windowReading(LinearLayout row, Store.Window w, int size) {
        gap(row, 7);
        if (w != null && w.usedPct != null) text(row, Prefs.mode(left), 12, MUTED);
        String prefix = w != null && w.estimated && w.usedPct != null ? "≈" : "";
        pad(strong(row, w == null ? "—" : prefix + Quota.percent(w.usedPct, left), size, TEXT), 5, 0);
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
        int shown = 0;
        for (Store.Event e : s.forecast.events) {
            long time = Quota.time(e.at);
            if (time < now || time > now + 7 * DAY || (!pool.isEmpty() && !pool.equals(e.id))) continue;
            LinearLayout line = box(body, true);
            if (pool.isEmpty()) rowAction(line, 6, () -> go(tab, e.id));
            else pad(line, 0, 6);
            logo(line, e.id, 20);
            LinearLayout event = box(line, false);
            stretch(event);
            strong(event, Quota.label(e.id), 15, TEXT);
            text(event, Quota.date(time, now), 13, MUTED);
            strong(line, Quota.recovery(e.recoveryPp, left), 17, TEXT);
            if (++shown == 3 && preview) break;
        }
        if (shown == 0) note(body, "此期间没有重置事件");
    }
}
