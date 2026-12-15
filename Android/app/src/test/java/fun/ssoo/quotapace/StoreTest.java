package fun.ssoo.quotapace;

import java.io.IOException;
import org.junit.Test;
import static org.junit.Assert.*;

public class StoreTest {
    int status = 200;
    String lastPath;
    final Api api = new Api((url, bearer, body) -> {
        lastPath = url.getPath();
        if (status == 0) throw new IOException();
        String response = switch (lastPath) {
            case "/v1/pair" -> """
                {"token":"test-device","serviceId":"id","scopes":["summary","detail"],"deviceId":"test-id"}
                """;
            case "/v1/summary" -> """
                {"schemaVersion":1,"revision":"r","generatedAt":"2026-12-12T08:00:00Z","pools":[
                 {"id":"codex","period":"7d","usedPct":0,"status":"estimated","observedAt":"2026-12-12T07:05:00Z"}]}
                """;
            case "/v1/pools/codex" -> """
                {"id":"codex","accounts":[{"label":"A","windows":[{"period":"5h","usedPct":12}]}],"wallet":{"credits":123}}
                """;
            case "/v1/forecast" -> """
                {"events":[{"id":"claude","at":"2026-12-13T06:00:00Z","afterUsedPct":30},
                 {"id":"codex","at":"2026-12-12T10:00:00Z","recoveryPp":17,"afterUsedPct":25}]}
                """;
            default -> throw new AssertionError(lastPath);
        };
        return new Api.Reply(status, response);
    });

    Store connected() throws Exception {
        Store s = new Store();
        s.session = api.pair("https://example.org", "test-shared");
        s.refresh(api, "summary", 100L);
        return s;
    }

    @Test public void savedSessionWithoutDeviceIdStillRefreshesDirectly() {
        Store s = Quota.JSON.fromJson("""
            {"session":{"base":"https://example.org","token":"legacy-device","serviceId":"id","scopes":["summary"]}}
            """, Store.class);
        s.refresh(new Api((url, bearer, body) -> {
            assertEquals("/v1/summary", url.getPath());
            assertEquals("Bearer legacy-device", bearer);
            assertNull(body);
            return new Api.Reply(200, """
                {"schemaVersion":1,"revision":"r","generatedAt":"2026-12-12T08:00:00Z","pools":[]}
                """);
        }), "summary", 100L);
        assertNotNull(s.summary);
        assertEquals(100L, s.received);
    }

    @Test public void failedRefreshKeepsTimestampAndRevocationPurges() throws Exception {
        Store s = connected();
        s.refresh(api, "summary", 200L);
        assertEquals(200L, s.received);
        assertEquals("2026-12-12T07:05:00Z", s.summary.oldest());
        assertEquals("≈100%", s.summary.pool("codex").amount(true));
        status = 0;
        s.refresh(api, "summary", 300L);
        assertTrue(s.offline);
        assertNotNull(s.summary);
        assertEquals(200L, s.received);
        status = 401;
        s.refresh(api, "forecast", 400L);
        assertNull(s.session);
        assertNull(s.summary);
        assertEquals(0L, s.received);
        assertEquals("设备授权已失效，请重新连接", s.message);
    }

    @Test public void detailIsEphemeralAndWalletGated() throws Exception {
        Store s = connected();
        s.refresh(api, "pools/codex", 200L);
        assertEquals(12d, s.detail("codex", 200L).accounts.get(0).windows.get(0).usedPct, 0d);
        assertNull(s.detail("codex", 200L).wallet);
        assertFalse(Quota.JSON.toJson(s).contains("windows"));
        status = 403;
        s.refresh(api, "pools/codex", 300L);
        assertNull(s.detail("codex", 300L));
        assertNotNull(s.summary);
        assertTrue(s.denied.contains("pools/codex"));
        s.refresh(api, "summary", 400L);
        assertNull(s.summary);
        assertNotNull(s.session);
    }

