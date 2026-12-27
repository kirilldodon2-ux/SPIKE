import AppKit
import CoreText
import SwiftUI

/// What a drawn visual needs from one audio frame. All sizes below are in a 280-unit square.
struct VisualPulse {
    var levels = VisualAudioFrame.noLevels
    var onset: Float = 0
    var hit = false
    var weight: Float = 0.5
    var time: Float = 0
    var dt: Float = 0
    /// Moment of the song in seconds; nil while the player gives no position.
    var position: TimeInterval?

    func level(_ band: Int) -> Float { levels[band % levels.count] }
}

private let side: CGFloat = 280
/// The cover's corner in composition units: the letter visuals fill the same rounded frame.
private let frameCorner = side * SurfaceLayout.mediaTileCornerRadius / SurfaceLayout.mediaTileSize

/// Stable per-index randomness: a composition must not flicker between frames.
private func noise(_ n: Int) -> Float {
    var x = UInt64(bitPattern: Int64(n)) &* 2_654_435_761 &+ 97
    x ^= x >> 13; x = x &* 0x9E37_79B9_7F4A_7C15; x ^= x >> 29
    return Float(x % 100_000) / 100_000
}

private func cgColor(_ rgb: SIMD3<Float>) -> CGColor {
    CGColor(srgbRed: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1)
}

/// Outlines of the system font, normalised to a unit box so a letter can fill any cell.
@MainActor private final class LetterShapes {
    static let shared = LetterShapes()
    private struct Key: Hashable { let letter: Character; let weight: Int; let width: Int }
    private struct Shape { let path: CGPath; let aspect: CGFloat }
    private var cache: [Key: Shape?] = [:]
    private var cuts: [Key: [Shape]] = [:]
    private static let weights: [NSFont.Weight] = [.ultraLight, .light, .regular, .semibold, .bold, .heavy, .black]
    private static let widths: [CGFloat] = [-0.5, -0.35, -0.2, 0, 0.2, 0.35]
    /// A bare stem stretched to a cell is only a rectangle; the monospaced cut has serifs.
    private static let stems: Set<Character> = ["I", "І", "Ι", "1"]

    private func shape(_ letter: Character, weight: Int, width: Int) -> Shape? {
        let key = Key(letter: letter, weight: weight, width: width)
        if let known = cache[key] { return known }
        if cache.count > 1500 { cache.removeAll(keepingCapacity: true) }
        let font = Self.stems.contains(letter)
            ? NSFont.monospacedSystemFont(ofSize: 200, weight: Self.weights[max(0, weight - 1)])
            : NSFont.systemFont(ofSize: 200, weight: Self.weights[weight], width: NSFont.Width(rawValue: Self.widths[width]))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(letter), attributes: [.font: font]))
        let outline = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0, let value = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { continue }
            let runFont = value as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: count), positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for index in 0..<count {
                guard let glyph = CTFontCreatePathForGlyph(runFont, glyphs[index], nil) else { continue }
                outline.addPath(glyph, transform: CGAffineTransform(translationX: positions[index].x, y: positions[index].y))
            }
        }
        let box = outline.boundingBoxOfPath
        var result: Shape?
        if !box.isNull, box.width > 0.5, box.height > 0.5 {
            var unit = CGAffineTransform(scaleX: 1 / box.width, y: 1 / box.height).translatedBy(x: -box.minX, y: -box.minY)
            if let path = outline.copy(using: &unit) { result = Shape(path: path, aspect: box.width / box.height) }
        }
        cache[key] = result
        return result
    }

    /// Width / height of the ordinary heavy cut; nil when the font has no outline for it.
    func aspect(_ letter: Character) -> CGFloat? { shape(letter, weight: 5, width: 3)?.aspect }

    /// Picks the cut whose own proportions are closest, then stretches only the rest.
    func path(_ letter: Character, weight: Float, filling box: CGRect) -> CGPath? {
        guard box.width > 0.5, box.height > 0.5 else { return nil }
        let step = min(6, max(0, Int((weight * 6).rounded()))), wanted = box.width / box.height
        let key = Key(letter: letter, weight: step, width: -1)
        if cuts[key] == nil {
            if cuts.count > 250 { cuts.removeAll(keepingCapacity: true) }
            cuts[key] = Self.widths.indices.compactMap { shape(letter, weight: step, width: $0) }
        }
        let best = cuts[key]!
            .min { abs(log($0.aspect / wanted)) < abs(log($1.aspect / wanted)) }
        var place = CGAffineTransform(translationX: box.minX, y: box.minY).scaledBy(x: box.width, y: box.height)
        return best?.path.copy(using: &place)
    }
}

@MainActor private func fill(_ letter: Character, weight: Float, in box: CGRect, _ color: CGColor, _ context: CGContext) {
    guard let path = LetterShapes.shared.path(letter, weight: weight, filling: box) else { return }
    context.addPath(path)
    context.setFillColor(color)
    context.fillPath()
}

@MainActor protocol TypeComposition: AnyObject {
    func draw(in context: CGContext, pulse: VisualPulse, ink: VisualInk)
}

