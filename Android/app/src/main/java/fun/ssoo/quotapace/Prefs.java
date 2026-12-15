package fun.ssoo.quotapace;

import android.content.Context;
import android.content.SharedPreferences;

final class Prefs {
    static SharedPreferences prefs(Context c) { return c.getSharedPreferences("display", 0); }
    static int theme(Context c) { return prefs(c).getInt("theme", 0); }
    static boolean counts(Context c) { return prefs(c).getBoolean("counts", true); }
    static int interval(Context c) { return prefs(c).getInt("syncMinutes", 10); }
    static boolean left(Context c) { return prefs(c).getBoolean("left", false); }
    static String mode(boolean left) { return left ? "剩余" : "已用"; }
    static boolean left(Context c, int id) { return prefs(c).getBoolean("left" + id, left(c)); }
    static String fixed(Context c, int id) { return prefs(c).getString("fixed" + id, ""); }
}