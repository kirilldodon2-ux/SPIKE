import Foundation

/// Words of one song with their moments. Built from the common LRC text format, kept in memory only.
struct LyricsTimeline: Equatable, Sendable {
    struct Word: Equatable, Sendable { let text: String; let start: TimeInterval; let end: TimeInterval }
    let words: [Word]

    /// Index of the word sung at this moment; nil in an intro, a solo or after the end.
    func index(at time: TimeInterval) -> Int? {
        var low = 0, high = words.count
        while low < high {
            let middle = (low + high) / 2
            if words[middle].start <= time { low = middle + 1 } else { high = middle }
        }
        guard low > 0, time < words[low - 1].end else { return nil }
        return low - 1
    }

    /// Lines carry one timestamp; words inside a line are spread by their length, which is an
    /// estimate. Word timestamps (`<mm:ss.xx>`) are used as they are when a source has them.
    init?(lrc text: String) {
        guard text.utf8.count <= 200_000 else { return nil }
        var lines: [(time: TimeInterval, text: String)] = []
        var offset = 0.0
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = raw.drop { $0 == " " || $0 == "\u{FEFF}" }
            var times: [TimeInterval] = []
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let time = Self.seconds(tag) { times.append(time) }
                else if tag.lowercased().hasPrefix("offset:"), let value = Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)),
                        abs(value) < 60_000 { offset = value / 1000 }
                rest = rest[rest.index(after: close)...]
            }
            lines += times.map { ($0, String(rest)) }
        }
        lines.sort { $0.time < $1.time }
        var words: [Word] = []
        for (index, line) in lines.enumerated() {
            let next = index + 1 < lines.count ? lines[index + 1].time : line.time + 6
            words += Self.words(in: line.text, from: line.time, to: next)
        }
        // A positive LRC offset means that the words come earlier.
        self.words = words.map { Word(text: $0.text, start: $0.start - offset, end: $0.end - offset) }
        guard !words.isEmpty else { return nil }
    }

    private static func words(in line: String, from start: TimeInterval, to next: TimeInterval) -> [Word] {
        guard next > start else { return [] }
        // Exact word times: "<00:12.00> one <00:12.40> two <00:13.00>"
        let parts = line.split(separator: "<", omittingEmptySubsequences: false)
        let timed: [(TimeInterval, [String])] = parts.dropFirst().compactMap { part in
            guard let close = part.firstIndex(of: ">"), let time = seconds(part[..<close]) else { return nil }
            return (time, split(String(part[part.index(after: close)...])))
        }
        if !timed.isEmpty {
            return timed.enumerated().flatMap { index, piece in
                spread(piece.1, from: piece.0, to: max(piece.0, index + 1 < timed.count ? timed[index + 1].0 : next))
            }
        }
        return spread(split(line), from: start, to: next)
    }

    /// A line is rarely sung until the very next one starts: a slow reading pace caps its length.
    private static func spread(_ texts: [String], from start: TimeInterval, to next: TimeInterval) -> [Word] {
        let costs = texts.map { 0.30 + 0.075 * Double($0.count) }
        let total = costs.reduce(0, +)
        guard total > 0, next > start else { return [] }
        let pace = min(1.35, (next - start) / total)
        var time = start
        return zip(texts, costs).enumerated().map { index, item in
            let end = time + item.1 * pace
            defer { time = end }
            // The last word stays a little, so a line does not vanish on its final syllable.
            return Word(text: item.0, start: time, end: index == texts.count - 1 ? min(next, end + 0.6) : end)
        }
    }

    /// Uses the system's word breaking, which also separates Japanese and Chinese words.
    private static func split(_ line: String) -> [String] {
        guard VisualTrack.canSplit(line) else { return [] }
        var result: [String] = []
        line.enumerateSubstrings(in: line.startIndex..., options: .byWords) { word, _, _, _ in
            let clean = VisualTrack.letters(word ?? "").replacingOccurrences(of: " ", with: "")
            if !clean.isEmpty { result.append(clean) }
        }
        return result
    }

    private static func seconds(_ tag: Substring) -> TimeInterval? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[0].allSatisfy(\.isNumber), let minutes = Double(parts[0]),
              parts[1].first?.isNumber == true, let seconds = Double(parts[1].replacingOccurrences(of: ",", with: ".")),
              minutes < 600, (0..<60).contains(seconds) else { return nil }
        return minutes * 60 + seconds
    }
}

/// The song's own clock for sung words. Spotify's tempo-matched mixing can leave its reported
/// position running several percent faster than the music really plays (measured on a recording:
/// exact right after a seek, then +0.9 s with every 10 s reading). Music itself plays in real time,
/// so the clock starts from a reading, runs on its own and only believes a real jump.
struct SongClock {
    struct Reading: Equatable { let track: VisualTrack?; let progress: TrackProgress? }
    private var last: Reading?
    private var held: TrackProgress?
    /// While one song still blends into the next, the music really is bent to the other tempo.
    private static let blend: TimeInterval = 30

    func position(at now: TimeInterval) -> TimeInterval? { held?.elapsed(at: now) }

