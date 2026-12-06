import AppKit
import ImageIO

/// A decoded album cover that can cross queues; the NSImage is made once on main.
struct CoverImage: @unchecked Sendable {
    let image: CGImage
    let palette: ArtworkPalette?

    /// Bounded decode shared by the Apple Music bytes and the Spotify download.
    static func decode(_ data: Data, maximumBytes: Int = 8 * 1024 * 1024) -> CoverImage? {
        guard !data.isEmpty, data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 8192, height <= 8192, width * height <= 32_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 512,
                  kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        return CoverImage(image: image, palette: ArtworkPalette.extract(image))
    }
}

/// Session-only memory of covers by track, so a track keeps its cover when another app
/// holds the system Now Playing slot. Nothing is written to disk.
@MainActor final class CoverStore {
    static let capacity = 50
    private var entries: [String: (image: NSImage, palette: ArtworkPalette?)] = [:]
    private var order: [String] = []

    nonisolated static func key(_ snapshot: AmbientMediaSnapshot) -> String? {
        guard snapshot.hasTrackMetadata, !snapshot.metadataIsRetained,
              let source = snapshot.sourceBundleIdentifier else { return nil }
        func part(_ value: String?) -> String {
            (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let title = part(snapshot.title)
        guard !title.isEmpty else { return nil }
        return [source.lowercased(), title, part(snapshot.subtitle), part(snapshot.album)].joined(separator: "\u{1F}")
    }

    func lookup(_ key: String) -> (image: NSImage, palette: ArtworkPalette?)? {
        guard let hit = entries[key] else { return nil }
        touch(key)
        return hit
    }

    func remember(_ snapshot: AmbientMediaSnapshot) {
        guard let artwork = snapshot.artwork, let key = Self.key(snapshot) else { return }
        if entries[key]?.image === artwork { touch(key); return }
        store(key, (artwork, snapshot.visualPalette))
    }

    @discardableResult
    func insert(_ cover: CoverImage, for key: String) -> NSImage {
        let image = NSImage(cgImage: cover.image, size: NSSize(width: cover.image.width, height: cover.image.height))
        store(key, (image, cover.palette))
        return image
    }

    func removeAll() { entries.removeAll(); order.removeAll() }

    private func store(_ key: String, _ value: (image: NSImage, palette: ArtworkPalette?)) {
        entries[key] = value
        touch(key)
        while order.count > Self.capacity { entries.removeValue(forKey: order.removeFirst()) }
    }

    private func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}

/// Optional download of the cover URL Spotify itself reports, used only when macOS gives
/// SPIKE no cover. Spotify's image host only, HTTPS, ephemeral session, bounded size.
@MainActor final class SpotifyCoverFetcher {
    static let defaultsKey = "media.spotifyCoverDownloads"
    static let maximumBytes = 4 * 1024 * 1024
    static let retryAfter: TimeInterval = 60

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.defaultsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.defaultsKey) }
    }
    private var inFlight: Set<String> = []
    private var failedAt: [String: TimeInterval] = [:]
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 10
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    /// Only Spotify's public image CDN; anything else is ignored.
    static func allowedURL(_ text: String?) -> URL? {
        guard let text, let components = URLComponents(string: text),
              components.scheme == "https", components.host == "i.scdn.co",
              components.port == nil, components.user == nil, components.password == nil,
              components.path.hasPrefix("/image/"), let url = components.url else { return nil }
        return url
    }

    func fetch(_ text: String?, completion: @escaping @MainActor (CoverImage) -> Void) {
        guard enabled, let url = Self.allowedURL(text) else { return }
        let id = url.absoluteString
        let now = ProcessInfo.processInfo.systemUptime
        if inFlight.contains(id) { return }
        if let failed = failedAt[id], now - failed < Self.retryAfter { return }
        inFlight.insert(id)
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        let task = session.dataTask(with: request) { data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let cover = (200..<300).contains(status) && (data?.count ?? 0) <= Self.maximumBytes
                ? data.flatMap { CoverImage.decode($0, maximumBytes: Self.maximumBytes) } : nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.inFlight.remove(id)
                if let cover { completion(cover) }
                else { self.failedAt[id] = ProcessInfo.processInfo.systemUptime }
            }
        }
        task.resume()
    }
}

/// Keeps the previous cover on screen for a short moment after a track change, so the
/// tile cross-fades straight to the new cover instead of blinking through the placeholder.
@MainActor struct ArtworkContinuity {
    /// How long the old cover may stand in while the new one is on its way.
    static let holdDuration: TimeInterval = 1.6
    /// After this, a missing cover is requested from the optional download.
    static let fetchDelay: TimeInterval = 0.5

    private var waitingKey: String?
    private var waitingSince: TimeInterval = 0
    private var heldImage: NSImage?
    private var heldPalette: ArtworkPalette?

