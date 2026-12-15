package fun.ssoo.quotapace;

import com.google.gson.Gson;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

final class Quota {
    static final Gson JSON = new Gson();
    static final String[] IDS = {"claude", "codex", "gemini"};

    static String label(String id) {
        if (id != null) for (String key : IDS) {
            if (key.equals(id)) return key.substring(0, 1).toUpperCase(Locale.ROOT) + key.substring(1);
        }
        throw new IllegalArgumentException("未知供应商");
    }

    static long time(String iso) {
        if (iso == null) return 0;
        try { return Instant.parse(iso).toEpochMilli(); }
        catch (RuntimeException e) { return 0; }
    }

    static String when(String iso) { return when(time(iso)); }
    static String when(long ms) {
        if (ms <= 0) return "—";
        ZonedDateTime local = Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault());
        ZonedDateTime today = ZonedDateTime.now();
        String pattern = local.toLocalDate().equals(today.toLocalDate()) ? "HH:mm" :
                local.toLocalDate().equals(today.plusDays(1).toLocalDate()) ? "明天 HH:mm" : "M/d HH:mm";
        return local.format(DateTimeFormatter.ofPattern(pattern, Locale.CHINA));
    }

    static final class Summary {
        int schemaVersion;
        String revision, generatedAt;
        List<Pool> pools;

        Pool pool(String id) {
            for (Pool p : pools) if (p.id.equals(id)) return p;
            return null;
        }

        String oldest() {
            String min = null;
            for (Pool p : pools) if (time(p.observedAt) > 0 && (min == null || time(p.observedAt) < time(min)))
                min = p.observedAt;
            return min;
        }
    }

    static final class Pool {
        String id, label, period, status, reason, observedAt, checkedAt, nextResetAt;
        Double usedPct, expectedUsedPct, paceUsedPp, recoveryPp, afterUsedPct;

        boolean estimated;

        String observation() {
            return time(observedAt) == 0 ? "实测 —" : when(observedAt) + " 实测";
        }

        String reset(boolean left, long now) {
            long at = time(nextResetAt);
            if (at == 0) return "重置 —";
            if (at <= now) return "重置待读";
            return date(at) + " 重置 → " + percent(afterUsedPct, left);
        }

        String amount(boolean left) {
            return (usedPct != null && (estimated || "estimated".equals(status)) ? "≈" : "") + percent(usedPct, left);
        }

        String state(long now) {
            if ("auth".equals(status)) return "登录失效";
            if (usedPct == null || "missing".equals(status)) return "暂无读数";
            long reset = time(nextResetAt);
            if (reset > 0 && reset <= now) return "重置待读";
            if ("estimated".equals(status)) return "估算";
            if ("partial".equals(status)) return "部分缺失";
            if ("stale".equals(status)) return "读数延迟";
            return "";
        }
    }

    static Summary summary(String body) {
        Summary s = JSON.fromJson(body, Summary.class);
        if (s == null || s.schemaVersion != 1 || s.pools == null || time(s.generatedAt) == 0 || s.revision == null)
            throw new IllegalArgumentException("汇总格式不兼容");
        Set<String> ids = new HashSet<>();
        for (Pool pool : s.pools) {
            if (pool == null || !ids.add(pool.id) || !"7d".equals(pool.period))
                throw new IllegalArgumentException("无效额度池");
            pool.label = label(pool.id);
        }
        return s;
    }

    static String date(long ms) {
        String local = when(ms);
        return local.length() == 5 ? "今天 " + local : local;
    }
    static String change(Double before, Double after, boolean left) {
        return percent(before, left) + " → " + percent(after, left);
    }
    static String percent(Double x, boolean left) {
        return x == null || !Double.isFinite(x) ? "—" : Math.round(left ? 100-x : x) + "%";
    }
    static int rounded(double x) { return (int)(Math.signum(x)*Math.round(Math.abs(x))); }
    static String pace(Double x, boolean left) {
        if (x == null || !Double.isFinite(x)) return "—";
        int n = rounded(left ? -x : x);
        return (n < 0 ? "−" : "+") + Math.abs(n) + "%";
    }
    static String explain(Double x) {
        if (x == null) return "暂无配速";
        int n = rounded(x);
        return n == 0 ? "接近匀速" : "比匀速"+(n > 0 ? "快 " : "慢 ")+Math.abs(n)+" 个百分点";
    }
}