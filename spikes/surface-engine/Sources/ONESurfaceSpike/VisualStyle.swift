import SwiftUI

/// Visuals next to Now Playing. A new one needs a case here and a branch in AudioVisualStage.
enum VisualStyle: String, CaseIterable, Sendable {
    case flow, press, fall, collage, sand, drops

    var title: String {
        switch self {
        case .flow: "Flow"
        case .press: "Press"
        case .fall: "Fall"
        case .collage: "Collage"
        case .sand: "Sand"
        case .drops: "Drops"
        }
    }

    /// Letter visuals are set from the track's own words; without words they would be empty.
    func resolved(for track: VisualTrack?) -> VisualStyle {
        switch self {
        case .press, .fall, .collage: track == nil ? .sand : self
        case .flow, .sand, .drops: self
        }
    }
}

/// The words of one track, reduced to what can be set letter by letter.
struct VisualTrack: Equatable, Sendable {
    let title: String
    let artist: String
    let album: String

    init?(title: String, artist: String?, album: String?) {
        let title = Self.letters(Self.withoutNotes(title))
        guard !title.isEmpty, Self.canSplit(title) else { return nil }
        func optional(_ text: String?) -> String {
            let text = Self.letters(Self.withoutNotes(text ?? ""))
            return Self.canSplit(text) ? text : ""
        }
        self.title = title
        let artist = optional(artist), album = optional(album)
        self.artist = artist
        self.album = album == title ? "" : album
    }

    init?(_ snapshot: AmbientMediaSnapshot) {
        guard snapshot.hasTrackMetadata else { return nil }
        self.init(title: snapshot.title,
                  artist: snapshot.subtitle == snapshot.album ? nil : snapshot.subtitle, album: snapshot.album)
    }

    /// "Song (feat. X) - Remastered 2011" is "Song" on a 140 pt poster.
    private static func withoutNotes(_ text: String) -> String {
        var depth = 0
        let open = text.filter { character in
            if "([".contains(character) { depth += 1; return false }
            if ")]".contains(character) { depth = max(0, depth - 1); return false }
            return depth == 0
        }
        let short = open.components(separatedBy: " - ").first ?? open
        return letters(short).isEmpty ? text : short
    }

    private static func letters(_ text: String) -> String {
        let spaced = text.uppercased().map { $0.isLetter || $0.isNumber ? $0 : ($0 == "'" || $0 == "’" ? "\u{0}" : " ") }
        return String(spaced.filter { $0 != "\u{0}" }).split(separator: " ").joined(separator: " ")
    }

    /// Arabic, Hebrew, Indic and similar scripts join or reorder letters: do not break them apart.
    private static func canSplit(_ text: String) -> Bool {
        !text.unicodeScalars.contains { (0x0590...0x109F).contains($0.value) || (0x1780...0x18AF).contains($0.value) }
    }

    /// Lines of at most `limit` characters; long words are cut into even pieces.
    static func lines(_ text: String, limit: Int) -> [String] {
        var result: [String] = []
        for word in text.split(separator: " ").map(Array.init) {
            if word.count > limit {
                let parts = (word.count + limit - 1) / limit
                let size = (word.count + parts - 1) / parts
                for start in stride(from: 0, to: word.count, by: size) {
                    result.append(String(word[start..<min(word.count, start + size)]))
                }
            } else if let last = result.last, last.count + word.count + 1 <= limit {
                result[result.count - 1] = last + " " + String(word)
            } else { result.append(String(word)) }
        }
        return result
    }
}

/// Two cover colours plus ink that contrasts with SPIKE as it looks right now.
struct VisualInk: Equatable {
    var background: SIMD3<Float>
    var ink: SIMD3<Float>
    var main: SIMD3<Float>
    var accent: SIMD3<Float>

    static let dark = SIMD3<Float>(0.06, 0.06, 0.07), light = SIMD3<Float>(repeating: 0.98)
    var usesLightInk: Bool { ink.x > 0.5 }

