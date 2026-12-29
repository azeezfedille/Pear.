import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Keeps this device and its Pear.pair account in step (cloud/CLOUD_API.md §2.2 and §4). Port of the Kotlin SyncEngine.
///
/// There is no outbox. The snapshot in PairStore holds what the server last agreed with, and a local change is whatever
/// differs from it when a push runs. An offline edit therefore survives a restart, because the snapshot was never updated for it.
/// This class is on the main actor, as the stores are. Reading, decoding, encoding and comparing the data is PairWorker's
/// job, off the main thread; only the finished result is written here.
@MainActor @Observable
final class PairSync {
    static let shared = PairSync()

    /// Posted after a pull changed local data, so the screens re-read their stores.
    static let remoteApplied = Notification.Name("PairSync.remoteApplied")

    /// Posted after a pull or a replace changed shared settings. The keys are in userInfo["keys"] as a Set<String>.
    static let settingsApplied = Notification.Name("PairSync.settingsApplied")

    /// Whether Simkl is connected. The app sets it at start. A Simkl library is not synced.
    var simklConnected: () -> Bool = { false }

    /// Writes the watch seconds not yet on disk into the stored log, so a merge reads them. The app sets it at start.
    var flushWatchLog: () -> Void = {}
    /// Called after a pull or a replace wrote the stored watch log, so the live log reads it again. The app sets it at start.
    var watchLogStored: () -> Void = {}

    private(set) var state = PairSyncState()

    private let store: PairStore
    private let client = PairClient()
    private let worker: PairWorker

    private init() {
        let store = PairStore()
        self.store = store
        worker = PairWorker(snapshot: store.snapshot)
    }

    /// Scopes that changed on this device since the last push.
    private var dirty = Set<SyncScope>()
    /// Progress tokens that must go out now (a pause, a close).
    private var forced = Set<String>()
    /// Progress tokens due for the 60-second cadence.
    private var due = Set<String>()
    private var lastProgressPush: [String: Double] = [:]
    /// When each profile's watch log last went out. The throttle is per profile (see pushScopes).
    private var lastWatchLogPush: [String: Double] = [:]

    private var timersRunning = false
    private var pushScheduled = false
    private var cycleRunning = false
    private var cycleAgain = false
    private var pendingReplace = false
    /// Set when the settings switch goes on: the next full pull starts from the beginning, so the account's settings come in.
    private var rePullSettings = false
    /// Unix ms of the last push, for the one-push-per-15-seconds rule.
    private var lastPushAt: Double = 0
    /// How far the server's clock is ahead of this device's, in ms, learned on every pull. Times that cross devices (a record's
    /// `updatedAt`) are compared and stamped on the server's clock, so a device with a wrong clock cannot win or lose by it.
    /// Zero until the first pull, and for a difference under two seconds (that is noise from the request itself).
    private(set) var clockOffsetMs: Double = 0
    /// When the last full sync finished without error, and how many full cycles have ended (any outcome). See `freshen`.
    private var lastFullSyncAt: Date?
    private var fullCyclesEnded = 0
    /// Running time the system grants while a sync is in flight and the app has just left the screen.
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var retrySeconds = SyncRules.retryMinSeconds
    private var retryGen = 0
    /// The shared settings as they were at the last check, to tell a real change from an unrelated defaults write.
    @ObservationIgnored private var lastSettingsFingerprint: String?
    /// Waiting for, or running, the next settings check. Writes that arrive meanwhile are covered by it or the one after.
    @ObservationIgnored private var settingsCheck: Task<Void, Never>?
    @ObservationIgnored private var settingsWritten = false
    /// The defaults-change observer, installed once.
    @ObservationIgnored private var settingsObserver: NSObjectProtocol?

    private struct PushOutcome {
        let sent: Int
        let refused: String?
    }

    /// The device signed out while a pass was running: its result is dropped.
    private struct SignedOut: Error {}
    /// The local data kept changing while a pulled page was being merged.
    private struct LocalDataBusy: Error {}

    var isSignedIn: Bool { store.isSignedIn }

    /// This device's token and id, for the presence calls (PresenceService). Nil when the device is not signed in.
    var bearer: String? { store.credentials?.bearer }
    var deviceID: String? { store.credentials?.deviceID }

    /// Whether this device syncs the shared settings (SyncedSettings). Off until the person turns it on, on this device.
    var syncSettingsOn: Bool { UserDefaults.standard.bool(forKey: Self.settingsFlagKey) }
    static let settingsFlagKey = "pair.syncSettings"

