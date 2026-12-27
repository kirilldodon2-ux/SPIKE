import AppKit
import SwiftUI
import os

enum SurfaceContentMode: String, CaseIterable {
    case media = "Now Playing"
    case mirror = "Mirror"

    var symbol: String { self == .media ? "waveform" : "camera" }
}

@MainActor func selectSurfaceMode(_ mode: SurfaceContentMode, state: SurfaceState) {
    guard state.contentMode != mode else { return }
    if state.contentMode == .mirror { state.mirror.deactivate() }
    state.contentMode = mode
    state.updateVisualVisibility()
}

/// Each expanded wing is one target, including the artwork/identity below this
/// overlay. The notch gap and collapsed identity keep their existing behavior.
struct SurfaceSideTabs: View {
    @ObservedObject var state: SurfaceState
    let progress: CGFloat
    let width: CGFloat

    var body: some View {
        let tabWidth = SurfaceLayout.sideTabWidth(surfaceWidth: width,
            anchorWidth: state.gap + 2 * SurfaceLayout.wingWidth)
        let zoneWidth = SurfaceLayout.sideTabZoneWidth(surfaceWidth: width, gap: state.gap)
        let revealing = state.hoveredSideTab != nil
        HStack(spacing: 0) {
            zone(.media, width: zoneWidth, tabWidth: tabWidth, revealing: revealing)
                .offset(x: (1 - progress) * 32)
            Spacer(minLength: 0)
            zone(.mirror, width: zoneWidth, tabWidth: tabWidth, revealing: revealing)
                .offset(x: -(1 - progress) * 32)
        }
        .padding(.horizontal, SurfaceLayout.sideTabsContentPadding)
        .opacity(progress)
    }

    private func zone(_ mode: SurfaceContentMode, width: CGFloat,
                      tabWidth: CGFloat, revealing: Bool) -> some View {
        Button {
            state.hoveredSideTab = mode
            selectSurfaceMode(mode, state: state)
        } label: {
            SlidingModeLabel(mode: mode, availableWidth: tabWidth, hovering: revealing)
                .frame(width: width, height: state.barHeight,
                       alignment: mode == .media ? .leading : .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(SharedModeZoneStyle())
        .accessibilityLabel(mode.rawValue)
        .accessibilityAddTraits(state.contentMode == mode ? .isSelected : [])
        .help(mode.rawValue)
    }
}

private struct SharedModeZoneStyle: ButtonStyle {
    @Environment(\.surfaceAppearance) private var appearance
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? appearance.pressOpacity(0.78, ink: appearance.headerRGB) : 1)
            .animation(.easeOut(duration: 0.07), value: configuration.isPressed)
    }
}

private struct SlidingModeLabel: View {
    let mode: SurfaceContentMode
    let availableWidth: CGFloat
    let hovering: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceAppearance) private var appearance

    private var titleWidth: CGFloat { SurfaceLayout.sideTabLabelWidth(mode.rawValue) }
    private var canRevealTitle: Bool { availableWidth >= titleWidth }
    private var leading: Bool { mode == .media }

    var body: some View {
        HStack(spacing: 5) {
            if leading { symbol }
            if canRevealTitle {
                Text(mode.rawValue)
                    .font(Font(SurfaceLayout.menuBarFont))
                    .fixedSize()
                    .opacity(hovering ? 1 : 0)
            }
            if !leading { symbol }
        }
        .padding(.horizontal, 8)
        .frame(width: min(availableWidth, titleWidth), height: 24, alignment: leading ? .leading : .trailing)
        .frame(width: hovering && canRevealTitle ? titleWidth : min(28, availableWidth),
               height: 24, alignment: leading ? .leading : .trailing)
        .foregroundStyle(appearance.header)
        .surfaceInkLegibility()
        .clipped()
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.88), value: hovering)
    }

    private var symbol: some View {
        Image(systemName: mode.symbol).font(Font(SurfaceLayout.menuBarFont))
            .frame(width: SurfaceLayout.sideTabSymbolWidth)
    }
}

enum AmbientPlaybackState {
    case unavailable
    case audioActive
    case audioIdle
    case idle
    case playing
    case paused
}

