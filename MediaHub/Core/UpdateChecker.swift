import CryptoKit
import Foundation
import Observation
import os
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// The update check, the same idea as the desktop app's (UpdateNotice.kt / ReleaseCheck.kt):
// a few seconds after launch and then every six hours it reads the GitHub releases of `UpdateConfig.repo`, and the tag
// number alone decides: a release with a higher version than this build, carrying an .ipa, is an update. Nothing
// downloads until the person taps Update now; the card then shows progress and offers Install.
// iOS cannot replace itself, so Install hands the downloaded .ipa to the share sheet (LiveContainer, SideStore,
// Files, ...). Nothing shows when the app is up to date, or offline.

// MARK: - Config

enum UpdateConfig {
    /// The GitHub repo (`owner/name`) whose releases are read, the same way the desktop app does it.
    /// A release counts only when it has an .ipa attached, so desktop-only releases in a shared repo are ignored.
    /// Change it here if the project moves.
    static let repo = "azeezfedille/Pear."

    /// The version this build is: MARKETING_VERSION in project.yml. Bump it with every release you tag.
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.5"
    }

    /// How often the app checks again while it runs.
    static let recheck: TimeInterval = 6 * 60 * 60
}

private let updateLog = Logger(subsystem: "com.mediahub.pear", category: "Update")

// MARK: - Version

/// A version such as `0.1.1-Alpha`: dot-separated numbers, then an optional pre-release word.
/// A release is newer than the pre-release of the same numbers (`0.1.1` > `0.1.1-Alpha`). Two pre-release words
/// compare as plain lower-case text (`alpha` < `beta` < `rc`).
struct PearVersion: Comparable, Equatable {
    let numbers: [Int]
    let preRelease: String?

    static func < (a: PearVersion, b: PearVersion) -> Bool { a.compared(to: b) < 0 }

    private func compared(to other: PearVersion) -> Int {
        for i in 0..<max(numbers.count, other.numbers.count) {
            let mine = i < numbers.count ? numbers[i] : 0
            let theirs = i < other.numbers.count ? other.numbers[i] : 0
            if mine != theirs { return mine < theirs ? -1 : 1 }
        }
        switch (preRelease, other.preRelease) {
        case (nil, nil): return 0
        case (nil, _): return 1
        case (_, nil): return -1
        case let (a?, b?):
            let x = a.lowercased(), y = b.lowercased()
            return x == y ? 0 : (x < y ? -1 : 1)
        }
    }

    /// The version in `text`, or nil if it is not numbers with an optional `-word` (so `v0.1.1` is not one).
    static func parse(_ text: String) -> PearVersion? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let head = parts.first, !head.isEmpty else { return nil }
        var numbers: [Int] = []
        for piece in head.split(separator: ".", omittingEmptySubsequences: false) {
            guard !piece.isEmpty, piece.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(piece) else { return nil }
            numbers.append(n)
        }
        var pre: String?
        if parts.count == 2 {
            let word = parts[1]
            guard !word.isEmpty, word.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") }) else { return nil }
            pre = String(word)
        }
        return PearVersion(numbers: numbers, preRelease: pre)
    }
}

// MARK: - GitHub releases

/// A release as the GitHub API lists it (`GET /repos/{repo}/releases`). Fields not listed here are ignored.
struct GitHubRelease: Decodable {
    let tagName: String
    let draft: Bool
    let prerelease: Bool
    let assets: [GitHubAsset]
    let body: String?

    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name", draft, prerelease, assets, body
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try c.decodeIfPresent(String.self, forKey: .tagName) ?? ""
        draft = try c.decodeIfPresent(Bool.self, forKey: .draft) ?? false
        prerelease = try c.decodeIfPresent(Bool.self, forKey: .prerelease) ?? false
        assets = try c.decodeIfPresent([GitHubAsset].self, forKey: .assets) ?? []
        body = try c.decodeIfPresent(String.self, forKey: .body)
    }
}

/// A file attached to a release. `digest` is `sha256:<hex>` when GitHub has one for the file, else nil.
struct GitHubAsset: Decodable {
    let name: String
    let size: Int64
    let digest: String?
    let browserDownloadUrl: String

