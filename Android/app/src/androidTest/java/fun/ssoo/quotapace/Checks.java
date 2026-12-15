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
            check(url.getPath().equals("/v1/summary") && body == null && "Bearer test-device".equals(auth), "first sync");
            return new Api.Reply(200, data);
        });
        Intent start = new Intent(c, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
        Activity a = startActivitySync(start);
        Sync.await();
        waitForIdleSync();
        runOnMainSync(() -> {
            View root = a.getWindow().getDecorView();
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
        // The successful exchange schedules the first summary from its UI callback.
        Sync.await();
        waitForIdleSync();
        Sync.await();
        waitForIdleSync();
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
                    check(content.contains("72%") && content.contains("+14%"), "widget usage");
                    check(content.contains("Gemini") == (size[0] > 200), "widget providers");
                    check(content.contains("25%") == (size[1] > 245), "widget reset");
                });
            }
            Sync.api = new Api((url, auth, body) -> new Api.Reply(200, switch (url.getPath()) {
                case "/v1/summary" -> data;
                case "/v1/pools/codex" -> """
                    {"id":"codex","accounts":[{"label":"账号 A","plan":"Pro","windows":[{"period":"5h","usedPct":33,"rawUsedPct":26,"capPct":80}]}],"wallet":{"credits":314,"expiries":[null]}}
                    """;
                case "/v1/forecast" -> "{\"events\":[]}";
                default -> throw new AssertionError(url.getPath());
            }));
            Intent i = new Intent(c, MainActivity.class).putExtra("pool", "codex").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            Activity a = startActivitySync(i);
            Sync.await();
            waitForIdleSync();
            runOnMainSync(() -> {
                String content = text(a.getWindow().getDecorView());
                check(content.contains("Codex") && content.contains("账号 A") && content.contains("314"), "detail");
                View decor = a.getWindow().getDecorView();
                find(decor, "概览").performClick();
                find(decor, "切到剩余").performClick();
                check(text(decor).contains("−14%") && text(decor).contains("75%"), "remaining perspective");
                find(decor, "设置").performClick();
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
