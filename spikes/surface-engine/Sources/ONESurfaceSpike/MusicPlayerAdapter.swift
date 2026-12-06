import AppKit
import CoreServices

/// Independent, public Apple Events for the two installed music players. No
/// background permission prompts, scripts or app launches. Apple Music cover bytes and
/// Spotify's cover URL are read once per track; any download happens elsewhere, opt-out.
@MainActor final class MusicPlayerAdapter {
    var onSnapshots: (([AmbientMediaSnapshot]) -> Void)?
    var onDiagnostic: ((String?) -> Void)?
    private var timer: DispatchSourceTimer?
    private var generation = 0
    private let queue = DispatchQueue(label: "local.one.music-player", qos: .utility)
    /// User commands do not queue behind a polling tick.
    private let commandQueue = DispatchQueue(label: "local.one.music-command", qos: .userInitiated)
    /// Confined to `queue`: lets each 1 s tick send two Apple Events instead of ~9.
    private let readCache = MusicPlayerEvents.ReadCache()

    func start() {
        guard timer == nil else { return }
        generation += 1
        let token = generation
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(200))
        let cache = readCache
        timer.setEventHandler { @Sendable [weak self] in
            let result = MusicPlayerEvents.readPlayers(cache: cache)
            Task { @MainActor [weak self] in self?.deliver(result, token: token) }
        }
        self.timer = timer
        timer.resume()
    }

    private func deliver(_ result: MusicPlayerEvents.Reading, token: Int) {
        guard generation == token, timer != nil else { return }
        onSnapshots?(result.snapshots.map(\.snapshot))
        onDiagnostic?(result.diagnostic)
    }

    /// After a transport command, read again shortly instead of waiting up to a full
    /// 1 s tick, so the play/pause icon and the new track appear promptly.
    private func refreshSoon(_ player: MusicPlayerEvents.Player) {
        let token = generation, cache = readCache
        for delay in [0.12, 0.45] {
            queue.asyncAfter(deadline: .now() + delay) { @Sendable [weak self] in
                cache.entries[player]?.track = nil
                let result = MusicPlayerEvents.readPlayers(cache: cache)
                Task { @MainActor [weak self] in self?.deliver(result, token: token) }
            }
        }
    }

    func stop() {
        generation += 1
        timer?.cancel(); timer = nil
        let cache = readCache
        queue.async { cache.reset() }
        onSnapshots?([])
    }

    func requestPermissions(for player: MusicPlayerEvents.Player? = nil) {
        queue.async {
            for player in player.map({ [$0] }) ?? MusicPlayerEvents.Player.allCases {
                guard let process = MusicPlayerEvents.running(player) else { continue }
                let address = NSAppleEventDescriptor(processIdentifier: process.processIdentifier)
                _ = AEDeterminePermissionToAutomateTarget(address.aeDesc,
                    AEEventClass(typeWildCard), AEEventID(typeWildCard), true)
            }
        }
    }

    func seek(to position: TimeInterval, target: AmbientMediaSnapshot,
              isCurrent: @escaping @Sendable () -> Bool,
              completion: @escaping @MainActor @Sendable (MusicPlayerEvents.Track?) -> Void) {
        guard let source = target.sourceBundleIdentifier,
              let player = MusicPlayerEvents.Player(rawValue: source),
              let pid = MusicPlayerEvents.running(player)?.processIdentifier,
              let id = target.trackIdentifier else { completion(nil); return }
        let cache = readCache
        queue.async {
            let result = try? MusicPlayerEvents.seek(to: position, player: player, pid: pid,
                                                     expectedID: id, isCurrent: isCurrent)
            // Keep the incremental reader from reusing the pre-seek progress sample.
            if let result {
                cache.entries[player]?.track = result
                cache.entries[player]?.fullReadAt = ProcessInfo.processInfo.systemUptime
            } else {
                cache.entries[player]?.track = nil
            }
            Task { @MainActor in completion(result) }
        }
    }

    func send(_ command: MusicPlayerEvents.Command, target: AmbientMediaSnapshot) {
        guard let source = target.sourceBundleIdentifier,
              let player = MusicPlayerEvents.Player(rawValue: source),
              let process = MusicPlayerEvents.running(player),
              let id = target.trackIdentifier else { return }
        let pid = process.processIdentifier
        // Only play/pause gets an early re-read: its artwork does not change. A next/previous
        // read that lands before the system helper has the new cover blanked the artwork
        // for a moment, so track changes keep the regular 1 s cadence.
        if command == .toggle { refreshSoon(player) }
        commandQueue.async { [weak self] in
            do {
                try MusicPlayerEvents.send(command, player: player, pid: pid, expectedTrackID: id)
            } catch {
                Task { @MainActor [weak self] in self?.onDiagnostic?("The player didn't accept the command. Try again") }
            }
        }
    }
}