struct AmbientMediaSnapshot {
    var state: AmbientPlaybackState
    var title: String
    var subtitle: String?
    var sourceName: String?
    var artwork: NSImage?
    var visualPalette: ArtworkPalette? = nil
    var sourceBundleIdentifier: String? = nil
    // A source-name fallback is not a real track title.
    var hasTrackMetadata = false
    var metadataIsRetained = false
    var canSkip = false
    var audioSourceBundleIdentifiers: [String] = []
    var trackIdentifier: String? = nil
    var album: String? = nil
    var progress: TrackProgress? = nil
    var isMusicSource = false
    var independentlyRead = false
    var independentReadAt: TimeInterval? = nil

    /// Everything a view shows, without the reading time that changes on every 1 s tick.
    /// The palette always comes from the same cover as the artwork.
    func looksSame(as other: AmbientMediaSnapshot) -> Bool {
        state == other.state && title == other.title && subtitle == other.subtitle
            && sourceName == other.sourceName && artwork === other.artwork
            && (visualPalette == nil) == (other.visualPalette == nil)
            && sourceBundleIdentifier == other.sourceBundleIdentifier
            && hasTrackMetadata == other.hasTrackMetadata && metadataIsRetained == other.metadataIsRetained
            && canSkip == other.canSkip && audioSourceBundleIdentifiers == other.audioSourceBundleIdentifiers
            && trackIdentifier == other.trackIdentifier && album == other.album && progress == other.progress
            && isMusicSource == other.isMusicSource && independentlyRead == other.independentlyRead
    }

    static let idle = AmbientMediaSnapshot(state: .idle, title: "Shh…",
                                           subtitle: "Nothing playing",
                                           sourceName: nil, artwork: nil)
    static let unavailable = AmbientMediaSnapshot(state: .unavailable, title: "Music",
                                                  subtitle: "Couldn't get the current track",
                                                  sourceName: nil, artwork: nil)
}

@MainActor protocol AmbientMediaAdapter: AnyObject {
    var onSnapshot: ((AmbientMediaSnapshot) -> Void)? { get set }
    var supportsTransport: Bool { get }
    func start()
    func stop()
    func togglePlayback()
    func skipForward()
    func skipBackward()
}

extension AmbientMediaAdapter {
    var supportsTransport: Bool { false }
}

struct MediaLaunchTarget: Identifiable {
    let name: String
    let bundleIdentifier: String
    let url: URL
    let icon: NSImage

    var id: String { bundleIdentifier }
}

@MainActor final class AmbientMediaController: ObservableObject {
    @Published private(set) var snapshot = AmbientMediaSnapshot.unavailable
    @Published private(set) var launchTargets: [MediaLaunchTarget] = []
    @Published private(set) var experimentalMediaEnabled = !UserDefaults.standard.bool(forKey: "disableExperimentalMedia")
    /// The helper gave up after its restarts; the message in Now Playing starts it again.
    @Published private(set) var helperStopped = false
    /// Result of the last click, shown briefly.
    @Published private(set) var notice: String?
    @Published private(set) var musicPriorityEnabled = !UserDefaults.standard.bool(forKey: "disableMusicPriority")
    @Published private(set) var musicProblem: MusicPlayerEvents.Problem?
    let musicFavorites = MusicFavoritesController()
    private let audio = AudioActivityAdapter()
    private var media: SystemMediaAdapter?
    private var helperRestarts = HelperRestartPolicy()
    private var helperStartedAt: TimeInterval = 0
    private var pendingHelperStart: DispatchWorkItem?
    private var noticeExpiry: DispatchWorkItem?
    private var publishedControls: [Bool] = []
    private var audioSnapshot = AmbientMediaSnapshot.unavailable
    private var mediaSnapshot = AmbientMediaSnapshot.unavailable
    private var selection = MediaSourceSelection()
    private var pendingMediaGap: DispatchWorkItem?
    private var pendingGapSnapshot: AmbientMediaSnapshot?
    private let seekIntent = OSAllocatedUnfairLock<UUID?>(initialState: nil)
    private var pendingSelectionRecheck: DispatchWorkItem?
    private let musicPlayers = MusicPlayerAdapter()
    private var musicSnapshots: [AmbientMediaSnapshot] = []
    /// Bundle IDs of running apps, rebuilt only after a launch/termination instead of
    /// enumerating every process on each 1 s media/audio update.
    private var runningSourcesCache: Set<String>?
    private var workspaceObservers: [NSObjectProtocol] = []

