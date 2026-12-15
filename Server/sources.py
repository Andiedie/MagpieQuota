"""Read provider measurements locally. No account login material is copied into snapshots."""

import json
import os
import subprocess
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from quota import account_id, agy_windows, cards, weight

HOME = Path.home()
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config")
BIN = HOME / ".local/bin"
PROVIDERS = ("claude", "codex")


class LocalOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def gateway(endpoint, query, method="GET"):
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), LocalOnly())
    url = "http://127.0.0.1:3425/v1/magpie/quotas/" + endpoint + "?" + urllib.parse.urlencode(query)
    with opener.open(
        urllib.request.Request(url, method=method), timeout=35 if method == "POST" else 8
    ) as response:
        data = response.read(8_000_001)
        if len(data) > 8_000_000:
            raise ValueError("card list too large")
        return json.loads(data)["data"] if method == "GET" else None


def metadata():
    entries = json.loads((CONFIG / "magpie/providers.json").read_text())["providers"]
    active = json.loads(
        subprocess.check_output(
            [BIN / "magpie", "accounts", "--json"],
            stdin=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=16,
        )
    )
    limits = {}
    for a in active:
        if a.get("agent") in PROVIDERS and a.get("user") and isinstance(a.get("on"), bool):
            limits[account_id(a["agent"], a["user"])] = {"enabled": a["on"], "user": a["user"]}
    for entry in entries:
        p = entry.get("id")
        if p not in PROVIDERS:
            continue
        for src, dest in [
            ("accountCaps", "all"),
            ("accountWindowCaps", "windows"),
            ("accountWindowAmounts", "amounts"),
        ]:
            for user, value in (entry.get(src) or {}).items():
                uid = account_id(p, user)
                if uid in limits:
                    limits[uid][dest] = value
    return limits


def provider_cards(rows, limits, rules):
    parsed = {}
    for provider in PROVIDERS:
        try:
            parsed[provider] = cards(provider, rows, limits, rules)
        except (ValueError, TypeError, KeyError, AttributeError, OverflowError):
            # Keep this provider's last good snapshot without dropping its healthy sibling.
            continue
    return parsed


def magpie(rules):
    limits = metadata()
    groups = provider_cards(gateway("cards", {"kept": 1}), limits, rules)
    # Only the collector can request upstream refresh. Process oldest readings first.
    if rules.get("refreshStale") is True:
        latest = {}
        for group in groups.values():
            for account in group:
                week = account["windows"].get("7d", {})
                if week.get("used") is not None or "7d" in account["excluded"]:
                    latest[account["id"]] = account.get("read") or 0
        now = time.time()
        pending = sorted(
            (latest.get(uid, 0), uid.split("-", 1)[0], meta["user"])
            for uid, meta in limits.items()
            if meta.get("enabled")
            and meta.get("user")
            and uid.split("-", 1)[0] in groups
            and now - latest.get(uid, 0) > 1800
        )
        if pending:
            # Reserve time for slow in-flight calls and the final cache read within the unit timeout.
            deadline = time.monotonic() + 90

            def refresh(entry):
                if time.monotonic() >= deadline:
                    return
                _, provider, user = entry
                try:
                    gateway("refresh", {"provider": provider, "user": user}, "POST")
                except OSError:
                    # The final read still contains valid measurements from the other accounts.
                    return

            with ThreadPoolExecutor(max_workers=2) as workers:
                list(workers.map(refresh, pending))
            groups = provider_cards(gateway("cards", {"kept": 1}), limits, rules)
    result = {}
    for p, group in groups.items():
        expected = {k for k, v in limits.items() if k.startswith(p + "-") and v.get("enabled")}
        if not expected:
            result[p] = []
        elif {a["id"] for a in group} == expected:
            result[p] = group
    return result


def gemini(rules):
    def run(*args):
        return subprocess.run(
            [BIN / "agy", *args],
            check=False,
            cwd=HOME,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=45,
        )

    if run("login", "--status").returncode:
        raise PermissionError("login required")
    output = run("usage", "--json")
    if output.returncode:
        raise ValueError("usage unavailable")
    ws = agy_windows(json.loads(output.stdout))
    config = rules.get("gemini", {})
    plan = config.get("plan", "unknown")
    for k, w in ws.items():
        w.update(
            weight=weight("gemini", plan, "gemini/" + k, config, rules),
            cap=config.get("caps", {}).get(k, 100),
        )
    return [
        {
            "id": "gemini-primary",
            "read": int(time.time()),
            "plan": plan,
            "windows": ws,
            "excluded": [],
            "cached": False,
            "failed": False,
        }
    ]