    @Test public void detailPrefersEmailWithoutSavingItOrExposingItToWalletOnlySessions() throws Exception {
        Store s = connected();
        String email = "alexandra.verylongaccountname.for.android.detail.123456789@example.org";
        Api detail = new Api((url, auth, body) -> new Api.Reply(200, """
                {"id":"codex","accounts":[
                {"label":"账号 A","email":"%s","plan":"Pro Annual","windows":[]},
                {"label":"账号 B","email":"  ","windows":[]},
                {"label":"账号 C","windows":[]},
                {"label":"%s","email":null,"windows":[]}]}
                """.formatted(email, email)));
        s.refresh(detail, "pools/codex", 200L);
        var accounts = s.detail("codex", 200L).accounts;
        assertEquals(email, accounts.get(0).label);
        assertEquals("Pro Annual", accounts.get(0).plan);
        assertEquals("账号 B", accounts.get(1).label);
        assertEquals("账号 C", accounts.get(2).label);
        assertEquals(email, accounts.get(3).label);
        assertFalse(Quota.JSON.toJson(s.copy()).contains("@example.org"));
        s.session.scopes.remove("detail");
        s.session.scopes.add("wallet");
        s.refresh(detail, "pools/codex", 300L);
        assertNull(s.detail("codex", 300L).accounts);
    }

    @Test public void usesRawScaleForAccountPaceAndReportsUsableFable() {
        Store.Detail detail = Quota.JSON.fromJson("""
            {"id":"claude","usableFablePct":40,"accounts":[{"windows":[
             {"period":"7d","capPct":80,"rawUsedPct":30,"expectedUsedPct":50},
             {"period":"5h","capPct":80}]}]}
            """, Store.Detail.class);
        assertEquals(40d, detail.usableFablePct, 0d);
        assertEquals(40d, detail.accounts.get(0).week().rawExpected(), 0d);
        assertNull(detail.accounts.get(0).windows.get(1).rawExpected());
    }

    @Test public void ordersForecastWithoutInventingNumbers() throws Exception {
        Store s = connected();
        s.refresh(api, "forecast", 300L);
        assertEquals("codex", s.forecast.events.get(0).id);
        assertEquals("-17%", Quota.recovery(s.forecast.events.get(0).recoveryPp, false));
        assertEquals("—", Quota.recovery(s.forecast.events.get(1).recoveryPp, true));
        assertFalse(Quota.JSON.toJson(s).contains("afterUsedPct"));
    }

    @Test public void overviewKeepsSeparateWeeklyFableAndWalletInMemory() throws Exception {
        Store s = connected();
        s.session.scopes.add("wallet");
        s.refresh(new Api((url, auth, body) -> new Api.Reply(200, """
                {"id":"claude","usableFablePct":27,"accounts":[],"unknown":true,
                 "fable":{"usedPct":36,"expectedUsedPct":58,"paceUsedPp":-22,"afterUsedPct":null}}
                """)), "pools/claude", 120L);
        Store copy = s.copy();
        copy.refresh(api, "pools/codex", 150L);
        assertEquals(36d, copy.detail("claude", 150L).fable.usedPct, 0d);
        assertEquals(27d, copy.detail("claude", 150L).usableFablePct, 0d);
        assertEquals(123d, copy.detail("codex", 150L).wallet.credits, 0d);
        assertNull(s.detail("codex", 150L));
        assertNull(copy.detail("claude", 120L + 86_400_000L));
        assertFalse(Quota.JSON.toJson(copy).contains("usableFablePct"));
        status = 403;
        copy.refresh(api, "pools/codex", 160L);
        assertNull(copy.detail("codex", 160L));
        assertNotNull(copy.detail("claude", 160L));
        status = 401;
        copy.refresh(api, "summary", 170L);
        assertNull(copy.detail("claude", 170L));
    }

    @Test public void fableUsesProviderMeasurementWhenWindowHasNoOwnTime() throws Exception {
        Store s = connected();
        s.refresh(new Api((url, auth, body) -> new Api.Reply(200, """
                {"id":"claude","observedAt":"2026-12-12T07:05:00Z","checkedAt":"2026-12-12T08:05:00Z",
                 "fable":{"usedPct":12,"expectedUsedPct":null},"accounts":[]}
                """)), "pools/claude", 600L);
        assertEquals("2026-12-12T07:05:00Z", s.detail("claude", 600L).fable.observedAt);
    }
}