    init(appearance: SurfaceAppearance, darkScheme: Bool, palette: ArtworkPalette?) {
        if appearance.isGlass {
            // Glass does not show the saved colour, only the system scheme and its tint.
            let tint = appearance.isRainbow ? SurfaceAppearance.rainbowRGB[5] : appearance.backgroundRGB
            background = SurfaceAppearance.mix(SIMD3(repeating: darkScheme ? 0.13 : 0.97), tint,
                                               Float(appearance.glass.tint) * 0.6)
        } else { background = appearance.contrastRGB }
        ink = Self.contrasting(with: background)
        let neutral = (SurfaceAppearance.mix(background, ink, 0.7), SurfaceAppearance.mix(background, ink, 0.4))
        let cover = palette?.cover ?? neutral
        main = Self.separated(cover.0, from: background, towards: ink)
        accent = Self.separated(cover.1, from: background, towards: ink)
    }

    static func contrasting(with rgb: SIMD3<Float>) -> SIMD3<Float> {
        SurfaceAppearance.contrast(light, rgb) >= SurfaceAppearance.contrast(dark, rgb) ? light : dark
    }

    /// A cover colour that would melt into SPIKE moves towards the ink just until it stands apart.
    static func separated(_ rgb: SIMD3<Float>, from background: SIMD3<Float>,
                          towards ink: SIMD3<Float>) -> SIMD3<Float> {
        for step in 0...20 {
            let color = SurfaceAppearance.mix(rgb, ink, Float(step) / 20)
            let delta = color - background
            if (delta * delta).sum().squareRoot() >= 0.32 { return color }
        }
        return ink
    }
}

@MainActor func checkVisualStyle() {
    let track = VisualTrack(title: "IMpossible (Live) - Remastered 2011", artist: "Figurine", album: "The Heartfelt")!
    precondition(track.title == "IMPOSSIBLE" && track.album == "THE HEARTFELT")
    precondition(VisualTrack.lines(track.title, limit: 6) == ["IMPOS", "SIBLE"])
    precondition(VisualTrack.lines("DON T STOP ME NOW", limit: 6) == ["DON T", "STOP", "ME NOW"])
    precondition(VisualTrack(title: "(Untitled)", artist: nil, album: nil)?.title == "UNTITLED")
    precondition(VisualTrack(title: "…", artist: "X", album: nil) == nil)
    precondition(VisualTrack(title: "שלום", artist: nil, album: nil) == nil, "Joined or reordered scripts stay whole")
    precondition(VisualTrack(title: "Земфира", artist: "Земфира", album: "Земфира")?.album == "")
    precondition(VisualStyle.press.resolved(for: nil) == .sand && VisualStyle.flow.resolved(for: nil) == .flow)

    let cover = ArtworkPalette(primary: .zero, secondary: .zero,
                               cover: (SIMD3(0.98, 0.91, 0.04), SIMD3(0.93, 0.3, 0.4)))
    for rgb: SIMD3<Float> in [.zero, SIMD3(repeating: 1), SIMD3(0.98, 0.9, 0.1), SIMD3(0.46, 0.84, 1), SIMD3(repeating: 0.46)] {
        let look = VisualInk(appearance: SurfaceAppearance(backgroundRGB: rgb), darkScheme: false, palette: cover)
        precondition(SurfaceAppearance.contrast(look.ink, rgb) >= 4.3, "Ink must read on \(rgb)")
        for color in [look.main, look.accent] {
            let delta = color - rgb
            precondition((delta * delta).sum().squareRoot() >= 0.31, "A cover colour must not melt into \(rgb)")
        }
    }
    var glass = SurfaceAppearance(backgroundRGB: .zero)
    glass.material = .glass
    precondition(!VisualInk(appearance: glass, darkScheme: false, palette: cover).usesLightInk
        && VisualInk(appearance: glass, darkScheme: true, palette: cover).usesLightInk,
        "Glass ink follows the scheme, not the hidden saved colour")

    let suite = "local.one.visual-style-check.\(ProcessInfo.processInfo.processIdentifier)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    do {
        let first = AudioVisualController(defaults: defaults)
        precondition(first.enabled && first.style == .flow, "The accepted visual stays the default")
        first.style = .sand
        first.strength = 0.3
        first.toggle()
        let second = AudioVisualController(defaults: defaults)
        precondition(second.style == .sand && abs(second.strength - 0.3) < 0.001 && !second.enabled)
        second.toggle()
        second.rendererFailed("check")
        precondition(AudioVisualController(defaults: defaults).enabled, "A failure must not be remembered as a choice")
    }
    print("Visual style checks passed: track words, line breaks, ink and cover colours on five backgrounds, glass scheme, saved choice")
}