    struct Result {
        var snapshot: AmbientMediaSnapshot
        var recheckAt: TimeInterval?
        var shouldFetch = false
    }

    mutating func apply(_ next: AmbientMediaSnapshot, previous: AmbientMediaSnapshot, now: TimeInterval) -> Result {
        guard next.artwork == nil, let key = CoverStore.key(next) else {
            waitingKey = nil; heldImage = nil; heldPalette = nil
            return Result(snapshot: next)
        }
        if waitingKey != key {
            waitingKey = key
            waitingSince = now
            // Only a cover from the same source may stand in for the next track.
            let sameSource = previous.sourceBundleIdentifier == next.sourceBundleIdentifier
            heldImage = sameSource ? previous.artwork : nil
            heldPalette = sameSource ? previous.visualPalette : nil
        }
        let elapsed = now - waitingSince
        var result = Result(snapshot: next)
        result.shouldFetch = elapsed >= Self.fetchDelay
        if elapsed < Self.fetchDelay {
            result.recheckAt = waitingSince + Self.fetchDelay
        } else if elapsed < Self.holdDuration, heldImage != nil {
            result.recheckAt = waitingSince + Self.holdDuration
        }
        if elapsed < Self.holdDuration, let heldImage {
            result.snapshot.artwork = heldImage
            result.snapshot.visualPalette = heldPalette
        }
        return result
    }
}

@MainActor func checkCoverPipeline() {
    func snapshot(_ title: String, art: NSImage? = nil, source: String = "com.spotify.client") -> AmbientMediaSnapshot {
        AmbientMediaSnapshot(state: .playing, title: title, subtitle: "Artist", sourceName: "Spotify",
            artwork: art, sourceBundleIdentifier: source, hasTrackMetadata: true, album: "Album")
    }
    // Keys ignore case/whitespace and keep sources apart.
    precondition(CoverStore.key(snapshot("Song")) == CoverStore.key(snapshot(" song ")))
    precondition(CoverStore.key(snapshot("Song")) != CoverStore.key(snapshot("Song", source: "com.apple.Music")))
    precondition(CoverStore.key(.idle) == nil)

    // LRU memory is bounded.
    let store = CoverStore()
    let pixel = NSImage(size: NSSize(width: 1, height: 1))
    for index in 0...CoverStore.capacity { store.remember(snapshot("T\(index)", art: pixel)) }
    precondition(store.lookup(CoverStore.key(snapshot("T0"))!) == nil)
    precondition(store.lookup(CoverStore.key(snapshot("T\(CoverStore.capacity)"))!) != nil)

    // Download host allowlist.
    precondition(SpotifyCoverFetcher.allowedURL("https://i.scdn.co/image/ab67616d0000b273abc") != nil)
    for bad in ["http://i.scdn.co/image/x", "https://evil.example/image/x", "https://i.scdn.co.evil.com/image/x",
                "https://user@i.scdn.co/image/x", "https://i.scdn.co:8443/image/x", "https://i.scdn.co/other/x", "", "not a url"] {
        precondition(SpotifyCoverFetcher.allowedURL(bad) == nil, "Rejected URL accepted: \(bad)")
    }

    // Continuity: hold the old cover, ask for a download after the delay, release on time.
    var continuity = ArtworkContinuity()
    let old = NSImage(size: NSSize(width: 2, height: 2))
    let previous = snapshot("Old", art: old)
    var result = continuity.apply(snapshot("New"), previous: previous, now: 10)
    precondition(result.snapshot.artwork === old && !result.shouldFetch && result.recheckAt == 10 + ArtworkContinuity.fetchDelay)
    result = continuity.apply(snapshot("New"), previous: result.snapshot, now: 10.6)
    precondition(result.snapshot.artwork === old && result.shouldFetch && result.recheckAt == 10 + ArtworkContinuity.holdDuration)
    result = continuity.apply(snapshot("New"), previous: result.snapshot, now: 10 + ArtworkContinuity.holdDuration)
    precondition(result.snapshot.artwork == nil && result.shouldFetch && result.recheckAt == nil)
    // A different source never borrows another app's cover.
    var other = ArtworkContinuity()
    precondition(other.apply(snapshot("X", source: "com.apple.Music"), previous: previous, now: 1).snapshot.artwork == nil)
    // A real cover ends the hold immediately.
    precondition(continuity.apply(snapshot("New", art: pixel), previous: previous, now: 11).snapshot.artwork === pixel)

    // Decode bounds.
    precondition(CoverImage.decode(Data()) == nil && CoverImage.decode(Data(repeating: 1, count: 64)) == nil)
    let context = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.9, green: 0.3, blue: 0.2, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
    let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    let decoded = CoverImage.decode(png)!
    precondition(max(decoded.image.width, decoded.image.height) == 512)
    print("Cover checks passed: session memory (LRU \(CoverStore.capacity)), Spotify host allowlist, hold/fetch timing, source isolation, bounded decode. No network used.")
}