enum MusicPlayerEvents {
    enum Player: String, CaseIterable, Sendable {
        case spotify = "com.spotify.client"
        case music = "com.apple.Music"
        var name: String { self == .spotify ? "Spotify" : "Music" }
        var commandClass: OSType { code(self == .spotify ? "spfy" : "hook") }
        var idProperty: OSType { code(self == .spotify ? "ID  " : "pPIS") }
    }
    enum Command: String, Sendable { case toggle = "PlPs", next = "Next", previous = "Prev" }
    struct Track: Sendable {
        let player: Player
        let id: String
        let title: String
        let artist: String
        let album: String?
        let progress: TrackProgress?
        let playing: Bool
        let readAt: TimeInterval
        var cover: CoverImage? = nil
        var artworkURL: String? = nil
        @MainActor var snapshot: AmbientMediaSnapshot {
            AmbientMediaSnapshot(state: playing ? .playing : .paused, title: title,
                subtitle: artist, sourceName: player.name, artwork: nil,
                sourceBundleIdentifier: player.rawValue, hasTrackMetadata: true,
                canSkip: true, trackIdentifier: id, album: album, progress: progress, isMusicSource: true,
                independentlyRead: true, independentReadAt: readAt,
                embeddedCover: cover, artworkURL: artworkURL)
        }
    }
    struct Reading: Sendable { var snapshots: [Track] = []; var diagnostic: String? }

    /// Per-player memory for the polling queue only. A tick re-reads just play state and
    /// the current track ID; title/artist/album/progress are fetched again when the track or
    /// play state changes, or every `fullReadInterval` to correct progress drift. Automation
    /// permission is re-asked from TCC only every `permissionInterval` per PID, or after an error.
    final class ReadCache: @unchecked Sendable {
        struct Entry { var pid: pid_t; var track: Track?; var fullReadAt: TimeInterval; var permittedAt: TimeInterval }
        static let fullReadInterval: TimeInterval = 10
        static let permissionInterval: TimeInterval = 30
        var entries: [Player: Entry] = [:]
        func reset() { entries.removeAll() }
    }

