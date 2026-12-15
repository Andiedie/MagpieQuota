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
import android.view.inputmethod.EditorInfo;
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
    private int tab, restoreY;
    private String pool = "";
    private boolean left;
    private final Set<String> expanded = new HashSet<>();
    private final Handler clock = new Handler(Looper.getMainLooper());
    private final Runnable redraw = () -> render(true);
    private final Runnable tick = new Runnable() {
        @Override public void run() {
            if (Sync.state != null && Sync.state.session != null) render(true);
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
    private void back() { if (!pool.isEmpty() || tab != 0) go(0, ""); else finish(); }
    private void go(int page, String id) {
        tab = page;
        pool = id;
        expanded.clear();
        extra();
        render(false);
    }
    private void extra() {
        if (!pool.isEmpty()) Sync.fetch(this, "pools/" + pool, null);
        if (tab == 1 || !pool.isEmpty()) Sync.fetch(this, "forecast", null);
    }
    private void refresh() {
        Sync.fetch(this, "summary", null);
        extra();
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
        int y = preserve && scroll != null ? scroll.getScrollY() : 0;
        root.removeAllViews();
        if (s == null) { content(); heading("QuotaPace"); note(body, "正在读取本机缓存…"); return; }
        if (s.session == null) { connectionForm(s); return; }
        address = tokenField = null;
        connectionStatus = submit = null;
        left = Prefs.left(this);
        LinearLayout bar = box(root, true);
        pad(bar, 10, 4);
        if (!pool.isEmpty()) button(bar, "‹", this::back).setContentDescription("返回概览");
        String title = pool.isEmpty() ? (tab == 0 ? "QuotaPace" : tab == 1 ? "重置日历" : "设置")
                : Track.symbol(pool) + Quota.label(pool);
        TextView name = text(bar, title, 22, TEXT);
        pad(name, 8, 0);
        stretch(name);
        Button sync = button(bar, Sync.busy() ? "同步中…" : "↻ 同步", this::refresh);
        sync.setEnabled(!Sync.busy());
        content();
        if (s.message != null) text(body, s.message, 14, RED);
        if (s.offline) text(body, s.summary == null ? "同步失败 · 请检查网络后重试" :
                "离线 · 保留 " + Quota.when(s.received) + " 同步的快照", 14, RED);
        if (!pool.isEmpty()) detail(s);
        else if (tab == 0) overview(s);
        else if (tab == 1) forecast(s);
        else settings(s);
        LinearLayout nav = box(root, true);
        nav.setBackgroundColor(CARD);
        for (int i = 0; i < TABS.length; i++) {
            int index = i;
            Button item = button(nav, TABS[i], () -> go(index, ""));
            stretch(item);
            item.setTextColor(tab == i ? GREEN : MUTED);
            if (tab == i) item.setBackground(round(0xff304750, 14));
        }
        int target = restoreY > 0 ? restoreY : y;
        restoreY = 0;
        android.widget.ScrollView page = scroll;
        if (target > 0) page.post(() -> page.scrollTo(0, target));
    }

    private EditText input(LinearLayout parent, String hint, int type) {
        EditText field = new EditText(this);
        field.setSingleLine();
        field.setHint(hint);
        field.setTextSize(16);
        field.setInputType(InputType.TYPE_CLASS_TEXT | type | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        field.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        field.setSaveEnabled(false);
        field.setMinHeight(dp(52));
        parent.addView(field, MATCH, WRAP);
        return field;
    }
    private void connectionForm(Store s) {
        content();
        pad(text(body, "QuotaPace", 31, TEXT), 0, 22);
        note(body, "连接你的额度服务，查看周用量、配速和下一次重置。");
        heading("连接服务器");
        LinearLayout form = card();
        text(form, "服务器地址", 15, TEXT);
        address = input(form, "https://", InputType.TYPE_TEXT_VARIATION_URI);
        text(form, "服务器 Token", 15, TEXT);
        tokenField = input(form, "请输入服务器 Token", InputType.TYPE_TEXT_VARIATION_PASSWORD);
        tokenField.setImeOptions(EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING | EditorInfo.IME_ACTION_DONE);
        if (android.os.Build.VERSION.SDK_INT >= 30)
            tokenField.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO);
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
        note(body, "请先核对服务器地址。服务器 Token 区分大小写，可重复使用。本机仅保存服务器签发的设备凭据。");
    }

    private void overview(Store s) {
        String mode = Prefs.mode(left);
        LinearLayout row = box(body, true);
        stretch(text(row, "周额度 · " + mode, 18, TEXT));
        button(row, "切到" + Prefs.mode(!left), this::toggleMode);
        if (!s.permits("summary") || s.denied.contains("summary")) { note(body, "当前设备没有汇总权限"); return; }
        if (s.summary == null || s.summary.pools.isEmpty()) {
            note(body, Sync.busy() ? "正在获取读数…" : "暂时没有额度读数，点右上角同步重试。");
            return;
        }
        for (Quota.Pool p : s.summary.pools) {
            LinearLayout card = card();
            LinearLayout first = box(card, true);
            stretch(text(first, Track.symbol(p.id) + p.label + "  ›", 18, TEXT));
            text(first, p.amount(left), 26, TEXT);
            track(card, p.usedPct, p.expectedUsedPct, null);
            LinearLayout line = box(card, true);
            stretch(text(line, "读数 " + Quota.when(p.observedAt) + "  " + p.state(System.currentTimeMillis()), 13, MUTED));
            pace(line, p);
            note(card, reset(p));
            card.setOnClickListener(v -> go(0, p.id));
        }
        note(body, "进度条始终显示已用量，细线是匀速位置。红色表示用得快，绿色表示有富余。");
        pin();
    }
    private String reset(Quota.Pool p) {
        if (Quota.time(p.nextResetAt) <= 0) return "下次重置 —";
        if (Quota.time(p.nextResetAt) <= System.currentTimeMillis()) return "重置时间已过，等待新读数";
        return Quota.when(p.nextResetAt) + " 重置后，预计" + Prefs.mode(left) + " " + Quota.percent(p.afterUsedPct, left);
    }
    private void pace(LinearLayout l, Quota.Pool p) {
        TextView t = text(l, Quota.pace(p.paceUsedPp, left), 17, Track.paceColor(p.paceUsedPp));
        t.setContentDescription(Quota.explain(p.paceUsedPp));
    }
    private void track(LinearLayout l, Double used, Double expected, Double cap) {
        l.addView(new Track(this, used, expected, cap), MATCH, dp(20));
    }
    private void pin() {
        AppWidgetManager manager = AppWidgetManager.getInstance(this);
        if (manager.isRequestPinAppWidgetSupported()) button(body, "＋ 添加桌面小组件", () ->
                manager.requestPinAppWidget(new ComponentName(this, QuotaWidget.class), null, null));
        else note(body, "长按桌面空白处，从小组件列表添加 QuotaPace。");
    }

    private void detail(Store s) {
        Quota.Pool p = s.summary == null ? null : s.summary.pool(pool);
        if (p != null) {
            LinearLayout top = box(body, true);
            stretch(text(top, "周额度" + Prefs.mode(left) + "    读数 " + Quota.when(p.observedAt), 14, MUTED));
            text(top, p.amount(left), 33, TEXT);
            track(body, p.usedPct, p.expectedUsedPct, null);
            LinearLayout line = box(body, true);
            stretch(text(line, Quota.explain(p.paceUsedPp), 14, MUTED));
            pace(line, p);
            note(body, reset(p));
            String status = p.state(System.currentTimeMillis());
            if (!status.isEmpty()) text(body, status + (p.reason == null ? "" : " · " + p.reason), 14, RED);
        } else note(body, "暂无该供应商的汇总");
        String path = "pools/" + pool;
        heading("账号用量");
        if (!s.permits(path) || s.denied.contains(path)) note(body, "当前设备未获明细权限");
        else if (s.detail == null || !pool.equals(s.detail.id) || System.currentTimeMillis() - s.detailTime >= DAY) {
            note(body, Sync.busy() ? "正在获取明细…" : "明细不可用，请同步重试");
        } else {
            if (s.failed.contains(path)) note(body, "明细同步失败 · 上次同步 " + Quota.when(s.detailTime));
            Store.Detail d = s.detail;
            if (d.accounts == null || d.accounts.isEmpty()) note(body, s.session.has("detail") ? "暂无账号" : "未授权账号明细");
            else {
                int i = 0;
                for (Store.Account a : d.accounts) account(a, i++);
                note(body, "进度条显示原始已用量，灰线标出匀速位置，紫线标出自设上限。");
                if (pool.equals("claude") && d.usableFablePct != null) {
                    text(body, "Fable 实际可用 " + Quota.percent(d.usableFablePct, false), 15, TEXT);
                    note(body, "已计入通用周额度对 Fable 的限制。");
                }
            }
            if (d.wallet != null) wallet(d.wallet);
            else if (pool.equals("codex") && !s.session.has("wallet")) note(body, "未授权钱包");
        }
        forecast(s);
    }
    private boolean disclosure(LinearLayout parent, String key, String title, String amount) {
        boolean open = expanded.contains(key);
        LinearLayout row = box(parent, true);
        row.setMinimumHeight(dp(48));
        stretch(text(row, title, 16, TEXT));
        text(row, amount + (open ? "   ﹀" : "   ›"), 16, TEXT);
        row.setOnClickListener(v -> {
            if (!expanded.add(key)) expanded.remove(key);
            render(true);
        });
        return open;
    }
    private void account(Store.Account a, int index) {
        LinearLayout card = card();
        Store.Window w = a.week();
        String title = a.label == null ? "账号" : a.label;
        if (a.plan != null && !a.plan.isEmpty()) title += "\n" + a.plan;
        if (!disclosure(card, "a" + index, title, w == null ? "—" : windowAmount(w))) return;
        if (a.windows.isEmpty()) note(card, "暂无窗口");
        for (Store.Window window : a.windows) {
            LinearLayout line = box(card, true);
            stretch(text(line, window.name(), 15, TEXT));
            text(line, Prefs.mode(left) + " " + windowAmount(window), 15, TEXT);
            track(card, window.rawUsedPct, window.rawExpected(), window.capPct);
            note(card, "重置 " + Quota.when(window.resetAt) + (window.estimated ? " · 估算" : ""));
            text(card, "上限 " + Quota.percent(window.capPct, false) + " · 原始已用 " + Quota.percent(window.rawUsedPct, false), 12, PURPLE);
        }
    }
    private String windowAmount(Store.Window w) {
        return (w.estimated && w.usedPct != null ? "≈" : "") + Quota.percent(w.usedPct, left);
    }
    private void wallet(Store.Wallet w) {
        LinearLayout card = card();
        if (!disclosure(card, "wallet", "积分余额", w.credits == null ? "—" :
                java.text.NumberFormat.getNumberInstance().format(w.credits))) return;
        if (w.expiries == null || w.expiries.isEmpty()) { note(card, "暂无到期日"); return; }
        for (String iso : w.expiries) {
            long delta = Quota.time(iso) - System.currentTimeMillis();
            String label = Quota.time(iso) == 0 ? "—" : delta <= 0 ? "已到期" : delta <= 7 * DAY ? "七天内到期" : "到期";
            text(card, Quota.when(iso) + "  " + label, 14, delta > 0 && delta <= 7 * DAY ? RED : MUTED);
        }
    }
    private void forecast(Store s) {
        heading("未来七天");
        if (!s.permits("forecast") || s.denied.contains("forecast")) { note(body, "未授权重置日历"); return; }
        if (s.failed.contains("forecast")) note(body, "重置日历同步失败 · 上次同步 " + Quota.when(s.forecastTime));
        if (s.forecast == null) { note(body, Sync.busy() ? "正在同步…" : "暂时没有预测"); return; }
        long now = System.currentTimeMillis();
        int shown = 0;
        for (Store.Event e : s.forecast.events) {
            long time = Quota.time(e.at);
            if (time < now || time > now + 7 * DAY || (!pool.isEmpty() && !pool.equals(e.id))) continue;
            LinearLayout card = card();
            LinearLayout line = box(card, true);
            stretch(text(line, Quota.when(time), 17, TEXT));
            text(line, Quota.pace(e.recoveryPp, !left), 16, GREEN);
            note(card, Quota.label(e.id) + "   ·   重置后" + Prefs.mode(left) + " " + Quota.percent(e.afterUsedPct, left));
            card.setOnClickListener(v -> go(0, e.id));
            shown++;
        }
        note(body, shown == 0 ? "此期间没有重置事件" : "按此后不再消耗估算，时间以本地时区显示。");
    }
    private void toggleMode() {
        Prefs.prefs(this).edit().putBoolean("left", !left).apply();
        QuotaWidget.updateAll(this);
        render(true);
    }
    private void settings(Store s) {
        heading("额度视角");
        LinearLayout group = card();
        LinearLayout modes = box(group, true);
        for (boolean remaining : new boolean[]{false, true}) {
            Button choice = button(modes, Prefs.mode(remaining), () -> { if (left != remaining) toggleMode(); });
            stretch(choice);
            if (left == remaining) choice.setBackground(round(LINE, 12));
        }
        note(group, "仅影响百分比和配速符号，进度条始终表示已用量。长按桌面组件可单独设置。");
        pin();
        heading("已连接服务");
        LinearLayout service = card();
        text(service, s.session.base, 16, TEXT);
        note(service, "标识  " + s.session.serviceId);
        note(service, "汇总 " + permission(s, "summary") + "   明细 " + permission(s, "detail") + "   钱包 " + permission(s, "wallet"));
        note(service, "最近同步  " + Quota.when(s.received));
        if (s.summary != null) {
            note(service, "生成时间  " + Quota.when(s.summary.generatedAt));
            for (Quota.Pool p : s.summary.pools) note(service, p.label + "  读数 " + Quota.when(p.observedAt)
                    + " · 检查 " + Quota.when(p.checkedAt));
        }
        Button forget = button(body, "断开并清除本机数据", () -> new AlertDialog.Builder(this)
                .setTitle("断开连接？").setMessage("将清除本机凭据和缓存。重新连接时，请输入服务器地址和服务器 Token。")
                .setNegativeButton("取消", null).setPositiveButton("断开", (d, w) -> {
                    tab = 0;
                    pool = "";
                    expanded.clear();
                    Sync.disconnect(this);
                }).show());
        forget.setTextColor(RED);
        note(body, "QuotaPace · 只读客户端");
    }
    private String permission(Store s, String scope) { return s.session.has(scope) ? "✓" : "未授权"; }
}
