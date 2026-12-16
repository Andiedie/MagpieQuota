package fun.ssoo.quotapace;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.text.method.PasswordTransformationMethod;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.RemoteViews;
import android.widget.TextView;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;

/** Runs only on a disposable emulator using synthetic responses. */
public final class Checks extends Instrumentation {
    @Override public void onCreate(Bundle args) { start(); }

    private String text(View v) {
        StringBuilder b = new StringBuilder();
        if (v instanceof TextView) b.append(((TextView) v).getText());
        if (v instanceof ViewGroup) {
            ViewGroup g = (ViewGroup) v;
            for (int i = 0; i < g.getChildCount(); i++) {
                View child = g.getChildAt(i);
                if (child.getVisibility() == View.VISIBLE) b.append(text(child));
            }
        }
        return b.toString();
    }

    private void check(boolean ok, String msg) {
        if (!ok) throw new AssertionError(msg);
    }

    private View find(View view, String label) {
        if (view instanceof TextView) {
            TextView t = (TextView) view;
            if (label.contentEquals(t.getText()) || label.equals(String.valueOf(t.getHint()))) return t;
        }
        if (view instanceof ViewGroup) {
            ViewGroup g = (ViewGroup) view;
            for (int i = 0; i < g.getChildCount(); i++) {
                View match = find(g.getChildAt(i), label);
                if (match != null) return match;
            }
        }
        return null;
    }

    private int buttons(View view, String label) {
        if (view instanceof Button button && label.contentEquals(button.getText())) return 1;
        int count = 0;
        if (view instanceof ViewGroup group) {
            for (int i = 0; i < group.getChildCount(); i++) count += buttons(group.getChildAt(i), label);
        }
        return count;
    }

    private void readOnlyMode(View decor) {
        check(buttons(decor, "已用") == 0 && buttons(decor, "剩余") == 0, "mode controls outside device settings");
        check(buttons(decor, "连接服务器") == 0 && buttons(decor, "删除服务器") == 0, "unexpected server action");
    }

    private void selectMode(View decor, boolean left) {
        find(decor, "设置").performClick();
        find(decor, "本机显示").performClick();
        check(buttons(decor, "已用") == 1 && buttons(decor, "剩余") == 1, "one perspective selector");
        check(find(decor, Prefs.mode(Prefs.left(getTargetContext()))).isSelected(), "saved selection");
        find(decor, Prefs.mode(left)).performClick();
        check(find(decor, Prefs.mode(left)).isSelected() && !find(decor, Prefs.mode(!left)).isSelected(), "selection changed");
        check(Prefs.left(getTargetContext()) == left, "perspective saved");
        find(decor, "完成").performClick();
        readOnlyMode(decor);
    }

    private int countViews(View view, Class<?> type) {
        if (type.isInstance(view)) return 1;
        int count = 0;
        if (view instanceof ViewGroup group) {
            for (int i = 0; i < group.getChildCount(); i++) count += countViews(group.getChildAt(i), type);
        }
        return count;
    }

    private void settle() throws Exception {
        for (int round = 0; round < 8; round++) {
            Sync.await();
            waitForIdleSync();
            if (!Sync.busy()) return;
        }
        throw new AssertionError("sync did not settle");
    }

    private void brand(Activity activity) {
        android.widget.ImageView logo = activity.findViewById(R.id.logo);
        TextView name = activity.findViewById(R.id.brandName);
        check(logo.getDrawable() != null && logo.isShown() && name.isShown()
                && "QuotaPace".contentEquals(name.getText()), "brand");
        if (logo.isLaidOut()) check(logo.getRight() <= name.getLeft(), "logo precedes name");
    }

    private static final String EMAIL = "alexandra.verylongaccountname.for.android.detail.123456789@example.org";
    private static final String PLAN = "Pro Annual · Enterprise Development Team International Subscription";
    private static final String SETTINGS = """
            {"revision":"ui-1","sources":[{"id":"local","name":"本机 Magpie","url":"http://127.0.0.1:3425","prefix":"",
            "enabled":true,"providers":["claude","codex"],"hasKey":false}],
            "geminiEnabled":true,"refresh":{"staleMinutes":30}}
            """;