    static func running(_ player: Player) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: player.rawValue).first
    }

    static func readPlayers(cache: ReadCache? = nil) -> Reading {
        var result = Reading()
        for player in Player.allCases {
            guard let process = running(player) else { cache?.entries[player] = nil; continue }
            do {
                let track = try cache.map { try readIncremental(player, pid: process.processIdentifier, cache: $0) }
                    ?? read(player, pid: process.processIdentifier)
                if let track { result.snapshots.append(track) }
            } catch {
                cache?.entries[player] = nil
                let error = error as NSError
                result.diagnostic = error.code == errAEEventNotPermitted || error.code == errAEEventWouldRequireUserConsent
                    ? "For music priority: Settings → More → Allow Spotify and Music…"
                    : "Couldn't refresh \(player.name); using system data"
            }
        }
        return result
    }

    /// Cheap path for the polling timer; falls back to the full `read` when anything changed.
    static func readIncremental(_ player: Player, pid: pid_t, cache: ReadCache) throws -> Track? {
        let now = ProcessInfo.processInfo.systemUptime
        var entry = cache.entries[player]
        if entry?.pid != pid { entry = nil }
        guard let known = entry, now - known.permittedAt < ReadCache.permissionInterval else {
            let track = try read(player, pid: pid)
            cache.entries[player] = .init(pid: pid, track: track, fullReadAt: now, permittedAt: now)
            return track
        }
        let address = NSAppleEventDescriptor(processIdentifier: pid)
        let state = try get(property(code("pPlS")), address: address)
        guard let stateCode = state.coerce(toDescriptorType: typeEnumerated)?.enumCodeValue,
              stateCode == code("kPSP") || stateCode == code("kPSp") else {
            cache.entries[player]?.track = nil
            return nil
        }
        let playing = stateCode == code("kPSP")
        let id = try get(property(player.idProperty, of: property(code("pTrk"))), address: address).stringValue
        if let cached = known.track, cached.id == id, cached.playing == playing,
           now - known.fullReadAt < ReadCache.fullReadInterval {
            // Same track and state: progress keeps extrapolating from its own sample clock.
            let refreshed = Track(player: player, id: cached.id, title: cached.title, artist: cached.artist,
                album: cached.album, progress: cached.progress, playing: playing, readAt: now,
                cover: cached.cover, artworkURL: cached.artworkURL)
            cache.entries[player]?.track = refreshed
            return refreshed
        }
        let track = try read(player, pid: pid, checkPermission: false, previous: known.track)
        cache.entries[player]?.track = track
        cache.entries[player]?.fullReadAt = now
        return track
    }

    static func read(_ player: Player, pid: pid_t, includeProgress: Bool = true,
                     checkPermission: Bool = true, previous: Track? = nil) throws -> Track? {
        guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == player.rawValue else { return nil }
        let address = NSAppleEventDescriptor(processIdentifier: pid)
        if checkPermission {
            let permission = AEDeterminePermissionToAutomateTarget(address.aeDesc,
                AEEventClass(typeWildCard), AEEventID(typeWildCard), false)
            guard permission == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(permission)) }
        }
        let readAt = ProcessInfo.processInfo.systemUptime
        let state = try get(property(code("pPlS")), address: address)
        guard let stateCode = state.coerce(toDescriptorType: typeEnumerated)?.enumCodeValue,
              stateCode == code("kPSP") || stateCode == code("kPSp") else { return nil }
        let track = try get(property(code("pTrk")), address: address)
        guard track.descriptorType == typeObjectSpecifier else { return nil }
        // Fixed property reads match both players' public scripting dictionaries.
        // Resolve against the same track object, then revalidate the current ID.
        guard let id = try get(property(player.idProperty, of: track), address: address).stringValue,
              !id.isEmpty else { return nil }
        guard let title = try get(property(code("pnam"), of: track), address: address)
            .stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
        let artist = try get(property(code("pArt"), of: track), address: address).stringValue ?? ""
        let album = (try? get(property(code("pAlb"), of: track), address: address))?.stringValue
        let playing = stateCode == code("kPSP")
        let progress = includeProgress
            ? readProgress(player, track: track, address: address, playing: playing) : nil
        // A source switching tracks mid-read cannot supply a mismatched target.
        let currentID = try get(property(player.idProperty, of: property(code("pTrk"))), address: address).stringValue
        guard currentID == id else { return nil }
        // Cover data is read once per track, not on every 10 s progress refresh.
        var cover = previous?.id == id ? previous?.cover : nil
        var artworkURL = previous?.id == id ? previous?.artworkURL : nil
        if previous?.id != id {
            switch player {
            case .spotify:
                artworkURL = (try? get(property(code("aUrl"), of: track), address: address))?.stringValue
            case .music:
                if let raw = try? get(property(code("pRaw"), of: firstArtwork(of: track)), address: address),
                   raw.data.count <= 8 * 1024 * 1024 {
                    cover = CoverImage.decode(raw.data)
                }
            }
        }
        return Track(player: player, id: id, title: title,
            artist: artist, album: album, progress: progress, playing: playing, readAt: readAt,
            cover: cover, artworkURL: artworkURL)
    }

    /// `artwork 1 of <track>` in Apple Music's scripting dictionary.
    static func firstArtwork(of track: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(.init(typeCode: code("cArt")), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(.init(enumCode: OSType(formAbsolutePosition)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(.init(int32: 1), forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(track, forKeyword: AEKeyword(keyAEContainer))
        guard let result = record.coerce(toDescriptorType: typeObjectSpecifier) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errAECoercionFail))
        }
        return result
    }

    private static func readProgress(_ player: Player, track: NSAppleEventDescriptor,
                                     address: NSAppleEventDescriptor, playing: Bool) -> TrackProgress? {
        guard let durationReply = try? get(property(code("pDur"), of: track), address: address),
              let durationValue = durationReply.coerce(toDescriptorType: typeIEEE64BitFloatingPoint)?.doubleValue,
              let positionReply = try? get(property(code("pPos")), address: address),
              let position = positionReply.coerce(toDescriptorType: typeIEEE64BitFloatingPoint)?.doubleValue else { return nil }
        // The Spotify Apple Events implementation returns track duration in ms.
        // Its position and both Apple Music values are in seconds.
        let duration = player == .spotify ? durationValue / 1000 : durationValue
        return TrackProgress.sample(duration: duration, position: position,
            at: ProcessInfo.processInfo.systemUptime, rate: playing ? 1 : 0)
    }

    static func send(_ command: Command, player: Player, pid: pid_t, expectedTrackID: String) throws {
        // One ID read (not a full metadata read) keeps the command aimed at the shown track
        // while letting it reach the player sooner.
        let address = NSAppleEventDescriptor(processIdentifier: pid)
        guard try get(property(player.idProperty, of: property(code("pTrk"))), address: address).stringValue
                == expectedTrackID else { return }
        _ = try event(player.commandClass, id: code(command.rawValue), address: address)
    }

    static func seek(to position: TimeInterval, player: Player, pid: pid_t, expectedID: String,
                     isCurrent: () -> Bool) throws -> Track? {
        guard isCurrent(), position.isFinite, position >= 0,
              let current = try read(player, pid: pid), current.id == expectedID,
              let progress = current.progress, position < progress.duration, isCurrent() else { return nil }
        // read() revalidates the current track immediately before sending.
        let address = NSAppleEventDescriptor(processIdentifier: pid)
        _ = try event(kAECoreSuite, id: kAESetData, direct: property(code("pPos")),
                      value: .init(double: position), address: address)
        guard let updated = try read(player, pid: pid), updated.id == expectedID else { return nil }
        return updated
    }

    static func code(_ text: String) -> OSType { text.utf8.reduce(0) { ($0 << 8) | OSType($1) } }
    static func property(_ id: OSType, of container: NSAppleEventDescriptor = .null()) throws -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(.init(typeCode: typeProperty), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(.init(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(.init(typeCode: id), forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        guard let result = record.coerce(toDescriptorType: typeObjectSpecifier) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errAECoercionFail))
        }
        return result
    }
    private static func get(_ direct: NSAppleEventDescriptor, address: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        try event(kAECoreSuite, id: kAEGetData, direct: direct, address: address)
    }
    private static func event(_ eventClass: AEEventClass, id: AEEventID,
                              direct: NSAppleEventDescriptor? = nil,
                              value: NSAppleEventDescriptor? = nil,
                              address: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: eventClass, eventID: id,
            targetDescriptor: address, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        if let direct { event.setParam(direct, forKeyword: keyDirectObject) }
        if let value { event.setParam(value, forKeyword: keyAEData) }
        let options = NSAppleEventDescriptor.SendOptions(rawValue:
            UInt(kAEWaitReply | kAENeverInteract | kAEDontRecord | kAEDoNotPromptForUserConsent))
        let reply = try event.sendEvent(options: options, timeout: 1)
        let error = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value ?? 0
        guard error == 0 else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(error)) }
        return reply.paramDescriptor(forKeyword: keyDirectObject) ?? .null()
    }

    static func checkDescriptors() {
        for player in Player.allCases {
            let track = try! property(code("pTrk"))
            let id = try! property(player.idProperty, of: track)
            precondition(track.descriptorType == typeObjectSpecifier && id.descriptorType == typeObjectSpecifier)
            let state = NSAppleEventDescriptor(enumCode: code("kPSP"))
            precondition(state.coerce(toDescriptorType: typeEnumerated)?.enumCodeValue == code("kPSP"))
        }
        precondition(Player.spotify.commandClass == code("spfy") && Player.music.commandClass == code("hook"))
        let artwork = try! firstArtwork(of: try! property(code("pTrk")))
        precondition(try! property(code("pRaw"), of: artwork).descriptorType == typeObjectSpecifier)
        print("Music player descriptors passed: running-player object specifiers, state coercion and separate command suites; no events sent.")
    }
}
