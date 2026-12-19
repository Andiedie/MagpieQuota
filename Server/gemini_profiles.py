"""Discover local launchers offline and collect Gemini readings by verified identity."""

import json
import os
import re
import secrets
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor
from copy import deepcopy

from preferences import CAP_POOLS, apply_policy, cap_value, default_gemini_caps
from quota import WEIGHTS, account_id, agy_windows, display_email
from sources import BIN, HOME

NATIVE = "native"
NAME = re.compile(r"[a-z0-9][a-z0-9_-]{0,63}")
STATES = ("saved", "missing", "empty", "unsafe")
PLANS = (*WEIGHTS["gemini"], "unknown")


def run_cli(args, timeout):
    env = dict(os.environ, PATH=str(BIN) + os.pathsep + os.defpath, AGY_CLI_DISABLE_AUTO_UPDATE="true")
    return subprocess.run(
        args,
        check=False,
        cwd=HOME,
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        timeout=timeout,
    )


def discover():
    """None means discovery unavailable; only a successful empty inventory means removal."""
    if not (BIN / "agys").is_file():
        return None
    try:
        result = run_cli([BIN / "agys", "ls", "--json"], 5)
        if result.returncode or len(result.stdout) > 1024 * 1024:
            return None
        doc = json.loads(result.stdout)
        if (
            not isinstance(doc, dict)
            or type(doc.get("schemaVersion")) is not int
            or doc["schemaVersion"] != 1
            or not isinstance(doc.get("profiles"), list)
        ):
            return None
        found = {}
        for item in doc["profiles"]:
            name, state = item["name"], item["credentialState"]
            if not NAME.fullmatch(name) or state not in STATES or "agys:" + name in found:
                return None
            found["agys:" + name] = state
        return found
    except (OSError, subprocess.SubprocessError, ValueError, TypeError, KeyError, RecursionError):
        return None


def query(uid, args, deadline):
    if uid == NATIVE:
        command = [BIN / "agy"]
    else:
        name = uid.removeprefix("agys:")
        if uid != "agys:" + name or not NAME.fullmatch(name):
            raise ValueError
        command = [BIN / "agys", "--profile", name]
    timeout = min(35, deadline - time.monotonic()) if deadline is not None else 35
    if timeout <= 0:
        raise TimeoutError
    res = run_cli(command + args, timeout)
    if res.returncode:
        if args[0] == "login" and res.returncode == 1:
            raise PermissionError
        raise ValueError
    return res.stdout


def identity(uid, deadline):
    email = display_email(query(uid, ["login", "--status"], deadline).decode("utf-8", "replace"))
    if not email:
        raise ValueError
    return email


def usage(uid, deadline):
    return agy_windows(json.loads(query(uid, ["usage", "--json"], deadline)))


def choices(config, record, plan):
    """Only managers get launcher names; never return identity bindings or emails."""
    policies = config.get("geminiProfiles", {})
    routes = record.get("routes", {})
    result = []
    for uid in [NATIVE, *sorted((set(routes) | set(policies)) - {NATIVE})]:
        native = uid == NATIVE
        policy = policies.get(uid, {})
        route = routes.get(uid, {})
        state = route.get("state", "pending")
        changed = route.get("changed") and route.get("binding") != policy.get("approved")
        enabled = policy.get("enabled", native) and not changed
        if changed:
            state = "changed"
        elif state in ("disabled", "changed", "pending"):
            state = "pending" if enabled else "disabled"
        elif not enabled and state in ("duplicate", "ready", "auth"):
            state = "disabled"
        tier = policy.get("plan", plan if native else "unknown")
        caps = config["geminiCaps"] if native else policy.get("caps", default_gemini_caps())
        result.append(
            {
                "id": uid,
                "name": "原生 agy" if native else "agys / " + uid[5:],
                "enabled": enabled,
                "plan": tier if not changed and tier in PLANS else "unknown",
                "caps": default_gemini_caps() if changed else caps,
                "state": state,
            }
        )
    return result


def edit(config, payload, record):
    uid = payload.get("id")
    if not isinstance(uid, str) or (uid != NATIVE and uid not in record.get("routes", {})):
        raise ValueError
    enabled, plan, caps = (payload.get(k) for k in ("enabled", "plan", "caps"))
    if (
        not isinstance(enabled, bool)
        or plan not in PLANS
        or not isinstance(caps, dict)
        or set(caps) != set(CAP_POOLS)
    ):
        raise ValueError
    limits = {k: cap_value(caps[k], optional=True) for k in CAP_POOLS}
    route = record.get("routes", {}).get(uid, {})
    if uid == NATIVE:
        config["geminiCaps"] = limits
    config.setdefault("geminiProfiles", {})[uid] = {
        "enabled": enabled,
        "plan": plan,
        "caps": limits,
        "approved": route.get("binding"),
    }


def unavailable(route, account, state, now):
    failures = min(6, route.get("failures", 0) + 1)
    route.update(failures=failures, state=state, retry=now + min(3600, 300 * 2 ** (failures - 1)))
    if account:
        account["failed"] = True
    return account


