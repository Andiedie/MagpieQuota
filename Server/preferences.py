"""Server-side collector preferences. Only the public projection goes to managers."""

import re
import secrets
from urllib.parse import urlsplit

from quota import LABELS, digest, number

LOCAL_URL = "http://127.0.0.1:3425"


def defaults(refresh_stale=False):
    return {
        "revision": "initial",
        "sources": [
            {
                "id": "local",
                "name": "本机 Magpie",
                "url": LOCAL_URL,
                "prefix": "",
                "enabled": True,
                "providers": ["claude", "codex"],
            }
        ],
        "overrides": {},
        "refresh": {
            "magpieMinutes": 10,
            "geminiMinutes": 30,
            "staleMinutes": 30,
            "geminiEnabled": True,
            "refreshStale": refresh_stale,
        },
    }


def origins(config):
    for source in config["sources"]:
        if not source["enabled"]:
            continue
        if source["id"] == "local" and not source["prefix"]:
            tag = ""
        else:
            # A changed destination must not inherit another gateway's readings or account rules.
            tag = digest("\0".join(source[k] for k in ("id", "url", "prefix")))[:24]
        yield tag, source, tuple(source["providers"])
    if config["refresh"]["geminiEnabled"]:
        yield "", None, ("gemini",)


def combined(config, raw):
    """Group the latest contribution from each active origin by provider."""
    result = {}
    for tag, _source, names in origins(config):
        source_data = raw.get("extra", {}).get(tag, {}) if tag else raw
        for provider in names:
            record = source_data.get(provider, {})
            row = result.setdefault(provider, {"accounts": []})
            checked = record.get("checked")
            if checked:
                row["checked"] = min(row.get("checked", checked), checked)
            if record.get("error") or not record:
                row["error"] = record.get("error", "pending")
            row["accounts"].extend(record.get("accounts", []))
    return result


def public(config, data):
    data = combined(config, data)
    sources = [
        {
            **{k: s[k] for k in ("id", "name", "url", "prefix", "enabled", "providers")},
            "hasKey": bool(s.get("key")),
        }
        for s in config["sources"]
    ]
    accounts = []
    for p in LABELS:
        for a in data.get(p, {}).get("accounts", []):
            uid = a["id"]
            item = config["overrides"].get(uid, {})
            windows = a["windows"]
            accounts.append(
                {
                    "id": uid,
                    "sourceId": a.get("sourceId", "gemini" if p == "gemini" else "local"),
                    "provider": p,
                    "label": "账号 " + uid[-4:].upper(),
                    "plan": a["plan"],
                    "enabled": item.get("enabled", True),
                    "caps": {
                        k: item.get("caps", {}).get(k, v.get("cap") or 100) for k, v in windows.items()
                    },
                    "weights": {
                        k: item.get("weights", {}).get(k, v.get("weight"))
                        for k, v in windows.items()
                        if k in item.get("weights", {}) or number(v.get("weight"))
                    },
                }
            )
    return {
        "revision": config["revision"],
        "sources": sources,
        "accounts": accounts,
        "refresh": config["refresh"],
    }


def gateway_url(value, local):
    if not isinstance(value, str) or not re.fullmatch(r"[!-~]{1,512}", value):
        raise ValueError
    value = value.rstrip("/")
    if local:
        if value != LOCAL_URL:
            raise ValueError
        return value
    parts = urlsplit(value)
    if (
        parts.scheme != "https"
        or not parts.hostname
        or parts.username is not None
        or "?" in value
        or "#" in value
        or "\\" in value
        or "%" in value
        or parts.port == 0
        or not re.fullmatch(r"[a-zA-Z0-9.:-]+", parts.netloc)
        or not re.fullmatch(r"(?:/[a-zA-Z0-9_-][a-zA-Z0-9._~-]*)*", parts.path)
    ):
        raise ValueError
    return "https://" + parts.netloc.lower() + parts.path