/// Every letter fills its cell. Loud bands widen their letters and squeeze the neighbours; a hit inflates one.
@MainActor final class PressComposition: TypeComposition {
    fileprivate struct Row { let letters: [Character]; let height: Float; let band: Int; var continues = false }
    fileprivate let rows: [Row]
    private let seed: Int
    private var swell: [[Float]], widths: [[Float]], heights: [Float]
    private var hits = 0
    /// Sung words. The cover's own words stay; a sung one pushes in between them and leaves with the voice.
    var lyrics: LyricsTimeline?
    private let voicePlace: Int
    /// With a long title the album row makes room while words are sung; seven rows would be slivers.
    fileprivate let yielding: Int?
    private var voice = Voice()
    private struct Voice {
        var index: Int?, letters: [Character] = [], widths: [Float] = []
        var height: Float = 0, age: Float = 0, silence: Float = 1
    }

    init(_ track: VisualTrack, seed: Int) {
        self.seed = seed
        let longest = max(6, min(11, (track.title.count + 2) / 3))
        // One or two letters alone would fill the square and never move: repeat them against each other.
        let title = track.title.count < 3 ? (1...3).map { (text: String(repeating: track.title, count: $0), continues: false) }
            : Array(VisualTrack.pieces(track.title, limit: longest).prefix(4))
        var rows = title.enumerated().map {
            Row(letters: Array($1.text), height: 1, band: 1 + $0 * 4, continues: $1.continues)
        }
        /// Artist and album go between words, never inside a title word cut into two rows.
        func gap(from wanted: Int) -> Int {
            (wanted..<rows.count).first { !rows[$0].continues } ?? rows.count
        }
        let place = gap(from: Int(noise(seed) * Float(rows.count + 1)))
        if let artist = VisualTrack.lines(track.artist, limit: 14).first {
            rows.insert(Row(letters: Array(artist), height: 0.5, band: 13), at: place)
        }
        var yielding: Int?
        if let album = VisualTrack.lines(track.album, limit: 14).first {
            let after = place + 1 + Int(noise(seed + 5) * Float(rows.count))
            var spot = gap(from: after % (rows.count + 1))
            // The first and the last row carry the frame's corners, so a row that leaves stands between them.
            if rows.count > 3, let inner = (1..<rows.count).filter({ !rows[$0].continues }).min(by: { abs($0 - spot) < abs($1 - spot) }) {
                spot = inner
                yielding = inner
            }
            rows.insert(Row(letters: Array(album), height: 0.28, band: 20), at: spot)
        }
        self.yielding = yielding
        self.rows = rows
        // Between two rows when possible: the first and the last one carry the frame's corners.
        voicePlace = max(1, gap(from: rows.count / 2))
        swell = rows.map { $0.letters.map { _ in 0 } }
        widths = rows.map { $0.letters.map { _ in 1 } }
        heights = rows.map(\.height)
    }

    /// The block fills the same rounded frame as the cover. A bare letter would lose its corner to
    /// the curve, so the four corner letters always stand on a cover colour that draws the curve.
    private func isCorner(_ row: Int, _ index: Int) -> Bool {
        (row == 0 || row == rows.count - 1) && (index == 0 || index == rows[row].letters.count - 1)
    }

    /// Room for a letter on a corner plate, clear of the curve.
    private func cornerBox(_ cell: CGRect, first: Bool, last: Bool) -> CGRect {
        let radius = 1.2 * frameCorner
        let dy = min(6, cell.height * 0.12), plain = min(5, cell.width * 0.12)
        let curve = min(cell.width * 0.4, radius - (radius * radius - (radius - dy) * (radius - dy)).squareRoot())
        let left = first ? curve : plain, right = last ? curve : plain
        return CGRect(x: cell.minX + left, y: cell.minY + dy, width: cell.width - left - right, height: cell.height - 2 * dy)
    }

    private func band(_ row: Int, _ index: Int) -> Int {
        rows[row].band + index * ProbeFeatures.bandCount / rows[row].letters.count
    }

