import SwiftUI
import ImageIO
import CryptoKit

/// Decoded images, shared by every view. NSCache is thread-safe, so views can ask it synchronously: a poster that was
/// already on screen comes back instantly, with no placeholder, no fade and no hop onto the pipeline actor.
enum ImageMemory {
    static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        // Sized to the device. At a flat 60 MB, Home's hero and theme art alone pushed posters out, so scrolling
        // back decoded them all over again. The system still empties it under memory pressure.
        let share = Int(ProcessInfo.processInfo.physicalMemory / 40)
        c.totalCostLimit = min(max(share, 96 << 20), 160 << 20)
        c.countLimit = 500
        return c
    }()

    static func key(_ url: URL, _ maxPixel: CGFloat) -> NSString {
        "\(url.absoluteString)@\(Int(maxPixel))" as NSString
    }

    static func get(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        cache.object(forKey: key(url, maxPixel))
    }
}

/// Every downloaded image, one file per URL, in a folder nothing else clears. A saved file is used without asking the
/// server again; the weekly purge is what picks up artwork that changed behind the same link.
enum AssetCache {
    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("pear-assets", isDirectory: true)
    private static let lifetime: TimeInterval = 7 * 24 * 60 * 60
    private static let limit = 500 << 20      // a heavy week shouldn't wait for the purge

    private static func file(_ url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return folder.appendingPathComponent(digest.map { String(format: "%02x", $0) }.joined())
    }

    static func has(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: file(url).path) }
    static func read(_ url: URL) -> Data? { try? Data(contentsOf: file(url)) }

    static func write(_ data: Data, for url: URL) {
        // Only real images: a Wi-Fi login page saved here would stick for a week.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(url), options: .atomic)
    }

    private static func size() -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    /// Empties the folder once a week, or sooner if it passes the limit. Never offline, when it is the only copy.
    @MainActor static func purgeIfDue() {
        guard Connectivity.shared.isOnline == true else { return }
        let key = "assets.lastPurge", now = Date().timeIntervalSince1970
        let last = UserDefaults.standard.double(forKey: key)
        let due = last > 0 && now - last >= lifetime
        if last == 0 { URLCache.shared.removeAllCachedResponses() }   // reclaims what the old image cache held
        if last == 0 || due { UserDefaults.standard.set(now, forKey: key) }
        Task.detached(priority: .utility) {
            guard due || size() > limit else { return }
            try? FileManager.default.removeItem(at: folder)
        }
    }
}

