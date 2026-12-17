package fun.ssoo.quotapace;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.View;

final class Track extends View {
    private final Double used, expected, cap;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    public Track(Context c) { this(c, null, null, null); }

    Track(Context c, Double used, Double expected, Double cap) {
        super(c);
        this.used = used;
        this.expected = expected;
        this.cap = cap;
        setContentDescription("已用 " + Quota.percent(used, false)
                + (expected == null ? "" : "，匀速 " + Quota.percent(expected, false))
                + (cap == null ? "" : "，上限 " + Quota.percent(cap, false)));
    }

    static int paceColor(Double pace) {
        if (pace == null || Quota.rounded(pace) == 0) return 0xffbabdc4;
        return pace > 0 ? 0xffff9e90 : 0xff72d6a5;
    }

    static Bitmap bitmap(Quota.Pool p) {
        Bitmap b = Bitmap.createBitmap(320, 32, Bitmap.Config.ARGB_8888);
        draw(new Canvas(b), new Paint(Paint.ANTI_ALIAS_FLAG), b.getWidth(), b.getHeight(), p.usedPct,
                p.expectedUsedPct, null, 0xff1c1d20, 0xff464950, 0xffe3e5e9, 0xffc4c7cb, 0xffcf9eff);
        return b;
    }

    @Override protected void onDraw(Canvas canvas) {
        Context c = getContext();
        draw(canvas, paint, getWidth(), getHeight(), used, expected, cap, c.getColor(R.color.paper),
                c.getColor(R.color.track), c.getColor(R.color.fill), c.getColor(R.color.tick), c.getColor(R.color.limit));
    }

    private static float x(float width, double pct) {
        return (float) (width * Math.min(100, Math.max(0, pct)) / 100);
    }
    private static void draw(Canvas c, Paint paint, float width, float h, Double used, Double expected, Double cap,
                             int paper, int track, int fill, int mark, int limit) {
        float top = h * .29f;
        paint.setColor(track);
        c.drawRoundRect(0, top, width, h - top, h, h, paint);
        paint.setColor(fill);
        if (used != null) c.drawRoundRect(0, top, x(width, used), h - top, h, h, paint);
        if (expected != null) tick(c, paint, width, h, x(width, expected), paper, mark);
        if (cap != null && cap < 100) tick(c, paint, width, h, x(width, cap), paper, limit);
    }
    private static void tick(Canvas c, Paint paint, float width, float h, float x, int paper, int color) {
        x = Math.max(h * .06f, Math.min(width - h * .06f, x));
        paint.setColor(paper);
        paint.setStrokeWidth(h * .24f);
        c.drawLine(x, 0, x, h, paint);
        paint.setColor(color);
        paint.setStrokeWidth(h * .12f);
        c.drawLine(x, 0, x, h, paint);
    }
}