    private enum CodingKeys: String, CodingKey {
        case name, size, digest, browserDownloadUrl = "browser_download_url"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        digest = try c.decodeIfPresent(String.self, forKey: .digest)
        browserDownloadUrl = try c.decodeIfPresent(String.self, forKey: .browserDownloadUrl) ?? ""
    }
}

/// The file an update would hand over. `sha256` is lowercase hex, or nil when GitHub gave none.
struct ReleaseAsset: Equatable {
    let name: String
    let url: URL
    let size: Int64
    let sha256: String?
}

/// A release with a higher version than this build. `version` is the tag's number, e.g. `0.1.1-Alpha`.
struct AvailableUpdate: Equatable {
    let version: String
    let asset: ReleaseAsset
    /// Markdown notes of every release newer than this build, newest first. Empty when none were written.
    let notes: String
}

extension AvailableUpdate: Identifiable { var id: String { version } }

/// The notes of all releases between this build and the newest, so skipped versions are not lost.
private func notesSince(_ current: PearVersion, in releases: [GitHubRelease]) -> String {
    let newer = releases.compactMap { r -> (PearVersion, String, String)? in
        let text = releaseVersionText(r.tagName)
        guard !r.draft, let v = PearVersion.parse(text), v > current,
              r.assets.contains(where: { $0.name.lowercased().hasSuffix(".ipa") }),
              let body = r.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty else { return nil }
        return (v, text, body)
    }
    return newer.sorted { $0.0 > $1.0 }.map { "## Version \($0.1)\n\($0.2)" }.joined(separator: "\n")
}

/// What the app does about the newest release. Only the version number decides.
enum ReleaseDecision {
    case upToDate
    case available(AvailableUpdate)
    /// The check could not be done, so the app says nothing. The text is for the log.
    case unknown(String)
}

/// The version as written in a release tag: `ios-v0.1.1`, `desktop-v0.1.1` and `v0.1.1` all read `0.1.1`.
func releaseVersionText(_ tag: String) -> String {
    var t = tag.trimmingCharacters(in: .whitespacesAndNewlines)
    for prefix in ["ios-v", "desktop-v", "v"] where t.hasPrefix(prefix) {
        t.removeFirst(prefix.count)
        break
    }
    return t
}

/// The SHA-256 GitHub gives `asset` as lowercase hex, or nil when it gives none (or gives something that is not one).
private func sha256Of(_ asset: GitHubAsset) -> String? {
    guard let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
    let hex = digest.dropFirst("sha256:".count).lowercased()
    guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
    return hex
}

/// Of the releases that are not drafts, have a version in their tag and carry an .ipa, the one with the highest
/// version. Pre-releases count: manual uploads are often marked as one.
private func pickInstaller(_ releases: [GitHubRelease]) -> (release: GitHubRelease, asset: GitHubAsset, version: PearVersion)? {
    var best: (release: GitHubRelease, asset: GitHubAsset, version: PearVersion)?
    for release in releases where !release.draft {
        guard let version = PearVersion.parse(releaseVersionText(release.tagName)),
              let asset = release.assets.first(where: { $0.name.lowercased().hasSuffix(".ipa") })
        else { continue }
        if best == nil || version > best!.version { best = (release, asset, version) }
    }
    return best
}

/// Reads the newest releases of `repo` and says whether one has a higher version than `current` and carries an .ipa.
/// Never throws: no answer, a bad status or a list that does not read all come back as `.unknown`, so an offline
/// start stays quiet. No stored state: the tag number is the whole decision.
func checkForRelease(repo: String, current: String) async -> ReleaseDecision {
    let r = repo.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n\t"))
    guard !r.isEmpty, let url = URL(string: "https://api.github.com/repos/\(r)/releases?per_page=15") else {
        return .unknown("no update repo is set")
    }
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
    let releases: [GitHubRelease]
    do {
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            return .unknown("the release list answered \(http.statusCode)")
        }
        releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
    } catch is CancellationError {
        return .unknown("cancelled")
    } catch {
        return .unknown(error.localizedDescription)
    }
    guard let (release, asset, newest) = pickInstaller(releases) else {
        return .unknown("no release has an .ipa")
    }
    guard let now = PearVersion.parse(current) else {
        return .unknown("this build's version '\(current)' is not numbers")
    }
    if newest <= now { return .upToDate }
    guard let fileURL = URL(string: asset.browserDownloadUrl) else {
        return .unknown("the release's file link does not read")
    }
    let file = ReleaseAsset(name: asset.name, url: fileURL, size: asset.size, sha256: sha256Of(asset))
    return .available(AvailableUpdate(version: releaseVersionText(release.tagName), asset: file,
                                      notes: notesSince(now, in: releases)))
}