/// Downsamples to display size via ImageIO (no full-size bitmaps in memory), caches in
/// ImageMemory + AssetCache, and cancels with the view's task when scrolled offscreen.
///
/// - One download per URL, however many views (and sizes) want it: the hero artwork, its tint colour and an
///   episode still all share a single request. The download is cancelled once the last interested view goes away.
/// - Decoding runs off the actor, so a big hero JPEG never makes cached posters wait behind it.
/// - Bitmaps are never larger than the source image, so a 780 px backdrop isn't stretched into a 2400 px one.
actor ImagePipeline {
    static let shared = ImagePipeline()

    /// Who is asking. `.standard` is artwork the screen needs. `.upgrade` is optional, nicer artwork (rotated
    /// posters): it never uses cellular, Low Data Mode, Low Power Mode or a hot device, and when any of those apply
    /// it is served from the disk cache or not at all, so the radio stays off.
    enum Tier: Sendable { case standard, upgrade }

    /// No URLCache: `AssetCache` is the only disk copy.
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()
    private let gate = DecodeGate()
    private var colorCache: [URL: UIColor] = [:]
    private var flights: [URL: DataFlight] = [:]
    private var nextWaiter = 0

    /// One running download and the views waiting for it.
    private final class DataFlight: @unchecked Sendable {
        let task: Task<Data?, Never>
        var waiters = Set<Int>()
        init(_ task: Task<Data?, Never>) { self.task = task }
    }

    /// True when the bytes for `url` are already on disk.
    nonisolated static func isCached(_ url: URL) -> Bool {
        AssetCache.has(url)
    }

    func image(for url: URL, maxPixel: CGFloat, tier: Tier = .standard) async -> UIImage? {
        if let hit = ImageMemory.get(url, maxPixel: maxPixel) { return hit }
        guard let data = await download(url, tier: tier), !Task.isCancelled else { return nil }
        // At most a couple of decodes at once: a fast flick through a long row never piles up a dozen full-size
        // decodes (CPU spike, heat, memory spike). A view that was scrolled away while waiting skips its decode.
        await gate.enter()
        var decoded: UIImage?
        if !Task.isCancelled {
            decoded = await Task.detached(priority: .userInitiated) { Self.decode(data, maxPixel: maxPixel) }.value
        }
        await gate.leave()
        let img = decoded
        guard let img else { return nil }
        ImageMemory.cache.setObject(img, forKey: ImageMemory.key(url, maxPixel),
                                    cost: img.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
        return img
    }

    // MARK: Download (shared, cancel when nobody is waiting any more)

    private static func request(_ url: URL, tier: Tier) -> URLRequest {
        var r = URLRequest(url: url)
        switch tier {
        case .standard:
            break
        case .upgrade where NetworkConditions.upgradesAllowed:
            r.allowsExpensiveNetworkAccess = false          // also covers the network changing mid-download
            r.allowsConstrainedNetworkAccess = false
        case .upgrade:
            r.cachePolicy = .returnCacheDataDontLoad        // never reaches the network
        }
        return r
    }

    private func download(_ url: URL, tier: Tier) async -> Data? {
        let flight: DataFlight
        if let running = flights[url] {
            flight = running
        } else {
            let session = session
            let request = Self.request(url, tier: tier)
            let task = Task.detached(priority: tier == .upgrade ? .utility : .userInitiated) { () -> Data? in
                if !url.isFileURL, let saved = AssetCache.read(url) { return saved }
                guard let (data, response) = try? await session.data(for: request) else { return nil }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
                if !url.isFileURL { AssetCache.write(data, for: url) }
                return data
            }
            flight = DataFlight(task)
            flights[url] = flight
        }
        nextWaiter += 1
        let id = nextWaiter
        flight.waiters.insert(id)
        let data = await withTaskCancellationHandler {
            await flight.task.value
        } onCancel: {
            Task { await self.leave(url, flight, id) }
        }
        flight.waiters.remove(id)
        if flight.waiters.isEmpty, flights[url] === flight { flights[url] = nil }
        return data
    }

    private func leave(_ url: URL, _ flight: DataFlight, _ id: Int) {
        flight.waiters.remove(id)
        guard flight.waiters.isEmpty else { return }
        flight.task.cancel()
        if flights[url] === flight { flights[url] = nil }
    }

    // MARK: Decode

    private static func decode(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var target = maxPixel
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue {
            target = min(maxPixel, CGFloat(max(w, h)))
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(target, 1),
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: Average colour

    /// Average colour of an image, nudged to be vivid but dark enough to sit behind white text.
    /// Used for the ambient glow behind the Home hero.
    func averageColor(for url: URL) async -> UIColor? {
        if let hit = colorCache[url] { return hit }
        guard let cg = await image(for: url, maxPixel: 48)?.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        let drawn = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return nil }
        let base = UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let tuned = UIColor(hue: h, saturation: min(1, s * 1.3 + 0.08), brightness: min(max(b, 0.35), 0.62), alpha: 1)
        colorCache[url] = tuned
        return tuned
    }
}

/// Counting semaphore for decodes. Waiters are served first come, first served.
private actor DecodeGate {
    private let limit = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        if running < limit { running += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() }
    }
}

struct RemoteImage: View {
    let url: URL?
    /// Longest edge in points; converted to pixels for downsampling.
    let size: CGFloat
    /// Set when `url` is optional upgrade artwork (see `RotatingArtwork`): it is then loaded without touching
    /// cellular / Low Data Mode, and if it can't be had, `fallback` (the standard artwork) is shown instead.
    var fallback: URL? = nil
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    @State private var failed = false

    private var pixels: CGFloat { size * scale }

    var body: some View {
        // A memory hit needs no placeholder, no fade and no task round trip. Lazy stacks recreate their cells
        // constantly while you scroll, so this is what keeps scrolling back over posters flicker-free and cheap.
        let shown = url.flatMap { ImageMemory.get($0, maxPixel: pixels) } ?? image
        Color.pearPlaceholderFill
            .overlay {
                if let shown {
                    Image(uiImage: shown).resizable().scaledToFill().transition(.opacity)
                } else if failed {
                    Image(systemName: "film").font(.title2).foregroundStyle(.tertiary)
                } else {
                    Shimmer()
                }
            }
            .clipped()
            .task(id: url) {
                failed = false
                guard let url else { failed = true; return }
                if let hit = ImageMemory.get(url, maxPixel: pixels) { image = hit; return }
                var img = await ImagePipeline.shared.image(for: url, maxPixel: pixels, tier: fallback == nil ? .standard : .upgrade)
                if img == nil, !Task.isCancelled, let fallback, fallback != url {
                    img = ImageMemory.get(fallback, maxPixel: pixels)
                    if img == nil { img = await ImagePipeline.shared.image(for: fallback, maxPixel: pixels) }
                }
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { image = img }
                if img == nil { failed = true }
            }
    }
}

/// Soft highlight sweeping across a placeholder while its image loads.
/// Driven by the wall clock, so every placeholder on screen sweeps in step, at 30 fps (a slow highlight doesn't need
/// more). Static under Reduce Motion, in Low Power Mode and while a sheet covers the page.
struct Shimmer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion || PowerMode.shared.saving || LayoutState.shared.pagesCovered {
                Color.white.opacity(0.04)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
                    GeometryReader { g in
                        let phase = (tl.date.timeIntervalSinceReferenceDate / 1.4).truncatingRemainder(dividingBy: 1)
                        LinearGradient(colors: [.clear, .white.opacity(0.14), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.6)
                            .offset(x: -g.size.width * 0.6 + CGFloat(phase) * g.size.width * 1.6)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Aspect-fit variant for transparent logos.
struct LogoImage: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        let shown = ImageMemory.get(url, maxPixel: 600) ?? image
        Group {
            if let shown { Image(uiImage: shown).resizable().scaledToFit() }
        }
        .task(id: url) {
            if ImageMemory.get(url, maxPixel: 600) != nil { return }
            image = await ImagePipeline.shared.image(for: url, maxPixel: 600)
        }
    }
}