    // MARK: Calls from the app

    /// Start-up: starts the timers and a first sync, when an account is signed in here. Does nothing otherwise.
    func startIfSignedIn() {
        guard store.isSignedIn else { return }
        ensureRunning()
        if syncSettingsOn { takeSettingsBaseline() }
        syncNow()
    }

    /// Syncs now: pushes what changed here, then pulls what changed elsewhere.
    func syncNow() { run(full: true) }

    /// The app came to the foreground.
    func foreground() { syncNow() }

    /// Brings this device up to date before a title opens, so its resume point is the account's and not an older one from
    /// here. Waits at most `timeout` seconds: offline or slow, it gives up and the title opens with what is on the device.
    /// The sync carries on by itself. Does nothing without an account, while paused, or within 5 seconds of a full sync.
    func freshen(timeout: Double = 4) async {
        guard store.isSignedIn else { return }
        if let until = state.pausedUntil, Date.now < until { return }
        if let last = lastFullSyncAt, Date.now.timeIntervalSince(last) < 5 { return }
        let before = fullCyclesEnded
        if cycleRunning { cycleAgain = true } else { run(full: true) }
        let deadline = Date.now.addingTimeInterval(timeout)
        while fullCyclesEnded == before, Date.now < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// The "Sync settings" switch was set. On: the next full pull starts from the beginning, so the account's settings come
    /// in, and a sync runs now. Off: no shared setting is sent or applied from here on.
    func setSyncSettings(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.settingsFlagKey)
        if on { rePullSettings = true }
        guard store.isSignedIn else { return }
        lastSettingsFingerprint = nil
        if on { takeSettingsBaseline() }
        syncNow()
    }

    /// Local data of `kinds` changed for `profile`. Pushed soon. The profile list is global, so its scope has no profile.
    func localChanged(_ kinds: [SyncKind], profile: String = ProfileKeys.activeID) {
        guard store.isSignedIn else { return }
        for kind in kinds {
            dirty.insert(SyncScope(profile: kind == .profile ? "" : profile, kind: kind))
        }
        requestPush()
    }

    /// A playback save for `titleID` in the active profile. `immediate` (a pause or a close) pushes at once; otherwise the
    /// 60-second cadence applies.
    func progressSaved(titleID: String, immediate: Bool) {
        guard store.isSignedIn else { return }
        let profile = ProfileKeys.activeID
        let token = RecordKey.token(profile, titleID)
        dirty.insert(SyncScope(profile: profile, kind: .progress))
        if immediate {
            forced.insert(token)
            run(full: false)
        } else {
            let last = lastProgressPush[token] ?? 0
            if Date().unixMs - last >= SyncRules.progressEveryMs { due.insert(token) }
            requestPush()
        }
    }

    // MARK: Account calls (the settings screen)

    /// Makes an account and signs this device in. The recovery key is shown once: the caller shows it, then calls
    /// `finishSignIn`.
    func createAccount(deviceName: String) async throws -> (accountID: String, recoveryKey: String) {
        let made = try await client.createAccount(deviceName: Self.cleanDeviceName(deviceName), platform: Self.platform)
        store.save(made.credentials)
        return (made.credentials.accountID, made.recoveryKey)
    }

    /// Joins an account with a pair code from a device that is signed in. The caller then asks what to do with local data
    /// and calls `finishSignIn`.
    func joinWithCode(_ code: String, deviceName: String) async throws {
        let credentials = try await client.redeem(
            code: Self.cleanCode(code), deviceName: Self.cleanDeviceName(deviceName), platform: Self.platform)
        store.save(credentials)
    }

