package fun.ssoo.quotapace;

import org.junit.Test;
import static org.junit.Assert.*;

public class WidgetTest {
    @Test public void sizesAdaptToActualBoundsAndPinnedPool() {
        assertEquals(1, WidgetPlan.rows(145, 170, 1f, ""));
        assertEquals(3, WidgetPlan.rows(300, 150, 1f, ""));
        assertEquals(3, WidgetPlan.rows(355, 285, 1f, ""));
        assertEquals(1, WidgetPlan.rows(355, 285, 1f, "codex"));
        assertEquals(1, WidgetPlan.rows(250, 140, 1.8f, ""));
        assertTrue(WidgetPlan.large(300, 1f));
        assertFalse(WidgetPlan.large(165, 1f));
    }

    @Test public void selectsResetBeforeRegularRefresh() {
        Quota.Summary s = Quota.summary("""
            {"schemaVersion":1,"revision":"v","generatedAt":"2026-01-01T00:00:00Z","pools":[
             {"id":"gemini","period":"7d","nextResetAt":"2026-01-01T00:09:00Z"}]}
            """);
        long now = Quota.time(s.generatedAt);
        assertEquals(now + 540000L, WidgetPlan.next(s, now));
        assertEquals(now + 2400000L, WidgetPlan.next(s, now + 600000L));
    }
}
