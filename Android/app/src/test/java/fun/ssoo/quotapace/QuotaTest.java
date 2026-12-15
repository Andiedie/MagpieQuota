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
            {"id":"codex","period":"7d","usedPct":72,"paceUsedPp":14,"status":"ok","afterUsedPct":25,
             "observedAt":"2026-05-01T00:02:00Z","nextResetAt":"2026-05-01T01:00:00Z"},
            {"id":"claude","period":"7d","usedPct":null,"status":"missing","observedAt":null}]}
            """;
        Quota.Summary s = Quota.summary(data);
        assertEquals("codex",s.pools.get(0).id);
        assertEquals("75%",Quota.percent(s.pool("codex").afterUsedPct,true));
        assertEquals("—",s.pool("claude").amount(true));
        assertEquals("重置待读",s.pool("codex").state(Quota.time("2026-05-01T01:00:01Z")));
        assertEquals("2026-05-01T00:02:00Z",s.oldest());
        assertThrows(IllegalArgumentException.class, () -> Quota.summary(data.replace(":1,",":2,")));
    }

    @Test public void compactMonitorUsesMeasurementTimeAndDistinctFableAvailability() {
        Quota.Pool p = Quota.JSON.fromJson("""
            {"usedPct":56,"observedAt":"2026-05-01T10:05:00Z","checkedAt":"2026-05-01T10:25:00Z",
            "nextResetAt":"2099-05-01T10:00:00Z","afterUsedPct":43}
            """, Quota.Pool.class);
        assertEquals(Quota.when(p.observedAt) + " 实测", p.observation());
        assertTrue(p.reset(false, 0).endsWith("重置 → 43%"));
        assertTrue(p.reset(true, 0).endsWith("重置 → 57%"));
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
        assertEquals("56% → 43%", Quota.change(56d, 43d, false));
        assertEquals("— → 57%", Quota.change(null, 43d, true));
    }
}
