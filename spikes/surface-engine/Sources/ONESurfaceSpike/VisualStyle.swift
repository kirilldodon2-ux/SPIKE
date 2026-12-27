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
        func line(_ text: String?, signs: Int) -> String {
            let words = Self.letters(Self.withoutNotes(text ?? "")), marks = Self.signs(text ?? "")
            if words.isEmpty { return marks.count >= signs ? marks : "" }
            return Self.canSplit(words) ? words : ""
        }
        // One sign as a whole small row would only be a flat stroke.
        var names = [line(title, signs: 1), line(artist, signs: 3), line(album, signs: 3)]
        // A title that cannot be set gives its place to the artist, then to the album.
        while names.first?.isEmpty == true { names.removeFirst() }
        guard let first = names.first else { return nil }
        self.title = first
        self.artist = names.count == 3 ? names[1] : ""
        let last = names.count > 1 ? names[names.count - 1] : ""
        self.album = last == first ? "" : last
    }

    init?(_ snapshot: AmbientMediaSnapshot) {
        guard snapshot.hasTrackMetadata else { return nil }
        self.init(title: snapshot.title,
                  artist: snapshot.subtitle == snapshot.album ? nil : snapshot.subtitle, album: snapshot.album)
    }

    /// "Song (feat. X) - Remastered 2011" is "Song" on a 140 pt poster.
    static func withoutNotes(_ text: String) -> String {
        var depth = 0
        let open = text.filter { character in
            if "([".contains(character) { depth += 1; return false }
            if ")]".contains(character) { depth = max(0, depth - 1); return false }
            return depth == 0
        }
        let short = open.components(separatedBy: " - ").first ?? open
        return letters(short).isEmpty ? text : short
    }

    static func letters(_ text: String) -> String {
        let all = Array(text.uppercased())
        func isWord(_ index: Int) -> Bool { all.indices.contains(index) && (all[index].isLetter || all[index].isNumber) }
        let spaced = all.indices.map { index -> Character in
            switch all[index] {
            case _ where isWord(index): all[index]
            case "'", "’": "\u{0}"
            // Stylised names use these as letters: Ga$, $wag, P!nk. Alone they stay punctuation.
            case "$" where isWord(index - 1) || isWord(index + 1): "$"
            case "!" where isWord(index - 1) && isWord(index + 1): "!"
            default: " "
            }
        }
        return String(spaced.filter { $0 != "\u{0}" }).split(separator: " ").joined(separator: " ")
    }

    /// Names like "?" or "!!!" have no letters but still make a poster. Dots and dashes would not.
    static func signs(_ text: String) -> String {
        String(text.filter { "?¿!¡#$€£¥%&@+=×÷*/<>^~∞§".contains($0) }.prefix(6))
    }

    /// Arabic, Hebrew, Indic and similar scripts join or reorder letters: do not break them apart.
    static func canSplit(_ text: String) -> Bool {
        !text.unicodeScalars.contains { (0x0590...0x109F).contains($0.value) || (0x1780...0x18AF).contains($0.value) }
    }

    /// Lines of at most `limit` characters; long words are cut into even pieces.
    static func lines(_ text: String, limit: Int) -> [String] { pieces(text, limit: limit).map(\.text) }

    /// `continues` marks a line that carries on a word cut in the line before.
    static func pieces(_ text: String, limit: Int) -> [(text: String, continues: Bool)] {
        var result: [(text: String, continues: Bool)] = []
        for word in text.split(separator: " ").map(Array.init) {
            if word.count > limit {
                let parts = (word.count + limit - 1) / limit
                let size = (word.count + parts - 1) / parts
                for start in stride(from: 0, to: word.count, by: size) {
                    result.append((String(word[start..<min(word.count, start + size)]), start > 0))
                }
            } else if let last = result.last, last.text.count + word.count + 1 <= limit {
                result[result.count - 1].text = last.text + " " + String(word)
            } else { result.append((String(word), false)) }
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

    /// The same ground and ink as SPIKE's own text, so letters and text never disagree.
    init(appearance: SurfaceAppearance, palette: ArtworkPalette?) {
        background = appearance.groundRGB
        ink = appearance.inkRGB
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
    checkLyricsTimeline()
    checkLyricsSource()
    let track = VisualTrack(title: "IMpossible (Live) - Remastered 2011", artist: "Figurine", album: "The Heartfelt")!
    precondition(track.title == "IMPOSSIBLE" && track.album == "THE HEARTFELT")
    precondition(VisualTrack.lines(track.title, limit: 6) == ["IMPOS", "SIBLE"])
    precondition(VisualTrack.lines("DON T STOP ME NOW", limit: 6) == ["DON T", "STOP", "ME NOW"])
    precondition(VisualTrack(title: "(Untitled)", artist: nil, album: nil)?.title == "UNTITLED")
    precondition(VisualTrack.letters("Shoe$ on the Ga$, $low! P!nt - 5 $") == "SHOE$ ON THE GA$ $LOW P!NT 5")
    precondition(VisualTrack(title: "?", artist: "Nobody", album: "?")! == VisualTrack(title: "?", artist: "Nobody", album: nil)!)
    precondition(VisualTrack(title: "?", artist: nil, album: nil)?.title == "?" && VisualTrack.signs("!!! - …") == "!!!")
    let signs = VisualTrack(title: "Echo", artist: "!!!", album: "?")!
    precondition(signs.artist == "!!!" && signs.album.isEmpty, "One sign is no row of its own")
    let unnamed = VisualTrack(title: "…", artist: "X", album: "Y")!
    precondition(unnamed.title == "X" && unnamed.artist.isEmpty && unnamed.album == "Y", "The artist stands in for dots")
    precondition(VisualTrack(title: "…", artist: "-", album: nil) == nil)
    precondition(VisualTrack(title: "שלום", artist: nil, album: nil) == nil, "Joined or reordered scripts stay whole")
    precondition(VisualTrack(title: "Земфира", artist: "Земфира", album: "Земфира")?.album == "")
    precondition(VisualStyle.press.resolved(for: nil) == .sand && VisualStyle.flow.resolved(for: nil) == .flow)

    let cover = ArtworkPalette(primary: .zero, secondary: .zero,
                               cover: (SIMD3(0.98, 0.91, 0.04), SIMD3(0.93, 0.3, 0.4)))
    for rgb: SIMD3<Float> in [.zero, SIMD3(repeating: 1), SIMD3(0.98, 0.9, 0.1), SIMD3(0.46, 0.84, 1), SIMD3(repeating: 0.46)] {
        let look = VisualInk(appearance: SurfaceAppearance(backgroundRGB: rgb), palette: cover)
        precondition(SurfaceAppearance.contrast(look.ink, rgb) >= 4.3, "Ink must read on \(rgb)")
        for color in [look.main, look.accent] {
            let delta = color - rgb
            precondition((delta * delta).sum().squareRoot() >= 0.31, "A cover colour must not melt into \(rgb)")
        }
    }
    var glass = SurfaceAppearance(backgroundRGB: .zero)
    glass.material = .glass
    glass.glass.tint = 0
    precondition(!VisualInk(appearance: glass.resolvingTheme(dark: false), palette: cover).usesLightInk
        && VisualInk(appearance: glass.resolvingTheme(dark: true), palette: cover).usesLightInk,
        "Glass ink follows the theme, not the hidden saved colour")
    for rgb: SIMD3<Float> in [.zero, SIMD3(repeating: 1), SIMD3(0.46, 0.84, 1), SIMD3(0.1, 0.1, 0.5)] {
        for tint in [0, 0.3, 0.6, 1.0] {
            for dark in [false, true] {
                var tinted = SurfaceAppearance(backgroundRGB: rgb)
                tinted.material = .glass
                tinted.glass.tint = tint
                let shown = tinted.resolvingTheme(dark: dark), look = VisualInk(appearance: shown, palette: cover)
                precondition(look.usesLightInk == shown.usesLightText
                    && SurfaceAppearance.contrast(look.ink, shown.groundRGB) >= 4.3, "Letters must match the text on tinted glass")
            }
        }
    }

    let suite = "local.one.visual-style-check.\(ProcessInfo.processInfo.processIdentifier)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    do {
        let first = AudioVisualController(defaults: defaults)
        precondition(first.enabled && first.style == .flow, "The accepted visual stays the default")
        first.style = .sand
        first.strength = 0.3
        precondition(first.addsLyrics, "Press sings by default")
        first.addsLyrics = false
        first.toggle()
        let second = AudioVisualController(defaults: defaults)
        precondition(second.style == .sand && abs(second.strength - 0.3) < 0.001 && !second.enabled && !second.addsLyrics,
                     "Switching the online lookup off must be remembered")
        second.toggle()
        second.rendererFailed("check")
        precondition(AudioVisualController(defaults: defaults).enabled, "A failure must not be remembered as a choice")
    }
    print("Visual style checks passed: track words, line breaks, ink and cover colours on five backgrounds, same ink as the text on tinted glass, saved choice")
}
