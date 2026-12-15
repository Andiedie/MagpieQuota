package fun.ssoo.quotapace;

import com.google.gson.JsonObject;
import java.net.InetAddress;
import java.net.URI;
import java.net.UnknownHostException;
import java.util.List;
import java.util.Map;

/** One response for the active settings screen. Never part of Store or saved activity state. */
final class Settings {
    String revision;
    List<Source> sources;
    List<Account> accounts;
    Refresh refresh;

    static final class Source {
        String id, name, url, prefix;
        Boolean enabled, hasKey;
        List<String> providers;
        boolean local() { return "local".equals(id); }
    }
    static final class Account {
        String id, provider, sourceId, label, plan;
        Boolean enabled;
        Map<String, Double> caps, weights;
    }
    static final class Refresh {
        int magpieMinutes, geminiMinutes, staleMinutes;
        Boolean refreshStale, geminiEnabled;
    }

    static final class Result {
        final Settings page;
        final int status;
        final String message;
        Result(Settings page, int status, String message) {
            this.page = page;
            this.status = status;
            this.message = message;
        }
    }

    static Result exchange(Api api, Api.Session session, JsonObject command) {
        try {
            Settings s = api.settings(session, command);
            if (s == null || s.revision == null || s.sources == null || s.accounts == null || s.refresh == null
                    || s.refresh.refreshStale == null || s.refresh.geminiEnabled == null) throw new IllegalArgumentException();
            validateMinutes(s.refresh.magpieMinutes, s.refresh.geminiMinutes, s.refresh.staleMinutes);
            for (Source source : s.sources) {
                if (source.id == null || source.name == null || source.url == null || source.prefix == null
                        || source.providers == null || source.enabled == null || source.hasKey == null)
                    throw new IllegalArgumentException();
            }
            for (Account a : s.accounts) {
                if (a.id == null || a.sourceId == null || a.provider == null || a.label == null
                        || a.enabled == null || a.caps == null || a.weights == null) throw new IllegalArgumentException();
            }
            String message = command == null ? "" : "test".equals(command.get("action").getAsString())
                    ? "连接正常 · 未保存" : "已保存到服务器";
            return new Result(s, 200, message);
        } catch (Api.Http e) {
            if (e.status == 409 && command != null) {
                Result latest = exchange(api, session, null);
                if (latest.page == null) return latest;
                return new Result(latest.page, 409, "设置已在别处更改，已重新加载，请核对后再保存");
            }
            return new Result(null, e.status, switch (e.status) {
                case 400 -> "设置无效，请核对输入";
                case 401 -> "设备授权已失效，请重新连接";
                case 403 -> "当前连接只读，仍可调整本机设置";
                case 404 -> "服务器不支持共享设置";
                case 422 -> "网关不可用，请核对地址和密钥";
                default -> "共享设置暂时不可用，请重试";
            });
        } catch (java.io.IOException | RuntimeException e) {
            return new Result(null, 0, "无法确认服务器设置，请检查网络并重试");
        }
    }

    private JsonObject command(String action) {
        JsonObject obj = new JsonObject();
        obj.addProperty("action", action);
        obj.addProperty("revision", revision);
        return obj;
    }

    private static JsonObject merge(Map<String, Double> existing, Map<String, Double> edits, int max) {
        JsonObject result = Quota.JSON.toJsonTree(existing).getAsJsonObject();
        for (Map.Entry<String, Double> entry : edits.entrySet()) {
            Double n = entry.getValue();
            if (n == null || !(n > 0 && n <= max)) throw new IllegalArgumentException(
                    max == 100 ? "上限须大于 0 且不超过 100%" : "倍率须大于 0 且不超过 1000");
            result.addProperty(entry.getKey(), n);
        }
        return result;
    }