    func draw(in context: CGContext, pulse: VisualPulse, ink: VisualInk) {
        let shapes = LetterShapes.shared, space: Float = 0.12
        if pulse.hit {
            hits += 1
            let row = Int(noise(hits * 7 + seed) * Float(rows.count)) % rows.count
            let index = Int(noise(hits * 13 + seed) * Float(rows[row].letters.count)) % rows[row].letters.count
            swell[row][index] = 1.6 + pulse.onset * 2.4
        }
        func approach(_ value: inout Float, _ target: Float, release: Float) {
            value += (target - value) * (1 - exp(-pulse.dt * (target > value ? 24 : release)))
        }
        for row in rows.indices {
            var peak: Float = 0
            for index in rows[row].letters.indices {
                swell[row][index] *= exp(-pulse.dt * 3.4)
                peak = max(peak, swell[row][index])
                let natural = Float(shapes.aspect(rows[row].letters[index]) ?? 0.4)
                let sway = 0.32 * sin(pulse.time * (0.35 + 0.1 * Float(row)) + Float(index) * 1.7 + Float(row) * 2.1)
                let open = max(0.16, 0.42 + sway + 1.5 * pulse.level(band(row, index)) + swell[row][index])
                var target = pow(max(0.25, natural), 0.7) * open
                if isCorner(row, index) { target = max(target, 0.15 * widths[row].reduce(0, +)) }
                approach(&widths[row][index], target, release: 7)
            }
            let level = (0..<5).map { pulse.level(min(27, max(0, rows[row].band - 1 + $0))) }.max()!
            let breathe = 0.28 * sin(pulse.time * 0.27 + Float(row) * 1.9)
            // The two small rows keep a readable minimum; only the title may be squeezed flat.
            let floor: Float = rows[row].height < 1 ? 0.75 : yielding == nil ? 0.25 : 0.55
            approach(&heights[row], rows[row].height * max(floor, 0.5 + breathe + 1.3 * level + peak * 0.55), release: 6)
        }

        listen(pulse)

        let gap: CGFloat = 4, sings = min(1, max(0, voice.height))
        func share(_ row: Int) -> Float { row == yielding ? 1 - sings : 1 }
        let shown = rows.indices.map { heights[$0] * share($0) }, base = shown.reduce(0, +)
        // At full size a sung word takes a little more than half of the square, with many rows a half.
        let spoken = voice.height > 0.01 ? base * (yielding == nil ? 1.25 : 1) * voice.height : 0
        let gaps = rows.indices.dropLast().reduce(Float(0)) { $0 + share($1) } + min(1, voice.height * 4)
        let height = side - gap * CGFloat(gaps), total = CGFloat(base + spoken)
        var top = side
        for row in 0...rows.count {
            if row == voicePlace, spoken > 0 {
                let rowHeight = height * CGFloat(spoken) / total
                top -= rowHeight
                drawVoice(in: CGRect(x: 0, y: top, width: side, height: rowHeight), context, pulse, ink)
                top -= gap * CGFloat(min(1, voice.height * 4))
            }
            guard row < rows.count else { break }
            let letters = rows[row].letters, rowHeight = height * CGFloat(shown[row]) / total
            top -= rowHeight
            defer { top -= gap * CGFloat(share(row)) }
            guard rowHeight > 1 else { continue }
            let width = side - gap * CGFloat(letters.count - 1)
            let sum = CGFloat(letters.indices.reduce(Float(0)) { $0 + (letters[$1] == " " ? space : widths[row][$1]) })
            var x: CGFloat = 0
            for index in letters.indices {
                let blank = letters[index] == " "
                let cell = CGRect(x: x, y: top, width: width * CGFloat(blank ? space : widths[row][index]) / sum, height: rowHeight)
                x = cell.maxX + gap
                if blank { continue }
                let level = pulse.level(band(row, index)), pick = noise(seed + row * 31 + index * 7)
                let hot = swell[row][index] > 0.5, corner = isCorner(row, index)
                if hot || corner || pick < 0.2 {
                    let color = pick < 0.09 || (hot && pick > 0.6) ? ink.accent : ink.main
                    context.setFillColor(cgColor(color))
                    context.fill(cell.insetBy(dx: -1, dy: -1))
                    fill(letters[index], weight: 0.55 + 0.45 * level,
                         in: corner ? cornerBox(cell, first: index == 0, last: index == letters.count - 1)
                            : cell.insetBy(dx: min(5, cell.width * 0.12), dy: min(5, cell.height * 0.12)),
                         cgColor(VisualInk.contrasting(with: color)), context)
                } else {
                    fill(letters[index], weight: 0.28 + 0.8 * level, in: cell, cgColor(ink.ink), context)
                }
            }
        }
    }

    private func listen(_ pulse: VisualPulse) {
        let current = pulse.position.flatMap { position in lyrics?.index(at: position) }
        if let current, let lyrics {
            if current != voice.index {
                voice.index = current
                voice.age = 0
                voice.letters = Array(lyrics.words[current].text.prefix(16))
                voice.widths = voice.letters.map { _ in 0.02 }
            }
            voice.silence = 0
        } else { voice.silence += pulse.dt }
        voice.age += pulse.dt
        // A breath between two lines keeps the last word; only a real pause gives the square back.
        let sung = voice.silence < 0.45 && !voice.letters.isEmpty
        voice.height += ((sung ? 1 : 0) - voice.height) * (1 - exp(-pulse.dt * (sung ? 16 : 5)))
        if !sung, voice.height < 0.01 { voice = Voice() }
        for index in voice.letters.indices {
            let natural = pow(max(0.35, Float(LetterShapes.shared.aspect(voice.letters[index]) ?? 0.4)), 0.7)
            // Letters open one after another, fast enough for a short word.
            let open = min(1, max(0, (voice.age - Float(index) * 0.018) / 0.08))
            let target = open * natural * (0.5 + 1.1 * pulse.level(voiceBand(index)))
            voice.widths[index] += (target - voice.widths[index]) * (1 - exp(-pulse.dt * 30))
        }
    }

    private func voiceBand(_ index: Int) -> Int { 3 + index * 22 / max(1, voice.letters.count) }

    /// Sung words always sit on a cover colour, the two in turn: the eye tells them from the title.
    private func drawVoice(in area: CGRect, _ context: CGContext, _ pulse: VisualPulse, _ ink: VisualInk) {
        let color = (voice.index ?? 0) % 2 == 0 ? ink.main : ink.accent
        context.setFillColor(cgColor(color))
        context.fill(area.insetBy(dx: -1, dy: -1))
        let letters = voice.letters, gap: CGFloat = 4
        let box = area.insetBy(dx: 9, dy: min(6, area.height * 0.12)), sum = CGFloat(voice.widths.reduce(0, +))
        guard sum > 0.001 else { return }
        var x = box.minX
        for index in letters.indices {
            let width = (box.width - gap * CGFloat(letters.count - 1)) * CGFloat(voice.widths[index]) / sum
            fill(letters[index], weight: 0.6 + 0.4 * pulse.level(voiceBand(index)),
                 in: CGRect(x: x, y: box.minY, width: width, height: box.height), cgColor(VisualInk.contrasting(with: color)), context)
            x += width + gap
        }
    }
}

