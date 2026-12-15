package fun.ssoo.quotapace;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.util.ArrayList;
import java.util.List;
import org.junit.Test;
import static org.junit.Assert.*;

public class SettingsTest {
    private static final String DATA = """
            {"revision":"opaque/1","unknown":{},"sources":[
            {"id":"local","name":"本机","url":"http://127.0.0.1:3425","prefix":"","enabled":true,"providers":["claude"],"hasKey":false},
            {"id":"external","name":"团队","url":"https://gw.example.org","prefix":"team","enabled":true,"providers":["codex"],"hasKey":true,"key":"must-not-roundtrip"}],
            "accounts":[{"id":"a1","provider":"claude","sourceId":"local","label":"账号 X","plan":"max","enabled":true,
              "caps":{"5h":100,"7d":80,"fable/7d":64,"future":77},"weights":{"7d":5,"fable/7d":2.5}}],
            "refresh":{"magpieMinutes":10,"geminiMinutes":30,"refreshStale":false,"staleMinutes":45,"geminiEnabled":true}}
            """;
    private final Api.Session session = Quota.JSON.fromJson("""
            {"base":"https://example.org/root","token":"device-test","scopes":["summary"]}
            """, Api.Session.class);
    private final List<JsonObject> posts = new ArrayList<>();
    private final Api api = new Api((url, bearer, body) -> {
        assertEquals("https://example.org/root/v1/settings", url.toString());
        assertEquals("Bearer device-test", bearer);
        if (body != null) posts.add(JsonParser.parseString(body).getAsJsonObject());
        return new Api.Reply(200, body == null ? DATA : DATA.replace("opaque/1", "opaque/2"));
    });

    @Test public void readThenTestSourceWithoutLeakingOrSavingKey() throws Exception {
        Settings page = api.settings(session, null);
        assertTrue(posts.isEmpty());
        Settings.Source item = page.sources.get(1);
        assertTrue(item.hasKey);
        assertFalse(Quota.JSON.toJson(page).contains("must-not-roundtrip"));
        JsonObject probe = page.source(item, "团队", item.url, "team", true, List.of("codex"), "", false, true);
        Settings response = api.settings(session, probe);
        assertEquals("opaque/2", response.revision);
        assertEquals("test", posts.get(0).get("action").getAsString());
        assertEquals("opaque/1", posts.get(0).get("revision").getAsString());
        assertEquals(3, posts.get(0).size());
        JsonObject source = posts.get(0).getAsJsonObject("source");
        assertFalse(source.has("key"));
        assertEquals("external", source.get("id").getAsString());
        assertThrows(IllegalArgumentException.class, () -> page.source(item, item.name, "https://new.example.org",
                "", true, item.providers, "", false, false));
        api.settings(session, page.source(item, item.name, "https://new.example.org", "", true, item.providers,
                "synthetic", false, false));
        assertEquals("source", posts.get(1).get("action").getAsString());
        assertEquals("synthetic", posts.get(1).getAsJsonObject("source").get("key").getAsString());
        assertFalse(Quota.JSON.toJson(page).contains("synthetic"));
    }

    @Test public void sourceRulesProtectLocalAndPreventUnintendedKeyChanges() throws Exception {
        Settings page = api.settings(session, null);
        Settings.Source local = page.sources.get(0), item = page.sources.get(1);
        for (String invalid : new String[]{"http://example.org", "https://user@example.org", "https://example.org?q=x", "https://localhost", "https://127.0.0.1"})
            assertThrows(IllegalArgumentException.class, () -> page.source(null, "新", invalid, "", true, item.providers, "", false, true));
        assertThrows(IllegalArgumentException.class, () -> page.source(local, "本机", item.url, "", true, item.providers, "", false, false));
        assertThrows(IllegalArgumentException.class, () -> page.source(item, "新", item.url, "/team", true, item.providers, "", false, true));
        assertThrows(IllegalArgumentException.class, () -> page.source(item, "新", item.url, "", true, List.of("gemini"), "", false, true));
        assertThrows(IllegalArgumentException.class, () -> page.source(item, "新", item.url, "", true, List.of(), "", false, true));
        assertThrows(IllegalArgumentException.class, () -> page.source(item, "新", item.url, "", true, item.providers, "other", true, true));
        assertTrue(page.source(item, "改", item.url, "", false, item.providers, "", true, false)
                .getAsJsonObject("source").get("clearKey").getAsBoolean());
        assertEquals("", page.source(null, "新", item.url, "", true, item.providers, "", false, false)
                .getAsJsonObject("source").get("id").getAsString());
        assertEquals("local", page.source(local, "本机", local.url, "a/b", false, item.providers, "", false, false)
                .getAsJsonObject("source").get("id").getAsString());
        assertThrows(IllegalArgumentException.class, () -> page.remove(local));
        assertEquals("external", page.remove(item).get("id").getAsString());
        while (page.sources.size() < 8) page.sources.add(item);
        assertThrows(IllegalArgumentException.class, () -> page.source(null, "新", item.url, "", true, item.providers, "", false, false));
    }

