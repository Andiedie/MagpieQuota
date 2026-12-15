"""Serve all views from a single private snapshot. Account emails belong only in authorized detail responses."""

from quota import LABELS, PERIODS, digest, iso, number, pool, window


def state(record, now):
    accounts = record.get("accounts", [])
    dates = [a.get("read") or 0 for a in accounts]
    observed = min(dates, default=0) or None
    metrics = pool(accounts, now)
    if record.get("error") == "auth":
        status, reason = "auth", "采集端需重新登录"
    elif not accounts:
        status, reason = "missing", "暂无已启用的额度读数"
    elif record.get("error") or not observed or now - observed > 60 * record.get("staleMinutes", 30):
        status, reason = "stale", "上次读数已过期或同步失败"
    elif metrics["estimated"]:
        status, reason = "estimated", "部分账号重置后待读"
    elif (
        any(a.get("failed") for a in accounts)
        or metrics["usedPct"] is None
        or metrics["expectedUsedPct"] is None
    ):
        status, reason = "partial", "部分窗口或重置时间未知"
    else:
        status, reason = "ok", None
    return {
        "status": status,
        "reason": reason,
        "observedAt": iso(observed),
        "checkedAt": iso(record.get("checked")),
    }, metrics


def summary(data, now):
    rows = []
    for p, label in LABELS.items():
        info, metrics = state(data.get(p, {}), now)
        metrics.pop("events")
        rows.append(dict(id=p, label=label, period="7d", **info, **metrics))
    return {
        "schemaVersion": 1,
        "revision": digest(repr(rows))[:24],
        "generatedAt": iso(now),
        "pools": rows,
    }


def forecast(data, now):
    events = [
        dict(id=p, **e)
        for p in LABELS
        for e in pool(data.get(p, {}).get("accounts", []), now)["events"]
    ]
    return {"generatedAt": iso(now), "events": sorted(events, key=lambda e: e["at"])}


def detail(p, data, now, scopes):
    record = data.get(p, {})
    entries = record.get("accounts", [])
    accounts = []
    left = total = 0
    known = True
    for a in entries:
        ws = [window(a["windows"][k], k, now) for k in PERIODS if k in a["windows"]]
        accounts.append(
            {
                "label": a.get("email") or "账号 " + a["id"][-4:].upper(),
                "email": a.get("email"),
                "plan": a["plan"],
                "windows": ws,
                "observedAt": iso(a.get("read")),
            }
        )
        by_key = {w["period"]: w for w in ws}
        if p == "claude" and "fable/7d" not in a.get("excluded", []):
            f, w = by_key.get("fable/7d", {}), by_key.get("7d", {})
            if all(
                x.get("weight") and x.get("capPct") and x.get("usedPct") is not None for x in (f, w)
            ):
                fc, wc = [x["capPct"] * x["weight"] for x in (f, w)]
                total += fc
                left += min(fc * (100 - f["usedPct"]), wc * (100 - w["usedPct"]))
            else:
                known = False
    wallet = None
    if p == "codex" and "wallet" in scopes:
        amounts = [a["credits"] for a in entries if number(a.get("credits"))]
        stamps = [v for a in entries for v in a.get("expiries", []) if v is None or v > now]
        wallet = {
            "credits": sum(amounts) if amounts else None,
            "expiries": [iso(v) for v in sorted(stamps, key=lambda x: x or float("inf"))],
            "partial": len(amounts) != len(entries) or any("quantity" not in a for a in entries),
        }
    fable = None
    if p == "claude" and any("fable/7d" in a.get("windows", {}) for a in entries):
        fable = pool(entries, now, "fable/7d")
        fable.pop("events")
    return dict(
        fable=fable,
        id=p,
        label=LABELS[p],
        accounts=accounts,
        wallet=wallet,
        **state(record, now)[0],
        usableFablePct=left / total if known and total else None,
    )


def mac_snapshot(data, now, scopes):
    def apple(t):
        return t - 978307200 if t else None

    out = {"groups": {}, "catalog": {"local": []}, "checked": {}, "errors": {}}
    times = []
    for p in LABELS:
        record = data.get(p, {})
        source = "agy-cli" if p == "gemini" else p
        gid = "local|" + source
        out["catalog"]["local"].append(source)
        group = {"id": gid, "accounts": [], "issue": state(record, now)[0]["reason"]}
        if record.get("checked"):
            times.append(record["checked"])
        for a in record.get("accounts", []):
            uid = a["id"]
            acc = {
                "id": uid,
                "email": a.get("email"),
                "plan": a["plan"],
                "read": apple(a.get("read")),
                "cached": a.get("cached", False),
                "failed": a.get("failed", False),
                "windows": {},
                "excluded": a.get("excluded", []),
                "expiries": [],
            }
            for k, w in a["windows"].items():
                acc["windows"][k] = {
                    "id": uid,
                    "weight": w.get("weight"),
                    "cap": w.get("cap"),
                    "used": w.get("used"),
                    "reset": apple(w.get("reset")),
                    "since": apple(w.get("since")),
                    "duration": PERIODS[k],
                    "estimated": False,
                }
            if "wallet" in scopes and p == "codex":
                acc.update(
                    credits=a.get("credits"),
                    quantity=a.get("quantity"),
                    expiries=[apple(t) for t in a.get("expiries", [])],
                )
            group["accounts"].append(acc)
        out["groups"][gid] = group
    if times:
        out["checked"]["local"] = apple(min(times))
    return out