/// Letters are objects. Hits throw them; the track's share of bass decides how heavy they are.
@MainActor final class FallComposition: TypeComposition {
    private struct Body {
        let letter: Character, base: Float, band: Int, plate: Bool, light: Bool
        var position: SIMD2<Float>, velocity = SIMD2<Float>.zero, angle: Float, spin: Float = 0, size: Float
    }
    private var bodies: [Body] = []
    private var hits = 0

    init(_ track: VisualTrack, seed: Int) {
        func add(_ text: String, size: Float, band: Int, plate: Bool = false, light: Bool = false) {
            let letters = text.filter { $0 != " " }.prefix(14)
            for (index, letter) in letters.enumerated() {
                let n = seed + bodies.count
                bodies.append(Body(letter: letter, base: size, band: band + index * 28 / letters.count, plate: plate, light: light,
                    position: SIMD2(30 + 220 * noise(n * 3), 60 + 200 * noise(n * 5)), angle: (noise(n) - 0.5) * 1.6, size: size))
            }
        }
        // A title of one or two letters repeats, otherwise there is nothing to fall.
        repeat { add(track.title, size: track.title.count > 9 ? 62 : 76, band: 0) } while bodies.count < 5
        add(track.artist, size: 38, band: 9, plate: true)
        add(track.album, size: 21, band: 18, light: true)
    }

    private func move(_ pulse: VisualPulse) {
        if pulse.hit { hits += 1 }
        let gravity = 1290 * pulse.weight, light = 1 - pulse.weight
        for i in bodies.indices {
            let target = bodies[i].base * (0.72 + 0.62 * pulse.level(bodies[i].band))
            bodies[i].size += (target - bodies[i].size) * (1 - exp(-pulse.dt * (target > bodies[i].size ? 26 : 5)))
            if pulse.hit {
                let up = noise(hits * 17 + i), across = noise(hits * 29 + i * 3)
                let grounded = max(0, 1 - bodies[i].position.y / 260)
                bodies[i].velocity += SIMD2((across - 0.5) * 420,
                    (180 + 520 * up) * (0.35 + grounded) * pulse.weight + (up - 0.5) * 520 * light) * pulse.onset
                bodies[i].spin += (up - 0.5) * 9 * pulse.onset
            }
            let phase = Float(i)
            bodies[i].velocity += SIMD2(sin(pulse.time * 0.7 + phase * 1.3), cos(pulse.time * 0.6 + phase * 2.1))
                * 130 * pulse.dt * (light + 0.1)
        }
        let steps = 5, dt = pulse.dt / Float(steps), edge = Float(side), corner = Float(frameCorner)
        for _ in 0..<steps {
            for i in bodies.indices {
                var body = bodies[i]
                body.velocity.y -= gravity * dt
                body.velocity *= exp(-dt * 1.1)
                body.spin *= exp(-dt * 2.2)
                body.position += body.velocity * dt
                body.angle += (body.spin - sin(body.angle) * 1.1) * dt
                // A turned letter reaches further than its half height; a plate adds its border.
                let radius = min(edge * 0.3, body.size * 0.52 + (body.plate ? 6 : 0))
                if body.position.y < radius {
                    body.position.y = radius
                    if body.velocity.y < 0 { body.velocity.y *= -0.28 }
                    body.velocity.x *= 0.96
                    body.spin -= body.velocity.x * 0.0008
                }
                if body.position.y > edge - radius { body.position.y = edge - radius; body.velocity.y = -abs(body.velocity.y) * 0.4 }
                if body.position.x < radius { body.position.x = radius; body.velocity.x = abs(body.velocity.x) * 0.5 }
                if body.position.x > edge - radius { body.position.x = edge - radius; body.velocity.x = -abs(body.velocity.x) * 0.5 }
                // Small letters slide along the frame's rounded corners instead of being cut by them.
                let middle = SIMD2(min(max(body.position.x, corner), edge - corner), min(max(body.position.y, corner), edge - corner))
                let out = body.position - middle, distance = (out * out).sum().squareRoot(), room = max(0, corner - radius)
                if radius < corner, out.x != 0, out.y != 0, distance > room { body.position = middle + out / distance * room }
                bodies[i] = body
            }
            for i in bodies.indices.dropLast() {
                for j in (i + 1)..<bodies.count {
                    let offset = bodies[j].position - bodies[i].position
                    let distance = max(0.01, (offset * offset).sum().squareRoot())
                    let reach = (bodies[i].size + bodies[j].size) * 0.43
                    guard distance < reach else { continue }
                    let normal = offset / distance, share = bodies[j].base / (bodies[i].base + bodies[j].base)
                    bodies[i].position -= normal * (reach - distance) * share
                    bodies[j].position += normal * (reach - distance) * (1 - share)
                    let closing = ((bodies[j].velocity - bodies[i].velocity) * normal).sum()
                    guard closing < 0 else { continue }
                    bodies[i].velocity += normal * closing * share * 1.1
                    bodies[j].velocity -= normal * closing * (1 - share) * 1.1
                    bodies[i].spin += closing * 0.002
                    bodies[j].spin -= closing * 0.002
                }
            }
        }
    }

