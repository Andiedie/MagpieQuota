package fun.ssoo.quotapace;

final class WidgetPlan {
    static boolean strip(int width, int height) {
        return width < 100 || height < 96;
    }

    static int rows(int width, int height, float scale, String fixed) {
        if (!fixed.isEmpty()) return 1;
        float factor = Math.max(1, scale);
        // The compact layout uses a smaller text style at ordinary and medium font sizes.
        // Reserve extra space for accessibility sizes instead of dropping two providers early.
        if (strip(width, height)) return width >= 222 ? 3 : 1;
        return width >= Math.max(176, 156 * factor) ? 3 : 1;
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