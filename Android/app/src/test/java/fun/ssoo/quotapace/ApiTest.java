package fun.ssoo.quotapace;

import org.junit.Test;
import static org.junit.Assert.*;

public class ApiTest {
    @Test public void restrictOriginAndNormalizeInvite() {
        assertEquals("https://example.org:8443/root", Api.base(" https://example.org:8443/root/ "));
        for (String bad : new String[]{"http://example.org", "https://user@example.org", "https://example.org?token=x",
                "https://example.org#x", "https:///root", "https://example.org/../x", "https://example.org:99999"})
            assertThrows(IllegalArgumentException.class, () -> Api.base(bad));
        assertEquals("ABCD1234EFGH5678", Api.code("ABCD-1234-EFGH-5678"));
        assertThrows(IllegalArgumentException.class, () -> Api.code("1234"));
    }

    @Test public void readOnlyCallsAreScopedAndRedirectsAreRefused() throws Exception {
        Api api = new Api((url, bearer, body) -> {
            if (body != null) {
                assertNull(bearer);
                assertEquals("https://example.org/v1/pair", url.toString());
                assertEquals("{\"code\":\"ABCD1234EFGH5678\",\"device\":\"Android\"}", body);
                return new Api.Reply(200, "{\"token\":\"test-token\",\"serviceId\":\"service\",\"scopes\":[\"summary\"]}");
            }
            assertEquals("Bearer test-token", bearer);
            assertEquals("https://example.org/v1/summary", url.toString());
            return new Api.Reply(302, "");
        });
        Api.Session s = api.pair("https://example.org", "ABCD-1234-EFGH-5678");
        assertTrue(s.has("summary"));
        assertFalse(s.has("detail"));
        assertEquals(302, assertThrows(Api.Http.class, () -> api.get(s,"summary")).status);
        assertThrows(IllegalArgumentException.class, () -> api.get(s,"pools/../other"));
    }
}
