package fun.ssoo.quotapace;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.io.IOException;
import org.junit.Test;
import static org.junit.Assert.*;

public class ApiTest {
    @Test public void exchangesReusableServerTokenWithoutChangingCaseOrHyphens() throws Exception {
        Api api = new Api((url, bearer, body) -> {
            assertEquals("https://example.org:8443/root/v1/pair", url.toString());
            assertNull(bearer);
            JsonObject request = JsonParser.parseString(body).getAsJsonObject();
            assertEquals(2, request.size());
            assertEquals("Android", request.get("device").getAsString());
            assertTrue(request.has("token"));
            assertEquals("aBCd-1234-EFgh-5678", request.get("token").getAsString());
            return new Api.Reply(200, """
                {"token":"device-test","serviceId":"service","scopes":["summary"],"deviceId":"id"}
                """);
        });
        for (int i = 0; i < 2; i++) {
            Api.Session session = api.pair("https://example.org:8443/root/", " \taBCd-1234-EFgh-5678\r\n");
            assertEquals("device-test", session.token);
            assertEquals("service", session.serviceId);
            assertEquals("id", session.deviceId);
            assertFalse(Quota.JSON.toJson(session).contains("aBCd-1234-EFgh-5678"));
        }
    }

    @Test public void refusesServerTokenEchoedAsDeviceCredential() {
        Api api = new Api((url, bearer, body) -> new Api.Reply(200, """
            {"token":"test-shared","serviceId":"service","scopes":["summary"],"deviceId":"id"}
            """));
        assertThrows(IOException.class, () -> api.pair("https://example.org", " test-shared "));
    }

    @Test public void acceptsVisibleAsciiAtBothLengthLimits() throws Exception {
        for (String value : new String[]{"!", "~".repeat(256)}) {
            Api api = new Api((url, bearer, body) -> {
                assertEquals(value, JsonParser.parseString(body).getAsJsonObject().get("token").getAsString());
                return new Api.Reply(200, """
                    {"token":"device-test","serviceId":"service","scopes":[],"deviceId":"id"}
                    """);
            });
            api.pair("https://example.org", "\u3000" + value + " \t\n");
        }
    }

    @Test public void rejectsInvalidTokensBeforeTransport() {
        Api api = new Api((url, bearer, body) -> { throw new AssertionError("unexpected request"); });
        for (String bad : new String[]{"", " \t\n", "x y", "x\ny", "x\ty", "x\u0000", "\u0001x", "x\u007f",
                "x\u3000y", "中文", "é", "x".repeat(257)}) {
            assertThrows(IllegalArgumentException.class, () -> api.pair("https://example.org", bad));
        }
    }

    @Test public void restrictOrigin() {
        assertEquals("https://example.org:8443/root", Api.base(" https://example.org:8443/root/ "));
        for (String bad : new String[]{"http://example.org", "https://user@example.org", "https://example.org?token=x",
                "https://example.org#x", "https:///root", "https://example.org/../x", "https://example.org:99999"})
            assertThrows(IllegalArgumentException.class, () -> Api.base(bad));
    }

    @Test public void readOnlyCallsAreScopedAndRedirectsAreRefused() throws Exception {
        Api api = new Api((url, bearer, body) -> {
            if (body != null) {
                assertNull(bearer);
                assertEquals("https://example.org/v1/pair", url.toString());
                assertEquals("t-\"\\<>&=~", JsonParser.parseString(body).getAsJsonObject().get("token").getAsString());
                return new Api.Reply(200, """
                    {"token":"test-token","serviceId":"service","scopes":["summary"],"deviceId":"id"}
                    """);
            }
            assertEquals("Bearer test-token", bearer);
            assertEquals("https://example.org/v1/summary", url.toString());
            return new Api.Reply(302, "");
        });
        Api.Session s = api.pair("https://example.org", "t-\"\\<>&=~");
        assertTrue(s.has("summary"));
        assertFalse(s.has("detail"));
        assertEquals(302, assertThrows(Api.Http.class, () -> api.get(s,"summary")).status);
        assertThrows(IllegalArgumentException.class, () -> api.get(s,"pools/../other"));
    }
}
