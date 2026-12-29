import Foundation

// The heavy part of Pear.pair sync: reading this device's data, decoding and encoding it, comparing it with the snapshot
// and merging pulled records into it. It all runs on PairWorker, off the main thread. PairSync stays on the main actor and
// only talks to the server, keeps the state, and writes a finished result into UserDefaults.

/// What the server last agreed with, by record key. Kept in a file: it can be large. A lock guards it, so signing out can
/// clear it at once from the main thread while the worker owns the reading and writing.
final class PairSnapshot: @unchecked Sendable {
    private let lock = NSLock()
    private var cache: [String: SyncedRecord]?
    /// The sign-in the snapshot belongs to (PairStore.epoch). A write made for an earlier one is dropped.
    private var epoch = 0

    func read() -> [String: SyncedRecord] {
        lock.lock(); defer { lock.unlock() }
        return load()
    }

    func write(_ value: [String: SyncedRecord], epoch: Int) {
        lock.lock(); defer { lock.unlock() }
        guard epoch == self.epoch, value != load() else { return }
        store(value)
    }

    /// Signed out: the snapshot goes, and nothing still running for that account can bring it back.
    func clear(epoch: Int) {
        lock.lock(); defer { lock.unlock() }
        self.epoch = epoch
        store([:])
    }

    private func load() -> [String: SyncedRecord] {
        if let cache { return cache }
        let loaded = (try? Data(contentsOf: url))
            .flatMap { try? JSONDecoder().decode([String: SyncedRecord].self, from: $0) } ?? [:]
        cache = loaded
        return loaded
    }

    private func store(_ value: [String: SyncedRecord]) {
        cache = value
        if value.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private var url: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return folder.appendingPathComponent("pear-pair-snapshot.json")
    }
}

/// UserDefaults as one pass of background work sees it. Writes are held back until `commit`, and every value read is
/// remembered: the app's stores keep writing while the pass runs, and a result built on an old value must not be saved.
/// One pass owns it at a time: the worker fills it, then hands it to the main actor.
final class DefaultsStage: @unchecked Sendable {
    private var seen: [String: Any?] = [:]
    private var writes: [String: Any?] = [:]

    func object(_ key: String) -> Any? {
        if let staged = writes[key] { return staged }
        if let known = seen[key] { return known }
        let value = UserDefaults.standard.object(forKey: key)
        seen.updateValue(value, forKey: key)
        return value
    }

    func data(_ key: String) -> Data? { object(key) as? Data }

    /// Nil removes the key.
    func set(_ value: Any?, forKey key: String) { writes.updateValue(value, forKey: key) }

    /// Whether every value read still is what UserDefaults holds. Check and commit on the main actor, with no await
    /// between them: the stores write there, so nothing can slip in.
    var isCurrent: Bool {
        seen.allSatisfy { key, value in
            (UserDefaults.standard.object(forKey: key) as? NSObject) == (value as? NSObject)
        }
    }

