import Foundation

// Run only under Tests/fixture.py with synthetic cards on an ephemeral loopback port.
@main struct Integration {
    static func main() async throws {
        let port = Int(CommandLine.arguments[1])!
        let url = "http://127.0.0.1:\(port)"
        let s = Source(id: "a", name: "A", url: url, fullCaps: true)
        let r = Source(id: "b", name: "B", url: url, prefix: "second", fullCaps: true)
        var prefs = Preferences(sources: [s, r], order: ["a|codex", "a|claude", "b|codex", "b|grok"])
        let first = await Gateway().collect(prefs, previous: Snapshot(), scope: .discover)
        let snap = first.snapshot
        let k = "a|codex"
        let other = "b|codex"
        let members = snap.group(k).accounts
        func expect(_ condition: Bool, _ label: String) {
            guard condition else {
                print("FAIL", label)
                exit(1)
            }
            print("PASS", label)
        }
        expect(
            first.attempts == 0 && members.count == 2 && snap.groups.count == 4
                && snap.group(other).accounts.count == 1, "discover, deduplicate GET, isolate sources")
        let id = members.first(where: { $0.windows["7d"]?.used == 24 })!.id
        let client = Gateway()
        let request = Scope.account(k, id)
        let one = await client.collect(prefs, previous: snap, scope: request)
        expect(
            one.updated == 1 && one.attempts == 1
                && one.snapshot.group(k).accounts.filter { a in a.read != members.first { $0.id == a.id }?.read }
                    .map(\.id) == [id],
            "single account and age")
        let duplicate = await client.collect(prefs, previous: one.snapshot, scope: request)
        expect(duplicate.recent == 1 && duplicate.attempts == 0, "cooldown coalesces clicks")
        let two = await Gateway().collect(prefs, previous: one.snapshot, scope: .provider(k))
        expect(
            two.updated == 2 && two.attempts == 2 && two.snapshot.group(other).oldest == snap.group(other).oldest,
            "provider across all its own accounts")
        let all = await Gateway().collect(prefs, previous: two.snapshot, scope: .all)
        expect(
            all.updated == 5 && all.attempts == 5
                && all.snapshot.group("b|grok").oldest != snap.group("b|grok").oldest,
            "all providers including fourth")
        prefs.staleMinutes = 90
        let recent = await Gateway().collect(prefs, previous: all.snapshot, scope: .sync)
        expect(recent.attempts == 0, "a longer threshold skips the same hour-old reading")
        prefs.staleMinutes = 30
        let active = await Gateway().collect(prefs, previous: all.snapshot, scope: .sync)
        expect(active.attempts == 1 && active.updated == 1, "only stale account polled")
        let observed = await Gateway().collect(prefs, previous: active.snapshot, scope: .sync)
        expect(observed.attempts == 1 && observed.updated == 1,
               "recent cache timestamp cannot substitute for an actual measurement")
        let partial = await Gateway().collect(prefs, previous: active.snapshot, scope: .provider(k))
        expect(
            partial.snapshot.group(k).accounts.count == 2
                && partial.snapshot.group(k).accounts.contains { $0.failed },
            "incomplete response retains missing prior account, with warning")
        var only = prefs
        only.sources = [s]
        only.sources[0].url = url + "/offline"
        only.order = [k]
        let retry = Gateway()
        let error = await retry.collect(only, previous: snap, scope: .sync)
        expect(
            error.failed == 1 && error.snapshot.group(k).oldest == snap.group(k).oldest
                && error.snapshot.errors["a"] != nil, "HTTP failure preserves cache")
        let wait = await retry.collect(only, previous: error.snapshot, scope: .sync)
        expect(
            wait.attempts == 0 && wait.snapshot.errors["a"] != nil && wait.failed == 0,
            "backoff suppresses repeat sync")
        only.sources[0].url = url + "/limited"
        let limited = await Gateway().collect(only, previous: snap, scope: .provider(k))
        expect(limited.failed > 0 && limited.attempts == 1, "429 halts subsequent requests")
        let privateData = String(decoding: try JSONEncoder().encode(all.snapshot), as: UTF8.self)
        expect(
            !privateData.contains("@") && !privateData.contains("unique-card-id"),
            "snapshot omits private identifiers")
    }
}
