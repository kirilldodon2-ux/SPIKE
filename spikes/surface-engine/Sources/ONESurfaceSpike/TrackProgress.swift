import CoreFoundation
import SwiftUI

/// One source sample projected on the monotonic clock. Never retain progress
/// across a source change or estimate it from the public audio fallback.
struct TrackProgress: Equatable {
    let duration: TimeInterval
    let position: TimeInterval
    let sampledAt: TimeInterval
    let rate: Double

    func elapsed(at now: TimeInterval) -> TimeInterval {
        min(duration, position + max(0, now - sampledAt) * rate)
    }

    static func sample(duration: TimeInterval, position: TimeInterval,
                       at time: TimeInterval, rate: Double) -> TrackProgress? {
        guard duration.isFinite, duration >= 1, duration <= 604_800,
              position.isFinite, (0...duration).contains(position),
              time.isFinite, rate.isFinite, (0...4).contains(rate) else { return nil }
        return .init(duration: duration, position: position, sampledAt: time, rate: rate)
    }

    static func decode(_ payload: [String: Any], playing: Bool,
                       receivedAt: Date, uptime: TimeInterval) -> TrackProgress? {
        func number(_ key: String) -> Double? {
            guard let value = payload[key] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  value.doubleValue.isFinite else { return nil }
            return value.doubleValue
        }
        guard let duration = number("duration"), duration > 0, duration <= 604_800,
              let position = number("elapsedTime"), (0...duration).contains(position) else { return nil }
        var rate = 0.0
        var age = 0.0
        if playing {
            if payload["playbackRate"] != nil {
                guard let value = number("playbackRate"), value > 0, value <= 4 else { return nil }
                rate = value
            } else { rate = 1 }
            guard let raw = payload["timestamp"] as? String,
                  let date = try? Date.ISO8601FormatStyle().parse(raw) else { return nil }
            age = receivedAt.timeIntervalSince(date)
            guard age >= -2 else { return nil }
        } else if payload["playbackRate"] != nil {
            // A pause notification can precede the matching metadata update.
            guard number("playbackRate") == 0 else { return nil }
        }
        return sample(duration: duration, position: position, at: uptime - max(0, age), rate: rate)
    }

    static let barWidth: CGFloat = 200

    /// Time in which the bar grows by one Retina pixel, within what the time label needs.
    /// Such a step is invisible, so nothing has to animate between the ticks: an animation that
    /// always runs makes SwiftUI lay out the whole surface at display rate.
    var tick: TimeInterval { min(0.25, max(0.05, duration / max(rate, 0.01) / Double(Self.barWidth * 2))) }

