package fun.ssoo.quotapace;

import org.junit.Test;
import static org.junit.Assert.*;

public class QuotaTest {
    @Test public void perspectiveChangesSignsButKeepsPaceMeaning() {
        assertEquals("72%", Quota.percent(72d, false));
        assertEquals("28%", Quota.percent(72d, true));
        assertEquals("+14%", Quota.pace(14d, false));
        assertEquals("−14%", Quota.pace(14d, true));
        assertEquals("比匀速快 14 个百分点", Quota.explain(14d));
        assertEquals("+0%", Quota.pace(0.2, true));
        assertEquals("−2%", Quota.pace(-1.5, false));
        assertEquals("—", Quota.percent(null, true));
        assertEquals("—", Quota.pace(null, false));
        assertEquals("100%", Quota.percent(0d, true));
    }
    @Test public void summaryPreservesOrderReadsAndReversal() {
        String data = """
            {"schemaVersion":1,"revision":"v1","generatedAt":"2026-05-01T00:12:00Z","pools":[
            {"id":"codex","period":"7d","usedPct":72,"paceUsedPp":14,"status":"ok","recoveryPp":47,"afterUsedPct":25,
             "observedAt":"2026-05-01T00:02:00Z","nextResetAt":"2026-05-01T01:00:00Z"},
            {"id":"claude","period":"7d","usedPct":null,"status":"missing","observedAt":null}]}
            """;
        Quota.Summary s = Quota.summary(data);
        assertEquals("codex",s.pools.get(0).id);
        assertEquals("+47%", Quota.recovery(s.pool("codex").recoveryPp, true));
        assertEquals("—",s.pool("claude").amount(true));
        assertEquals("重置待读",s.pool("codex").state(Quota.time("2026-05-01T01:00:01Z")));
        assertEquals("2026-05-01T00:02:00Z",s.oldest());
        assertThrows(IllegalArgumentException.class, () -> Quota.summary(data.replace(":1,",":2,")));
    }

    @Test public void compactMonitorUsesMeasurementTimeAndDistinctFableAvailability() {
        Quota.Pool p = Quota.JSON.fromJson("""
            {"usedPct":56,"observedAt":"2026-05-01T10:05:00Z","checkedAt":"2026-05-01T10:25:00Z",
            "nextResetAt":"2099-05-01T10:00:00Z","recoveryPp":17,"afterUsedPct":43}
            """, Quota.Pool.class);
        assertEquals(Quota.when(p.observedAt), p.observation());
        assertTrue(p.reset(false, 0).endsWith(" 重置 -17%"));
        assertTrue(p.reset(true, 0).endsWith(" 重置 +17%"));
        assertEquals("重置待读", p.reset(false, Long.MAX_VALUE));
        Store.Detail d = Quota.JSON.fromJson("""
            {"id":"claude","usableFablePct":23,"fable":{"usedPct":36,"estimated":true}}
            """, Store.Detail.class);
        assertEquals("≈36%", d.fable.amount(false));
        assertEquals("≈64%", d.fable.amount(true));
        assertEquals("可用 23%", d.usable());
        Store.Wallet w = Quota.JSON.fromJson("{\"credits\":125.5,\"expiries\":[null,null]}", Store.Wallet.class);
        assertEquals("125.50 积分", w.amount());
        assertEquals("2 张重置卡", w.cards());
    }

    @Test public void listUsesOnlyTheSignedRecoveryAndNeverInfersItFromTheBalance() {
        assertEquals("-17%", Quota.recovery(17d, false));
        assertEquals("+17%", Quota.recovery(17d, true));
        assertEquals("+0%", Quota.recovery(0.1, false));
        assertEquals("—", Quota.recovery(null, true));
        assertEquals("—", Quota.recovery(Double.NaN, false));
    }

    @Test public void nextResetUsesLocalDayAndRecoveryEvenWhenBalanceIsUnavailable() {
        java.time.ZonedDateTime now = java.time.ZonedDateTime.of(2026, 12, 31, 23, 0, 0, 0,
                java.time.ZoneId.systemDefault());
        long reference = now.toInstant().toEpochMilli();
        Quota.Pool p = new Quota.Pool();
        p.nextResetAt = now.plusHours(2).toInstant().toString();
        p.recoveryPp = 16.6;
        assertEquals("明天 1:00 重置 -17%", p.reset(false, reference));
        assertEquals("明天 1:00 重置 +17%", p.reset(true, reference));
        p.recoveryPp = null;
        assertEquals("明天 1:00 重置", p.reset(false, reference));
        p.nextResetAt = null;
        assertEquals("重置 —", p.reset(false, reference));
    }

    @Test public void observationOnlyShowsReadingTimeAndPreservesStatus() {
        long now = System.currentTimeMillis();
        Quota.Pool p = new Quota.Pool();
        p.checkedAt = java.time.Instant.ofEpochMilli(now).toString();
        assertEquals("—", p.observation());
        assertEquals("暂无读数", p.state(now));
        p.observedAt = java.time.Instant.ofEpochMilli(now - 300_000L).toString();
        p.usedPct = 72d;
        p.status = "estimated";
        assertEquals("5 分钟前", p.observation());
        assertEquals("≈28%", p.amount(true));
        assertEquals("估算", p.state(now));
        p.status = "stale";
        assertEquals("读数延迟", p.state(now));
        p.status = "auth";
        assertEquals("登录失效", p.state(now));
        p.status = "partial";
        assertEquals("部分缺失", p.state(now));
    }

    @Test public void readingsShowElapsedTimeInsteadOfTheWallClock() {
        long now = System.currentTimeMillis();
        assertEquals("刚刚", Quota.when(now));
        assertEquals("5 分钟前", Quota.when(now - 5 * 60_000L));
        assertEquals("2 小时前", Quota.when(now - 2 * 3_600_000L));
        assertEquals("3 天前", Quota.when(now - 3 * 86_400_000L));
        assertEquals("—", Quota.when("invalid"));
    }
}
