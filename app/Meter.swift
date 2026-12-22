import Foundation

/// Where the beats and bars of a piece are. An estimate: it follows the notes with a fairly
/// steady pulse, so free playing can throw it off. Tempo, time and the first beat can be set by hand.
struct Meter: Equatable {
    /// The time of every beat. The first one starts bar 1, the last one ends the last bar.
    var beats: [Double]
    /// Beats in a bar.
    var per: Int
    /// Beats per minute, typical for the piece.
    var tempo: Double

    var bars: Int { max((beats.count - 1) / per, 0) }

    func start(bar: Int) -> Double { beats[min(max(bar, 0) * per, beats.count - 1)] }

    /// A time counted in beats from the start of bar 1.
    func position(_ time: Double) -> Double {
        let n = beats.count
        guard n > 1 else { return 0 }
        if time <= beats[0] { return (time - beats[0]) / (beats[1] - beats[0]) }
        if time >= beats[n - 1] { return Double(n - 1) + (time - beats[n - 1]) / (beats[n - 1] - beats[n - 2]) }
        var low = 0, high = n - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if beats[middle] <= time { low = middle } else { high = middle }
        }
        return Double(low) + (time - beats[low]) / (beats[high] - beats[low])
    }

    func bar(at time: Double) -> Int { min(max(Int(position(time).rounded(.down)) / per, 0), max(bars - 1, 0)) }

    /// One bar with its chords. A chord lasts until the next one.
    struct Measure: Equatable {
        struct Part: Equatable {
            var chord: Chord?
            var beat: Int
            var beats: Int
            var start: Double
        }
        var start: Double
        var end: Double
        var parts: [Part]
    }

    func measures(_ chords: [ChordSpan]) -> [Measure] {
        var last: Chord?
        return (0..<bars).map { bar in
            var parts: [Measure.Part] = []
            for b in 0..<per {
                let from = beats[bar * per + b], to = beats[bar * per + b + 1]
                var best: (chord: Chord?, time: Double) = (nil, (to - from) * 0.4)
                for span in chords where span.end > from && span.start < to {
                    let overlap = min(span.end, to) - max(span.start, from)
                    if overlap > best.time { best = (span.chord, overlap) }
                }
                let chord = best.chord ?? last
                last = chord
                if !parts.isEmpty, parts[parts.count - 1].chord == chord { parts[parts.count - 1].beats += 1 }
                else { parts.append(.init(chord: chord, beat: b, beats: 1, start: from)) }
            }
            return Measure(start: beats[bar * per], end: beats[(bar + 1) * per], parts: parts)
        }
    }
}

