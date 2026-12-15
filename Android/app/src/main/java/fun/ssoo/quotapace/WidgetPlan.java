package fun.ssoo.quotapace;

final class WidgetPlan {
    static int rows(int width, int height, float scale, String fixed) {
        float factor = Math.max(1, scale);
        return fixed.isEmpty() && width >= 220 * factor && height >= 128 * factor ? 3 : 1;
    }

    static boolean large(int height, float scale) { return height >= 245 * Math.max(1, scale); }

    static long next(Quota.Summary summary, long now) {
        long next = now + 30 * 60_000L;
        if (summary != null) for (Quota.Pool p : summary.pools) {
            long reset = Quota.time(p.nextResetAt);
            if (reset > now) next = Math.min(next, reset);
        }
        return next;
    }
}