// MARK: - Download

private enum UpdateFiles {
    /// Where downloaded files wait: a folder of their own in Caches, cleared before each new download.
    static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pear-update", isDirectory: true)
    }
}

private struct UpdateFileError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// The SHA-256 of the file at `url`, as lowercase hex. Reads in chunks, so a large file never sits in memory.
private func sha256Hex(of url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
        guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// One download task with progress, reported at most about ten times a second. Cancelling the awaiting task cancels it.
private final class UpdateDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let fallbackTotal: Int64
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var cancelled = false
    private var fileError: Error?
    private var lastReport = Date.distantPast

    init(destination: URL, fallbackTotal: Int64, onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.destination = destination
        self.fallbackTotal = fallbackTotal
        self.onProgress = onProgress
    }

    func run(_ url: URL) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.lock()
                if cancelled {
                    lock.unlock()
                    c.resume(throwing: CancellationError())
                    return
                }
                continuation = c
                let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
                let t = s.downloadTask(with: url)
                session = s
                task = t
                lock.unlock()
                t.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    private func cancel() {
        lock.lock()
        cancelled = true
        let t = task
        lock.unlock()
        t?.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let now = Date()
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : (fallbackTotal > 0 ? fallbackTotal : -1)
        guard (total > 0 && totalBytesWritten >= total) || now.timeIntervalSince(lastReport) >= 0.1 else { return }
        lastReport = now
        onProgress(totalBytesWritten, total)
    }

    /// The system deletes the temporary file when this returns, so it is moved here.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            fileError = UpdateFileError("the download answered \(http.statusCode)")
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            fileError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let c = continuation
        continuation = nil
        let s = self.session
        self.session = nil
        let wasCancelled = cancelled
        lock.unlock()
        s?.finishTasksAndInvalidate()
        if wasCancelled {
            c?.resume(throwing: CancellationError())
        } else if let failure = fileError ?? error {
            c?.resume(throwing: failure)
        } else {
            c?.resume()
        }
    }
}

/// Downloads `asset` into the update folder and returns the file. `onProgress` gets (bytes done, total or -1 if unknown).
/// When the release gave a SHA-256, the file must have it: otherwise it is deleted and this throws.
func downloadUpdate(_ asset: ReleaseAsset, onProgress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
    let fm = FileManager.default
    let folder = UpdateFiles.folder
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let name = (asset.name as NSString).lastPathComponent
    let fileName = name.isEmpty ? "PearUpdate.ipa" : name
    let target = folder.appendingPathComponent(fileName)

    // A file from an earlier run (the person chose Later) is used again when it is the one this release has.
    if fm.fileExists(atPath: target.path), asset.size > 0,
       let size = (try? fm.attributesOfItem(atPath: target.path))?[.size] as? Int64, size == asset.size,
       asset.sha256 == nil || (try? sha256Hex(of: target)) == asset.sha256 {
        onProgress(asset.size, asset.size)
        return target
    }
    for old in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
        try? fm.removeItem(at: old)
    }

    // A staging file of its own: a cancelled download must never delete a newer one that replaced it.
    let staging = folder.appendingPathComponent("\(fileName).\(UInt64(Date().timeIntervalSince1970 * 1000)).download")
    defer { try? fm.removeItem(at: staging) }
    try await UpdateDownload(destination: staging, fallbackTotal: asset.size, onProgress: onProgress).run(asset.url)
    try Task.checkCancellation()
    if let expected = asset.sha256 {
        let actual = try sha256Hex(of: staging)
        guard actual == expected else {
            throw UpdateFileError("the file is not the one the release has (its SHA-256 is \(actual))")
        }
    }
    try? fm.removeItem(at: target)
    try fm.moveItem(at: staging, to: target)
    return target
}

// MARK: - Checker

/// Bytes so far of a download, and the total (-1 while it is unknown).
struct UpdateProgress: Equatable {
    var done: Int64 = 0
    var total: Int64 = -1
    var fraction: Double? { total > 0 ? min(max(Double(done) / Double(total), 0), 1) : nil }
}

