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
}