extension Meter {
    /// Estimates the beats from the notes. `tempo` and `per` replace the estimate when given,
    /// `shift` moves the start of the bars by that many beats.
    init(notes: [PianoNote], chords: [ChordSpan], tempo given: Double? = nil, per givenPer: Int? = nil, shift: Int = 0) {
        let starts = notes.map(\.start)
        guard let first = starts.min(), let lastOnset = starts.max() else {
            self.init(beats: [0, 0.5, 1, 1.5, 2], per: givenPer ?? 4, tempo: given ?? 120)
            return
        }
        let rate = 100.0, n = min(Int((lastOnset - first) * rate) + 2, 720_000)

        // How much is struck in every hundredth of a second. A full chord counts little more than one note.
        var struck = [Double](repeating: 0, count: n)
        for note in notes {
            let f = Int(((note.start - first) * rate).rounded())
            if f < n { struck[f] += 0.3 + Double(note.velocity) / 127 }
        }
        let kernel = [0.3, 0.7, 1, 0.7, 0.3]
        var env = [Double](repeating: 0, count: n)
        for f in 0..<n where struck[f] > 0 {
            for (k, weight) in kernel.enumerated() where (0..<n).contains(f + k - 2) { env[f + k - 2] += min(struck[f], 2.5) * weight }
        }
        let mean = env.reduce(0, +) / Double(n)
        let deviation = (env.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(n)).squareRoot()
        if deviation > 0 { env = env.map { $0 / deviation } }

        // The tempo: the distance at which the notes repeat best, with a liking for moderate tempos.
        var period = 60 / (given ?? 120) * rate
        if given == nil, n > 300 {
            func repeats(_ lag: Int) -> Double {
                guard lag < n - 50 else { return 0 }
                var sum = 0.0
                for i in 0..<(n - lag) where env[i] > 0 { sum += env[i] * env[i + lag] }
                return sum / Double(n - lag)
            }
            var best = -Double.infinity
            for lag in Int(rate * 60 / 180)...Int(rate * 60 / 45) {
                let octaves = log2(60 * rate / Double(lag) / 90) / 0.8
                let score = (repeats(lag) + 0.5 * repeats(2 * lag) + 0.25 * repeats(4 * lag)) * exp(-0.5 * octaves * octaves)
                if score > best { best = score; period = Double(lag) }
            }
        }
        period = min(max(period, rate * 60 / 300), rate * 60 / 20)

        // The beats: the chain of moments that has the most notes on it and keeps the tempo best.
        let tight = 100.0, near = max(Int(period / 2), 1), far = max(Int(period * 2), near + 1)
        var total = env, back = [Int](repeating: -1, count: n)
        for t in 0..<n where t >= near {
            var best = -Double.infinity, from = -1
            for prev in max(t - far, 0)...(t - near) {
                let stretch = log(Double(t - prev) / period)
                let score = total[prev] - tight * stretch * stretch
                if score > best { best = score; from = prev }
            }
            if best > 0 { total[t] += best; back[t] = from }
        }
        var at = (max(n - Int(period), 0)..<n).max { total[$0] < total[$1] } ?? n - 1
        var found: [Double] = []
        while at >= 0 { found.append(first + Double(at) / rate); at = back[at] }
        found.reverse()
        let seconds = period / rate
        if found.count < 2 { found = [first, first + seconds] }
        let gaps = zip(found.dropFirst(), found).map { $0 - $1 }.sorted()
        let typical = gaps[gaps.count / 2]

        // Reach back to the first note and on to the end of the last one, at most one bar after it was struck.
        while found[0] - first > 0.25 * typical { found.insert(found[0] - (found[1] - found[0]), at: 0) }
        let per = givenPer ?? Self.beatsInBar(found, notes, chords)
        let ringing = notes.filter { $0.start >= lastOnset - 0.05 }.map(\.end).max() ?? lastOnset
        let end = max(lastOnset + typical * 0.5, min(ringing, lastOnset + typical * Double(per)) - typical * 0.75)
        while found.count > 2, found[found.count - 2] >= end { found.removeLast() }
        while found[found.count - 1] < end { found.append(found[found.count - 1] + typical) }

        // Bar 1 starts on a beat of its own, even if the music begins with an upbeat.
        let phase = ((Self.downbeat(found, notes, chords, per).phase + shift) % per + per) % per
        for _ in 0..<(per - phase) % per { found.insert(found[0] - (found[1] - found[0]), at: 0) }
        while (found.count - 1) % per != 0 || found.count <= per { found.append(found[found.count - 1] + typical) }
        self.init(beats: found, per: per, tempo: given ?? 60 / typical)
    }

    /// Which beat starts the bars: the one chords change on and bass notes fall on most.
    static func downbeat(_ beats: [Double], _ notes: [PianoNote], _ chords: [ChordSpan], _ per: Int) -> (phase: Int, share: Double) {
        func nearest(_ time: Double) -> (index: Int, off: Double) {
            var low = 0, high = beats.count - 1
            while high - low > 1 {
                let middle = (low + high) / 2
                if beats[middle] <= time { low = middle } else { high = middle }
            }
            let index = abs(beats[low] - time) <= abs(beats[high] - time) ? low : high
            let gap = beats[min(index + 1, beats.count - 1)] - beats[max(min(index, beats.count - 2), 0)]
            return (index, abs(beats[index] - time) / max(gap, 0.01))
        }
        var score = [Double](repeating: 0, count: per)
        for (i, span) in chords.enumerated() {
            let beat = nearest(span.start)
            if beat.off < 0.3 { score[beat.index % per] += min(span.end - span.start, 4) + (i == 0 ? 2 : 0) }
        }
        for note in notes where note.pitch < 52 {
            let beat = nearest(note.start)
            if beat.off < 0.2 { score[beat.index % per] += 0.4 * Double(note.velocity) / 127 }
        }
        let sum = score.reduce(0, +), phase = score.indices.max { score[$0] < score[$1] } ?? 0
        return (phase, sum > 0 ? score[phase] / sum : 0)
    }

    /// Three or four beats in a bar. Four unless three fits well, and clearly better.
    private static func beatsInBar(_ beats: [Double], _ notes: [PianoNote], _ chords: [ChordSpan]) -> Int {
        func fit(_ per: Int) -> Double {
            let chance = 1 / Double(per)
            return (downbeat(beats, notes, chords, per).share - chance) / (1 - chance)
        }
        let three = fit(3)
        return three > 0.35 && three > fit(4) + 0.12 ? 3 : 4
    }
}