    func commit() {
        for (key, value) in writes {
            if let value {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }
}

/// What a pass needs to know from the main actor.
struct SyncContext: Sendable {
    let syncSettings: Bool
    let simklConnected: Bool
    let clockOffsetMs: Double
    /// True only while a replace pull runs: the default profile the device synthesizes must not be kept.
    var replacing = false
    /// Keys (see RecordKey) of server records this device adopts over its own unsent change: the server refused that change
    /// because it holds a newer record.
    var adopting: Set<String> = []
}

/// The progress and watch-log marks that decide what may go out now. PairSync keeps them between passes.
struct PushCadence: Sendable {
    /// Progress tokens that must go out now (a pause, a close).
    var forced: Set<String>
    /// Progress tokens due for the 60-second cadence.
    var due: Set<String>
    var lastProgressPush: [String: Double]
    /// When each profile's watch log last went out. The throttle is per profile.
    var lastWatchLogPush: [String: Double]
}

/// One change that is ready to be sent.
struct PendingChange: @unchecked Sendable {
    let key: String
    let change: [String: Any]
    let updatedAt: Double
    let fingerprint: String?
}

struct PushPlan: Sendable {
    let pending: [PendingChange]
    let cadence: PushCadence
}

/// The result of merging pulled records, not saved yet.
struct PulledEdit: Sendable {
    let defaults = DefaultsStage()
    var snapshot: [String: SyncedRecord]
    /// Local data differs, so the screens must re-read.
    var changed = false
    var watchLogChanged = false
    /// Shared settings that were written or removed.
    var settingKeys = Set<String>()
}

actor PairWorker {
    private let snapshot: PairSnapshot

    init(snapshot: PairSnapshot) {
        self.snapshot = snapshot
    }

    // MARK: Settings

    /// The shared settings this device holds, for the account scope and every profile, as one string. Equal strings mean
    /// that no shared setting changed. Also the profile ids it covered.
    func settingsState() -> (fingerprint: String, profiles: [String]) {
        let agreed = snapshot.read()
        let defaults = DefaultsStage()
        let profiles = LocalStore.profiles(defaults).list.map(\.id)
        var parts: [String] = []
        for scope in [SyncRules.accountScope] + profiles {
            let records = SyncedSettings.localRecords(profile: scope, defaults: defaults, hasSnapshotEntry: { agreed[$0] != nil })
            for (key, record) in records.sorted(by: { $0.key < $1.key }) {
                parts.append(key + RecordKey.sep + record.fingerprint)
            }
        }
        return (parts.joined(separator: "\n"), profiles)
    }

    // MARK: Push

    /// What differs from the snapshot in `targets` (nil: every scope) and may go out now.
    func pendingChanges(targets: Set<SyncScope>?, allProgress: Bool, cadence: PushCadence, context: SyncContext) -> PushPlan {
        // The server's clock: every time that is sent is on it (see PairSync.clockOffsetMs).
        let now = Date().unixMs + context.clockOffsetMs
        let agreed = snapshot.read()
        let defaults = DefaultsStage()
        var cadence = cadence
        var pending: [PendingChange] = []

        for target in targets ?? allScopes(agreed, defaults, context) {
            let local = localRecords(target, agreed, defaults, context)
            // A profile's watch log goes out at most once per window. Decided once per profile, so every changed month of
            // the profile goes out together, and the window is recorded only when something was queued.
            let dueNow = now - (cadence.lastWatchLogPush[target.profile] ?? 0) >= SyncRules.watchLogEveryMs
            var queuedWatchLog = false
            for (key, record) in local.records {
                let old = agreed[key]
                if old?.fingerprint == record.fingerprint { continue }
                if record.kind == .progress,
                   !progressMayPush(record, old: old, now: now, allProgress: allProgress, cadence: &cadence) { continue }
                if record.kind == .watchlog {
                    if !dueNow { continue }
                    queuedWatchLog = true
                }
                let updatedAt = stamp(record.intrinsicAt.map { $0 + context.clockOffsetMs }, old: old, now: now)
                pending.append(PendingChange(
                    key: key,
                    change: changeObject(profile: record.profile, kind: record.kind, key: record.key,
                                         updatedAt: updatedAt, data: record.body),
                    updatedAt: updatedAt,
                    fingerprint: record.fingerprint))
            }
            if queuedWatchLog { cadence.lastWatchLogPush[target.profile] = now }
            // A record the snapshot has but this device no longer holds is a delete. Skipped when the scope could not be
            // read in full, so a damaged local file can never delete data on the server.
            if local.complete {
                for (key, old) in agreed where local.records[key] == nil && RecordKey.inScope(key, target) {
                    guard let parts = RecordKey.parse(key) else { continue }
                    let updatedAt = max(now, old.updatedAt + 1)
                    pending.append(PendingChange(
                        key: key,
                        change: changeObject(profile: parts.profile, kind: parts.kind, key: parts.key,
                                             updatedAt: updatedAt, data: nil),
                        updatedAt: updatedAt,
                        fingerprint: nil))
                }
            }
        }
        return PushPlan(pending: pending, cadence: cadence)
    }

    /// The server took these changes: they are in the snapshot now. A nil value is a delete.
    func accept(_ records: [String: SyncedRecord?], epoch: Int) {
        var agreed = snapshot.read()
        for (key, record) in records { agreed[key] = record }
        snapshot.write(agreed, epoch: epoch)
    }

    /// Writes the snapshot of a pulled edit, after its values were committed.
    func save(_ edit: PulledEdit, epoch: Int) {
        snapshot.write(edit.snapshot, epoch: epoch)
    }

    /// Every scope this device has, or had (a snapshot record whose profile was deleted still needs its tombstone).
    private func allScopes(_ agreed: [String: SyncedRecord], _ defaults: DefaultsStage, _ context: SyncContext) -> Set<SyncScope> {
        var out: Set<SyncScope> = [SyncScope(profile: "", kind: .profile)]
        let settingsOn = context.syncSettings
        for profile in LocalStore.profiles(defaults).list {
            out.insert(SyncScope(profile: profile.id, kind: .history))
            out.insert(SyncScope(profile: profile.id, kind: .progress))
            out.insert(SyncScope(profile: profile.id, kind: .watchlog))
            if syncsLibrary(profile.id, defaults, context) { out.insert(SyncScope(profile: profile.id, kind: .library)) }
            if settingsOn { out.insert(SyncScope(profile: profile.id, kind: .settings)) }
        }
        if settingsOn { out.insert(SyncScope(profile: SyncRules.accountScope, kind: .settings)) }
        for composite in agreed.keys {
            guard let parts = RecordKey.parse(composite) else { continue }
            // With the switch off, a settings record of the snapshot gets no scope: nothing is sent for it.
            if parts.kind == .settings && !settingsOn { continue }
            out.insert(SyncScope(profile: parts.kind == .profile ? "" : parts.profile, kind: parts.kind))
        }
        return out
    }

    private func changeObject(profile: String, kind: SyncKind, key: String, updatedAt: Double, data: [String: Any]?) -> [String: Any] {
        var change: [String: Any] = [
            "profileId": profile,
            "kind": kind.rawValue,
            "key": key,
            "updatedAt": Int64(updatedAt),
        ]
        if let data {
            change["data"] = data
        } else {
            change["deleted"] = true
        }
        return change
    }

    /// The time a local change is pushed with: the record's own time when that is newer than the server's, otherwise one past
    /// what the server holds, so a change that does not move the record's time still wins.
    private func stamp(_ intrinsic: Double?, old: SyncedRecord?, now: Double) -> Double {
        let base = max(min(intrinsic ?? now, now), 1)
        guard let old, base <= old.updatedAt else { return base }
        return max(now, old.updatedAt + 1)
    }

    /// A progress record goes out when it is forced (a pause, a close), or when it is due and its position moved. A full
    /// sync (`allProgress`) sends every one that differs from the account: the forced and due marks live in memory only and
    /// are cleared before the request is made, so a push that failed or never ran (the app was suspended, a restart) is
    /// picked up here.
    private func progressMayPush(_ record: LocalRecord, old: SyncedRecord?, now: Double, allProgress: Bool,
                                 cadence: inout PushCadence) -> Bool {
        let token = RecordKey.token(record.profile, record.key)
        if allProgress || cadence.forced.contains(token) {
            cadence.lastProgressPush[token] = now
            return true
        }
        guard cadence.due.contains(token) else { return false }
        let moved = old.map { movedEnough(record.body, oldFingerprint: $0.fingerprint) } ?? true
        guard moved else { return false }
        cadence.lastProgressPush[token] = now
        return true
    }

    private func movedEnough(_ body: [String: Any], oldFingerprint: String) -> Bool {
        guard let newPosition = (body["position"] as? NSNumber)?.doubleValue,
              let data = oldFingerprint.data(using: .utf8),
              let old = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let oldPosition = (old["position"] as? NSNumber)?.doubleValue else { return true }
        return abs(newPosition - oldPosition) > SyncRules.progressMovedSeconds
    }

    // MARK: Pull

    /// Merges one page into a staged copy of the local data. Profiles first, then settings, then history, library, progress
    /// and the watch log, so a title exists before its progress. Settings are merged only while this device syncs them.
    /// Nothing is saved here (see PulledEdit).
    func merge(_ changes: [RemoteChange], context: SyncContext) -> PulledEdit {
        var edit = PulledEdit(snapshot: snapshot.read())
        let profileChanges = changes.filter { $0.kind == .profile }
        if !profileChanges.isEmpty { applyProfiles(profileChanges, &edit, context) }

        let settingChanges = changes.filter { $0.kind == .settings }
        if !settingChanges.isEmpty, context.syncSettings { applySettings(settingChanges, &edit, context) }

        let groups = Dictionary(grouping: changes.filter { $0.kind != .profile && $0.kind != .settings }) {
            SyncScope(profile: $0.profileID, kind: $0.kind)
        }
        for kind in [SyncKind.history, .library, .progress, .watchlog] {
            for (target, list) in groups where target.kind == kind {
                switch kind {
                case .history: applyHistory(target.profile, list, &edit, context)
                case .library: applyLibrary(target.profile, list, &edit, context)
                case .watchlog: applyWatchLog(target.profile, list, &edit)
                case .progress: applyProgress(target.profile, list, &edit, context)
                case .profile, .settings: break
                }
            }
        }
        return edit
    }

    private func applyProfiles(_ changes: [RemoteChange], _ edit: inout PulledEdit, _ context: SyncContext) {
        let stored = LocalStore.profiles(edit.defaults)
        guard stored.complete else { return }
        let fromNothing = context.replacing && edit.defaults.data(ProfileKeys.list) == nil
        var list = fromNothing ? [] : stored.list
        let pending: Set<String> = context.replacing
            ? [] : pendingKeys(SyncScope(profile: "", kind: .profile), edit, context)
        var touched = false

        for change in changes {
            let key = RecordKey.make(change.profileID, .profile, change.key)
            if pending.contains(key) { continue }
            guard !change.deleted, let data = change.data else {
                // The last profile on the device is never deleted.
                if list.count > 1, list.contains(where: { $0.id == change.key }) {
                    list.removeAll { $0.id == change.key }
                    for base in ProfileKeys.scopedBases {
                        edit.defaults.set(nil, forKey: ProfileKeys.scoped(base, change.key))
                    }
                    edit.snapshot = edit.snapshot.filter { !$0.key.hasPrefix(change.key + RecordKey.sep) }
                    touched = true
                }
                continue
            }
            guard let remote = SyncJSON.decode(Profile.self, data), remote.id == change.key else { continue }
            if Merge.upsertProfile(&list, remote) {
                edit.snapshot[key] = SyncedRecord(fingerprint: Fingerprint.json(SyncJSON.object(remote)), updatedAt: change.updatedAt)
                touched = true
            }
        }
        guard touched, fromNothing || list != stored.list else { return }
        LocalStore.write(ProfileKeys.list, list, edit.defaults)
        edit.changed = true
    }

    private func applyHistory(_ profile: String, _ changes: [RemoteChange], _ edit: inout PulledEdit, _ context: SyncContext) {
        let stored = LocalStore.history(profile, edit.defaults)
        guard stored.complete else { return }
        let pending = pendingKeys(SyncScope(profile: profile, kind: .history), edit, context)
        var lists = HistoryLists(live: stored.live, archive: stored.archive)
        var touched = false

        for change in changes {
            let key = RecordKey.make(profile, .history, change.key)
            // The entry this record belongs to here may have another id (tt… here, tmdb:… there): its own record is the one that counts.
            let decoded = change.deleted ? nil : change.data.flatMap { SyncJSON.decode(WatchHistory.Entry.self, $0) }
            let localID = decoded.flatMap { lists.localEntry($0.id, alias: $0.alias)?.id } ?? change.key
            let localKey = RecordKey.make(profile, .history, localID)
            if pending.contains(key) || pending.contains(localKey) { continue }
            guard !change.deleted, change.data != nil else {
                for id in lists.remove(change.key) { edit.snapshot.removeValue(forKey: RecordKey.make(profile, .history, id)) }
                edit.snapshot.removeValue(forKey: key)
                touched = true
                continue
            }
            guard let remote = decoded, remote.id == change.key else { continue }
            let kept = lists.upsert(remote, force: context.adopting.contains(key))
            // The snapshot holds what the server holds, under the key this device sends the record with.
            edit.snapshot[RecordKey.make(profile, .history, kept)] = SyncedRecord(
                fingerprint: Fingerprint.history(SyncJSON.object(remote)), updatedAt: change.updatedAt)
            if kept != remote.id { edit.snapshot.removeValue(forKey: key) }
            touched = true
        }
        guard touched else { return }
        lists.settle()
        write(lists, over: stored.live, stored.archive, profile: profile, &edit)
    }

    private func applyLibrary(_ profile: String, _ changes: [RemoteChange], _ edit: inout PulledEdit, _ context: SyncContext) {
        if !syncsLibrary(profile, edit.defaults, context) { return }
        let storeKey = ProfileKeys.scoped("library.local", profile)
        let stored = LocalStore.read(storeKey, LocalLibrary.Entry.self, edit.defaults)
        guard stored.complete else { return }
        var list = stored.items
        let pending = pendingKeys(SyncScope(profile: profile, kind: .library), edit, context)
        var touched = false

        for change in changes {
            let key = RecordKey.make(profile, .library, change.key)
            if pending.contains(key) { continue }
            guard !change.deleted, let data = change.data else {
                list.removeAll { $0.item.id == change.key }
                edit.snapshot.removeValue(forKey: key)
                touched = true
                continue
            }
            guard let remote = SyncJSON.decode(LocalLibrary.Entry.self, data), remote.item.id == change.key else { continue }
            Merge.upsertLibrary(&list, remote)
            edit.snapshot[key] = SyncedRecord(fingerprint: Fingerprint.json(SyncJSON.object(remote)), updatedAt: change.updatedAt)
            touched = true
        }
        guard touched else { return }
        list.sort { $0.added > $1.added }
        // A pull also brings back what this device sent itself. That changes nothing, so nothing is written or re-read.
        guard canonical(list.sorted { $0.id < $1.id }) != canonical(stored.items.sorted { $0.id < $1.id }) else { return }
        LocalStore.write(storeKey, list, edit.defaults)
        edit.changed = true
    }

    private func applyProgress(_ profile: String, _ changes: [RemoteChange], _ edit: inout PulledEdit, _ context: SyncContext) {
        let stored = LocalStore.history(profile, edit.defaults)
        guard stored.complete else { return }
        var lists = HistoryLists(live: stored.live, archive: stored.archive)
        var touched = false

        for change in changes {
            let key = RecordKey.make(profile, .progress, change.key)
            // A deleted progress record leaves the local position alone: the history delete handles the title.
            guard !change.deleted, let data = change.data else { continue }
            guard let progress = SyncJSON.decode(ProgressData.self, data) else { continue }
            // Decided by time alone (on the server's clock): the newer position wins, a newer local one stays and is pushed.
            // An unsent local change is no reason to skip: a pulled history record rewrites the same entry, which used to make
            // the newest position look like an unsent edit, and it was thrown away.
            guard let kept = lists.applyProgress(change.key, progress, updatedAt: change.updatedAt,
                                                 localShiftMs: context.clockOffsetMs,
                                                 force: context.adopting.contains(key)) else { continue }
            edit.snapshot[RecordKey.make(profile, .progress, kept)] = SyncedRecord(
                fingerprint: Fingerprint.json(SyncJSON.object(progress)), updatedAt: change.updatedAt)
            touched = true
        }
        guard touched else { return }
        lists.settle()
        write(lists, over: stored.live, stored.archive, profile: profile, &edit)
    }

    /// Stages the history lists when a title differs from what is stored. The order alone is no reason: the screens sort
    /// by recency themselves, and the archive is never shown.
    private func write(_ lists: HistoryLists, over live: [WatchHistory.Entry], _ archive: [WatchHistory.Entry],
                       profile: String, _ edit: inout PulledEdit) {
        func form(_ a: [WatchHistory.Entry], _ b: [WatchHistory.Entry]) -> Data? {
            canonical([a.sorted { $0.id < $1.id }, b.sorted { $0.id < $1.id }])
        }
        guard form(lists.live, lists.archive) != form(live, archive) else { return }
        LocalStore.writeHistory(profile, lists, edit.defaults)
        edit.changed = true
    }

    /// Equal values give equal bytes.
    private func canonical<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(value)
    }

    /// Merges pulled settings. Only the shared keys are written, whatever the record says. A key with a local change that
    /// has not gone out yet is left alone: that change is pushed and wins.
    private func applySettings(_ changes: [RemoteChange], _ edit: inout PulledEdit, _ context: SyncContext) {
        var pendingByProfile: [String: Set<String>] = [:]
        var writes: [String: Any] = [:]
        var removed = Set<String>()

        for change in changes {
            guard let key = SyncedSettings.defaultsKey(profile: change.profileID, key: change.key) else { continue }
            let composite = RecordKey.make(change.profileID, .settings, change.key)
            if pendingByProfile[change.profileID] == nil {
                let fresh: Set<String> = context.replacing
                    ? [] : pendingKeys(SyncScope(profile: change.profileID, kind: .settings), edit, context)
                pendingByProfile[change.profileID] = fresh
            }
            if pendingByProfile[change.profileID]?.contains(composite) == true { continue }

            guard let data = change.data, !change.deleted else {
                writes.removeValue(forKey: key)
                if edit.defaults.object(key) != nil { removed.insert(key) }
                edit.snapshot.removeValue(forKey: composite)
                continue
            }
            guard let value = SyncedSettings.decode(data), let encoded = SyncedSettings.encode(value) else { continue }
            removed.remove(key)
            // A value is written only when it differs. Both sides are compared as their wire form, so a Data or a number reads the same.
            let current = edit.defaults.object(key).flatMap { SyncedSettings.encode($0) }
            if current.map({ Fingerprint.json($0) }) != Fingerprint.json(encoded) { writes[key] = value }
            edit.snapshot[composite] = SyncedRecord(fingerprint: Fingerprint.json(encoded), updatedAt: change.updatedAt)
        }

        for key in removed { edit.defaults.set(nil, forKey: key) }
        for (key, value) in writes { edit.defaults.set(value, forKey: key) }
        edit.settingKeys = removed.union(writes.keys)
        if !edit.settingKeys.isEmpty { edit.changed = true }
    }

    /// Merges pulled watch-log months into this device's log (see LocalStore.mergeWatchLogs). Deletes are ignored, and a
    /// local change that has not gone out is not skipped: the merge keeps both sides, so nothing is lost. The snapshot takes
    /// the server's form of each month, so a month holding more than the server has differs from the snapshot and is pushed back.
    private func applyWatchLog(_ profile: String, _ changes: [RemoteChange], _ edit: inout PulledEdit) {
        let stored = LocalStore.watchLog(profile, edit.defaults)
        guard stored.complete else { return }
        let local = stored.days
        var merged = local
        for change in changes {
            // A watch log is never removed from the server, so a delete is ignored.
            guard !change.deleted, let data = change.data else { continue }
            guard change.key.range(of: #"^\d{4}-\d{2}$"#, options: .regularExpression) != nil else { continue }
            let days = (LocalStore.decodeWatchLogMonth(data) ?? [:]).filter { String($0.key.prefix(7)) == change.key }
            guard !days.isEmpty else { continue }
            merged = LocalStore.mergeWatchLogs(merged, days)
            // The snapshot holds what the server holds: this month in its canonical form, not the merged one.
            edit.snapshot[RecordKey.make(profile, .watchlog, change.key)] = SyncedRecord(
                fingerprint: Fingerprint.json(LocalStore.watchLogBody(days)), updatedAt: change.updatedAt)
        }
        guard merged != local, let encoded = try? JSONEncoder().encode(merged) else { return }
        edit.defaults.set(encoded, forKey: ProfileKeys.scoped("watch.log", profile))
        edit.changed = true
        edit.watchLogChanged = true
    }

    // MARK: Local data

    /// Whether this profile's library is synced over Pear.pair (see LocalStore.syncsLibrary).
    private func syncsLibrary(_ profile: String, _ defaults: DefaultsStage, _ context: SyncContext) -> Bool {
        LocalStore.syncsLibrary(profile: profile, simklConnected: context.simklConnected, defaults)
    }

    private func localRecords(_ target: SyncScope, _ agreed: [String: SyncedRecord], _ defaults: DefaultsStage,
                              _ context: SyncContext) -> LocalSet {
        switch target.kind {
        case .profile:
            return LocalStore.profileRecords(defaults)
        case .history:
            return LocalStore.historyRecords(target.profile, defaults)
        case .progress:
            return LocalStore.progressRecords(target.profile, defaults)
        case .library:
            if !syncsLibrary(target.profile, defaults, context) { return LocalSet(records: [:], complete: false) }
            return LocalStore.libraryRecords(target.profile, defaults)
        case .settings:
            // Off: this device holds nothing for the account. Incomplete, so no tombstone is sent either.
            guard context.syncSettings else { return LocalSet(records: [:], complete: false) }
            return LocalSet(records: SyncedSettings.localRecords(profile: target.profile, defaults: defaults,
                                                                 hasSnapshotEntry: { agreed[$0] != nil }),
                            complete: true)
        case .watchlog:
            return LocalStore.watchLogRecords(target.profile, defaults)
        }
    }

    /// Keys whose local record differs from the snapshot, or that the snapshot has and this device no longer holds.
    private func pendingKeys(_ target: SyncScope, _ edit: PulledEdit, _ context: SyncContext) -> Set<String> {
        let local = localRecords(target, edit.snapshot, edit.defaults, context)
        var out = Set<String>()
        for (key, record) in local.records where edit.snapshot[key]?.fingerprint != record.fingerprint {
            out.insert(key)
        }
        if local.complete {
            for key in edit.snapshot.keys where RecordKey.inScope(key, target) && local.records[key] == nil {
                out.insert(key)
            }
        }
        // A key the server just refused is taken from the server, so it is not a local change any more.
        return out.subtracting(context.adopting)
    }
}