    init(observing: Bool = true) {
        guard observing else { return }
        refreshLaunchTargets()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.runningSourcesCache = nil }
            })
        }
        audio.onSnapshot = { [weak self] value in
            self?.audioSnapshot = value
            self?.publish()
        }
        audio.start()
        musicPlayers.onSnapshots = { [weak self] values in
            self?.musicSnapshots = values
            self?.publish()
        }
        musicPlayers.onProblem = { [weak self] problem in
            guard let self, self.musicProblem != problem else { return }
            self.musicProblem = problem
        }
        musicPlayers.onCommandFailure = { [weak self] message in self?.show(message) }
        if musicPriorityEnabled { musicPlayers.start() }
        if experimentalMediaEnabled { startMedia() }
    }

    var hasTransport: Bool {
        if snapshot.independentlyRead {
            return musicPriorityEnabled && musicSnapshots.contains {
                $0.sourceBundleIdentifier == snapshot.sourceBundleIdentifier
                    && $0.trackIdentifier == snapshot.trackIdentifier
                    && $0.state == snapshot.state
                    && ProcessInfo.processInfo.systemUptime - ($0.independentReadAt ?? 0) < MediaSourceSelection.independentFreshness
            }
        }
        return pendingGapSnapshot == nil && media?.supportsTransport == true
            && MediaSourceSelection.canControl(snapshot, current: mediaSnapshot)
    }

    func toggleMusicPriority() {
        musicPriorityEnabled.toggle()
        UserDefaults.standard.set(!musicPriorityEnabled, forKey: "disableMusicPriority")
        musicProblem = nil
        if musicPriorityEnabled { musicPlayers.start() } else { musicPlayers.stop() }
        publish()
    }

    func requestMusicPermissions() { musicPlayers.requestPermissions() }

    /// One actionable line for Now Playing. A problem the user cannot feel stays quiet: direct
    /// player access matters only while nothing else controls the current track.
    enum Attention: Equatable {
        case helperStopped, music(MusicPlayerEvents.Problem)
        var message: String {
            switch self {
            case .helperStopped: "Player data stopped. Click to restart"
            case .music(let problem): problem.message
            }
        }
    }
    static func attention(helperStopped: Bool, problem: MusicPlayerEvents.Problem?,
                          controlsTrack: Bool, silent: Bool) -> Attention? {
        guard !controlsTrack else { return nil }
        // The helper serves every player, so bring it back before asking for one permission.
        if helperStopped { return .helperStopped }
        // In silence a refused permission is a choice, not a fault to keep repeating.
        guard !silent, let problem, problem.needsUser else { return nil }
        return .music(problem)
    }
    var attention: Attention? {
        Self.attention(helperStopped: helperStopped, problem: musicProblem, controlsTrack: hasTransport,
                       silent: snapshot.state == .idle || snapshot.state == .audioIdle)
    }

    func resolve(_ attention: Attention) {
        switch attention {
        case .helperStopped: restartHelper()
        case .music(.denied):
            // macOS asks only once; after a refusal the switch lives in System Settings.
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                NSWorkspace.shared.open(url)
            }
        case .music(let problem):
            if case .needsConsent(let player) = problem { musicPlayers.requestPermissions(for: player) }
        }
    }

    private func show(_ message: String) {
        notice = message
        noticeExpiry?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.notice = nil }
        noticeExpiry = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: task)
    }

    var canSeek: Bool {
        snapshot.independentlyRead && !snapshot.metadataIsRetained
            && snapshot.trackIdentifier != nil && hasTransport && musicSnapshots.contains {
                $0.sourceBundleIdentifier == snapshot.sourceBundleIdentifier
                    && $0.trackIdentifier == snapshot.trackIdentifier && $0.progress != nil
            }
    }

    var seekPlayer: MusicPlayerEvents.Player? {
        guard let source = snapshot.sourceBundleIdentifier, snapshot.progress != nil,
              !snapshot.metadataIsRetained else { return nil }
        return MusicPlayerEvents.Player(rawValue: source)
    }

    func enableSeeking() {
        guard let player = seekPlayer else { return }
        if !musicPriorityEnabled { toggleMusicPriority() }
        musicPlayers.requestPermissions(for: player)
    }

    func seek(to position: TimeInterval, trackID: String?, source: String?,
              completion: @escaping @MainActor @Sendable () -> Void) {
        guard canSeek, trackID == snapshot.trackIdentifier, source == snapshot.sourceBundleIdentifier else {
            completion()
            return
        }
        let token = UUID()
        let intent = seekIntent
        intent.withLock { $0 = token }
        musicPlayers.seek(to: position, target: snapshot, isCurrent: {
            intent.withLock { $0 == token }
        }) { [weak self] updated in
            defer { completion() }
            guard intent.withLock({ $0 == token }), let self else { return }
            intent.withLock { $0 = nil }
            guard let updated else {
                self.show("Couldn't seek the track")
                return
            }
            self.musicSnapshots.removeAll { $0.sourceBundleIdentifier == source }
            self.musicSnapshots.append(updated.snapshot)
            self.publish()
        }
    }

    var canOpenSource: Bool { snapshot.sourceBundleIdentifier != nil }

    var musicFavoriteTarget: MusicFavoriteTarget? {
        guard snapshot.sourceBundleIdentifier == "com.apple.Music",
              let process = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first
        else { return nil }
        return MusicFavoriteTarget(snapshot: snapshot, processID: process.processIdentifier)
    }

    func toggleExperimentalMedia() {
        experimentalMediaEnabled.toggle()
        UserDefaults.standard.set(!experimentalMediaEnabled, forKey: "disableExperimentalMedia")
        pendingHelperStart?.cancel()
        pendingHelperStart = nil
        helperRestarts = HelperRestartPolicy()
        media?.stop()
        media = nil
        pendingMediaGap?.cancel()
        pendingMediaGap = nil
        pendingGapSnapshot = nil
        mediaSnapshot = .unavailable
        helperStopped = false
        if experimentalMediaEnabled { startMedia() }
        publish()
    }

    private func startMedia() {
        let adapter = SystemMediaAdapter()
        adapter.onSnapshot = { [weak self] value in
            self?.receiveMedia(value)
        }
        adapter.onFailure = { [weak self] _ in self?.helperFailed() }
        adapter.onCommandFailure = { [weak self] message in self?.show(message) }
        media = adapter
        startHelper()
    }

    private func startHelper() {
        helperStartedAt = ProcessInfo.processInfo.systemUptime
        media?.start()
    }

    private func helperFailed() {
        guard experimentalMediaEnabled, media != nil else { return }
        let ran = ProcessInfo.processInfo.systemUptime - helperStartedAt
        guard let delay = helperRestarts.nextDelay(afterRunning: ran) else {
            helperStopped = true
            return
        }
        let task = DispatchWorkItem { [weak self] in
            self?.pendingHelperStart = nil
            self?.startHelper()
        }
        pendingHelperStart?.cancel()
        pendingHelperStart = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    private func restartHelper() {
        helperStopped = false
        helperRestarts = HelperRestartPolicy()
        startHelper()
    }

    private func receiveMedia(_ value: AmbientMediaSnapshot) {
        if MediaSourceSelection.isTransientGap(value, after: mediaSnapshot),
           let source = mediaSnapshot.sourceBundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: source).first != nil {
            // Keep one short, bounded window for the helper's split metadata.
            // Repeated partial updates must not extend it.
            pendingGapSnapshot = value
            guard pendingMediaGap == nil else { return }
            let task = DispatchWorkItem { [weak self] in
                guard let self, let latest = self.pendingGapSnapshot else { return }
                self.pendingMediaGap = nil
                self.pendingGapSnapshot = nil
                self.mediaSnapshot = latest
                self.publish()
            }
            pendingMediaGap = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: task)
        } else {
            pendingMediaGap?.cancel()
            pendingMediaGap = nil
            pendingGapSnapshot = nil
            mediaSnapshot = value
            publish()
        }
    }

    private func publish() {
        pendingSelectionRecheck?.cancel()
        pendingSelectionRecheck = nil
        let now = ProcessInfo.processInfo.systemUptime
        let running = runningSourcesCache ?? Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        runningSourcesCache = running
        let next = selection.select(media: mediaSnapshot, audio: audioSnapshot,
            runningSources: running, now: now, independent: musicSnapshots)
        if next.trackIdentifier != snapshot.trackIdentifier
            || next.sourceBundleIdentifier != snapshot.sourceBundleIdentifier
            || !next.independentlyRead || next.progress == nil {
            seekIntent.withLock { $0 = nil }
        }
        // Players are read every second. Redraw only for a visible change: a new reading time
        // alone used to rebuild the views once a second, even while collapsed.
        let changed = !next.looksSame(as: snapshot)
        if changed { snapshot = next }
        let controls = [hasTransport, canSeek]
        if controls != publishedControls {
            publishedControls = controls
            if !changed { objectWillChange.send() }
        }
        // The adapters deduplicate unchanged readings; expiry must also happen
        // when neither the helper nor the audio process list emits another update.
        if let deadline = selection.recheckDeadline {
            let task = DispatchWorkItem { [weak self] in self?.publish() }
            pendingSelectionRecheck = task
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, deadline - now), execute: task)
        }
    }

    func stop() {
        pendingMediaGap?.cancel()
        pendingMediaGap = nil
        pendingGapSnapshot = nil
        seekIntent.withLock { $0 = nil }
        pendingSelectionRecheck?.cancel()
        pendingSelectionRecheck = nil
        pendingHelperStart?.cancel()
        pendingHelperStart = nil
        noticeExpiry?.cancel()
        media?.stop()
        musicPlayers.stop()
        audio.stop()
        musicFavorites.present(nil, active: false)
    }

    func togglePlayback() {
        guard hasTransport else { return }
        if snapshot.independentlyRead { musicPlayers.send(.toggle, target: snapshot) }
        else { media?.togglePlayback() }
    }
    func skipForward() {
        guard hasTransport && snapshot.canSkip else { return }
        if snapshot.independentlyRead { musicPlayers.send(.next, target: snapshot) }
        else { media?.skipForward() }
    }
    func skipBackward() {
        guard hasTransport && snapshot.canSkip else { return }
        if snapshot.independentlyRead { musicPlayers.send(.previous, target: snapshot) }
        else { media?.skipBackward() }
    }

    func launch(_ target: MediaLaunchTarget) {
        NSWorkspace.shared.open(target.url)
    }

    func openSource() {
        guard let id = snapshot.sourceBundleIdentifier,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            show("Couldn't find the source app")
            return
        }
        // Open the owning app, never an inferred web URL or a different audio process.
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: id)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            guard let error else { return }
            let message = "Couldn't open the source: \(error.localizedDescription)"
            Task { @MainActor in self?.show(message) }
        }
    }

    private func refreshLaunchTargets() {
        let candidates = [("Music", "com.apple.Music"),
                          ("Spotify", "com.spotify.client")]
        launchTargets = candidates.compactMap { name, bundleIdentifier in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
                return nil
            }
            return MediaLaunchTarget(name: name, bundleIdentifier: bundleIdentifier,
                                     url: url, icon: NSWorkspace.shared.icon(forFile: url.path))
        }
    }
}