    func draw(in context: CGContext, pulse: VisualPulse, ink: VisualInk) {
        if pulse.dt > 0 { move(pulse) }
        for body in bodies {
            guard let aspect = LetterShapes.shared.aspect(body.letter) else { continue }
            let height = CGFloat(body.size) * 0.95, width = min(height * 1.15, height * aspect)
            let box = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
            context.saveGState()
            context.translateBy(x: CGFloat(body.position.x), y: CGFloat(body.position.y))
            context.rotate(by: CGFloat(body.angle))
            if body.plate {
                context.setFillColor(cgColor(ink.main))
                context.fill(box.insetBy(dx: -5, dy: -5))
            }
            fill(body.letter, weight: body.plate || body.light ? 0.8 : 0.5 + 0.55 * pulse.level(body.band), in: box,
                 cgColor(body.plate ? VisualInk.contrasting(with: ink.main) : ink.ink), context)
            context.restoreGState()
        }
    }
}

/// A poster re-cut one piece at a time, on the hits.
@MainActor final class CollageComposition: TypeComposition {
    private enum Piece: Int, CaseIterable { case giant, word, spine, album, outline }
    private let title: [[Character]], letters: [Character], artist: [Character], seed: Int
    private let albumLine: CTLine?, albumUnit: CGFloat
    private var cuts: [Int], ages: [Float]
    private var count = 0
    private var wait: Float = 0
    private var scroll: CGFloat = 0
    private static let repeats = 12

    init(_ track: VisualTrack, seed: Int) {
        self.seed = seed
        title = VisualTrack.lines(track.title, limit: 7).map(Array.init)
        letters = track.title.filter { $0 != " " }
        artist = Array(VisualTrack.lines(track.artist, limit: 14).first ?? track.title)
        cuts = Piece.allCases.map { Int(noise(seed + $0.rawValue) * 97) }
        ages = Piece.allCases.map { _ in 9 }
        // The context colour is applied while drawing, so one line serves both polarities.
        let small = track.album.isEmpty ? track.title : track.album
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: String(repeating: small.capitalized + "  /  ", count: Self.repeats),
            attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                         NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]))
        albumLine = line
        albumUnit = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) / CGFloat(Self.repeats)
    }

    private func cut(_ piece: Piece) -> Int { cuts[piece.rawValue] }
    private func arrival(_ piece: Piece) -> CGFloat {
        1 - pow(1 - CGFloat(min(1, ages[piece.rawValue] / 0.28)), 4)
    }

    private func set(_ word: [Character], in box: CGRect, color: SIMD3<Float>, band: Int, bounce: Float,
                     _ pulse: VisualPulse, _ context: CGContext) {
        let natural = word.map { $0 == " " ? 0.25 : pow(max(0.3, LetterShapes.shared.aspect($0) ?? 0.4), 0.8) }
        let sum = natural.reduce(0, +), gap: CGFloat = 3, width = box.width - gap * CGFloat(word.count - 1)
        var x = box.minX
        for index in word.indices {
            let level = pulse.level(band + index * 28 / word.count), cell = width * natural[index] / sum
            let height = box.height * CGFloat(1 - bounce + bounce * min(1, 0.15 + 1.1 * level))
            if word[index] != " " {
                fill(word[index], weight: 0.45 + 0.6 * level, in: CGRect(x: x, y: box.minY, width: cell, height: height),
                     cgColor(color), context)
            }
            x += cell + gap
        }
    }

    func draw(in context: CGContext, pulse: VisualPulse, ink: VisualInk) {
        wait -= pulse.dt
        for index in ages.indices { ages[index] += pulse.dt }
        // Rare hits still move the poster on; dense ones cannot turn it into a strobe.
        if (pulse.hit && wait <= 0) || wait < -6 {
            let piece = [Piece.giant, .word, .album, .spine, .outline][count % 5]
            count += 1
            cuts[piece.rawValue] = Int(noise(count * 11 + seed) * 97)
            ages[piece.rawValue] = 0
            wait = 0.34
        }
        let bass = CGFloat(pulse.levels[0..<7].max()!), air = CGFloat(pulse.levels[16...].max()!)

        let spots = [CGRect(x: -40, y: 40, width: 230, height: 300), CGRect(x: 90, y: -50, width: 240, height: 300),
                     CGRect(x: 20, y: -20, width: 240, height: 190), CGRect(x: 130, y: 70, width: 190, height: 260)]
        let spot = spots[cut(.giant) / 3 % 4], grow = 0.06 * bass + 0.07 * CGFloat(pulse.onset)
        let giant = LetterShapes.shared.path(letters[cut(.giant) % letters.count], weight: 1,
            filling: spot.insetBy(dx: -spot.width * grow, dy: -spot.height * grow).offsetBy(dx: (arrival(.giant) - 1) * 90, dy: 0))
        if let giant {
            context.addPath(giant)
            context.setFillColor(cgColor(ink.main))
            context.fillPath()
        }
        scroll += CGFloat(pulse.dt) * (8 + 60 * air)
        // Ink that reads on SPIKE may vanish on the cover colour: inside the giant letter it flips.
        let inside = VisualInk.contrasting(with: ink.main)
        guard let giant, inside != ink.ink else { return drawInk(ink.ink, air: air, pulse, ink, context) }
        context.saveGState()
        context.addRect(CGRect(x: 0, y: 0, width: side, height: side).union(giant.boundingBoxOfPath))
        context.addPath(giant)
        context.clip(using: .evenOdd)
        drawInk(ink.ink, air: air, pulse, ink, context)
        context.restoreGState()
        context.saveGState()
        context.addPath(giant)
        context.clip()
        drawInk(inside, air: air, pulse, ink, context)
        context.restoreGState()
    }

    private func drawInk(_ color: SIMD3<Float>, air: CGFloat, _ pulse: VisualPulse, _ ink: VisualInk, _ context: CGContext) {
        context.saveGState()
        let turn = cut(.outline) % 4, size = 92 * (1 + 0.2 * air)
        context.translateBy(x: [70, 200, 190, 80][turn], y: [80, 200, 90, 190][turn])
        context.rotate(by: CGFloat(turn) * .pi / 2 + (1 - arrival(.outline)) * 0.9 + 0.05 * CGFloat(sin(pulse.time * 0.5)))
        if let path = LetterShapes.shared.path(letters[(cut(.outline) + 1) % letters.count], weight: 0.8,
                                               filling: CGRect(x: -size / 2, y: -size / 2, width: size, height: size)) {
            context.addPath(path)
            context.setStrokeColor(cgColor(color))
            context.setLineWidth(2.2)
            context.strokePath()
        }
        context.restoreGState()

        // The spine is one side of the frame: full height, with the frame's own corners.
        let margin: CGFloat = 14, atLeft = cut(.spine) % 2 == 0, breadth: CGFloat = [34, 46, 26][cut(.spine) % 3]
        let spine = cut(.spine) % 3 == 1 ? ink.accent : ink.ink, length = side * arrival(.spine)
        context.saveGState()
        context.translateBy(x: atLeft ? breadth : side, y: 0)
        context.rotate(by: .pi / 2)
        context.setFillColor(cgColor(spine))
        context.fill(CGRect(x: 0, y: 0, width: length, height: breadth))
        if length > 60 {
            set(artist, in: CGRect(x: 18, y: 6, width: length - 36, height: breadth - 12),
                color: VisualInk.contrasting(with: spine), band: 6, bounce: 0, pulse, context)
        }
        context.restoreGState()

        let left = atLeft ? breadth + 10 : margin, width = side - margin - breadth - 10
        let height: CGFloat = [70, 112, 48, 90][cut(.word) % 4]
        let base = min([30, 92, 200, 150][cut(.word) / 4 % 4], side - margin - height)
        set(title[cut(.word) % title.count], in: CGRect(x: left, y: base, width: width * arrival(.word), height: height),
            color: color, band: 0, bounce: 0.72, pulse, context)

        // Small lines take the larger space the word leaves, never run across it.
        guard let albumLine, albumUnit > 1 else { return }
        let above = side - 24 - (base + height), below = base - margin
        let rows = min(2 + cut(.album) % 4, max(1, Int(max(above, below) / 18)))
        let start = above > below ? base + height + 10 : max(16, base - 6 - CGFloat(rows) * 18)
        context.saveGState()
        context.clip(to: CGRect(x: left, y: 12, width: width * arrival(.album), height: side - 24))
        context.setFillColor(cgColor(color))
        for row in 0..<rows {
            var shift = (scroll * (row % 2 == 0 ? 1 : -1) * (1 + 0.3 * CGFloat(row))).truncatingRemainder(dividingBy: albumUnit)
            if shift > 0 { shift -= albumUnit }
            context.textPosition = CGPoint(x: left + shift, y: start + CGFloat(row) * 18)
            CTLineDraw(albumLine, context)
        }
        context.restoreGState()
    }
}

