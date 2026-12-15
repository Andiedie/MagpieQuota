package fun.ssoo.quotapace;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Locale;
import javax.net.ssl.HttpsURLConnection;

final class Api {
    static final class Session {
        String base, token, serviceId;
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

    static String code(String input) {
        String code = input.trim().replace("-", "").toUpperCase(Locale.ROOT);
        if (!code.matches("[A-Z0-9]{16}")) throw new IllegalArgumentException();
        return code;
    }

    Session pair(String address, String invitation) throws IOException {
        String origin = base(address);
        String body = "{\"code\":\"" + code(invitation) + "\",\"device\":\"Android\"}";
        String result = request(origin, "pair", null, body);
        Session s = Quota.JSON.fromJson(result, Session.class);
        if (s == null || s.serviceId == null || s.serviceId.isEmpty() || s.token == null
                || !s.token.matches("[!-~]+") || s.scopes == null) throw new IOException();
        s.base = origin;
        return s;
    }

    String get(Session session, String path) throws IOException {
        if (path.startsWith("pools/")) Quota.label(path.substring(6));
        else if (!path.equals("summary") && !path.equals("forecast")) throw new IllegalArgumentException();
        return request(base(session.base), path, "Bearer " + session.token, null);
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