    private Store firstLaunch(Context c, String data) throws Exception {
        Vault.clear(c);
        Sync.state = null;
        Sync.api = new Api((url, auth, body) -> {
            if (url.getPath().equals("/v1/pair")) {
                check(auth == null, "unexpected authorization header");
                JsonObject request = JsonParser.parseString(body).getAsJsonObject();
                check(request.size() == 2 && request.get("device").getAsString().equals("Android"), "device");
                String token = request.get("token").getAsString();
                if (token.equals("test-invalid")) return new Api.Reply(401, "test-invalid");
                check(token.equals("test-Shared"), "server token changed");
                return new Api.Reply(200, """
                    {"token":"test-device","serviceId":"test","scopes":["summary","detail","wallet"],"deviceId":"id"}
                    """);
            }
            if (url.getPath().equals("/v1/forecast")) return new Api.Reply(200, "{\"events\":[]}");
            if (url.getPath().startsWith("/v1/pools/")) return new Api.Reply(200,
                    "{\"id\":\"" + url.getPath().substring(10) + "\",\"accounts\":[]}");
            check(url.getPath().equals("/v1/summary") && body == null && "Bearer test-device".equals(auth), "first sync");
            return new Api.Reply(200, data);
        });
        Intent start = new Intent(c, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
        Activity a = startActivitySync(start);
        Sync.await();
        waitForIdleSync();
        runOnMainSync(() -> {
            View root = a.getWindow().getDecorView();
            brand(a);
            check(buttons(root, "连接服务器") == 1 && countViews(root, Button.class) == 1
                    && countViews(root, EditText.class) == 2, "single connection action");
            check((a.getWindow().getAttributes().flags & WindowManager.LayoutParams.FLAG_SECURE) != 0, "screen capture");
            View widget = QuotaWidget.render(c, Sync.state, 123, 150, 155).apply(c, new FrameLayout(c));
            check(text(widget).contains("连接服务器") && widget.findViewById(R.id.refresh).getVisibility() == View.GONE,
                    "signed-out widget");
            TextView field = (TextView) find(root, "https://");
            check(field != null && field.length() == 0, "address must be blank");
            EditText secret = (EditText) find(root, "请输入服务器 Token");
            check(secret.length() == 0 && secret.getTransformationMethod() instanceof PasswordTransformationMethod, "mask");
            check(!secret.isSaveEnabled() && !secret.isImportantForAutofill(), "sensitive field state");
            check((secret.getImeOptions() & EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING) != 0, "keyboard learning");
            View submit = find(root, "连接服务器");
            field.setText("http://example.org");
            submit.performClick();
            check(field.getError() != null, "insecure address not rejected");
            field.setText("https://example.org");
            submit.performClick();
            check(secret.getError() != null, "empty token not rejected");
            secret.setText("test invalid");
            submit.performClick();
            check(secret.getError() != null, "internal space not rejected");
            secret.setText("test-invalid");
            submit.performClick();
            check(secret.length() == 0, "rejected input retained");
        });
        Sync.await();
        waitForIdleSync();
        check(Vault.read(c).session == null, "rejected credentials saved");
        runOnMainSync(() -> {
            View root = a.getWindow().getDecorView();
            check(text(root).contains("重新连接") && !text(root).contains("test-invalid"), "connection error");
            EditText secret = (EditText) find(root, "请输入服务器 Token");
            secret.setText(" test-Shared ");
            find(root, "连接服务器").performClick();
            check(secret.length() == 0, "input retained");
        });
        // Pair, summary and overview details are scheduled by successive UI callbacks.
        settle();
        Store saved = Vault.read(c);
        check(saved.summary != null && "test-device".equals(saved.session.token), "Keystore round trip");
        check(!Quota.JSON.toJson(saved).contains("test-Shared"), "server token saved");
        String prefs = c.getSharedPreferences("vault", 0).getAll().toString();
        check(!prefs.contains("test-Shared") && !prefs.contains("test-device"), "plaintext");
        runOnMainSync(() -> {
            String content = text(a.getWindow().getDecorView());
            check(content.contains("概览") && !content.contains("test-Shared") && !content.contains("test-device"), "overview");
            a.finish();
        });
        waitForIdleSync();
        Sync.state = null;
        return saved;
    }

    private void removeServer(MainActivity activity, Context c) throws Exception {
        Store original = Sync.state;
        java.util.Map<String, ?> cache = c.getSharedPreferences("vault", 0).getAll();
        java.util.Map<String, ?> display = Prefs.prefs(c).getAll();
        java.util.concurrent.atomic.AtomicInteger calls = new java.util.concurrent.atomic.AtomicInteger();
        Sync.api = new Api((url, auth, body) -> {
            calls.incrementAndGet();
            throw new AssertionError("local action made a request");
        });
        runOnMainSync(() -> {
            View root = activity.getWindow().getDecorView();
            check(buttons(root, "连接服务器") == 0 && buttons(root, "删除服务器") == 1
                    && !text(root).contains("断开") && !text(root).contains("退出"), "one removal action");
            find(root, "删除服务器").performClick();
            AlertDialog dialog = activity.panel.removal;
            check(dialog != null && dialog.isShowing(), "confirmation required");
            String prompt = text(dialog.getWindow().getDecorView());
            check(prompt.contains("只从本机移除") && prompt.contains("不影响服务器和其他设备"), "scope of removal");
            Button cancel = dialog.getButton(AlertDialog.BUTTON_NEGATIVE);
            check("取消".contentEquals(cancel.getText()), "cancel label");
            cancel.performClick();
        });
        waitForIdleSync();
        settle();
        check(Sync.state == original && cache.equals(c.getSharedPreferences("vault", 0).getAll())
                && display.equals(Prefs.prefs(c).getAll()) && calls.get() == 0, "cancel leaves connection intact");
        runOnMainSync(() -> {
            View root = activity.getWindow().getDecorView();
            check(find(root, "本机显示").isSelected(), "cancel stays on device settings");
            find(root, "删除服务器").performClick();
            Button confirm = activity.panel.removal.getButton(AlertDialog.BUTTON_POSITIVE);
            check("删除服务器".contentEquals(confirm.getText()), "confirm label");
            confirm.performClick();
        });
        waitForIdleSync();
        settle();
        check(calls.get() == 0 && c.getSharedPreferences("vault", 0).getAll().isEmpty(), "local removal only");
        check(Sync.state.session == null && Sync.state.summary == null && Sync.state.forecast == null
                && Sync.state.detail("codex", System.currentTimeMillis()) == null, "cached readings removed");
        check(display.equals(Prefs.prefs(c).getAll()), "display choices retained");
        runOnMainSync(() -> {
            View root = activity.getWindow().getDecorView();
            check(buttons(root, "连接服务器") == 1 && buttons(root, "删除服务器") == 0
                    && find(root, "设置") == null && !text(root).contains("example.org"), "back to blank form");
            activity.finish();
        });
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        Context c = getTargetContext();
        try {
            Prefs.prefs(c).edit().clear().putBoolean("left", true).putBoolean("left123", false)
                    .putString("fixed123", "codex").commit();
            check(Prefs.left(c) && !Prefs.left(c, 123) && Prefs.fixed(c, 123).equals("codex"), "legacy widget choices");
            check(Prefs.theme(c) == 0 && Prefs.counts(c), "display defaults");
            Prefs.prefs(c).edit().clear().commit();
            java.time.Instant now = java.time.Instant.now();
            String soon = now.plusSeconds(3600).toString();
            String later = now.plusSeconds(7200).toString();
            String forecast = String.format("""
                    {"events":[{"id":"codex","at":"%s","recoveryPp":9,"afterUsedPct":12},
                    {"id":"claude","at":"%s","recoveryPp":17,"afterUsedPct":25},
                    {"id":"gemini","at":"%s","recoveryPp":99}]}
                    """, later, soon, now.plusSeconds(8 * 86400).toString());
            String data = String.format("""
                {"schemaVersion":1,"revision":"r1","generatedAt":"2026-12-12T08:00:00Z","pools":[
                {"id":"claude","period":"7d","usedPct":72,"paceUsedPp":14,"expectedUsedPct":58,"status":"ok","observedAt":"%s","nextResetAt":"%s","recoveryPp":17,"afterUsedPct":25},
                {"id":"codex","period":"7d","usedPct":28,"status":"stale"},
                {"id":"gemini","period":"7d","status":"missing"}]}
                """, now.minusSeconds(300).toString(), soon);
            Store s = firstLaunch(c, data);
            for (int[] size : new int[][]{{110,110},{150,155},{220,145},{305,158},{350,300}}) {
                RemoteViews rv = QuotaWidget.render(c, s, 123, size[0], size[1]);
                runOnMainSync(() -> {
                    View v = rv.apply(c, new FrameLayout(c));
                    String content = text(v);
                    check(content.contains("QuotaPace"), "widget brand");
                    check(content.contains("已用") && content.contains("72%") && content.contains("+14%"), "widget usage");
                    float density = c.getResources().getDisplayMetrics().density;
                    int width = Math.round(size[0] * density), height = Math.round(size[1] * density);
                    v.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
                            View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY));
                    v.layout(0, 0, width, height);
                    TextView amount = v.findViewById(R.id.amount);
                    check(amount.getWidth() > 0 && amount.getLayout().getEllipsisCount(0) == 0, "widget amount clipped");
                    if (size[0] == 220) check(text(v.findViewById(R.id.title)).contains("已用"), "shared widget mode");
                    else check(content.contains("已用72%"), "inline widget mode");
                    check(content.contains("Gemini") == (size[0] > 200), "widget providers");
                    check(!content.contains("25%") && !content.contains("→"), "widget hides balance");
                    check(content.contains("重置 -17%") == (size[1] > 245 || size[0] == 150), "widget reset");
                });
            }
            java.util.concurrent.atomic.AtomicInteger writes = new java.util.concurrent.atomic.AtomicInteger();
            Sync.api = new Api((url, auth, body) -> new Api.Reply(200, switch (url.getPath()) {
                case "/v1/settings" -> {
                    check("Bearer test-device".equals(auth), "settings authorization");
                    if (body != null) {
                        JsonObject request = JsonParser.parseString(body).getAsJsonObject();
                        int n = writes.incrementAndGet();
                        JsonObject expected = JsonParser.parseString(n == 1
                                ? "{\"revision\":\"ui-1\",\"action\":\"gemini\",\"enabled\":false}"
                                : "{\"revision\":\"ui-2\",\"action\":\"refresh\",\"refresh\":{\"staleMinutes\":15}}")
                                .getAsJsonObject();
                        check(request.equals(expected), "unexpected settings write");
                    }
                    String current = SETTINGS.replace("ui-1", "ui-" + (writes.get() + 1));
                    if (writes.get() >= 1) current = current.replace("\"geminiEnabled\":true", "\"geminiEnabled\":false");
                    if (writes.get() == 2) current = current.replace("\"staleMinutes\":30", "\"staleMinutes\":15");
                    yield current;
                }
                case "/v1/pools/claude" -> """
                    {"id":"claude","accounts":[],"usableFablePct":20,"fable":{"usedPct":28,"paceUsedPp":-26}}
                    """;
                case "/v1/pools/gemini" -> "{\"id\":\"gemini\",\"accounts\":[]}";
                case "/v1/summary" -> data;
                case "/v1/pools/codex" -> String.format("""
                    {"id":"codex","accounts":[{"label":"账号 A","email":"%s","plan":"%s","observedAt":"%s","windows":[
                    {"period":"7d","usedPct":33,"rawUsedPct":26,"expectedUsedPct":50,"weight":5,"capPct":80},
                    {"period":"5h","usedPct":45,"rawUsedPct":36,"capPct":80}]},
                    {"label":"账号 B","windows":[]}],"wallet":{"credits":314,"expiries":[null]}}
                    """, EMAIL, PLAN, now.minusSeconds(300).toString());
                case "/v1/forecast" -> forecast;
                default -> throw new AssertionError(url.getPath());
            }));
            Intent i = new Intent(c, MainActivity.class).putExtra("pool", "codex").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            Activity a = startActivitySync(i);
            settle();
            runOnMainSync(() -> {
                String content = text(a.getWindow().getDecorView());
                brand(a);
                View decor = a.getWindow().getDecorView();
                readOnlyMode(decor);
                check(content.contains("已用28%"), "detail perspective label");
                check(content.contains("Codex") && content.contains("账号 B") && content.contains("314"), "detail");
                check(!content.contains("管理账号") && countViews(decor, EditText.class) == 0, "read-only account detail");
                check(!content.contains("账号 A") && content.contains(EMAIL), "prefer email over label");
                TextView email = (TextView) find(decor, EMAIL);
                TextView plan = (TextView) find(decor, PLAN + " · 5×");
                for (TextView line : new TextView[]{email, plan}) {
                    check(line != null && line.getLayout() != null && line.getLineCount() > 0, "account layout");
                    int last = line.getLineCount() - 1;
                    check(line.getLayout().getEllipsisCount(last) == 0
                            && line.getLayout().getLineEnd(last) == line.length(), "account text clipped");
                }
                check(!email.isSaveEnabled() && !email.isImportantForAutofill(), "email view privacy");
                check(!Quota.JSON.toJson(Sync.state).contains(EMAIL), "email in snapshot");
                View widget = QuotaWidget.render(c, Sync.state, 123, 350, 300).apply(c, new FrameLayout(c));
                check(!text(widget).contains(EMAIL), "email in widget");
                ((View) email.getParent()).performClick();
                check(text(decor).contains("上限 80%") && text(decor).contains("5 小时"), "account windows");
                check(!text(decor).contains("实测") && text(decor).contains("分钟前"), "account observation");
                check(text(decor).contains("已用33%") && text(decor).contains("已用45%"), "window labels");
                selectMode(decor, true);
                check(text(decor).contains(EMAIL) && text(decor).contains("剩余67%")
                        && text(decor).contains("剩余55%"), "settings preserve expanded detail");
                selectMode(decor, false);
                find(decor, "概览").performClick();
            });
            settle();
            runOnMainSync(() -> {
                View decor = a.getWindow().getDecorView();
                brand(a);
                String overview = text(decor);
                check(!overview.contains("实测") && overview.contains("读数延迟") && overview.contains("暂无读数"),
                        "relative readings retain warnings");
                check(overview.contains("可用 20%") && overview.contains("已用28%") && overview.contains("已用72%")
                        && overview.contains("314.00 积分") && overview.contains("近期重置"), "overview details");
                check(overview.contains("重置 -17%") && find(decor, "-17%") != null
                        && !overview.contains("→") && !overview.contains("25%"), "recovery, no balance");
                check(find(decor, "28%").getParent() != find(decor, "−26%").getParent()
                        && countViews(decor, Track.class) >= 4, "Fable amount and pace on separate lines");
                readOnlyMode(decor);
                Prefs.prefs(c).edit().putBoolean("left124", false).apply();
                selectMode(decor, true);
                check(text(decor).contains("−14%") && text(decor).contains("剩余28%")
                        && text(decor).contains("重置 +17%") && find(decor, "+17%") != null, "remaining perspective");
                View widget = QuotaWidget.render(c, Sync.state, 123, 350, 300).apply(c, new FrameLayout(c));
                check(text(widget).contains("剩余28%") && text(widget).contains("重置 +17%"), "widget perspective");
                View fixed = QuotaWidget.render(c, Sync.state, 124, 350, 300).apply(c, new FrameLayout(c));
                check(text(fixed).contains("已用72%") && text(fixed).contains("重置 -17%"), "widget override");
                find(decor, "重置").performClick();
                readOnlyMode(decor);
                brand(a);
                String list = text(decor);
                check(list.contains("七天重置预测") && list.contains("Claude") && list.contains("Codex")
                        && list.contains("+17%") && list.indexOf("+17%") < list.indexOf("+9%")
                        && !list.contains("99%") && !list.contains("→") && !list.contains("75%")
                        && countViews(decor, Track.class) == 0, "chronological list without chart");
                View event = (View) find(decor, "+17%").getParent();
                check(event.isClickable() && event.getBackground() != null && event.getPaddingLeft() > 0
                        && event.getPaddingRight() == event.getPaddingLeft(), "padded reset highlight");
                event.performClick();
                readOnlyMode(decor);
                check(find(decor, "重置").isSelected() && text(decor).contains("账号用量"), "detail in reset tab");
                ((MainActivity) a).back();
                check(text(decor).contains("七天重置预测") && !text(decor).contains("账号用量"), "back to list");
                selectMode(decor, false);
                check(find(decor, "重置").isSelected() && !find(decor, "设置").isSelected()
                        && !find(decor, "概览").isSelected(), "return to reset tab");
                check(find(decor, "-17%") != null && find(decor, "-9%") != null, "used recovery");
                find(decor, "设置").performClick();
            });
            settle();
            runOnMainSync(() -> {
                View decor = a.getWindow().getDecorView();
                brand(a);
                readOnlyMode(decor);
                check(text(decor).contains("本机 Magpie"), "loaded server source");
                find(decor, "编辑").performClick();
                check(text(decor).contains("编辑来源") && !text(decor).contains("移除来源"), "local gateway");
                EditText key = (EditText) find(decor, "可选");
                check(key.getTransformationMethod() instanceof PasswordTransformationMethod
                        && !key.isSaveEnabled() && !key.isImportantForAutofill(), "gateway key privacy");
                find(decor, "取消").performClick();
                check(find(decor, "账号") == null && find(decor, "账号与额度") == null, "account editor removed");
                check(!((View) find(decor, "Claude").getParent()).isClickable(), "source has no editor shortcut");
                View gemini = find(decor, "Gemini CLI");
                ViewGroup source = (ViewGroup) gemini.getParent();
                source.getChildAt(source.getChildCount() - 1).performClick();
            });
            settle();
            runOnMainSync(() -> {
                View decor = a.getWindow().getDecorView();
                check(writes.get() == 1 && text(decor).contains("已保存到服务器"), "Gemini source saved");
                find(decor, "自动刷新").performClick();
                readOnlyMode(decor);
                check(countViews(decor, EditText.class) == 1 && countViews(decor, android.widget.Switch.class) == 0,
                        "only one refresh input");
                check(text(decor).contains("账号状态超过30分钟时刷新"), "refresh threshold");
                EditText age = (EditText) find(decor, "30");
                check(age.getInputType() == android.text.InputType.TYPE_CLASS_NUMBER, "integer input");
                for (String invalid : new String[]{"", "0", "1441"}) {
                    age.setText(invalid);
                    find(decor, "保存").performClick();
                    check(writes.get() == 1 && age.isEnabled(), "invalid age cannot submit");
                }
                age.setText("15");
                find(decor, "保存").performClick();
            });
            settle();
            runOnMainSync(() -> {
                View decor = a.getWindow().getDecorView();
                check(writes.get() == 2 && text(decor).contains("已保存到服务器")
                        && text(decor).contains("账号状态超过15分钟时刷新"), "server save");
                find(decor, "本机显示").performClick();
                check(!text(decor).contains("同步间隔") && !text(decor).contains("邮箱")
                        && text(decor).contains("显示账号数"), "device preferences");
                check(text(decor).contains("最近同步") && text(decor).contains("删除服务器")
                        && !text(decor).contains("标识") && !text(decor).contains("生成时间")
                        && !text(decor).contains("权限") && !text(decor).contains("test-device")
                        && !text(decor).contains("test-Shared"), "settings");
                find(decor, "剩余").performClick();
                a.finish();
            });
            waitForIdleSync();
            MainActivity reopened = (MainActivity) startActivitySync(new Intent(c, MainActivity.class)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            settle();
            runOnMainSync(() -> {
                View root = reopened.getWindow().getDecorView();
                check(text(root).contains("剩余28%") && !Prefs.left(c, 124), "mode after reopening");
                find(root, "设置").performClick();
                find(root, "本机显示").performClick();
                check(find(root, "剩余").isSelected(), "saved mode selected after reopening");
            });
            settle();
            removeServer(reopened, c);
            result.putString("checks", "connection, validation, Keystore, widgets x5, deep link, read-only email, wallet, Fable, saved perspective, reset list, sources, refresh, cancel and confirm local removal passed");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable ex) {
            result.putString("error", android.util.Log.getStackTraceString(ex));
            finish(Activity.RESULT_CANCELED, result);
        }
    }
}
