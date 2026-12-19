package fun.ssoo.quotapace;

import com.google.gson.GsonBuilder;
import com.google.gson.JsonDeserializer;
import com.google.gson.JsonObject;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import javax.net.ssl.HttpsURLConnection;

final class Api {
    static final class Session {
        String base, token, serviceId, deviceId;
        List<String> scopes;
        boolean has(String name) { return scopes != null && scopes.contains(name); }
    }

    static final class Http extends IOException {
        final int status;
        Http(int status) { this.status = status; }
    }

    static final class Reply {
        final int status;
        final String body;
        Reply(int status, String body) { this.status = status; this.body = body; }
    }

    interface Transport {
        Reply send(URL url, String bearer, String body) throws IOException;
    }

    private final Transport transport;
    Api() { this(Api::send); }
    Api(Transport transport) { this.transport = transport; }

    static String base(String input) {
        URI uri = URI.create(input.trim());
        if (!"https".equalsIgnoreCase(uri.getScheme()) || uri.getHost() == null || uri.getUserInfo() != null
                || uri.getRawQuery() != null || uri.getRawFragment() != null || uri.getPort() > 65535
                || uri.getPort() == 0 || !uri.normalize().equals(uri) || uri.getRawPath().contains("%")
                || uri.getPath().contains("..")) throw new IllegalArgumentException();
        return uri.toASCIIString().replaceAll("/+$", "");
    }

    private static final Pattern SERVER_TOKEN = Pattern.compile("[\\s\\p{Z}]*([!-~]{1,256})[\\s\\p{Z}]*");

    static String serverToken(String input) {
        Matcher match = SERVER_TOKEN.matcher(input);
        if (!match.matches()) throw new IllegalArgumentException();
        return match.group(1);
    }

    Session pair(String address, String input) throws IOException {
        String origin = base(address);
        String token = serverToken(input);
        JsonObject body = new JsonObject();
        body.addProperty("token", token);
        body.addProperty("device", "Android");
        String result = request(origin, "pair", null, Quota.JSON.toJson(body));
        Session s = Quota.JSON.fromJson(result, Session.class);
        if (s == null || s.serviceId == null || s.serviceId.isEmpty() || s.token == null || token.equals(s.token)
                || !s.token.matches("[!-~]+") || s.scopes == null) throw new IOException();
        s.base = origin;
        return s;
    }

    String get(Session session, String path) throws IOException {
        if (path.startsWith("pools/")) Quota.label(path.substring(6));
        else if (!path.equals("summary") && !path.equals("forecast")) throw new IllegalArgumentException();
        return request(base(session.base), path, "Bearer " + session.token, null);
    }

    private static final com.google.gson.Gson SETTINGS_JSON = new GsonBuilder().serializeNulls()
            .registerTypeAdapter(Settings.GeminiAccount.class, (JsonDeserializer<Settings.GeminiAccount>)
                    (json, type, context) -> Settings.GeminiAccount.decode(json.getAsJsonObject()))
            .create();

    Settings settings(Session session, JsonObject change) throws IOException {
        String body = change == null ? null : SETTINGS_JSON.toJson(change);
        String raw = request(base(session.base), "settings", "Bearer " + session.token, body);
        return SETTINGS_JSON.fromJson(raw, Settings.class);
    }

    private String request(String base, String path, String bearer, String body) throws IOException {
        Reply reply = transport.send(new URL(base + "/v1/" + path), bearer, body);
        if (reply.status != 200) throw new Http(reply.status);
        return reply.body;
    }

    private static Reply send(URL url, String bearer, String body) throws IOException {
        HttpsURLConnection c = (HttpsURLConnection) url.openConnection();
        try {
            c.setInstanceFollowRedirects(false);
            c.setUseCaches(false);
            c.setConnectTimeout(6000);
            c.setReadTimeout(8000);
            c.setRequestProperty("Accept", "application/json");
            if (bearer != null) c.setRequestProperty("Authorization", bearer);
            if (body != null) {
                c.setRequestMethod("POST");
                c.setDoOutput(true);
                c.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
                c.setFixedLengthStreamingMode(bytes.length);
                try (OutputStream out = c.getOutputStream()) { out.write(bytes); }
            }
            int status = c.getResponseCode();
            if (status != 200) return new Reply(status, "");
            try (InputStream in = c.getInputStream()) {
                ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                byte[] buf = new byte[8192];
                for (int n; (n = in.read(buf)) != -1;) {
                    if (bytes.size() + n > 1048576) throw new IOException();
                    bytes.write(buf, 0, n);
                }
                return new Reply(status, bytes.toString("UTF-8"));
            }
        } finally { c.disconnect(); }
    }
}
