import Foundation

/// Decides which hand plays which note, from what a hand can reach and where it was before.
enum Hands {
    /// For every note whether the left hand plays it. Notes struck within a moment count as one chord.
    static func left(_ notes: [PianoNote]) -> [Bool] {
        var strikes: [[Int]] = []
        for i in notes.indices.sorted(by: { notes[$0].start < notes[$1].start }) {
            if let first = strikes.last?.first, notes[i].start - notes[first].start < 0.045 { strikes[strikes.count - 1].append(i) } else { strikes.append([i]) }
        }
        strikes = strikes.map { $0.sorted { notes[$0].pitch < notes[$1].pitch } }
        // How far a hand gets depends on the time it has, so an even beat of 90 a minute will do.
        let cuts = split(strikes.map { (notes[$0[0]].start * 1.5, $0.map { notes[$0].pitch }) })
        var result = [Bool](repeating: false, count: notes.count)
        for (strike, cut) in zip(strikes, cuts) { for i in strike.prefix(cut) { result[i] = true } }
        return result
    }

    /// `strikes` are the pitches struck together, in order of time, each with its time in beats.
    /// Returns for every strike how many of its notes, counted from the lowest, belong to the left hand.
    static func split(_ strikes: [(beat: Double, pitches: [Int])]) -> [Int] {
        struct Place { var low: Int, high: Int, beat: Double }
        struct Path { var cost: Double, left: Place, right: Place, last: Int }
        guard let first = strikes.first else { return [] }
        let border = border(strikes.flatMap(\.pitches))
        var paths = [Path(cost: 0, left: Place(low: border - 14, high: border - 10, beat: first.beat - 4),
                          right: Place(low: border + 8, high: border + 12, beat: first.beat - 4), last: -1)]
        var trail: [(cut: Int, before: Int)] = []

        /// What it costs a hand to play these notes, coming from where it was.
        func reach(_ notes: ArraySlice<Int>, _ hand: Place, _ beat: Double) -> Double {
            guard let low = notes.first, let high = notes.last else { return 0 }
            let span = Double(high - low), rest = beat - hand.beat
            let way = abs(Double(low + high) - Double(hand.low + hand.high)) / 2
            // A hand that had time to move may jump; more than a tenth or five fingers is out of reach.
            return max(0, span - 12) * 3 + max(0, span - 16) * 6 + Double(max(0, notes.count - 5)) * 12 + way * 0.5 / (1 + max(0, rest) * 0.5)
        }

        for strike in strikes {
            let notes = strike.pitches.sorted()
            var next: [Path] = []
            for path in paths {
                for cut in 0...notes.count {
                    let left = notes[..<cut], right = notes[cut...]
                    var cost = path.cost + reach(left, path.left, strike.beat) + reach(right, path.right, strike.beat)
                    for pitch in left { cost += Double(max(0, pitch - border)) * 0.16 + Double(max(0, pitch - 67)) * 0.8 }
                    for pitch in right { cost += Double(max(0, border - pitch)) * 0.16 + Double(max(0, 52 - pitch)) * 0.8 }
                    // The hands do not cross what the other one has just played.
                    if let top = left.last, right.isEmpty, strike.beat - path.right.beat < 1.5 { cost += Double(max(0, top - path.right.low)) * 0.6 }
                    if let bottom = right.first, left.isEmpty, strike.beat - path.left.beat < 1.5 { cost += Double(max(0, path.left.high - bottom)) * 0.6 }
                    // Within a chord the hands part at a wide gap rather than a narrow one.
                    if let a = left.last, let b = right.first { cost += 2.5 / Double(max(b - a, 1)) }
                    var new = path
                    new.cost = cost
                    if let a = left.first, let b = left.last { new.left = Place(low: a, high: b, beat: strike.beat) }
                    if let a = right.first, let b = right.last { new.right = Place(low: a, high: b, beat: strike.beat) }
                    trail.append((cut, path.last))
                    new.last = trail.count - 1
                    next.append(new)
                }
            }
            paths = Array(next.sorted { $0.cost < $1.cost }.prefix(24))
        }

        var cuts: [Int] = [], at = paths[0].last
        while at >= 0 { cuts.append(trail[at].cut); at = trail[at].before }
        return cuts.reversed()
    }

    /// The middle of the widest gap between the low and the high notes, or middle C if there is none.
    static func border(_ pitches: [Int]) -> Int {
        let used = Set(pitches).filter { (42...75).contains($0) }.sorted()
        guard let gap = zip(used, used.dropFirst()).max(by: { $0.1 - $0.0 < $1.1 - $1.0 }), gap.1 - gap.0 >= 6 else { return 60 }
        return (gap.0 + gap.1 + 1) / 2
    }
}