def collect_profiles(config, previous, inventory, rules, force):
    """Run at most two upstream commands concurrently. Never log raw CLI output."""
    now = int(time.time())
    old = {a.get("route", NATIVE): deepcopy(a) for a in previous.get("accounts", [])}
    prior = previous.get("routes", {})
    routes = {NATIVE: dict(prior.get(NATIVE, {}))}
    known = set(prior) if inventory is None else set(inventory)
    for uid in (known | set(config.get("geminiProfiles", {}))) - {NATIVE}:
        routes[uid] = dict(prior.get(uid, {}))
    native = old.get(NATIVE, {})
    if native.get("email"):
        routes[NATIVE].setdefault("binding", account_id("gemini", native["email"]))
    elif not routes[NATIVE].get("binding"):
        # Never attribute a legacy sample with no identity to a newly identified user.
        old.pop(NATIVE, None)
    plan = rules.get("gemini", {}).get("plan", native.get("plan", "unknown"))
    policies = choices(config, {"routes": routes}, plan)
    deadline = rules["deadline"]
    ttl = rules["staleMinutes"] * 60
    pending = {}
    readings = {}

    def failed(uid, state):
        readings[uid] = unavailable(routes[uid], old.get(uid), state, now)

    with ThreadPoolExecutor(max_workers=2) as pool:
        for row in policies:
            uid = row["id"]
            route = routes[uid]
            file_state = (
                "saved"
                if uid == NATIVE
                else ("unavailable" if inventory is None else inventory.get(uid, "missing"))
            )
            if not row["enabled"]:
                route.update(
                    state="disabled" if file_state == "saved" else file_state, retry=0, failures=0
                )
                continue
            route.pop("changed", None)
            if file_state != "saved":
                route.update(state=file_state, retry=0)
                if file_state == "unavailable" and uid in old:
                    readings[uid] = dict(old[uid], failed=True)
                continue
            last = old.get(uid)
            if not force and now < route.get("retry", 0):
                readings[uid] = last
                continue
            if (
                not force
                and last
                and not last.get("failed")
                and last.get("read")
                and now <= last["read"] + ttl
            ):
                route["state"] = "ready"
                readings[uid] = last
                continue
            if (
                not force
                and route.get("state") == "duplicate"
                and now <= route.get("verified", 0) + ttl
                and any(
                    r.get("binding") == route.get("binding")
                    for k, r in routes.items()
                    if k in pending or readings.get(k)
                )
            ):
                continue
            pending[uid] = pool.submit(identity, uid, deadline)
        # Native wins, then lexical profile order. Identity always precedes usage.
        seen = set()
        queries = {}
        for row in policies:
            uid = row["id"]
            route = routes[uid]
            if uid in pending:
                try:
                    email = pending[uid].result()
                    binding = account_id("gemini", email)
                    if route.get("binding") and route["binding"] != binding:
                        route.clear()
                        route.update(binding=binding, changed=True, state="changed")
                        continue
                    route.update(binding=binding, verified=now)
                except PermissionError:
                    failed(uid, "auth")
                except Exception:  # noqa: BLE001 - never propagate upstream text
                    failed(uid, "unavailable")
            if uid not in pending and not readings.get(uid):
                continue
            binding = route.get("binding")
            if not binding:
                continue
            if binding in seen:
                route.update(state="duplicate", retry=0)
                readings.pop(uid, None)
                continue
            if uid in pending and uid not in readings:
                queries[uid] = (email, pool.submit(usage, uid, deadline))
            elif not readings.get(uid):
                continue
            seen.add(binding)
        for uid, (email, job) in queries.items():
            try:
                windows = job.result()
                # A user can sign in to another account between the two CLI commands.
                current = account_id("gemini", identity(uid, deadline))
                if current != routes[uid]["binding"]:
                    routes[uid] = {"binding": current, "changed": True, "state": "changed"}
                    continue
                readings[uid] = {
                    "email": email,
                    "read": int(time.time()),
                    "windows": windows,
                    "failed": False,
                    "cached": False,
                    "excluded": [],
                }
                routes[uid].update(state="ready", retry=0, failures=0)
            except PermissionError:
                failed(uid, "auth")
            except Exception:  # noqa: BLE001 - isolate a single upstream failure
                failed(uid, "unavailable")
    accounts = []
    states = []
    for row in policies:
        uid = row["id"]
        route = routes[uid]
        if row["enabled"]:
            states.append(route["state"])
        if readings.get(uid):
            accounts.append(apply_policy(dict(readings[uid], route=uid, id=route["binding"]), row))
    record = {"routes": routes, "accounts": accounts, "checked": int(time.time()), "next": now + 60}
    if any(
        route.get("changed") and route.get("binding") != prior.get(uid, {}).get("binding")
        for uid, route in routes.items()
    ):
        # Invalidate editors opened before a change of identity, without exposing an account ID.
        record["consentEpoch"] = secrets.token_hex(12)
    elif "consentEpoch" in previous:
        record["consentEpoch"] = previous["consentEpoch"]
    if not accounts:
        if not states:
            record["empty"] = True
        else:
            record["error"] = "auth" if "auth" in states else "unavailable"
    elif any(s not in ("ready", "duplicate") for s in states) and not any(
        a.get("failed") for a in accounts
    ):
        record["incomplete"] = True
    return record