struct CollapsedMediaWing: View {
    @ObservedObject var controller: AmbientMediaController
    var wingWidth: CGFloat = SurfaceLayout.wingWidth
    @Environment(\.surfaceAppearance) private var appearance

    var body: some View {
        Group {
            if controller.snapshot.state != .idle,
               let artwork = controller.snapshot.artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: SurfaceLayout.miniTileSize, height: SurfaceLayout.miniTileSize)
                    .clipShape(RoundedRectangle(cornerRadius: SurfaceLayout.miniTileCornerRadius,
                        style: .continuous))
                    .shadow(color: .black.opacity(0.24), radius: 2, y: 1)
            } else {
                Image(systemName: "waveform")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(controller.snapshot.state == .idle ? appearance.secondary : appearance.primary)
                    .surfaceInkLegibility()
            }
        }
        .frame(width: SurfaceLayout.miniTileSize, height: SurfaceLayout.miniTileSize)
        .frame(width: wingWidth, height: 32)
        .accessibilityLabel(controller.snapshot.state == .unavailable
                            ? "Current track unavailable"
                            : controller.snapshot.state == .idle
                            ? "Nothing playing"
                            : controller.snapshot.state == .audioActive
                            ? "Active audio output: \(controller.snapshot.sourceName ?? "unknown source")"
                            : controller.snapshot.state == .audioIdle
                            ? "No active audio streams"
                            : "Now playing: \(controller.snapshot.title)")
    }
}

