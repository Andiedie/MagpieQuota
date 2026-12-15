package fun.ssoo.quotapace;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.View;
import android.content.Context;

final class Track extends View {
    private final Double used, expected, cap;
    public Track(Context c) { this(c, null, null, null); }

    Track(Context c, Double used, Double expected, Double cap) {
        super(c);
        this.used = used;
        this.expected = expected;
        this.cap = cap;
    }

    static int paceColor(Double pace) {
        if (pace == null || Quota.rounded(pace) == 0) return 0xffb1c2cd;
        return pace > 0 ? 0xffff8c80 : 0xff69e7bc;
    }

    static String symbol(String id) {
        return "claude".equals(id) ? "✳ " : "codex".equals(id) ? "◎ " : "✦ ";
    }

    static Bitmap bitmap(Quota.Pool p) {
        Bitmap b = Bitmap.createBitmap(320, 32, Bitmap.Config.ARGB_8888);
        draw(new Canvas(b), p.usedPct, p.expectedUsedPct, null);
        return b;
    }

    @Override protected void onDraw(Canvas canvas) { draw(canvas, used, expected, cap); }

    private static float x(Canvas c, double pct) {
        return (float) (c.getWidth() * Math.min(100, Math.max(0, pct)) / 100);
    }

    private static void draw(Canvas c, Double used, Double expected, Double cap) {
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        float h = c.getHeight(), top = h * .29f;
        paint.setColor(0xff505964);
        c.drawRoundRect(0, top, c.getWidth(), h - top, h, h, paint);
        paint.setColor(0xffdce3eb);
        if (used != null) c.drawRoundRect(0, top, x(c, used), h - top, h, h, paint);
        if (expected != null) tick(c, paint, x(c, expected), 0xffdce3eb);
        if (cap != null) tick(c, paint, x(c, cap), 0xffc69af7);
    }

    private static void tick(Canvas c, Paint paint, float x, int color) {
        float h = c.getHeight();
        paint.setColor(0xff1b242d);
        paint.setStrokeWidth(h * .2f);
        c.drawLine(x, 0, x, h, paint);
        paint.setColor(color);
        paint.setStrokeWidth(h * .11f);
        c.drawLine(x, 0, x, h, paint);
    }
}
