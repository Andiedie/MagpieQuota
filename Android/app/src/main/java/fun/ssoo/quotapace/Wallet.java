package fun.ssoo.quotapace;

import com.google.gson.JsonDeserializationContext;
import com.google.gson.JsonDeserializer;
import com.google.gson.JsonElement;
import com.google.gson.annotations.JsonAdapter;
import java.lang.reflect.Type;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;

/** In-memory Codex data. A null expiry is still a usable card. */
@JsonAdapter(Wallet.Decoder.class)
final class Wallet {
    Double credits;
    Integer quantity;
    private final List<Long> expiries = new ArrayList<>();
    private boolean legacy;

    // Only pre-quantity summaries derive their count from the array. In the new
    // contract an explicit null with an empty array means unknown, not zero.
    void acceptLegacyTotal() {
        if (legacy) quantity = expiries.size();
    }

    List<Long> available(long now) {
        if (quantity == null) return java.util.Collections.emptyList();
        int first = 0;
        while (first < expiries.size() && expiries.get(first) != null && expiries.get(first) <= now) first++;
        return java.util.Collections.unmodifiableList(expiries.subList(first, expiries.size()));
    }

    static boolean urgent(Long at, long now) {
        return at != null && at > now && at - now < 86_400_000L;
    }

    static final class Card {
        final Store.Account owner;
        final long at;
        Card(Store.Account owner, long at) { this.owner = owner; this.at = at; }
    }

    static List<Card> byExpiry(Store.Detail detail, long now) {
        List<Card> result = new ArrayList<>();
        boolean hasOwners = false;
        if (detail.accounts != null) for (Store.Account owner : detail.accounts) {
            if (owner.wallet == null) continue;
            hasOwners = true;
            for (Long at : owner.wallet.available(now)) if (at != null) result.add(new Card(owner, at));
        }
        // A legacy total or wallet-only grant has no reliable ownership information.
        if (!hasOwners && detail.wallet != null)
            for (Long at : detail.wallet.available(now)) if (at != null) result.add(new Card(null, at));
        result.sort(Comparator.comparingLong(card -> card.at));
        return result;
    }

    boolean hasBalance() { return credits != null && credits != 0; }
    String amount() { return hasBalance() ? value() + " 积分" : null; }
    String balance() { return hasBalance() ? value() + " Credits" : null; }
    private String value() { return String.format(Locale.ROOT, "%.2f", credits); }

    String cards(long now) {
        int count = available(now).size();
        return count == 0 ? null : count + " 张重置卡";
    }

    // Ignore malformed fields locally so an invalid wallet cannot hide quota windows.
    static final class Decoder implements JsonDeserializer<Wallet> {
        @Override public Wallet deserialize(JsonElement json, Type type, JsonDeserializationContext context) {
            Wallet w = new Wallet();
            if (!json.isJsonObject()) return w;
            var obj = json.getAsJsonObject();
            var credits = obj.get("credits");
            if (number(credits) && Double.isFinite(credits.getAsDouble())) w.credits = credits.getAsDouble();
            var dates = obj.get("expiries");
            if (dates != null && dates.isJsonArray()) for (var item : dates.getAsJsonArray()) {
                Long time = null;
                if (item.isJsonPrimitive() && item.getAsJsonPrimitive().isString()) {
                    try { time = Instant.parse(item.getAsString()).toEpochMilli(); }
                    catch (java.time.DateTimeException | ArithmeticException ignored) { /* Unknown date. */ }
                }
                w.expiries.add(time);
            }
            w.expiries.sort(Comparator.nullsLast(Comparator.naturalOrder()));
            w.legacy = !obj.has("quantity");
            var count = obj.get("quantity");
            if (number(count)) {
                double size = count.getAsDouble();
                if (size == w.expiries.size()) w.quantity = w.expiries.size();
                // Some earlier responses omitted trailing undated entries. Bound padding
                // by the per-account server limit and never discard surplus dates.
                else if (size > w.expiries.size() && size <= 1000 && size == Math.rint(size)) {
                    w.quantity = (int) size;
                    while (w.expiries.size() < w.quantity) w.expiries.add(null);
                }
            }
            return w;
        }

        private static boolean number(JsonElement field) {
            return field != null && field.isJsonPrimitive() && field.getAsJsonPrimitive().isNumber();
        }

    }
}