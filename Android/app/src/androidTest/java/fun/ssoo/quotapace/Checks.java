package fun.ssoo.quotapace;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.text.method.PasswordTransformationMethod;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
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

    private int inputCount(View view) {
        if (view instanceof EditText) return 1;
        int count = 0;
        if (view instanceof ViewGroup group) {
            for (int i = 0; i < group.getChildCount(); i++) count += inputCount(group.getChildAt(i));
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

    private static final String SETTINGS = """
            {"revision":"ui-1","sources":[{"id":"local","name":"本机 Magpie","url":"http://127.0.0.1:3425","prefix":"",
            "enabled":true,"providers":["claude","codex"],"hasKey":false}],"accounts":[{"id":"a1","sourceId":"local",
            "provider":"claude","label":"账号 X","plan":"max","enabled":true,"caps":{"7d":80,"fable/7d":55},"weights":{"7d":5}}],
            "refresh":{"magpieMinutes":10,"geminiMinutes":30,"refreshStale":false,"staleMinutes":30,"geminiEnabled":true}}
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
            check(text(root).contains("连接服务器") && inputCount(root) == 2, "connection screen");
            check((a.getWindow().getAttributes().flags & WindowManager.LayoutParams.FLAG_SECURE) != 0, "screen capture");
            View widget = QuotaWidget.render(c, Sync.state, 123, 150, 155).apply(c, new FrameLayout(c));
            check(text(widget).contains("点按连接"), "signed-out widget");
            TextView field = (TextView) find(root, "https://");
            check(field != null && field.length() == 0, "address must be blank");
            EditText secret = (EditText) find(root, "请输入服务器 Token");
            check(secret.length() == 0 && secret.getTransformationMethod() instanceof PasswordTransformationMethod, "mask");
            check(!secret.isSaveEnabled() && !secret.isImportantForAutofill(), "sensitive field state");
            check((secret.getImeOptions() & EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING) != 0, "keyboard learning");
            View submit = find(root, "连接并同步");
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
            find(root, "连接并同步").performClick();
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

    @Override public void onStart() {
        Bundle result = new Bundle();
        Context c = getTargetContext();
        try {
            Prefs.prefs(c).edit().clear().putBoolean("left", true).putBoolean("left123", false)
                    .putString("fixed123", "codex").commit();
            check(Prefs.left(c) && !Prefs.left(c, 123) && Prefs.fixed(c, 123).equals("codex"), "legacy widget choices");
            check(Prefs.theme(c) == 0 && Prefs.counts(c) && Prefs.interval(c) == 10, "display defaults");
            Prefs.prefs(c).edit().clear().commit();
            String data = """
                {"schemaVersion":1,"revision":"r1","generatedAt":"2026-12-12T08:00:00Z","pools":[
                {"id":"claude","period":"7d","usedPct":72,"paceUsedPp":14,"expectedUsedPct":58,"status":"ok","observedAt":"2026-12-12T07:05:00Z","nextResetAt":"2099-12-12T09:00:00Z","afterUsedPct":25},
                {"id":"codex","period":"7d","usedPct":28,"status":"stale"},
                {"id":"gemini","period":"7d","status":"missing"}]}
                """;
            Store s = firstLaunch(c, data);
            for (int[] size : new int[][]{{150,155},{305,158},{350,300}}) {
                RemoteViews rv = QuotaWidget.render(c, s, 123, size[0], size[1]);
                runOnMainSync(() -> {
                    View v = rv.apply(c, new FrameLayout(c));
                    String content = text(v);
                    check(content.contains("QuotaPace"), "widget brand");
                    check(content.contains("72%") && content.contains("+14%"), "widget usage");
                    check(content.contains("Gemini") == (size[0] > 200), "widget providers");
                    check(content.contains("25%") == (size[1] > 245), "widget reset");
                });
            }
            java.util.concurrent.atomic.AtomicInteger writes = new java.util.concurrent.atomic.AtomicInteger();
            Sync.api = new Api((url, auth, body) -> new Api.Reply(200, switch (url.getPath()) {
                case "/v1/settings" -> {
                    check("Bearer test-device".equals(auth), "settings authorization");
                    if (body != null) {
                        JsonObject request = JsonParser.parseString(body).getAsJsonObject();
                        check(request.get("revision").getAsString().equals("ui-1"), "settings revision");
                        check(request.get("action").getAsString().equals("refresh"), "refresh settings");
                        check(request.getAsJsonObject("refresh").get("magpieMinutes").getAsInt() == 15, "edited interval");
                        writes.incrementAndGet();
                    }
                    yield SETTINGS;
                }
                case "/v1/pools/claude" -> """
                    {"id":"claude","accounts":[],"usableFablePct":20,"fable":{"usedPct":35,"paceUsedPp":-1}}
                    """;
                case "/v1/pools/gemini" -> "{\"id\":\"gemini\",\"accounts\":[]}";
                case "/v1/summary" -> data;
                case "/v1/pools/codex" -> """
                    {"id":"codex","accounts":[{"label":"账号 A","plan":"Pro","windows":[{"period":"5h","usedPct":33,"rawUsedPct":26,"capPct":80}]}],"wallet":{"credits":314,"expiries":[null]}}
                    """;
                case "/v1/forecast" -> "{\"events\":[]}";
                default -> throw new AssertionError(url.getPath());
            }));
            Intent i = new Intent(c, MainActivity.class).putExtra("pool", "codex").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            Activity a = startActivitySync(i);
            settle();
            runOnMainSync(() -> {
                String content = text(a.getWindow().getDecorView());
                brand(a);
                check(content.contains("Codex") && content.contains("账号 A") && content.contains("314"), "detail");
                View decor = a.getWindow().getDecorView();
                find(decor, "概览").performClick();
            });
            settle();
            runOnMainSync(() -> {
                View decor = a.getWindow().getDecorView();
                brand(a);
                check(text(decor).contains("可用 20%") && text(decor).contains("35%")
                        && text(decor).contains("314.00 积分") && text(decor).contains("近期重置"), "overview details");
                find(decor, "剩余").performClick();
                check(text(decor).contains("−14%") && text(decor).contains("75%"), "remaining perspective");
                find(decor, "重置").performClick();
                brand(a);
                check(text(decor).contains("七天重置预测"), "calendar");
                find(decor, "设置").performClick();
            });
            settle();
            runOnMainSync(() -> {
                View decor = a.getWindow().getDecorView();
                brand(a);
                check(text(decor).contains("本机 Magpie"), "loaded server source");
                find(decor, "编辑").performClick();
                check(text(decor).contains("编辑来源") && !text(decor).contains("移除来源"), "local gateway");
                EditText key = (EditText) find(decor, "可选");
                check(key.getTransformationMethod() instanceof PasswordTransformationMethod
                        && !key.isSaveEnabled() && !key.isImportantForAutofill(), "gateway key privacy");
                find(decor, "取消").performClick();
                find(decor, "账号").performClick();
                check(text(decor).contains("账号 X") && text(decor).contains("Fable 周"), "account windows");
                find(decor, "刷新").performClick();
                ((EditText) find(decor, "10")).setText("15");
                find(decor, "保存").performClick();
            });
            settle();
            runOnMainSync(() -> {
                View decor = a.getWindow().getDecorView();
                check(writes.get() == 1 && text(decor).contains("已保存到服务器"), "server save");
                find(decor, "本机").performClick();
                check(text(decor).contains("已连接服务") && !text(decor).contains("test-device")
                        && !text(decor).contains("test-Shared"), "settings");
                a.finish();
            });
            Vault.clear(c);
            check(Vault.read(c).session == null, "clear");
            result.putString("checks", "connection, validation, Keystore, widgets x3, deep link, detail, wallet, perspective, settings, clear passed");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable ex) {
            result.putString("error", android.util.Log.getStackTraceString(ex));
            finish(Activity.RESULT_CANCELED, result);
        }
    }
}