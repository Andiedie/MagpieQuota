package fun.ssoo.quotapace;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Network and Keystore operations are serialized. Published snapshots are never mutated. */
final class Sync {
    static Api api = new Api();
    private static final ExecutorService queue = Executors.newSingleThreadExecutor();
    private static final Handler ui = new Handler(Looper.getMainLooper());
    private static final Map<String, List<Runnable>> pending = new HashMap<>();
    static volatile Store state;
    static Runnable listener;

    static void await() throws Exception { queue.submit(() -> {}).get(); }
    static boolean busy() { synchronized (pending) { return !pending.isEmpty(); } }

    private interface Task { Store run(Store state) throws Exception; }

    static void load(Context c, Runnable done) { enqueue(c, "local", null, done); }
    static void fetch(Context c, String path, Runnable done) {
        enqueue(c, path, s -> {
            s.refresh(api, path, System.currentTimeMillis());
            return s;
        }, done);
    }

    static void connect(Context c, String base, String serverToken) {
        enqueue(c, "pair", old -> {
            Store fresh = new Store();
            fresh.session = api.pair(base, serverToken);
            return fresh;
        }, () -> { if (state.session != null) fetch(c, "summary", null); });
    }

    // Use the same serialized queue, but never persist settings or coalesce different edits.
    static void settings(Context context, Api.Session owner, com.google.gson.JsonObject change,
                         java.util.function.Consumer<Settings.Result> done) {
        Context c = context.getApplicationContext();
        queue.execute(() -> {
            if (state == null || state.session != owner) return;
            Settings.Result result = Settings.exchange(api, owner, change);
            if (result.status == 401) {
                Store expired = new Store();
                expired.message = result.message;
                Vault.clear(c);
                state = expired;
            }
            ui.post(() -> {
                if (result.status == 401) {
                    notifyScreen();
                    QuotaWidget.updateAll(c);
                } else if (state.session == owner) done.accept(result);
            });
        });
    }

    static void disconnect(Context c) { enqueue(c, "clear", old -> new Store(), null); }

    private static void enqueue(Context context, String path, Task task, Runnable done) {
        Context c = context.getApplicationContext();
        synchronized (pending) {
            List<Runnable> callbacks = pending.get(path);
            if (callbacks != null) {
                if (done != null) callbacks.add(done);
                return;
            }
            callbacks = new ArrayList<>();
            if (done != null) callbacks.add(done);
            pending.put(path, callbacks);
        }
        queue.execute(() -> {
            if (state == null) {
                state = Vault.read(c);
                ui.post(Sync::notifyScreen);
            }
            if (task != null && (state.session != null || path.equals("pair") || path.equals("clear"))) {
                try {
                    Store next = task.run(state.copy());
                    if (next.session == null) Vault.clear(c);
                    else Vault.write(c, next);
                    state = next;
                } catch (Exception e) {
                    Store error = state.copy();
                    if (e instanceof Api.Http http && http.status == 401)
                        error.message = "服务器 Token 无效，请核对后重新连接";
                    else if (e instanceof Api.Http http && http.status == 403)
                        error.message = "此设备未获授权，请联系服务器管理员";
                    else if (e instanceof java.io.IOException)
                        error.message = "无法连接，请检查 HTTPS 地址和网络，再重试";
                    else error.message = "无法安全保存数据，请检查系统密钥和服务响应";
                    state = error;
                }
            }
            ui.post(() -> {
                List<Runnable> listeners;
                synchronized (pending) { listeners = pending.remove(path); }
                for (Runnable callback : listeners) callback.run();
                notifyScreen();
                if (!path.equals("local")) QuotaWidget.updateAll(c);
            });
        });
    }

    private static void notifyScreen() { if (listener != null) listener.run(); }
}