    mutating func note(_ next: Reading) {
        defer { last = next }
        guard let new = next.progress, let old = last?.progress, let held, last?.track == next.track,
              abs(new.duration - old.duration) < 1, new.position > Self.blend else { self.held = next.progress; return }
        let gap = new.sampledAt - old.sampledAt, moved = new.position - old.elapsed(at: new.sampledAt)
        let now = held.elapsed(at: new.sampledAt)
        let position: TimeInterval
        if old.rate > 0, new.rate > 0 {
            // Players are read about every 10 s. A stall holds the music back, so less is forgiven there.
            guard (0...15).contains(gap), moved <= 0.1 + 0.12 * gap, moved >= -0.1 - 0.06 * gap else {
                self.held = new
                return
            }
            position = now
        } else {
            // Pause and resume are seen up to a second late: that much is a real difference.
            guard abs(moved) <= 2 else { self.held = new; return }
            position = now + moved
        }
        self.held = TrackProgress.sample(duration: new.duration, position: min(new.duration, max(0, position)),
                                         at: new.sampledAt, rate: new.rate) ?? new
    }
}

/// Invented words only: no real song text belongs in the source.
func checkLyricsTimeline() {
    let song = LyricsTimeline(lrc: """
    [ar:Nobody]
    [offset:0]
    [00:10.00]Paper moon, don't fall
    [00:14.00]
    [00:30.50]Again [soft]
    [01:00.00][01:20.00]Echo
    """)!
    precondition(song.words.prefix(4).map(\.text) == ["PAPER", "MOON", "DONT", "FALL"])
    precondition(song.index(at: 5) == nil && song.index(at: 10) == 0, "Nothing before the first line")
    precondition(song.index(at: 20) == nil, "A long pause must be empty")
    precondition(song.index(at: 60.1) != nil && song.index(at: 80.1) != nil, "A repeated line keeps both moments")
    precondition(song.words.allSatisfy { $0.end > $0.start })
    precondition(zip(song.words, song.words.dropFirst()).allSatisfy { $0.end <= $1.start + 0.001 }, "Words must not overlap")
    let exact = LyricsTimeline(lrc: "[00:01.00]<00:01.00>One <00:02.50>two<00:03.00>")!
    precondition(exact.words[1].text == "TWO" && exact.words[1].start == 2.5)
    precondition(abs(LyricsTimeline(lrc: "[offset:500]\n[00:10.00]One")!.words[0].start - 9.5) < 0.001)
    precondition(LyricsTimeline(lrc: "Plain words without time") == nil && LyricsTimeline(lrc: "[00:01.00]♪") == nil)
    precondition(LyricsTimeline(lrc: "[00:01.00]夜の空を見る")!.words.count > 1, "Japanese must split into words")
    precondition(LyricsTimeline(lrc: "[00:01.00]שלום עולם") == nil, "Joined or reordered scripts stay with Press")
    checkSongClock()
    print("Lyrics timeline checks passed: LRC lines, word times, repeats, offset, pauses, untimed text, scripts, song clock against a drifting player")
}

private func checkSongClock() {
    let song = VisualTrack(title: "Paper Moon", artist: "Nobody", album: nil)
    func reading(_ position: TimeInterval, at time: TimeInterval, rate: Double = 1, track: VisualTrack? = nil) -> SongClock.Reading {
        .init(track: track ?? song, progress: TrackProgress(duration: 200, position: position, sampledAt: time, rate: rate))
    }
    // The measured case: a seek, then a player that gains 8.5% while the music does not.
    var clock = SongClock()
    clock.note(reading(100, at: 0))
    clock.note(reading(40, at: 3))
    for time in stride(from: 13.4, through: 105, by: 10.4) { clock.note(reading(40 + (time - 3) * 1.085, at: time)) }
    precondition(abs(clock.position(at: 100)! - 137) < 0.01, "Words must not run ahead with a drifting player")
    // A small and a large jump by the listener, back and forth, are believed at once.
    clock.note(reading(60, at: 110))
    precondition(abs(clock.position(at: 111)! - 61) < 0.01)
    clock.note(reading(66, at: 113))
    precondition(abs(clock.position(at: 113)! - 66) < 0.01)
    // A stall: the player waits 2 s and so does the music.
    clock.note(reading(74, at: 123))
    precondition(abs(clock.position(at: 123)! - 74) < 0.01)
    // Pause seen half a second late, a long rest, resume seen half a second late.
    clock.note(reading(78.5, at: 128, rate: 0))
    precondition(abs(clock.position(at: 400)! - 78.5) < 0.01)
    clock.note(reading(79, at: 500))
    precondition(abs(clock.position(at: 501)! - 80) < 0.01)
    // The start of a song follows the player, and another song starts over.
    clock.note(reading(2, at: 600, track: VisualTrack(title: "Echo", artist: nil, album: nil)))
    precondition(abs(clock.position(at: 601)! - 3) < 0.01)
    clock.note(reading(12.9, at: 610, track: VisualTrack(title: "Echo", artist: nil, album: nil)))
    precondition(abs(clock.position(at: 610)! - 12.9) < 0.01, "A tempo blend at the start is real")
    clock.note(.init(track: song, progress: nil))
    precondition(clock.position(at: 611) == nil, "No position, no words")
}