private struct ModeMelt: ViewModifier {
    let settled: Bool

    func body(content: Content) -> some View {
        content
            .opacity(settled ? 1 : 0)
            .scaleEffect(settled ? 1 : 0.985)
            .offset(y: settled ? 0 : 5)
            .blur(radius: settled ? 0 : 1.5)
    }
}

struct SurfaceContentView: View {
    @ObservedObject var state: SurfaceState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceAppearance) private var appearance
    @Namespace private var modeSelection

    private var modeAnimation: Animation? {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.30, dampingFraction: 0.88)
    }

    private var modeTransition: AnyTransition {
        reduceMotion ? .opacity : .modifier(active: ModeMelt(settled: false),
                                            identity: ModeMelt(settled: true))
    }

    var body: some View {
        VStack(spacing: 12) {
            if !state.usesSideTabs {
                HStack(spacing: 6) {
                    modeButton(.media, symbol: "waveform")
                    modeButton(.mirror, symbol: "camera.fill")
                    Spacer()
                }
                .animation(modeAnimation, value: state.contentMode)
            }
            ZStack {
                switch state.contentMode {
                case .media:
                    AmbientMediaView(controller: state.ambientMedia, visual: state.audioVisual,
                        active: state.expanded)
                        .transition(modeTransition)
                case .mirror:
                    MirrorToolView(controller: state.mirror, active: state.expanded,
                        cornerRadius: state.mirrorCornerRadius)
                        .transition(modeTransition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(modeAnimation, value: state.contentMode)
        }
        .padding(.horizontal, state.contentPadding)
        .padding(.vertical, state.verticalContentPadding)
        .onChange(of: reduceMotion) { _, _ in state.updateVisualVisibility() }
    }

    private func modeButton(_ mode: SurfaceContentMode, symbol: String) -> some View {
        Button {
            selectSurfaceMode(mode, state: state)
        } label: {
            Label(mode.rawValue, systemImage: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(appearance.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background {
                    if state.contentMode == mode {
                        Capsule().fill(LinearGradient(colors: [appearance.fill(0.22),
                                                               appearance.fill(0.12)],
                                                      startPoint: .top, endPoint: .bottom))
                            .matchedGeometryEffect(id: "selected-mode", in: modeSelection)
                    } else {
                        Capsule().fill(appearance.fill(0.06))
                    }
                }
        }
        .buttonStyle(SurfaceButtonStyle())
        .accessibilityAddTraits(state.contentMode == mode ? .isSelected : [])
    }
}

private struct AmbientMediaView: View {
    @ObservedObject var controller: AmbientMediaController
    @ObservedObject var visual: AudioVisualController
    let active: Bool
    @Environment(\.surfaceAppearance) private var appearance

    var body: some View {
        Group {
            if controller.snapshot.state == .idle || controller.snapshot.state == .audioIdle || controller.snapshot.state == .unavailable {
                HStack(spacing: 14) {
                    idleView.frame(maxWidth: .infinity)
                    if visual.enabled { AudioVisualStage(controller: visual, active: active) }
                }
            } else { nowPlayingView }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            MusicFavoriteDiagnostic(controller: controller.musicFavorites)
        }
    }

    private var hasStatus: Bool { controller.notice != nil || controller.attention != nil }

    /// A failed click explains itself; a problem SPIKE can fix is a button that fixes it.
    @ViewBuilder private var statusLine: some View {
        if let notice = controller.notice {
            statusText(notice)
        } else if let attention = controller.attention {
            Button { controller.resolve(attention) } label: { statusText(attention.message) }
                .buttonStyle(.plain)
        }
    }

    private func statusText(_ message: String) -> some View {
        Text(message).font(.system(size: 10)).lineLimit(2).minimumScaleFactor(0.85)
            .foregroundStyle(appearance.secondary).surfaceInkLegibility()
            .contentShape(Rectangle())
    }

    private var idleView: some View {
        VStack(spacing: 10) {
            Text(controller.snapshot.title)
                .font(.system(size: 31, weight: .light, design: .rounded))
                .surfaceInkLegibility()
            Text(controller.snapshot.subtitle ?? "")
                .font(.system(size: 12))
                .foregroundStyle(appearance.secondary)
                .surfaceInkLegibility()
            if !controller.launchTargets.isEmpty {
                HStack(spacing: 8) {
                    ForEach(controller.launchTargets) { target in
                        Button { controller.launch(target) } label: {
                            HStack(spacing: 7) {
                                Image(nsImage: target.icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 18, height: 18)
                                Text("Open \(target.name)")
                            }
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(appearance.fill(0.08), in: Capsule())
                        }
                        .buttonStyle(SurfaceButtonStyle())
                    }
                }
            }
            statusLine
        }
    }

    private var nowPlayingView: some View {
        HStack(spacing: 14) {
            sourceLink { artworkView }

            VStack(alignment: .leading, spacing: 7) {
                sourceLink { metadataView }
                if controller.canOpenSource {
                    HStack(spacing: 8) {
                        Group {
                            Button(action: controller.skipBackward) {
                                Image(systemName: "backward.fill").frame(width: 28, height: 28)
                            }
                                .disabled(!controller.snapshot.canSkip)
                                .help("Previous track")
                            Button(action: controller.togglePlayback) {
                                Image(systemName: controller.snapshot.state == .playing
                                      ? "pause.fill" : "play.fill")
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(SurfaceButtonStyle(prominent: true))
                            Button(action: controller.skipForward) {
                                Image(systemName: "forward.fill").frame(width: 28, height: 28)
                            }
                                .disabled(!controller.snapshot.canSkip)
                                .help("Next track")
                        }
                        .disabled(!controller.hasTransport)
                        if let target = controller.musicFavoriteTarget {
                            MusicFavoriteButton(controller: controller.musicFavorites,
                                target: target, active: active)
                        }
                    }
                    .buttonStyle(SurfaceButtonStyle())
                    .font(.system(size: 15))
                }
                // The row keeps its height, so a message never moves the buttons.
                Group {
                    if controller.notice != nil || (controller.snapshot.progress == nil && hasStatus) {
                        statusLine.frame(maxWidth: .infinity, alignment: .leading)
                    } else { progressRow }
                }
                .frame(height: 22)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if visual.enabled { AudioVisualStage(controller: visual, active: active, palette: controller.snapshot.visualPalette,
                                                track: VisualTrack(controller.snapshot), song: LyricsQuery(controller.snapshot),
                                                progress: controller.snapshot.progress) }
        }
    }

    @ViewBuilder private var progressRow: some View {
        if let progress = controller.snapshot.progress {
            let id = controller.snapshot.trackIdentifier
            let source = controller.snapshot.sourceBundleIdentifier
            let enable: (() -> Void)? = controller.seekPlayer == nil ? nil : { controller.enableSeeking() }
            let seek: TrackProgressView.Seek = { position, completion in
                controller.seek(to: position, trackID: id, source: source, completion: completion)
            }
            TrackProgressView(progress: progress, active: active, canSeek: controller.canSeek,
                enableSeeking: enable, seek: seek)
            .id([source ?? "", id ?? "", controller.snapshot.title])
        }
    }

    private var artworkView: some View {
        Group {
            if let artwork = controller.snapshot.artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else {
                Image(systemName: "waveform")
                    .font(.system(size: 30, weight: .light)).foregroundStyle(appearance.accent)
            }
        }
        .frame(width: SurfaceLayout.mediaTileSize, height: SurfaceLayout.mediaTileSize)
        .background(appearance.fill(0.07))
        .clipShape(RoundedRectangle(cornerRadius: SurfaceLayout.mediaTileCornerRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: SurfaceLayout.mediaTileCornerRadius, style: .continuous))
    }

    private var metadataView: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let source = controller.snapshot.sourceName {
                Text(source.uppercased()).font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(appearance.secondary)
            }
            MarqueeText(text: controller.snapshot.title,
                font: .systemFont(ofSize: 16, weight: .medium), active: active)
            if let subtitle = controller.snapshot.subtitle {
                MarqueeText(text: subtitle, font: .systemFont(ofSize: 12), active: active)
                    .foregroundStyle(appearance.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .surfaceInkLegibility()
    }

    @ViewBuilder private func sourceLink<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if controller.canOpenSource {
            Button(action: controller.openSource, label: content)
                .buttonStyle(.plain)
                .help("Open \(controller.snapshot.sourceName ?? "source")")
                .accessibilityLabel("Open \(controller.snapshot.sourceName ?? "source"): \(controller.snapshot.title)\(controller.snapshot.subtitle.map { ", " + $0 } ?? "")")
                .accessibilityHint(controller.snapshot.metadataIsRetained
                    ? "Last known player data; the system source is changing" : "")
        } else { content() }
    }
}

struct SurfaceButtonStyle: ButtonStyle {
    var prominent = false
    var hoverHighlight = true
    func makeBody(configuration: Configuration) -> some View {
        SurfaceButtonBody(configuration: configuration, prominent: prominent,
                          hoverHighlight: hoverHighlight)
    }
}

private struct SurfaceButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let prominent: Bool
    let hoverHighlight: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.surfaceAppearance) private var appearance
    @State private var hovering = false

    private var fillOpacity: Double {
        guard isEnabled else { return 0 }
        if configuration.isPressed { return 0.16 }
        if hovering && hoverHighlight { return 0.10 }
        return prominent ? 0.06 : 0
    }

    private var scale: CGFloat {
        guard isEnabled, !reduceMotion else { return 1 }
        if configuration.isPressed { return 0.96 }
        return hovering ? 1.02 : 1
    }

    var body: some View {
        configuration.label
            .foregroundStyle(isEnabled ? appearance.primary : appearance.muted)
            .surfaceInkLegibility()
            .contentShape(Rectangle())
            .background(appearance.fill(Float(fillOpacity)), in: Capsule())
            .scaleEffect(scale)
            .opacity(isEnabled && configuration.isPressed
                ? appearance.pressOpacity(0.86, on: appearance.fillRGB(Float(fillOpacity))) : 1)
            .animation(reduceMotion ? nil : configuration.isPressed
                ? .easeOut(duration: 0.07) : .spring(response: 0.22, dampingFraction: 0.8),
                value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .onHover { hovering = $0 }
    }
}

@MainActor func checkMediaRecovery() {
    HelperRestartPolicy.check()
    typealias Controller = AmbientMediaController
    let denied = MusicPlayerEvents.Problem.denied(.spotify)
    func attention(_ stopped: Bool, _ problem: MusicPlayerEvents.Problem?, controls: Bool = false,
                   silent: Bool = false) -> Controller.Attention? {
        Controller.attention(helperStopped: stopped, problem: problem, controlsTrack: controls, silent: silent)
    }
    precondition(attention(false, denied) == .music(denied) && attention(true, nil) == .helperStopped)
    precondition(attention(true, denied) == .helperStopped, "The restart button must stay reachable")
    precondition(attention(true, denied, controls: true) == nil, "A working player needs no warning")
    precondition(attention(false, denied, silent: true) == nil)
    precondition(attention(false, .unreadable(.music)) == nil, "One missed reading is not the user's problem")
    func problem(_ code: Int) -> MusicPlayerEvents.Problem {
        MusicPlayerEvents.problem(for: NSError(domain: NSOSStatusErrorDomain, code: code), player: .music)
    }
    precondition(problem(errAEEventNotPermitted) == .denied(.music)
                 && problem(errAEEventWouldRequireUserConsent) == .needsConsent(.music)
                 && problem(errAETimeout) == .unreadable(.music))
    var first = AmbientMediaSnapshot(state: .playing, title: "A", artwork: NSImage())
    first.independentReadAt = 1
    var later = first
    later.independentReadAt = 2
    precondition(first.looksSame(as: later), "A new reading time alone must not redraw")
    for change: (inout AmbientMediaSnapshot) -> Void in [
        { $0.title = "B" }, { $0.state = .paused }, { $0.artwork = NSImage() }, { $0.trackIdentifier = "b" },
        { $0.canSkip = true }, { $0.metadataIsRetained = true },
        { $0.progress = TrackProgress(duration: 9, position: 1, sampledAt: 0, rate: 1) }] {
        var next = first
        change(&next)
        precondition(!next.looksSame(as: first), "A visible change must redraw")
    }
    print("Media recovery checks passed: bounded helper restarts, actionable player problems, redraw only for visible changes.")
}