/// Where the notice is in an update. No phase at all (nil) means no card.
enum UpdatePhase: Equatable {
    /// A newer release exists. Nothing downloads until the person says so.
    case available(AvailableUpdate)
    /// The person asked for the update and the file is coming down.
    case downloading(AvailableUpdate)
    /// The file is on disk and checked: the person can update now, or later.
    case ready(AvailableUpdate, URL)
    /// The file went to another app (the one that installs it). The note goes away by itself.
    case handedOver(AvailableUpdate)

    var update: AvailableUpdate {
        switch self {
        case .available(let u), .downloading(let u), .ready(let u, _), .handedOver(let u): return u
        }
    }
}

@MainActor @Observable
final class UpdateChecker {
    static let shared = UpdateChecker()

    private(set) var phase: UpdatePhase?
    private(set) var progress = UpdateProgress()

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var dismissed = false
    /// The last download the person started did not finish.
    private(set) var downloadFailed = false
    @ObservationIgnored private var lastCheck = Date.distantPast

    private init() {}

    private static let supported: Bool = {
        #if os(macOS)
        false
        #else
        true
        #endif
    }()

    /// Checks a few seconds after launch (not during the launch intro) and then every six hours while the app runs.
    func start() {
        // Releases carry an .ipa, which a Mac cannot install: the Mac build never offers an update.
        guard Self.supported, loop == nil, !UpdateConfig.repo.isEmpty else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: .seconds(UpdateConfig.recheck))
            }
        }
    }

    /// The loop's sleep does not run while the app is suspended, so coming back checks again when six hours have
    /// passed.
    func foreground() {
        guard loop != nil else { return }
        guard Date().timeIntervalSince(lastCheck) >= UpdateConfig.recheck else { return }
        Task { await check() }
    }

    /// Later: the card goes and stays away until the next launch.
    func later() {
        dismissed = true
        phase = nil
    }

    /// Update now: starts the download. The only way one begins.
    func downloadNow() {
        guard !busy, case .available(let update)? = phase else { return }
        Task { await download(update) }
    }

    /// Install: the file goes to the share sheet, where the person picks the app that installs it.
    func installNow() {
        guard case .ready(let update, let file)? = phase else { return }
        presentShareSheet(for: file) { [weak self] completed in
            guard completed, let self else { return } // cancelled: the card stays, ready
            self.phase = .handedOver(update)
            Task {
                try? await Task.sleep(for: .seconds(4))
                if case .handedOver? = self.phase { self.phase = nil }
            }
        }
    }

    // MARK: Steps

    private func check() async {
        // Once there is a card, or the person said Later, the check leaves it alone.
        guard !busy, phase == nil, !dismissed else { return }
        busy = true
        lastCheck = Date()
        defer { busy = false }
        switch await checkForRelease(repo: UpdateConfig.repo, current: UpdateConfig.currentVersion) {
        case .available(let update):
            phase = .available(update)
        case .upToDate:
            // Installed (or never needed): a file left over from an earlier download is no use any more.
            try? FileManager.default.removeItem(at: UpdateFiles.folder)
        case .unknown(let reason):
            updateLog.info("no update check: \(reason, privacy: .public)")
        }
    }

    private func download(_ update: AvailableUpdate) async {
        busy = true
        defer { busy = false }
        downloadFailed = false
        phase = .downloading(update)
        progress = UpdateProgress()
        do {
            let file = try await downloadUpdate(update.asset) { [weak self] done, total in
                Task { @MainActor in self?.progress = UpdateProgress(done: done, total: total) }
            }
            phase = .ready(update, file)
        } catch is CancellationError {
            phase = nil
        } catch {
            updateLog.error("the update did not download: \(error.localizedDescription, privacy: .public)")
            phase = .available(update)
            downloadFailed = true
        }
    }

    #if canImport(UIKit)
    private func presentShareSheet(for file: URL, completion: @escaping (Bool) -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, _, _ in
            Task { @MainActor in completion(completed) }
        }
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 1, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        top.present(sheet, animated: true)
    }
    #else
    private func presentShareSheet(for file: URL, completion: @escaping (Bool) -> Void) {
        NSWorkspace.shared.activateFileViewerSelecting([file])
        completion(true)
    }
    #endif
}
