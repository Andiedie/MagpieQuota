package fun.ssoo.quotapace;

import java.io.IOException;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** One service per installation. Only the session, summary and forecast persist, encrypted. */
final class Store {
    Api.Session session;
    Quota.Summary summary;
    Forecast forecast;
    long received, forecastTime;
    boolean offline;
    Set<String> denied = new HashSet<>();
    private transient Map<String, Detail> details = new HashMap<>();
    transient String message;
    transient Set<String> failed = new HashSet<>();

    static final class Forecast { List<Event> events; }
    static final class Event {
        String id, at;
        Double recoveryPp;
    }
    static final class Detail {
        String id, label, observedAt;
        List<Account> accounts;
        Wallet wallet;
        Double usableFablePct;
        Quota.Pool fable;
        transient long received;
        String usable() { return "可用 " + Quota.percent(usableFablePct, false); }
    }
    static final class Account {
        String label, email, plan, observedAt;
        List<Window> windows;
        Window week() {
            for (Window w : windows) if ("7d".equals(w.period)) return w;
            return null;
        }
    }
    static final class Window {
        String period, resetAt;
        Double usedPct, rawUsedPct, capPct, expectedUsedPct, weight;
        Double rawExpected() {
            if (capPct == null || expectedUsedPct == null) return null;
            return capPct * expectedUsedPct / 100;
        }
        boolean estimated;
        String name() {
            if ("5h".equals(period)) return "5 小时";
            if ("fable/7d".equals(period)) return "Fable 周";
            return "7 天";
        }
    }
    static final class Wallet {
        Double credits;
        List<String> expiries;
        boolean partial;
        String amount() {
            return (credits == null ? "—" : String.format(java.util.Locale.ROOT, "%.2f", credits)) + " 积分";
        }
        String cards() { return (expiries == null ? "—" : expiries.size()) + " 张重置卡"; }
    }

    Detail detail(String id, long now) {
        Detail d = details.get(id);
        return d != null && now - d.received < 86_400_000L ? d : null;
    }

    Store copy() {
        Store next = new Store();
        next.session = session;
        next.summary = summary;
        next.received = received;
        next.forecast = forecast;
        next.forecastTime = forecastTime;
        next.offline = offline;
        next.details.putAll(details);
        next.denied.addAll(denied);
        next.failed.addAll(failed);
        next.message = message;
        return next;
    }

    boolean permits(String path) {
        if (session == null) return false;
        return path.startsWith("pools/") ? session.has("detail") || session.has("wallet") : session.has("summary");
    }

    void refresh(Api api, String path, long now) {
        if (!permits(path)) return;
        try {
            String text = api.get(session, path);
            if (path.equals("summary")) {
                Quota.Summary fresh = Quota.summary(text);
                details.keySet().removeIf(id -> fresh.pool(id) == null);
                summary = fresh;
                received = now;
                offline = false;
            } else if (path.equals("forecast")) {
                Forecast f = Quota.JSON.fromJson(text, Forecast.class);
                for (Event e : f.events) {
                    Quota.label(e.id);
                    if (Quota.time(e.at) == 0) throw new IllegalArgumentException();
                }
                f.events.sort(Comparator.comparingLong(e -> Quota.time(e.at)));
                forecast = f;
                forecastTime = now;
            } else {
                Detail d = Quota.JSON.fromJson(text, Detail.class);
                if (!path.equals("pools/" + d.id)) throw new IllegalArgumentException();
                if (d.fable != null && d.fable.observedAt == null) d.fable.observedAt = d.observedAt;
                if (!session.has("wallet")) d.wallet = null;
                if (!session.has("detail")) d.accounts = null;
                if (d.accounts != null) for (Account a : d.accounts) {
                    if (a.windows == null || a.windows.contains(null)) throw new IllegalArgumentException();
                    if (a.email != null && !a.email.trim().isEmpty()) a.label = a.email.trim();
                    if (a.label == null || a.label.trim().isEmpty()) a.label = "账号";
                }
                d.received = now;
                details.put(d.id, d);
            }
            denied.remove(path);
            failed.remove(path);
            message = null;
        } catch (Api.Http ex) {
            if (ex.status == 401) {
                session = null;
                summary = null;
                forecast = null;
                details.clear();
                received = forecastTime = 0;
                offline = false;
                denied.clear();
                failed.clear();
                message = "设备授权已失效，请重新连接";
            } else if (ex.status == 403) {
                denied.add(path);
                failed.remove(path);
                if (path.equals("summary")) {
                    summary = null;
                    received = 0;
                    offline = false;
                } else if (path.equals("forecast")) {
                    forecast = null;
                    forecastTime = 0;
                } else {
                    details.remove(path.substring(6));
                }
            } else failure(path);
        } catch (IOException | RuntimeException ex) {
            failure(path);
        }
    }

    private void failure(String path) {
        failed.add(path);
        if (path.equals("summary")) offline = true;
    }
}