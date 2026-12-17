package fun.ssoo.quotapace;

import android.view.Gravity;
import android.widget.LinearLayout;

/** Wrap intact fields (figures first, then expiry) at the actual measured width. */
final class WalletLine extends LinearLayout {
    private final int gap;

    public WalletLine(android.content.Context context) {
        super(context);
        gap = Math.round(14 * getResources().getDisplayMetrics().density);
        setGravity(Gravity.CENTER_VERTICAL);
        setBaselineAligned(false);
    }

    @Override protected void onMeasure(int width, int height) {
        if (getChildCount() == 2) {
            var first = getChildAt(0);
            var second = getChildAt(1);
            first.measure(0, 0);
            second.measure(0, 0);
            boolean fits = MeasureSpec.getMode(width) == MeasureSpec.UNSPECIFIED
                    || first.getMeasuredWidth() + gap + second.getMeasuredWidth() <= MeasureSpec.getSize(width);
            setOrientation(fits ? HORIZONTAL : VERTICAL);
            ((LayoutParams) second.getLayoutParams()).leftMargin = fits ? gap : 0;
        }
        super.onMeasure(width, height);
    }
}