    @Test public void editsMergeSparseAccountWindowsAndUseReturnedRevisionForRefresh() throws Exception {
        Settings page = api.settings(session, null);
        Settings.Account account = page.accounts.get(0);
        JsonObject edit = page.account(account, false, java.util.Map.of("7d", 65d), java.util.Map.of("5h", 6.25));
        Settings updated = api.settings(session, edit);
        JsonObject row = posts.get(0).getAsJsonObject("account");
        assertEquals("account", edit.get("action").getAsString());
        assertEquals("a1", row.get("id").getAsString());
        assertFalse(row.get("enabled").getAsBoolean());
        assertEquals(65, row.getAsJsonObject("caps").get("7d").getAsInt());
        assertEquals(77, row.getAsJsonObject("caps").get("future").getAsInt());
        assertEquals(2.5, row.getAsJsonObject("weights").get("fable/7d").getAsDouble(), 0d);
        assertEquals(6.25, row.getAsJsonObject("weights").get("5h").getAsDouble(), 0d);
        assertEquals(80d, account.caps.get("7d"), 0d);
        for (double bad : new double[]{-1, 0, 100.01, Double.NaN})
            assertThrows(IllegalArgumentException.class, () -> page.account(account, true, java.util.Map.of("7d", bad), account.weights));
        assertThrows(IllegalArgumentException.class, () -> page.account(account, true, account.caps, java.util.Map.of("7d", 1001d)));
        assertEquals("resetAccount", updated.reset(account).get("action").getAsString());
        api.settings(session, updated.refresh(1, 1440, true, 17, false));
        JsonObject request = posts.get(1);
        assertEquals("opaque/2", request.get("revision").getAsString());
        assertEquals("refresh", request.get("action").getAsString());
        JsonObject times = request.getAsJsonObject("refresh");
        assertEquals(5, times.size());
        assertEquals(17, times.get("staleMinutes").getAsInt());
        assertFalse(times.get("geminiEnabled").getAsBoolean());
        assertTrue(times.get("refreshStale").getAsBoolean());
        assertThrows(IllegalArgumentException.class, () -> page.refresh(0, 10, false, 1, true));
        assertThrows(IllegalArgumentException.class, () -> page.refresh(1, 10, false, 1441, true));
    }

    @Test public void conflictReloadsOnceWithoutReplayingOrEchoingInput() throws Exception {
        List<String> methods = new ArrayList<>();
        Api conflict = new Api((url, bearer, body) -> {
            methods.add(body == null ? "GET" : "POST");
            return body == null ? new Api.Reply(200, DATA.replace("opaque/1", "changed"))
                    : new Api.Reply(409, "sensitive");
        });
        JsonObject save = api.settings(session, null).refresh(10, 10, true, 10, true);
        Settings.Result result = Settings.exchange(conflict, session, save);
        assertEquals(List.of("POST", "GET"), methods);
        assertEquals("changed", result.page.revision);
        assertEquals(409, result.status);
        assertTrue(result.message.contains("重新加载"));
        for (int code : new int[]{400, 401, 403, 404, 422, 500}) {
            Settings.Result bad = Settings.exchange(new Api((u, b, data) -> new Api.Reply(code, "sensitive")), session, save);
            assertNull(bad.page);
            assertEquals(code, bad.status);
            assertFalse(bad.message.contains("sensitive"));
            if (code == 403) assertTrue(bad.message.contains("只读"));
            if (code == 404) assertTrue(bad.message.contains("不支持"));
        }
        assertNull(Settings.exchange(new Api((u,b,d) -> new Api.Reply(200, "{}")), session, null).page);
        assertNull(Settings.exchange(new Api((u,b,d) -> new Api.Reply(200, DATA.replace("\"providers\"", "\"invalid\""))), session, null).page);
    }

    @Test public void incompleteSettingsCannotBecomeSuccessfulZeroMinuteSave() {
        Settings.Result malformed = Settings.exchange(new Api((url, auth, body) -> new Api.Reply(200,
                DATA.replace("\"magpieMinutes\":10,", ""))), session, null);
        assertNull(malformed.page);
        assertNotEquals(200, malformed.status);
    }
}