def source_input(sources, draft):
    if not isinstance(draft, dict):
        raise TypeError
    uid = draft.get("id", "")
    previous = next((s for s in sources if s["id"] == uid), {})
    if not isinstance(uid, str) or (uid and not previous):
        raise ValueError
    url = gateway_url(draft.get("url"), uid == "local")
    prefix = draft.get("prefix", "")
    if (
        not isinstance(prefix, str)
        or len(prefix) > 128
        or (
            prefix
            and not re.fullmatch(
                r"[a-zA-Z0-9_-][a-zA-Z0-9._-]*(?:/[a-zA-Z0-9_-][a-zA-Z0-9._-]*)*", prefix
            )
        )
    ):
        raise ValueError
    name, enabled, providers = draft.get("name"), draft.get("enabled"), draft.get("providers")
    if (
        not isinstance(name, str)
        or not name.strip()
        or len(name) > 64
        or not name.isprintable()
        or not isinstance(enabled, bool)
        or not isinstance(providers, list)
        or not providers
        or any(p not in ("claude", "codex") for p in providers)
        or len(set(providers)) != len(providers)
    ):
        raise ValueError
    key = draft.get("key", "")
    clear = draft.get("clearKey", False)
    if (
        not isinstance(clear, bool)
        or not isinstance(key, str)
        or not re.fullmatch(r"[!-~]{0,2048}", key)
        or (key and clear)
    ):
        raise ValueError
    if not key and not clear and previous.get("key"):
        if previous["url"] != url:
            raise ValueError
        key = previous["key"]
    item = {
        "id": uid or secrets.token_hex(8),
        "url": url,
        "name": name.strip(),
        "prefix": prefix,
        "enabled": enabled,
        "providers": providers,
    }
    if key:
        item["key"] = key
    return item


def change_source(config, payload):
    sources = config["sources"]
    if payload["action"] == "remove":
        uid = payload.get("id")
        if uid == "local" or not any(s["id"] == uid for s in sources):
            raise ValueError
        config["sources"] = [s for s in sources if s["id"] != uid]
        config["overrides"] = {k: v for k, v in config["overrides"].items() if v.get("sourceId") != uid}
        return
    item = source_input(sources, payload.get("source"))
    for s in sources:
        if (
            s["id"] != item["id"]
            and s["url"] == item["url"]
            and s["prefix"] == item["prefix"]
            and set(s["providers"]).intersection(item["providers"])
        ):
            raise ValueError
    for i, s in enumerate(sources):
        if s["id"] == item["id"]:
            sources[i] = item
            return
    if len(sources) >= 8:
        raise ValueError
    sources.append(item)


def configure_account(config, data, payload):
    item = payload.get("account") if payload["action"] == "account" else payload
    if not isinstance(item, dict):
        raise TypeError
    uid = item.get("id")
    entry = next((a for a in public(config, data)["accounts"] if a["id"] == uid), None)
    if entry is None:
        raise ValueError
    if payload["action"] == "resetAccount":
        config["overrides"].pop(uid, None)
        return
    if not isinstance(item.get("enabled"), bool):
        raise TypeError
    result = {"enabled": item["enabled"], "sourceId": entry["sourceId"]}
    for name, maximum in (("caps", 100), ("weights", 1000)):
        values = item.get(name, {})
        if not isinstance(values, dict) or any(
            k not in entry["caps"] or not number(v) or not 0 < v <= maximum for k, v in values.items()
        ):
            raise ValueError
        # Don't freeze automatic defaults when a user only toggles participation.
        result[name] = dict(config["overrides"].get(uid, {}).get(name, {}))
        for k, v in values.items():
            if v != entry[name].get(k):
                result[name][k] = v
    config["overrides"][uid] = result


def effective(config, data):
    """Apply overrides to a view only. Raw measurements stay available for undo."""
    data = combined(config, data)
    result = {}
    for p in LABELS:
        record = data.get(p, {})
        accounts = []
        for a in record.get("accounts", []):
            rule = config["overrides"].get(a["id"])
            if not rule:
                accounts.append(a)
            elif rule["enabled"]:
                ws = {
                    k: dict(
                        v,
                        cap=rule["caps"].get(k, v.get("cap", 100)),
                        weight=rule["weights"].get(k, v.get("weight")),
                    )
                    for k, v in a["windows"].items()
                }
                accounts.append(dict(a, windows=ws))
        result[p] = dict(record, accounts=accounts)
    return result


def change(config, payload, data):
    action = payload.get("action")
    if action in ("source", "remove"):
        change_source(config, payload)
    elif action in ("account", "resetAccount"):
        configure_account(config, data, payload)
    elif action == "refresh":
        refresh = payload.get("refresh")
        if not isinstance(refresh, dict) or refresh.keys() != config["refresh"].keys():
            raise ValueError
        for k, v in refresh.items():
            if type(v) is not type(config["refresh"][k]) or (
                k.endswith("Minutes") and not 1 <= v <= 1440
            ):
                raise ValueError
        config["refresh"] = refresh
    else:
        raise ValueError
