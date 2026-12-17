package fun.ssoo.quotapace;

/** Retain disclosure keys and visibility in memory, never the account objects or views. */
final class AccountDisplay {
    final java.util.Set<String> expanded = new java.util.HashSet<>();
    private boolean hidden;

    void toggle() { hidden = !hidden; }
    String action() { return hidden ? "显示邮箱" : "隐藏邮箱"; }
    int icon() { return hidden ? R.drawable.ic_eye_off : R.drawable.ic_eye; }
    String name(Store.Account account) {
        return hidden ? "账号 " + (account.index + 1) : account.label;
    }
}
