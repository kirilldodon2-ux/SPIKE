import Foundation

/// The song as the player names it. Built only for music players: a browser's page title is
/// private and is never looked up.
struct LyricsQuery: Hashable, Sendable {
    let title: String, artist: String, album: String
    let duration: Int

    init?(title: String, artist: String?, album: String?, duration: TimeInterval?) {
        func clean(_ text: String?) -> String { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let title = clean(title), artist = clean(artist)
        guard !title.isEmpty, !artist.isEmpty, title.count < 300, artist.count < 300,
              let duration, duration.isFinite, (1...3600).contains(duration.rounded()) else { return nil }
        self.title = title
        self.artist = artist
        self.album = String(clean(album).prefix(300))
        self.duration = Int(duration.rounded())
    }

    init?(_ snapshot: AmbientMediaSnapshot) {
        guard snapshot.isMusicSource, snapshot.hasTrackMetadata, !snapshot.metadataIsRetained,
              snapshot.subtitle != snapshot.album || snapshot.album == nil else { return nil }
        self.init(title: snapshot.title, artist: snapshot.subtitle, album: snapshot.album,
                  duration: snapshot.progress?.duration)
    }

    /// The exact release first, then a search: a player may report a length that no record has.
    var exactRequest: URLRequest? {
        Self.request("/api/get", [("track_name", title), ("artist_name", artist), ("duration", String(duration))]
            + (album.isEmpty ? [] : [("album_name", album)]))
    }
    var searchRequest: URLRequest? {
        Self.request("/api/search", [("track_name", plainTitle), ("artist_name", artist)])
    }
    private var plainTitle: String { VisualTrack.withoutNotes(title).trimmingCharacters(in: .whitespaces) }

    private static func request(_ path: String, _ fields: [(String, String)]) -> URLRequest? {
        var parts = URLComponents()
        parts.scheme = "https"; parts.host = LyricsLoader.host; parts.path = path
        parts.queryItems = fields.map { URLQueryItem(name: $0.0, value: $0.1) }
        // URLComponents leaves "+" as it is, and servers read it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        // Without this the system would send the app's own name and build.
        request.setValue("MacLyricsClient/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// Spotify with crossfade on reports a song about 10 s shorter than its record (measured on
    /// 10 of 12 tracks, 2026-12-27). The end is what is missing, so words still start on time.
    /// A longer or much shorter report means another version, whose words would run beside the voice.
    func best(of records: [LyricsRecord]) -> LyricsRecord? {
        func key(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let artist = key(artist)
        let near = records.filter { record in
            guard let length = record.duration, record.syncedLyrics?.isEmpty == false,
                  (-2.5...13).contains(length - Double(duration)) else { return false }
            let other = key(record.artistName ?? "")
            return !other.isEmpty && !artist.isEmpty && (other.contains(artist) || artist.contains(other))
        }
        let same = near.filter { key($0.trackName ?? "") == key(title) }
        let plain = near.filter { key(VisualTrack.withoutNotes($0.trackName ?? "")) == key(plainTitle) }
        // The most common length is the record; rare ones are other edits.
        let sorted = (same.isEmpty ? plain : same).sorted { $0.duration! < $1.duration! }
        return sorted.isEmpty ? nil : sorted[sorted.count / 2]
    }
}

struct LyricsRecord: Decodable, Sendable {
    var trackName: String? = nil, artistName: String? = nil, duration: Double? = nil
    var syncedLyrics: String? = nil, instrumental: Bool? = nil
}

/// Looks one song up on lrclib.net. Answers stay in memory until SPIKE quits.
@MainActor final class LyricsLoader {
    nonisolated static let host = "lrclib.net"
    enum Answer: Equatable { case found(LyricsTimeline), missing, failed }
    struct Reply: Sendable { let status: Int; let body: Data; var retryAfter: TimeInterval? = nil }
    typealias Transport = @Sendable (URLRequest) async throws -> Reply

    private let transport: Transport
    private let settle: Duration
    private var known: [LyricsQuery: Answer] = [:]
    private var order: [LyricsQuery] = []
    private var silentUntil = Date.distantPast

    init(settle: Duration = .seconds(1), transport: @escaping Transport = LyricsLoader.fetch) {
        self.settle = settle
        self.transport = transport
    }

    func remembered(_ query: LyricsQuery) -> Answer? { known[query] }

    /// nil means that the caller gave up (another track, switched off) and nothing was learned.
    func answer(for query: LyricsQuery) async -> Answer? {
        if let answer = known[query] { return answer }
        // Skipping through tracks must not send every one of them.
        do { try await Task.sleep(for: settle) } catch { return nil }
        guard Date() >= silentUntil else { return .failed }
        for (request, isSearch) in [(query.exactRequest, false), (query.searchRequest, true)] {
            guard !Task.isCancelled else { return nil }
            guard let request else { continue }
            do {
                let reply = try await transport(request)
                switch reply.status {
                case 200:
                    let record: LyricsRecord?
                    if isSearch {
                        guard let all = try? JSONDecoder().decode([LyricsRecord].self, from: reply.body) else { return .failed }
                        record = query.best(of: all)
                    } else {
                        guard let one = try? JSONDecoder().decode(LyricsRecord.self, from: reply.body) else { return .failed }
                        record = one
                    }
                    if let timeline = record?.syncedLyrics.flatMap(LyricsTimeline.init) { return remember(.found(timeline), query) }
                    if record?.instrumental == true { return remember(.missing, query) }
                case 404: continue
                case 429:
                    silentUntil = Date().addingTimeInterval(min(3600, max(30, reply.retryAfter ?? 60)))
                    return .failed
                default: return .failed
                }
            } catch { return Task.isCancelled ? nil : .failed }
        }
        return remember(.missing, query)
    }

    private func remember(_ answer: Answer, _ query: LyricsQuery) -> Answer {
        if known.updateValue(answer, forKey: query) == nil { order.append(query) }
        if order.count > 50 { known[order.removeFirst()] = nil }
        return answer
    }

    // No cookies, no disk cache, no other host.
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.httpCookieAcceptPolicy = .never
        settings.urlCache = nil
        settings.waitsForConnectivity = false
        return URLSession(configuration: settings, delegate: SameHost(), delegateQueue: nil)
    }()
    private final class SameHost: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            request.url?.scheme == "https" && request.url?.host == LyricsLoader.host ? request : nil
        }
    }
    nonisolated static func fetch(_ request: URLRequest) async throws -> Reply {
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var body = Data()
        if http.statusCode == 200 {
            for try await byte in stream {
                body.append(byte)
                guard body.count <= 1_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            }
        } else { stream.task.cancel() }
        return Reply(status: http.statusCode, body: body,
                     retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
    }
}

/// Every request below goes to a stand-in; the check never touches the network.
@MainActor func checkLyricsSource() {
    let full = LyricsQuery(title: "Paper+Moon (Live) - Remastered 2011", artist: "Nobody & Co", album: "Test", duration: 200.4)!
    let exact = full.exactRequest!.url!.absoluteString, search = full.searchRequest!.url!.absoluteString
    precondition(exact.hasPrefix("https://lrclib.net/api/get?") && exact.contains("duration=200") && exact.contains("Paper%2BMoon")
        && exact.contains("album_name=Test") && exact.contains("Nobody%20%26%20Co"))
    precondition(search.hasPrefix("https://lrclib.net/api/search?") && !search.contains("Remastered") && !search.contains("album_name"))
    precondition([full.exactRequest!, full.searchRequest!].allSatisfy { $0.value(forHTTPHeaderField: "User-Agent") == "MacLyricsClient/1.0" })
    let short = LyricsQuery(title: "Paper Moon", artist: "Nobody", album: nil, duration: 236)!
    func record(_ title: String, _ artist: String, _ length: Double?, _ words: String?) -> LyricsRecord {
        LyricsRecord(trackName: title, artistName: artist, duration: length, syncedLyrics: words)
    }
    let picked = short.best(of: [record("Paper Moon", "Nobody", 246, "a"), record("paper moon", "NOBODY", 246, "a"),
        record("Paper Moon", "Nobody", 248, "b"), record("Paper Moon", "Nobody", 277, "video"), record("Paper Moon", "Nobody", nil, "x"),
        record("Paper Moon", "Nobody", 240, nil), record("Paper Moon", "Somebody else", 236, "cover"), record("Paper Moon Two", "Nobody", 236, "other")])
    precondition(picked?.syncedLyrics == "a", "Crossfade shortens the reported length: the common record must win")
    precondition(short.best(of: [record("Paper Moon", "Nobody", 230, "a"), record("Paper Moon", "Nobody", 260, "a")]) == nil,
                 "Words of another version must not be used")
    precondition(LyricsQuery(title: "A", artist: nil, album: "B", duration: 100) == nil
        && LyricsQuery(title: "A", artist: "B", album: nil, duration: nil) == nil)
    var page = AmbientMediaSnapshot(state: .playing, title: "Private page", subtitle: "Site")
    page.hasTrackMetadata = true
    page.progress = TrackProgress.sample(duration: 100, position: 0, at: 1, rate: 1)
    precondition(LyricsQuery(page) == nil, "A browser title must never leave the Mac")
    page.isMusicSource = true
    precondition(LyricsQuery(page) != nil)

    final class Log: @unchecked Sendable { let lock = NSLock(); var count = 0; func add() -> Int { lock.withLock { count += 1; return count } } }
    final class Box: @unchecked Sendable { var done = false }
    let box = Box()
    Task { @MainActor in
        let found = Log()
        let loader = LyricsLoader(settle: .zero) { _ in
            found.add() == 1 ? .init(status: 404, body: Data())
                : .init(status: 200, body: Data(#"[{"trackName":"Paper+Moon","artistName":"Nobody & Co","duration":210.5,"syncedLyrics":"[00:01.00]Paper moon","instrumental":false}]"#.utf8))
        }
        guard case .found(let timeline)? = await loader.answer(for: full) else { preconditionFailure("The second try must be used") }
        precondition(timeline.words.count == 2)
        _ = await loader.answer(for: full)
        precondition(found.count == 2, "A known song must not be asked again")

        let none = Log()
        let empty = LyricsLoader(settle: .zero) { _ in _ = none.add(); return .init(status: 200, body: Data(#"{"syncedLyrics":null,"instrumental":true}"#.utf8)) }
        let missing = await empty.answer(for: full)
        precondition(missing == .missing && none.count == 1, "An instrumental has no words")

        let busy = Log()
        let limited = LyricsLoader(settle: .zero) { _ in _ = busy.add(); return .init(status: 429, body: Data(), retryAfter: 90) }
        let first = await limited.answer(for: full), second = await limited.answer(for: full)
        precondition(first == .failed && second == .failed && busy.count == 1, "A busy server must be left alone")

        let skipped = Log()
        let slow = LyricsLoader(settle: .seconds(5)) { _ in _ = skipped.add(); return .init(status: 404, body: Data()) }
        let task = Task { await slow.answer(for: full) }
        task.cancel()
        let cancelled = await task.value
        precondition(cancelled == nil && skipped.count == 0, "A skipped track must not be sent")
        box.done = true
    }
    let limit = Date().addingTimeInterval(10)
    while !box.done, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(box.done, "Lyrics lookup check did not finish")
    print("Lyrics lookup checks passed: request fields, crossfade length, other versions refused, search, memory, instrumental, busy server, skipped track, browser titles stay local; no network used")
}