@MainActor private func composition(_ style: VisualStyle, _ track: VisualTrack) -> (any TypeComposition)? {
    // The same track always gets the same layout.
    let seed = (track.title + track.artist).unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 100_003 }
    switch style {
    case .press: return PressComposition(track, seed: seed)
    case .fall: return FallComposition(track, seed: seed)
    case .collage: return CollageComposition(track, seed: seed)
    case .flow, .sand, .drops: return nil
    }
}

/// Fades the whole visual with the sound: silence must leave the stage empty.
struct VisualPresence {
    private(set) var value: Float = 0
    mutating func update(energy: Float, dt: Float) {
        let sounding = energy > 0.02
        value += ((sounding ? 1 : 0) - value) * (1 - exp(-dt * (sounding ? 14 : 3)))
        if !sounding && value < 0.004 { value = 0 }
    }
}

final class TypeStageView: NSView {
    private weak var controller: AudioVisualController?
    private var style = VisualStyle.press, track: VisualTrack?, ink: VisualInk?
    private var current: (any TypeComposition)?
    private var link: CADisplayLink?
    private var running = false
    private var previous: TimeInterval = 0
    private var presence = VisualPresence()
    private var pulse = VisualPulse()
    private var hits: UInt32?
    private var empty = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // Flat sRGB colours: the display's deep format would only double the drawing work.
        layer?.contentsFormat = .RGBA8Uint
    }
    required init?(coder: NSCoder) { nil }
    override var isOpaque: Bool { false }

    func configure(controller: AudioVisualController, style: VisualStyle, track: VisualTrack, ink: VisualInk,
                   lyrics: LyricsTimeline? = nil, running: Bool) {
        self.controller = controller
        if style != self.style || track != self.track || current == nil {
            current = composition(style, track)
            self.style = style
            self.track = track
        }
        // Words join the running layout, so a late answer never restarts it.
        (current as? PressComposition)?.lyrics = lyrics
        if ink != self.ink { self.ink = ink; needsDisplay = true }
        if running != self.running { self.running = running; previous = 0; reconcile() }
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); reconcile() }

    private func reconcile() {
        guard running, window != nil else { link?.invalidate(); link = nil; return }
        guard link == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() { running = false; reconcile() }

    @objc private func tick() {
        guard let controller else { return }
        let time = ProcessInfo.processInfo.systemUptime
        let dt = Float(previous == 0 ? 1.0 / 30 : min(1.0 / 20, max(0.001, time - previous)))
        previous = time
        pulse.position = controller.clock.position(at: time)
        advance(controller.frame.fresh(at: time), strength: controller.strength, dt: dt)
    }

    fileprivate func advance(_ frame: VisualAudioFrame, strength: Float, dt: Float) {
        presence.update(energy: frame.energy, dt: dt)
        // 65% is the default setting and keeps the measured levels as they are.
        let reaction = 0.4 + strength * 0.92
        pulse.levels = frame.levels.map { min(1, $0 * reaction) }
        pulse.onset = frame.onset * reaction
        pulse.hit = pulse.hit || (hits != nil && frame.hits != hits && frame.onset > 0)
        hits = frame.hits
        pulse.weight = frame.weight
        pulse.time += dt
        pulse.dt = min(1.0 / 20, pulse.dt + dt)
        if presence.value > 0 || !empty { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        render(in: context, size: bounds.size)
    }

    fileprivate func render(in context: CGContext, size: CGSize) {
        empty = presence.value == 0
        // A resize or colour change may redraw without a tick: time then stands still.
        defer { pulse.dt = 0; pulse.hit = false }
        guard !empty, let current, let ink else { return }
        context.saveGState()
        context.scaleBy(x: size.width / side, y: size.height / side)
        // The extra layer is only for fading as one picture; most of the time nothing fades.
        let fades = presence.value < 0.995
        if fades {
            context.setAlpha(CGFloat(presence.value))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        current.draw(in: context, pulse: pulse, ink: ink)
        if fades { context.endTransparencyLayer() }
        context.restoreGState()
    }
}

struct TypeCanvas: NSViewRepresentable {
    @ObservedObject var controller: AudioVisualController
    let active: Bool
    let style: VisualStyle
    let track: VisualTrack
    let ink: VisualInk
    var lyrics: LyricsTimeline? = nil

    func makeNSView(context: Context) -> TypeStageView { TypeStageView(frame: .zero) }
    func updateNSView(_ view: TypeStageView, context: Context) {
        view.configure(controller: controller, style: style, track: track, ink: ink,
                       lyrics: lyrics, running: active && controller.enabled)
    }
    static func dismantleNSView(_ view: TypeStageView, coordinator: ()) { view.stop() }
}

/// Real drawing code, offscreen: silence is empty, sound leaves ink, and different sound gives a different picture.
@MainActor func checkTypeVisual(savingTo folder: URL? = nil) {
    let tracks = [VisualTrack(title: "IMpossible", artist: "Figurine", album: "The Heartfelt")!,
                  VisualTrack(title: "Я", artist: nil, album: nil)!,
                  VisualTrack(title: "夜に駆ける", artist: "YOASOBI", album: "THE BOOK")!,
                  VisualTrack(title: "A Very Long Title That Goes On And On Without Mercy", artist: "Longest Ensemble Name Ever", album: "")!]
    let cover = ArtworkPalette(primary: .zero, secondary: .zero, cover: (SIMD3(0.98, 0.91, 0.04), SIMD3(0.93, 0.3, 0.4)))
    let ink = VisualInk(appearance: SurfaceAppearance(backgroundRGB: SIMD3(repeating: 1)), palette: cover)
    func frame(_ index: Int, bass: Bool, energy: Float) -> VisualAudioFrame {
        var frame = VisualAudioFrame()
        frame.energy = energy
        for band in frame.levels.indices where energy > 0 && (bass ? band < 8 : band > 18) { frame.levels[band] = 0.9 }
        frame.weight = bass ? 1 : 0
        frame.hits = UInt32(index / 15)
        frame.onset = energy > 0 && index % 15 == 0 ? 0.9 : 0
        return frame
    }
    let pixels = 280
    let controller = AudioVisualController()
    var slowest = 0.0
    for style in [VisualStyle.press, .fall, .collage] {
        for (number, track) in tracks.enumerated() {
            func run(bass: Bool, sounding: Int, silent: Int) -> (bytes: [UInt8], image: CGImage) {
                let view = TypeStageView(frame: NSRect(x: 0, y: 0, width: 140, height: 140))
                view.configure(controller: controller, style: style, track: track, ink: ink, running: false)
                let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                for index in 0..<(sounding + silent) {
                    view.advance(frame(index, bass: bass, energy: index < sounding ? 0.8 : 0), strength: 0.65, dt: 1.0 / 30)
                    context.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
                    let began = ProcessInfo.processInfo.systemUptime
                    view.render(in: context, size: CGSize(width: pixels, height: pixels))
                    if index > 30 { slowest = max(slowest, ProcessInfo.processInfo.systemUptime - began) }
                }
                let data = context.data!.assumingMemoryBound(to: UInt8.self)
                return (Array(UnsafeBufferPointer(start: data, count: pixels * pixels * 4)), context.makeImage()!)
            }
            func inked(_ bytes: [UInt8]) -> Int { stride(from: 3, to: bytes.count, by: 4).filter { bytes[$0] > 128 }.count }
            precondition(run(bass: true, sounding: 0, silent: 5).bytes.allSatisfy { $0 == 0 }, "Silence must stay empty: \(style)")
            let heavy = run(bass: true, sounding: 100, silent: 0), airy = run(bass: false, sounding: 100, silent: 0)
            precondition(inked(heavy.bytes) > 800 && inked(airy.bytes) > 800, "No letters for \(style) \(track.title)")
            let changed = stride(from: 3, to: heavy.bytes.count, by: 4).filter { abs(Int(heavy.bytes[$0]) - Int(airy.bytes[$0])) > 100 }.count
            precondition(changed > 700, "Heavy and airy sound look the same in \(style): \(changed)")
            precondition(run(bass: true, sounding: 40, silent: 90).bytes.allSatisfy { $0 == 0 }, "A pause must clear \(style)")
            if let folder {
                for (name, image) in [("heavy", heavy.image), ("airy", airy.image)] {
                    let url = folder.appendingPathComponent("\(style.rawValue)-\(number)-\(name).png")
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                }
            }
        }
    }
    checkSungWords(savingTo: folder)
    print(String(format: "Letter visual checks passed: silence empty, ink on 4 titles × 3 styles, heavy ≠ airy, pause clears; slowest frame %.1f ms", slowest * 1000))
}

/// Words follow the player's position; before, between and after them Press must be exactly Press.
@MainActor private func checkSungWords(savingTo folder: URL?) {
    let track = VisualTrack(title: "Paper Moon", artist: "Nobody", album: "Test")!
    let song = LyricsTimeline(lrc: "[00:01.00]Paper moon wonderfully\n[00:06.00]")!
    let ink = VisualInk(appearance: SurfaceAppearance(backgroundRGB: SIMD3(repeating: 1)),
        palette: ArtworkPalette(primary: .zero, secondary: .zero, cover: (SIMD3(0.98, 0.91, 0.04), SIMD3(0.93, 0.3, 0.4))))
    func run(_ composition: any TypeComposition, at position: TimeInterval?, name: String? = nil) -> [UInt8] {
        let context = CGContext(data: nil, width: 280, height: 280, bitsPerComponent: 8, bytesPerRow: 1120,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        var pulse = VisualPulse()
        pulse.levels = (0..<28).map { 0.4 + 0.3 * noise($0) }
        pulse.dt = 1.0 / 30
        pulse.position = position
        for _ in 0..<12 { context.clear(CGRect(x: 0, y: 0, width: 280, height: 280)); composition.draw(in: context, pulse: pulse, ink: ink) }
        if let folder, let name, let image = context.makeImage() {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent("lyrics-\(name).png"))
        }
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: 280 * 1120))
    }
    for title in ["My Paperweight", "Unbelievableness", "Небрежность"] {
        let cut = VisualTrack(title: title, artist: "Nobody", album: "Test Album")!
        for seed in 0..<60 {
            let rows = PressComposition(cut, seed: seed).rows
            precondition(rows.count > 3 && rows.contains(where: \.continues))
            for index in rows.indices where rows[index].continues {
                precondition(index > 0 && rows[index - 1].height == 1, "A small row split a title word: \(title) \(seed)")
            }
        }
    }
    let long = VisualTrack(title: "Paper Shoe$ On The Moon Again", artist: "Nobody", album: "Test Album")!
    for seed in 0..<60 {
        let press = PressComposition(long, seed: seed)
        guard let row = press.yielding else { preconditionFailure("A long title needs a row that makes room") }
        precondition(row > 0 && row < press.rows.count - 1 && press.rows[row].height == 0.28, "Only an inner album row may leave")
    }
    let crowded = PressComposition(long, seed: 3)
    crowded.lyrics = song
    for step in 0..<3 { _ = run(crowded, at: 2, name: step == 2 ? "crowded" : nil) }
    func sung(_ positions: [TimeInterval?], name: String? = nil) -> [UInt8] {
        let composition = PressComposition(track, seed: 3)
        composition.lyrics = song
        var last: [UInt8] = []
        for (index, position) in positions.enumerated() {
            last = run(composition, at: position, name: index == positions.count - 1 ? name : nil)
        }
        return last
    }
    let press = run(PressComposition(track, seed: 3), at: nil)
    for position in [nil, 0.2, 20] as [TimeInterval?] {
        precondition(sung([position]) == press, "Without a sung word Press must stay exactly Press")
    }
    let pictures = song.words.enumerated().map { index, word in sung([(word.start + word.end) / 2], name: "\(index)") }
    precondition(pictures.count == 3 && !pictures.contains(press) && pictures[0] != pictures[1], "Each word needs its own picture")
    // After the voice the square belongs to the cover again: the same frames without words agree.
    let quiet = PressComposition(track, seed: 3)
    var expected: [UInt8] = []
    for _ in 0..<8 { expected = run(quiet, at: nil) }
    precondition(sung([1.1] + [TimeInterval?](repeating: 20, count: 7)) == expected, "A pause must give the square back")
}
