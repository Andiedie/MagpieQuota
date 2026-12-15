package fun.ssoo.quotapace;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.RemoteViews;
import android.widget.TextView;
import java.util.Arrays;

/** Runs only on a disposable emulator. No network or invitation needed. */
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

    private void firstLaunch(Context c) throws Exception {
        Vault.clear(c);
        Sync.state = null;
        Intent start = new Intent(c, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
        Activity a = startActivitySync(start);
        Sync.await();
        waitForIdleSync();
        runOnMainSync(() -> {
            View root = a.getWindow().getDecorView();
            check(text(root).contains("首次连接"), "pairing screen");
            TextView field = (TextView) find(root, "https://");
            check(field != null && field.length() == 0, "address must be blank");
            field.setText("http://example.org");
            find(root, "配对并同步").performClick();
            check(field.getError() != null, "insecure address not rejected");
            field.setText("https://example.org");
            find(root, "配对并同步").performClick();
            TextView code = (TextView) find(root, "16 位字母和数字，可带短横线");
            check(code.getError() != null, "empty code not rejected");
            a.finish();
        });
        waitForIdleSync();
        Sync.state = null;
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        Context c = getTargetContext();
        try {
            firstLaunch(c);
            Prefs.prefs(c).edit().clear().commit();
            Store s = new Store();
            s.session = new Api.Session();
            s.session.base = "https://example.org";
            s.session.token = "local-test";
            s.session.scopes = Arrays.asList("summary", "detail", "wallet");
            String data = """
                {"schemaVersion":1,"revision":"r1","generatedAt":"2026-12-12T08:00:00Z","pools":[
                {"id":"claude","period":"7d","usedPct":72,"paceUsedPp":14,"expectedUsedPct":58,"status":"ok","observedAt":"2026-12-12T07:05:00Z","nextResetAt":"2099-12-12T09:00:00Z","afterUsedPct":25},
                {"id":"codex","period":"7d","usedPct":28,"status":"stale"},
                {"id":"gemini","period":"7d","status":"missing"}]}
                """;
            s.summary = Quota.summary(data);
            Vault.write(c, s);
            check(Vault.read(c).session.token.equals(s.session.token), "Keystore round trip");
            check(!c.getSharedPreferences("vault", 0).getAll().toString().contains(s.session.token), "plaintext");
            for (int[] size : new int[][]{{150,155},{305,158},{350,300}}) {
                RemoteViews rv = QuotaWidget.render(c, s, 123, size[0], size[1]);
                runOnMainSync(() -> {
                    View v = rv.apply(c, new FrameLayout(c));
                    String content = text(v);
                    check(content.contains("72%") && content.contains("+14%"), content);
                    check(content.contains("Gemini") == (size[0] > 200), content);
                    check(content.contains("25%") == (size[1] > 245), content);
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
                check(content.contains("Codex") && content.contains("账号 A") && content.contains("314"), content);
                View decor = a.getWindow().getDecorView();
                find(decor, "概览").performClick();
                find(decor, "切到剩余").performClick();
                check(text(decor).contains("−14%") && text(decor).contains("75%"), "remaining perspective");
                find(decor, "设置").performClick();
                check(text(decor).contains("已连接服务"), "settings");
                a.finish();
            });
            Vault.clear(c);
            check(Vault.read(c).session == null, "clear");
            result.putString("checks", "pairing, validation, Keystore, widgets x3, deep link, detail, wallet, perspective, settings, clear passed");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable ex) {
            result.putString("error", android.util.Log.getStackTraceString(ex));
            finish(Activity.RESULT_CANCELED, result);
        }
    }
}