    /// Joins an account with its ID and recovery key. The caller then asks what to do with local data and calls `finishSignIn`.
    func joinWithRecoveryKey(accountID: String, recoveryKey: String, deviceName: String) async throws {
        let credentials = try await client.recover(
            accountID: accountID.trimmingCharacters(in: .whitespacesAndNewlines),
            recoveryKey: recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines),
            deviceName: Self.cleanDeviceName(deviceName), platform: Self.platform)
        store.save(credentials)
    }

    /// The device is in the account: starts the sync. `replaceLocal` discards this device's synced data and takes the account's.
    func finishSignIn(replaceLocal: Bool) {
        ensureRunning()
        pendingReplace = replaceLocal
        run(full: true)
    }

    /// A pair code for another device. Valid for five minutes, and once.
    func makePairCode() async throws -> (code: String, expiresAt: Date) {
        guard let credentials = store.credentials else { throw CloudError.rejected(status: 401, code: "unauthorized", message: "This device isn't signed in.") }
        let made = try await client.makeCode(bearer: credentials.bearer)
        return (made.code, Date(timeIntervalSince1970: made.expiresAt / 1000))
    }

    func devices() async throws -> [PairDevice] {
        guard let credentials = store.credentials else { return [] }
        return try await client.devices(bearer: credentials.bearer)
    }

    func revokeDevice(id: String) async throws {
        guard let credentials = store.credentials else { return }
        try await client.revokeDevice(bearer: credentials.bearer, id: id)
    }

    /// Signs this device out. Its token is revoked on the server when that works. The local data stays on the device.
    /// Returns false when the server could not be told; the device is signed out here either way.
    func signOut() async -> Bool {
        var revoked = true
        if let credentials = store.credentials {
            do {
                try await client.revokeDevice(bearer: credentials.bearer, id: credentials.deviceID)
            } catch {
                revoked = false
            }
        }
        forgetHere()
        return revoked
    }

    /// Deletes the account on the server, then forgets it here. The local data stays.
    func deleteAccount() async throws {
        guard let credentials = store.credentials else { return }
        try await client.deleteAccount(bearer: credentials.bearer)
        forgetHere()
    }

    private func forgetHere() {
        store.forget()
        dirty.removeAll()
        forced.removeAll()
        due.removeAll()
        retryGen += 1
        lastSettingsFingerprint = nil
        state = PairSyncState()
    }

    static let platform = "iOS"

    /// A device name the server takes: trimmed and at most 64 characters, never empty.
    static func cleanDeviceName(_ raw: String) -> String {
        let trimmed = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        return trimmed.isEmpty ? "iPhone" : trimmed
    }

    /// A pair code as the server takes it: upper case, without spaces and dashes.
    static func cleanCode(_ raw: String) -> String {
        raw.uppercased().filter { !$0.isWhitespace && $0 != "-" }
    }

    // MARK: Timers and triggers

    private func ensureRunning() {
        guard !timersRunning else { return }
        timersRunning = true
        // The settings screens write their values straight to UserDefaults, so a defaults write is the signal to look.
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
            Task { @MainActor in self?.settingsMayHaveChanged() }
        }
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(SyncRules.pullEverySeconds * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                await self.cycle(full: true)
            }
        }
    }

    /// A defaults write happened. Writes come in bursts (a slider, an import, the progress save), so they are grouped: one
    /// check runs after `settingsGroupSeconds`, however many writes arrived.
    private func settingsMayHaveChanged() {
        guard store.isSignedIn, syncSettingsOn else { return }
        settingsWritten = true
        guard settingsCheck == nil else { return }
        settingsCheck = Task {
            while settingsWritten {
                try? await Task.sleep(nanoseconds: UInt64(SyncRules.settingsGroupSeconds * 1_000_000_000))
                settingsWritten = false
                await checkSettings()
            }
            settingsCheck = nil
        }
    }

    /// Records the settings as they are now, to compare later writes with.
    private func takeSettingsBaseline() {
        Task {
            let now = await worker.settingsState()
            if store.isSignedIn, syncSettingsOn, lastSettingsFingerprint == nil { lastSettingsFingerprint = now.fingerprint }
        }
    }

    /// When a shared setting changed, its scopes are marked dirty and a push is scheduled. The fingerprint check stops the
    /// feedback loop: this device's own writes (the last-sync time, the cursor) change no shared setting, so they mark nothing.
    private func checkSettings() async {
        let now = await worker.settingsState()
        guard store.isSignedIn, syncSettingsOn else { return }
        guard let before = lastSettingsFingerprint else {
            lastSettingsFingerprint = now.fingerprint
            return
        }
        guard now.fingerprint != before else { return }
        lastSettingsFingerprint = now.fingerprint
        dirty.insert(SyncScope(profile: SyncRules.accountScope, kind: .settings))
        for profile in now.profiles {
            dirty.insert(SyncScope(profile: profile, kind: .settings))
        }
        requestPush()
    }

    private func run(full: Bool) {
        Task { await cycle(full: full) }
    }

    private func requestPush() {
        guard !pushScheduled, store.isSignedIn else { return }
        pushScheduled = true
        Task {
            try? await Task.sleep(nanoseconds: UInt64(SyncRules.debounceSeconds * 1_000_000_000))
            let wait = lastPushAt + SyncRules.minPushGapSeconds * 1000 - Date().unixMs
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000)) }
            pushScheduled = false
            await cycle(full: false)
        }
    }

    private func retryIn(seconds: Double) {
        retryGen += 1
        let generation = retryGen
        Task {
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 1) * 1_000_000_000))
            if generation == retryGen { await cycle(full: true) }
        }
    }

    // MARK: One cycle

    /// One pass. `full` covers every scope and pulls; otherwise only the dirty scopes are pushed. A replace (asked for, or
    /// pending) wipes this device's synced data first and takes the account's: the pull runs before the push, so local
    /// leftovers are not sent.
    private func cycle(full: Bool, replaceLocal: Bool = false) async {
        guard let credentials = store.credentials else { return }
        if cycleRunning {
            cycleAgain = true
            return
        }
        if let until = state.pausedUntil, Date.now < until { return }

        let replace = replaceLocal || pendingReplace
        pendingReplace = false
        cycleRunning = true
        let taken = dirty
        dirty.removeAll()
        if full { state.syncing = true }

        beginBackgroundTime()
        await perform(full: full, replace: replace, taken: taken, bearer: credentials.bearer, epoch: store.epoch)
        endBackgroundTime()
        if full { fullCyclesEnded += 1 }

        cycleRunning = false
        if cycleAgain {
            cycleAgain = false
            await cycle(full: true)
        }
    }

    private func perform(full: Bool, replace: Bool, taken: Set<SyncScope>, bearer: String, epoch: Int) async {
        do {
            let outcome: PushOutcome
            if replace {
                wipeLocalSyncData(epoch: epoch)
                store.lastServerTs = 0
                rePullSettings = false
                try await pullAll(bearer: bearer, replacing: true, epoch: epoch)
                // The lists were just rebuilt from the account, so progress keeps its cadence here.
                outcome = try await pushScopes(bearer: bearer, targets: nil, allProgress: false, epoch: epoch)
            } else if full {
                // A full sync sends every progress that differs from the account, whatever the cadence marks say.
                outcome = try await pushScopes(bearer: bearer, targets: nil, allProgress: true, epoch: epoch)
                // The settings switch went on: pull from the start, so the account's settings come in (the cursor may be past them).
                if rePullSettings { store.lastServerTs = 0 }
                try await pullAll(bearer: bearer, replacing: false, epoch: epoch)
                rePullSettings = false
            } else {
                outcome = try await pushScopes(bearer: bearer, targets: taken, allProgress: false, epoch: epoch)
            }

            // A replace wipes local data even when the account sends nothing back, so the screens must re-read.
            if replace { NotificationCenter.default.post(name: Self.remoteApplied, object: nil) }
            retrySeconds = SyncRules.retryMinSeconds
            if full || outcome.sent > 0 { store.lastSyncAt = Date.now }
            if full { lastFullSyncAt = Date.now }
            state.syncing = false
            state.pausedUntil = nil
            state.error = outcome.refused.map { "Some changes were refused by the server (\($0))." }
            state.lastSyncAt = store.lastSyncAt
        } catch {
            // Signed out meanwhile: the state was reset, and nothing of this pass is left to retry.
            guard epoch == store.epoch else { return }
            dirty.formUnion(taken)
            if let error = error as? CloudError {
                onFailure(error)
            } else {
                state.syncing = false
                if error is CancellationError { return }
                state.error = "Sync failed. It will try again."
                retryIn(seconds: retrySeconds)
            }
        }
    }

    private func onFailure(_ error: CloudError) {
        switch error {
        case .quota:
            // Free-plan cap used up: stop, keep the outbox, resume at 00:00 UTC. Never a retry loop.
            let until = nextUTCMidnight()
            state.syncing = false
            state.pausedUntil = until
            state.error = "Sync paused, will resume."
            retryIn(seconds: until.timeIntervalSinceNow)
        case .rejected(_, let code, _) where code == "unauthorized":
            store.forget()
            retryGen += 1
            state = PairSyncState(error: "This device was signed out of Pear.pair. Pair it again to sync.",
                                  needsSignIn: true)
        case .rejected(let status, _, let message) where status < 500:
            state.syncing = false
            state.error = message
        default:
            // Network trouble, a bad answer, or a 5xx: back off, then try again.
            state.syncing = false
            if case .network = error {
                state.error = "No connection to Pear.pair. It will try again."
            } else {
                state.error = "Pear.pair had a problem. It will try again."
            }
            retryIn(seconds: retrySeconds)
            retrySeconds = min(retrySeconds * 2, SyncRules.retryMaxSeconds)
        }
    }

    /// A push that starts as the app leaves the screen gets time to finish. Ended when the cycle ends or the system asks.
    private func beginBackgroundTime() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "pear.pair.sync") { [weak self] in
            self?.endBackgroundTime()
        }
    }

    private func endBackgroundTime() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func nextUTCMidnight() -> Date {
        let day = 86_400_000.0
        return Date(timeIntervalSince1970: ((floor(Date().unixMs / day) + 1) * day) / 1000)
    }

    // MARK: Push

    /// Pushes what differs from the snapshot in `targets` (nil: every scope), in batches of SyncRules.pushBatch.
    private func pushScopes(bearer: String, targets: Set<SyncScope>?, allProgress: Bool, epoch: Int) async throws -> PushOutcome {
        let cadence = PushCadence(forced: forced, due: due,
                                  lastProgressPush: lastProgressPush, lastWatchLogPush: lastWatchLogPush)
        // The marks go with this pass. One made while it is worked out stays for the next.
        if let targets {
            for target in targets where target.kind == .progress { clearProgressFlags(target.profile) }
        } else {
            forced.removeAll()
            due.removeAll()
        }
        let plan = await worker.pendingChanges(targets: targets, allProgress: allProgress, cadence: cadence, context: syncContext())
        try checkSignedIn(epoch)
        lastProgressPush.merge(plan.cadence.lastProgressPush) { _, new in new }
        lastWatchLogPush.merge(plan.cadence.lastWatchLogPush) { _, new in new }
        let pending = plan.pending

        var sent = 0
        var refused: String?
        var start = 0
        while start < pending.count {
            let end = min(start + SyncRules.pushBatch, pending.count)
            let chunk = Array(pending[start..<end])
            start = end
            lastPushAt = Date().unixMs
            let result = try await client.push(bearer: bearer, changes: chunk.map { $0.change })
            try checkSignedIn(epoch)
            // A write the server took but did not apply (it holds a newer record) is not in sync. It must not enter the snapshot.
            let sentKeys = Set(chunk.map(\.key))
            let beaten = result.ignored.filter { sentKeys.contains(RecordKey.make($0.profileID, $0.kind, $0.key)) }
            let beatenKeys = Set(beaten.map { RecordKey.make($0.profileID, $0.kind, $0.key) })
            var accepted: [String: SyncedRecord?] = [:]
            for (index, item) in chunk.enumerated() where result.accepted.contains(index) {
                if beatenKeys.contains(item.key) { continue }
                sent += 1
                accepted.updateValue(item.fingerprint.map { SyncedRecord(fingerprint: $0, updatedAt: item.updatedAt) },
                                     forKey: item.key)
            }
            if let reason = result.rejectedReasons.first { refused = reason }
            await worker.accept(accepted, epoch: epoch)
            try checkSignedIn(epoch)
            // The server's record replaces this device's.
            if !beaten.isEmpty { try await adoptBeaten(beaten, epoch: epoch) }
        }
        return PushOutcome(sent: sent, refused: refused)
    }

    /// Takes the server's records over this device's unsent changes to the same keys. Without this, a refused write left the
    /// device and the account apart for good: the snapshot said "in sync", so nothing was pushed or pulled again.
    /// A merged result that still differs from the server's (a watched marker that is further here) goes out on the next push,
    /// with a time past the server's, so it wins and the loop ends there.
    private func adoptBeaten(_ records: [RemoteChange], epoch: Int) async throws {
        let keys = Set(records.map { RecordKey.make($0.profileID, $0.kind, $0.key) })
        try await applyPage(records, replacing: false, adopting: keys, epoch: epoch)
    }

    private func clearProgressFlags(_ profile: String) {
        let prefix = profile + RecordKey.sep
        forced = forced.filter { !$0.hasPrefix(prefix) }
        due = due.filter { !$0.hasPrefix(prefix) }
    }

    // MARK: Pull

    /// Pages through the account's changes from the cursor, applies them, and moves the cursor only after the last page.
    private func pullAll(bearer: String, replacing: Bool, epoch: Int) async throws {
        var cursor = store.lastServerTs <= 0 ? 0 : max(0, store.lastServerTs - SyncRules.pullOverlapMs)
        var pages = 0
        var more = true
        while more {
            pages += 1
            if pages > SyncRules.maxPages { throw CloudError.badResponse }
            let sentAt = Date().unixMs
            let page = try await client.pull(bearer: bearer, since: cursor)
            try checkSignedIn(epoch)
            learnClock(serverTs: page.serverTs, sentAt: sentAt, receivedAt: Date().unixMs)
            try await applyPage(page.changes, replacing: replacing, epoch: epoch)
            more = page.more
            if more {
                cursor = page.serverTs
            } else {
                store.lastServerTs = page.serverTs
            }
        }
    }

    /// How far the server's clock is ahead of this device's: the server's time against the middle of the request. A difference
    /// under two seconds is taken as none, so network delay never moves the order of two records.
    private func learnClock(serverTs: Double, sentAt: Double, receivedAt: Double) {
        guard serverTs > 0 else { return }
        let offset = serverTs - (sentAt + receivedAt) / 2
        clockOffsetMs = abs(offset) < 2_000 ? 0 : offset.rounded()
    }

    /// Merges one page off the main thread (PairWorker.merge), then saves the result here. The screens are told at once, so
    /// no store can write an older in-memory copy over it.
    private func applyPage(_ changes: [RemoteChange], replacing: Bool, adopting: Set<String> = [], epoch: Int) async throws {
        guard !changes.isEmpty else { return }
        // A store may write while the page is merged (the player's progress save): the merge then runs again on the new data.
        for _ in 0..<3 {
            // Watch seconds not yet on disk go in first, so the merge sees them. Not during a replace: the wipe has just
            // removed the stored log, and a flush would write the old in-memory copy back.
            if !replacing, changes.contains(where: { $0.kind == .watchlog }) { flushWatchLog() }
            var context = syncContext()
            context.replacing = replacing
            context.adopting = adopting
            let edit = await worker.merge(changes, context: context)
            try checkSignedIn(epoch)
            guard context.syncSettings == syncSettingsOn, edit.defaults.isCurrent else { continue }
            edit.defaults.commit()
            if !edit.settingKeys.isEmpty {
                NotificationCenter.default.post(name: Self.settingsApplied, object: nil, userInfo: ["keys": edit.settingKeys])
            }
            // The live log reads the stored one again now, so a later save cannot write the old in-memory copy back over the merge.
            if edit.watchLogChanged { watchLogStored() }
            if edit.changed { NotificationCenter.default.post(name: Self.remoteApplied, object: nil) }
            await worker.save(edit, epoch: epoch)
            try checkSignedIn(epoch)
            return
        }
        throw LocalDataBusy()
    }

    // MARK: Local data

    private func syncContext() -> SyncContext {
        SyncContext(syncSettings: syncSettingsOn, simklConnected: simklConnected(), clockOffsetMs: clockOffsetMs)
    }

    private func checkSignedIn(_ epoch: Int) throws {
        guard epoch == store.epoch else { throw SignedOut() }
    }

    /// Before a replace: this device's synced data goes, and the snapshot with it. The account's data comes in by the pull.
    /// With the settings switch on, the shared settings go too, so the account's settings are the only ones left.
    private func wipeLocalSyncData(epoch: Int) {
        var keys: [String] = [ProfileKeys.list]
        let profileIDs = LocalStore.profiles(DefaultsStage()).list.map(\.id)
        for id in profileIDs {
            keys.append(ProfileKeys.scoped("watch.history", id))
            keys.append(ProfileKeys.scoped("watch.archive", id))
            keys.append(ProfileKeys.scoped("library.local", id))
            keys.append(ProfileKeys.scoped("watch.log", id))
        }
        let settingKeys: [String] = syncSettingsOn
            ? SyncedSettings.allDefaultsKeys(profileIDs: profileIDs).filter { UserDefaults.standard.object(forKey: $0) != nil }
            : []
        keys.append(contentsOf: settingKeys)
        for key in keys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        store.snapshot.write([:], epoch: epoch)
        // The screens and the add-on list must not keep showing what was just removed.
        if !settingKeys.isEmpty {
            NotificationCenter.default.post(name: Self.settingsApplied, object: nil, userInfo: ["keys": Set(settingKeys)])
        }
        // The live watch log must not keep the removed copy, or the next save would write it back.
        watchLogStored()
    }
}