    JsonObject account(Account old, boolean enabled, Map<String, Double> caps, Map<String, Double> weights) {
        JsonObject cmd = command("account");
        JsonObject row = new JsonObject();
        row.addProperty("id", old.id);
        row.addProperty("enabled", enabled);
        row.add("caps", merge(old.caps, caps, 100));
        row.add("weights", merge(old.weights, weights, 1000));
        cmd.add("account", row);
        return cmd;
    }

    JsonObject reset(Account account) {
        JsonObject cmd = command("resetAccount");
        cmd.addProperty("id", account.id);
        return cmd;
    }

    private static void validateMinutes(int... values) {
        for (int n : values) if (n < 1 || n > 1440)
            throw new IllegalArgumentException("刷新间隔须为 1 至 1440 分钟");
    }

    JsonObject refresh(int magpie, int gemini, boolean stale, int minutes, boolean enabled) {
        validateMinutes(magpie, gemini, minutes);
        Refresh values = new Refresh();
        values.magpieMinutes = magpie;
        values.geminiMinutes = gemini;
        values.refreshStale = stale;
        values.staleMinutes = minutes;
        values.geminiEnabled = enabled;
        JsonObject cmd = command("refresh");
        cmd.add("refresh", Quota.JSON.toJsonTree(values));
        return cmd;
    }

    JsonObject remove(Source item) {
        if (item.local()) throw new IllegalArgumentException("无法移除内置来源");
        JsonObject cmd = command("remove");
        cmd.addProperty("id", item.id);
        return cmd;
    }

    private static boolean publicGateway(String url) {
        try {
            String host = URI.create(Api.base(url)).getHost();
            // Only parse literal addresses here. DNS and reachability are checked by the server.
            if (!host.startsWith("[") && !host.matches("[0-9.]+"))
                return host.contains(".") && !host.toLowerCase(java.util.Locale.ROOT).endsWith(".localhost");
            InetAddress ip = InetAddress.getByName(host);
            return !ip.isAnyLocalAddress() && !ip.isLoopbackAddress() && !ip.isSiteLocalAddress()
                    && !ip.isLinkLocalAddress() && !ip.isMulticastAddress();
        } catch (IllegalArgumentException | UnknownHostException e) { return false; }
    }

    JsonObject source(Source old, String name, String url, String prefix, boolean enabled,
                      List<String> providers, String key, boolean clear, boolean test) {
        if (name.trim().isEmpty()) throw new IllegalArgumentException("请填写显示名称");
        if (old == null && sources.size() >= 8) throw new IllegalArgumentException("最多添加 8 个来源");
        if (old != null && old.local()) {
            if (!"http://127.0.0.1:3425".equals(url)) throw new IllegalArgumentException("内置来源地址固定");
        } else if (!publicGateway(url)) throw new IllegalArgumentException("请填写公网 HTTPS 网关地址");
        if (!prefix.isEmpty()) for (String part : prefix.split("/", -1)) {
            if (part.isEmpty() || part.equals(".") || part.equals("..") || part.matches(".*[?#\\\\\\s].*"))
                throw new IllegalArgumentException("请核对转发前缀");
        }
        if (providers.isEmpty() || !java.util.Arrays.asList("claude", "codex").containsAll(providers))
            throw new IllegalArgumentException("请选择 Claude 或 Codex");
        if (clear && !key.isEmpty()) throw new IllegalArgumentException("请取消清除密钥后再输入新密钥");
        if (old != null && old.hasKey && !old.url.equals(url) && key.isEmpty() && !clear)
            throw new IllegalArgumentException("更改地址时请重新输入或清除密钥");
        JsonObject cmd = command(test ? "test" : "source");
        JsonObject row = new JsonObject();
        row.addProperty("id", old == null ? "" : old.id);
        row.addProperty("name", name);
        row.addProperty("url", url);
        row.addProperty("prefix", prefix);
        row.addProperty("enabled", enabled);
        row.add("providers", Quota.JSON.toJsonTree(providers));
        if (!key.isEmpty()) row.addProperty("key", key);
        if (clear) row.addProperty("clearKey", true);
        cmd.add("source", row);
        return cmd;
    }
}