    static func label(_ seconds: TimeInterval) -> String {
        let seconds = Int(seconds)
        return seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct TrackProgressView: View {
    let progress: TrackProgress
    let active: Bool
    let canSeek: Bool
    let enableSeeking: (() -> Void)?
    typealias Seek = (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> Void
    let seek: Seek
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceAppearance) private var appearance
    @State private var now = ProcessInfo.processInfo.systemUptime
    @State private var hover = false
    @State private var dragPosition: TimeInterval?
    @State private var pendingPosition: TimeInterval?
    @State private var barWidth: CGFloat = 0

    init(progress: TrackProgress, active: Bool, canSeek: Bool,
         enableSeeking: (() -> Void)?, seek: @escaping Seek) {
        self.progress = progress
        self.active = active
        self.canSeek = canSeek
        self.enableSeeking = enableSeeking
        self.seek = seek
    }

    var body: some View {
        // A plain sleeping task instead of TimelineView: measured on macOS 27, TimelineView makes
        // the hosting view lay out the whole surface 120 times a second, whatever its schedule.
        row(at: max(now, progress.sampledAt))
            .task(id: Clock(progress: progress, active: active, reduceMotion: reduceMotion)) {
                now = ProcessInfo.processInfo.systemUptime
                guard active, progress.rate > 0 else { return }
                while progress.elapsed(at: now) < progress.duration {
                    try? await Task.sleep(for: .seconds(reduceMotion ? 1 : progress.tick))
                    guard !Task.isCancelled else { return }
                    now = ProcessInfo.processInfo.systemUptime
                }
            }
    }

    private struct Clock: Equatable { let progress: TrackProgress, active: Bool, reduceMotion: Bool }

    private func row(at now: TimeInterval) -> some View {
        let elapsed = dragPosition ?? pendingPosition ?? progress.elapsed(at: now)
        let current = TrackProgress.label(elapsed)
        let total = TrackProgress.label(progress.duration)
        return Group {
            if canSeek {
                VStack(spacing: 0) {
                    GeometryReader { geometry in
                        let width = geometry.size.width
                        let x = width * elapsed / progress.duration
                        let dragging = dragPosition != nil
                        let engaged = hover || dragging
                        let knob: CGFloat = dragging ? 10 : 7
                        ZStack(alignment: .leading) {
                            Capsule().fill(appearance.primary.opacity(engaged ? 0.26 : 0.20))
                            Capsule().fill(appearance.primary.opacity(0.82)).frame(width: x)
                            if engaged || pendingPosition != nil {
                                Circle().fill(appearance.primary)
                                    .frame(width: knob, height: knob)
                                    .offset(x: min(max(0, x - knob / 2), max(0, width - knob)))
                                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                            }
                        }
                        .frame(height: engaged ? 4 : 2)
                        // Only a new track glides; playback and dragging move the bar directly.
                        .animation(reduceMotion ? nil : .linear(duration: 0.2), value: progress.duration)
                        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.82), value: engaged)
                        .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.75), value: dragging)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onAppear { barWidth = width }
                        .onChange(of: width) { _, value in barWidth = value }
                    }
                    .frame(height: 13)
                    times(current, total)
                }
                // The whole row (bar and time labels) is the grab area, not just the thin bar.
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        // A newer drag always wins; the controller drops stale seek replies.
                        pendingPosition = nil
                        dragPosition = position(at: gesture.location.x, width: barWidth)
                    }
                    .onEnded { gesture in
                        dragPosition = nil
                        if let value = position(at: gesture.location.x, width: barWidth) { commit(value) }
                    })
                .onHover { hover = $0 }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Track position")
                .accessibilityValue("\(current) of \(total)")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: commit(elapsed + 5)
                    case .decrement: commit(elapsed - 5)
                    @unknown default: break
                    }
                }
            } else {
                // Read-only timeline: the same bar, without a grab area, for players SPIKE can't seek.
                VStack(spacing: 0) {
                    GeometryReader { geometry in
                        let x = geometry.size.width * elapsed / progress.duration
                        ZStack(alignment: .leading) {
                            Capsule().fill(appearance.primary.opacity(0.20))
                            Capsule().fill(appearance.primary.opacity(0.82)).frame(width: x)
                        }
                        .frame(height: 2)
                        .animation(reduceMotion ? nil : .linear(duration: 0.2), value: progress.duration)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(height: 13)
                    HStack(spacing: 6) {
                        Text(current)
                        Spacer(minLength: 0)
                        if let enableSeeking {
                            Button(action: enableSeeking) {
                                Image(systemName: "slider.horizontal.3")
                                    .frame(width: 22, height: 11)
                                    .contentShape(Rectangle().inset(by: -6))
                            }
                            .buttonStyle(.plain)
                            .help("Enable seeking for this player")
                            .accessibilityLabel("Enable seeking for this player")
                        }
                        Text(total)
                    }
                }
                .accessibilityLabel("Playback progress")
                .accessibilityValue("\(current) of \(total)")
            }
        }
        .font(.system(size: 9, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(appearance.secondary)
        .frame(maxWidth: TrackProgress.barWidth)
        .onChange(of: canSeek) { _, enabled in
            if !enabled { dragPosition = nil; pendingPosition = nil }
        }
    }

    private func times(_ current: String, _ total: String) -> some View {
        HStack { Text(current); Spacer(minLength: 0); Text(total) }
    }

    private func position(at x: CGFloat, width: CGFloat) -> TimeInterval? {
        guard width > 0 else { return nil }
        return progress.duration * min(1, max(0, x / width))
    }

    private func commit(_ value: TimeInterval) {
        guard active, canSeek else { return }
        let target = min(progress.duration - 0.25, max(0, value))
        pendingPosition = target
        seek(target) { pendingPosition = nil }
    }
}

func checkTrackProgress() {
    let now = Date(timeIntervalSince1970: 1_000)
    let payload: [String: Any] = ["duration": 120.0, "elapsedTime": 10.5,
        "timestamp": "1970-01-01T00:16:38Z", "playbackRate": 1.5]
    let playing = TrackProgress.decode(payload, playing: true, receivedAt: now, uptime: 80)!
    precondition(playing.elapsed(at: 80) == 13.5 && playing.elapsed(at: 81) == 15)
    precondition(playing.elapsed(at: 200) == 120)
    precondition(TrackProgress.decode(payload, playing: false, receivedAt: now, uptime: 80) == nil)
    var pausedPayload = payload; pausedPayload["playbackRate"] = 0
    let paused = TrackProgress.decode(pausedPayload, playing: false, receivedAt: now, uptime: 80)!
    precondition(paused.elapsed(at: 100) == 10.5)
    var bad = pausedPayload
    for value: Any in [true, Double.nan, 0, -1] {
        bad["duration"] = value
        precondition(TrackProgress.decode(bad, playing: false, receivedAt: now, uptime: 80) == nil)
    }
    bad = pausedPayload; bad["elapsedTime"] = 121
    precondition(TrackProgress.decode(bad, playing: false, receivedAt: now, uptime: 80) == nil)
    bad = payload; bad["timestamp"] = "invalid"
    precondition(TrackProgress.decode(bad, playing: true, receivedAt: now, uptime: 80) == nil)
    precondition(TrackProgress.label(3601) == "1:00:01")
    for duration in [30.0, 95, 240, 7_200] {
        let song = TrackProgress(duration: duration, position: 0, sampledAt: 0, rate: 1)
        let step = Double(TrackProgress.barWidth) * song.tick / duration
        precondition(song.tick <= 0.25 && step <= 0.501, "A tick must stay within one Retina pixel")
    }
    print("Track progress checks passed: play/pause, anchored time/rate, clamp, malformed and missing timing.")
}
