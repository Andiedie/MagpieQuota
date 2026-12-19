#!/bin/sh
# Install from the current directory under a non-root systemd user.
# Pass --update explicitly to replace a previous QuotaPace installation.
set -eu
umask 077
cd "$(dirname "$0")"
app=$HOME/.local/share/quotapace
bin=$HOME/.local/bin
units=$HOME/.config/systemd/user
conf=$HOME/.config/quotapace
if test "$(id -u)" = 0; then printf 'Run as the service user.\n' >&2; exit 1; fi
if test "${1:-}" != --update; then
    for target in "$app" "$bin/quotapace" "$units/quotapace.service" "$units/quotapace-collect.timer" "$units/quotapace-collect.service"; do
        if test -e "$target" || test -L "$target"; then printf 'Refusing to overwrite %s\n' "$target" >&2; exit 1; fi
    done
fi
python3 -B -m unittest -q
systemd-analyze --user verify ./quotapace.service ./quotapace-collect.timer ./quotapace-collect.service
mkdir -p "$app" "$bin" "$units" "$conf"
for f in service.py sources.py quota.py views.py preferences.py gemini_profiles.py; do install -m 600 "$f" "$app/$f"; done
chmod 700 "$app/service.py"
if test ! -e "$bin/quotapace"; then ln -s "$app/service.py" "$bin/quotapace"; fi
if test -f rules.json && test ! -e "$conf/rules.json"; then install -m 600 rules.json "$conf/rules.json"; fi
for u in quotapace.service quotapace-collect.timer quotapace-collect.service; do install -m 600 "$u" "$units/$u"; done
systemctl --user daemon-reload
systemctl --user start quotapace-collect.service
systemctl --user enable quotapace.service quotapace-collect.timer
systemctl --user restart quotapace.service quotapace-collect.timer
systemctl --user is-active quotapace.service quotapace-collect.timer
"$bin/quotapace" status
