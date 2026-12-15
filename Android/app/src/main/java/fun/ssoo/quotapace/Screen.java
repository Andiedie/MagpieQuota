package fun.ssoo.quotapace;

import android.app.Activity;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

abstract class Screen extends Activity {
    static final int BG = 0xff1b242d, CARD = 0xff26333e, TEXT = 0xfff2f6fa, MUTED = 0xffb1c2cd,
            GREEN = 0xff79e3ce, RED = 0xffff8c80, PURPLE = 0xffcfacff, LINE = 0xff3b4b57;
    static final int MATCH = ViewGroup.LayoutParams.MATCH_PARENT, WRAP = ViewGroup.LayoutParams.WRAP_CONTENT;
    LinearLayout root, body;
    ScrollView scroll;

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        root = box(null, false);
        root.setBackgroundColor(BG);
        if (Build.VERSION.SDK_INT >= 35) root.setOnApplyWindowInsetsListener((view, insets) -> {
            android.graphics.Insets padding = insets.getInsets(WindowInsets.Type.systemBars()
                    | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
            view.setPadding(padding.left, padding.top, padding.right, padding.bottom);
            return insets;
        });
        setContentView(root);
    }

    int dp(int n) { return Math.round(n * getResources().getDisplayMetrics().density); }
    LinearLayout box(LinearLayout parent, boolean horizontal) {
        LinearLayout l = new LinearLayout(this);
        l.setOrientation(horizontal ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
        if (horizontal) l.setGravity(Gravity.CENTER_VERTICAL);
        if (parent != null) parent.addView(l, MATCH, WRAP);
        return l;
    }
    void content() {
        scroll = new ScrollView(this);
        root.addView(scroll, new LinearLayout.LayoutParams(MATCH, 0, 1));
        body = box(null, false);
        pad(body, 18, 10);
        scroll.addView(body, MATCH, WRAP);
    }
    void pad(View v, int x, int y) { v.setPadding(dp(x), dp(y), dp(x), dp(y)); }
    GradientDrawable round(int color, int r) {
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(color);
        bg.setCornerRadius(dp(r));
        return bg;
    }
    LinearLayout card() {
        LinearLayout l = box(body, false);
        l.setBackground(round(CARD, 17));
        pad(l, 13, 10);
        ((LinearLayout.LayoutParams) l.getLayoutParams()).bottomMargin = dp(12);
        return l;
    }
    void stretch(View v) { v.setLayoutParams(new LinearLayout.LayoutParams(0, WRAP, 1)); }
    TextView text(LinearLayout parent, String label, int size, int color) {
        TextView t = new TextView(this);
        t.setText(label);
        t.setTextColor(color);
        t.setTextSize(size);
        t.setGravity(Gravity.CENTER_VERTICAL);
        if (size >= 16) t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        pad(t, 0, 4);
        parent.addView(t, WRAP, WRAP);
        return t;
    }
    void note(LinearLayout p, String s) { text(p, s, 13, MUTED); }
    void heading(String s) { pad(text(body, s, 18, TEXT), 0, 12); }
    Button button(LinearLayout l, String label, Runnable action) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setTextColor(GREEN);
        b.setTextSize(15);
        b.setMinWidth(dp(48));
        b.setMinimumWidth(dp(48));
        b.setMinHeight(dp(48));
        b.setMinimumHeight(dp(48));
        b.setBackgroundResource(android.R.drawable.list_selector_background);
        pad(b, 9, 4);
        b.setOnClickListener(v -> action.run());
        l.addView(b, WRAP, WRAP);
        return b;
    }
    void primary(Button b) {
        b.setBackground(round(GREEN, 14));
        b.setTextColor(BG);
        b.setLayoutParams(new LinearLayout.LayoutParams(MATCH, WRAP));
    }
}
