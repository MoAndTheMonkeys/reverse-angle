import Foundation

@main enum DriftChecks {
    static let threshold = 0.12
    static let minimumShare = 0.70
    static let gapCap = 120.0
    static let readingWindow = 5.0
    static let fixtureVariable = "REVERSE_DRIFT_FIXTURE"
    static let heldOut = [Target(x: 0.2, y: 0.4), Target(x: 0.8, y: 0.36), Target(x: 0.4, y: 0.84),
                          Target(x: 0.64, y: 0.18), Target(x: 0.35, y: 0.24), Target(x: 0.62, y: 0.86)]

    struct Target: Codable, Equatable {
        let x, y: Double
        var point: Point { Point(x: x, y: y) }
    }

    struct Screen: Codable, Equatable {
        let widthCm, heightCm, distanceCm: Double
        var aspect: Double { widthCm / heightCm }
    }
    struct Capture: Codable, Equatable {
        let features: [Double]
        let depth: Double
        let tracked: Bool
        let closed: Bool
        var reading: Reading { Reading(features: features, depth: depth, closed: closed, mouth: 0, brow: 0, tracked: tracked) }
    }
    struct Calibrated: Codable, Equatable {
        let index: Int
        let capture: Capture
    }
    struct Reference: Codable, Equatable {
        let probe: Int
        let t: Double
        let target: Target
        let capture: Capture
    }
    struct Scheduled: Codable, Equatable {
        let probe: Int
        let t: Double
        let target: Target
        let readings: Int
    }
    struct Session: Codable, Equatable {
        let condition: String
        let screen: Screen
        let claimedSeconds: Double
        let schedule: [Scheduled]
        let calibration: [Calibrated]
        let references: [Reference]
    }
    struct Fixture: Codable, Equatable {
        let kind: String
        let sessions: [Session]
    }
    enum Verdict: String, Codable { case validated, drifted, inconclusive, failedOpening }
    enum Shortfall: String, Codable { case scheduleSpan, availability, totalCoverage, endpoints, referenceGap }
    struct Probe: Codable, Equatable {
        let probe: Int
        let t: Double
        let scheduled, readings, valid: Int
        let share: Double
        let widths, degrees: Double?
        let inside: Double
    }
    struct Outcome: Codable, Equatable {
        let kind, condition: String
        let claimedSeconds: Double
        let opening: Double?
        let referenceFaceCoverage: Double
        let totalCoverage: Double
        let availability: Double
        let scheduleSpan: Double
        let longestReferenceGap: Double?
        let probes: [Probe]
        let medianWidths, worstWidths, worstDegrees: Double?
        let verdict: Verdict
        let shortfalls: [Shortfall]
        let openingOnlyAccepts: Bool
        let bracketAccepts: Bool
    }
    enum Rejection: Error, Equatable {
        case notMeasured(String), calibrationIndex(Int), notHeldOut(Int), beforeCalibration(Int), shape(String), empty
        case nonfinite(String), duplicateProbe(Int), unorderedSchedule(Int), beyondClaim(Int), unscheduled(Int)
        case targetMismatch(Int), outsideWindow(Int), overfull(Int), duplicateTime, features(String)
    }

    struct Seeded {
        var state: UInt64
        mutating func next() -> Double {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
        mutating func gauss(_ sd: Double) -> Double {
            sd * sqrt(-2 * log(max(next(), 1e-12))) * cos(2 * .pi * next())
        }
    }
    struct Condition {
        let name: String
        var eye: (Double) -> (dx: Double, yScale: Double) = { _ in (0, 1) }
        var head: (Double) -> Double = { _ in 0 }
        var depth: (Double) -> Double = { _ in 0.6 }
        var lost = 0.0
    }
    static let duration = 600.0
    static let conditions: [Condition] = [
        Condition(name: "stable"),
        Condition(name: "slow eye drift", eye: { t in (0.045 * t / DriftChecks.duration, 1) }),
        Condition(name: "vertical collapse", eye: { t in (0, 1 - 0.85 * t / DriftChecks.duration) }),
        Condition(name: "midsession excursion", eye: { t in (0.05 * sin(.pi * t / DriftChecks.duration), 1) }),
        Condition(name: "lean in", depth: { t in t > DriftChecks.duration / 2 ? 0.42 : 0.6 }),
        Condition(name: "head turn", head: { t in t > DriftChecks.duration / 2 ? 0.5 : 0 }),
        Condition(name: "tracking dropout", lost: 0.6),
    ]

    static func capture(_ p: Target, at t: Double, _ c: Condition, _ rng: inout Seeded) -> Capture {
        let eye = c.eye(t)
        let f = [p.x * 0.3 + eye.dx + rng.gauss(0.003), (0.5 + (p.y - 0.5) * eye.yScale) * 0.2 + rng.gauss(0.003),
                 c.head(t) + rng.gauss(0.005), rng.gauss(0.005), rng.gauss(0.002), rng.gauss(0.002)]
        return Capture(features: f, depth: c.depth(t) + rng.gauss(0.003), tracked: rng.next() >= c.lost, closed: false)
    }

    static func synthetic(_ c: Condition, seed: UInt64, probeCount: Int = 10) -> Session {
        var rng = Seeded(state: seed)
        let still = Condition(name: c.name, head: c.head, depth: c.depth)
        var calibration = [Calibrated]()
        for (i, p) in Calibration.path.enumerated() {
            for _ in 0..<6 { calibration.append(Calibrated(index: i, capture: capture(Target(x: p.x, y: p.y), at: 0, still, &rng))) }
        }
        var references = [Reference]()
        var schedule = [Scheduled]()
        for probe in 0..<probeCount {
            let t = Double(probe + 1) * 60
            let target = heldOut[probe % heldOut.count]
            schedule.append(Scheduled(probe: probe, t: t, target: target, readings: 8))
            for k in 0..<8 {
                references.append(Reference(probe: probe, t: t + Double(k) * 0.1, target: target, capture: capture(target, at: t, c, &rng)))
            }
        }
        return Session(condition: c.name, screen: Screen(widthCm: 60, heightCm: 33.75, distanceCm: 65), claimedSeconds: Double(probeCount) * 60,
                       schedule: schedule, calibration: calibration, references: references)
    }

    static func validate(_ f: Fixture, requireMeasured: Bool) throws {
        if requireMeasured && f.kind != "measured" { throw Rejection.notMeasured(f.kind) }
        if f.sessions.isEmpty { throw Rejection.empty }
        for s in f.sessions { try validate(s) }
    }

    static func validate(_ s: Session) throws {
        let sizes = [s.screen.widthCm, s.screen.heightCm, s.screen.distanceCm, s.claimedSeconds]
        guard sizes.allSatisfy(\.isFinite) else { throw Rejection.nonfinite(s.condition) }
        guard sizes.allSatisfy({ $0 > 0 }), !s.schedule.isEmpty, !s.references.isEmpty, !s.calibration.isEmpty else { throw Rejection.shape(s.condition) }
        let captures = s.calibration.map(\.capture) + s.references.map(\.capture)
        guard captures.allSatisfy({ $0.depth.isFinite && $0.features.allSatisfy(\.isFinite) }) else { throw Rejection.nonfinite(s.condition) }
        guard captures.allSatisfy({ $0.features.count == 6 }) else { throw Rejection.features(s.condition) }
        for c in s.calibration where !Calibration.path.indices.contains(c.index) { throw Rejection.calibrationIndex(c.index) }
        var previous = 0.0
        var seen = Set<Int>()
        for p in s.schedule {
            guard p.t.isFinite, p.target.x.isFinite, p.target.y.isFinite else { throw Rejection.nonfinite(s.condition) }
            guard seen.insert(p.probe).inserted else { throw Rejection.duplicateProbe(p.probe) }
            guard p.readings > 0, (0...1).contains(p.target.x), (0...1).contains(p.target.y) else { throw Rejection.shape(s.condition) }
            if p.t <= 0 { throw Rejection.beforeCalibration(p.probe) }
            if p.t <= previous { throw Rejection.unorderedSchedule(p.probe) }
            if p.t > s.claimedSeconds { throw Rejection.beyondClaim(p.probe) }
            if Calibration.path.contains(where: { hypot($0.x - p.target.x, $0.y - p.target.y) < 0.05 }) { throw Rejection.notHeldOut(p.probe) }
            previous = p.t
        }
        let plan = Dictionary(uniqueKeysWithValues: s.schedule.map { ($0.probe, $0) })
        for r in s.references {
            guard r.t.isFinite, r.target.x.isFinite, r.target.y.isFinite else { throw Rejection.nonfinite(s.condition) }
            guard let p = plan[r.probe] else { throw Rejection.unscheduled(r.probe) }
            if r.t <= 0 { throw Rejection.beforeCalibration(r.probe) }
            if r.target != p.target { throw Rejection.targetMismatch(r.probe) }
            if r.t < p.t || r.t > p.t + readingWindow { throw Rejection.outsideWindow(r.probe) }
        }
        for (id, rs) in Dictionary(grouping: s.references, by: \.probe) where rs.count > plan[id]!.readings { throw Rejection.overfull(id) }
        guard Set(s.references.map(\.t)).count == s.references.count else {throw Rejection.duplicateTime}
    }

    static func covered(_ times: [Double], within end: Double) -> Double {
        let spans = times.map { (max(0, $0 - gapCap / 2), min(end, $0 + gapCap / 2)) }.sorted { $0.0 < $1.0 }
        var total = 0.0
        var reach = 0.0
        for (a, b) in spans where b > reach {
            total += b - max(a, reach)
            reach = b
        }
        return min(1, total / end)
    }

    static func degrees(_ a: Point, _ b: Point, _ s: Screen) -> Double {
        let u = [(a.x - 0.5) * s.widthCm, (a.y - 0.5) * s.heightCm, s.distanceCm]
        let v = [(b.x - 0.5) * s.widthCm, (b.y - 0.5) * s.heightCm, s.distanceCm]
        let dot = zip(u, v).map(*).reduce(0, +)
        let n = sqrt(u.map { $0 * $0 }.reduce(0, +)) * sqrt(v.map { $0 * $0 }.reduce(0, +))
        return acos(min(1, dot / n)) * 180 / .pi
    }

    static func evaluate(_ s: Session, kind: String) -> Outcome {
        var cal = Calibration()
        for c in s.calibration { cal.collect(c.capture.reading, c.index) }
        cal.fit()
        let opening = cal.check(aspect: s.screen.aspect)
        let present = s.references.filter { $0.capture.tracked && !$0.capture.closed }.count
        let face = Double(present) / Double(max(s.references.count, 1))
        let probes = s.schedule.map { p in
            let rs = s.references.filter { $0.probe == p.probe }
            let pairs = rs.compactMap { r in cal.estimate(r.capture.reading).map { (p.target.point, $0) } }
            let share = Double(pairs.count) / Double(p.readings)
            let enough = pairs.count >= 4 && share >= minimumShare
            return Probe(probe: p.probe, t: p.t, scheduled: p.readings, readings: rs.count, valid: pairs.count, share: share,
                         widths: enough ? middle(pairs.map { hypot($1.x - $0.x, ($1.y - $0.y) / s.screen.aspect) }) : nil,
                         degrees: enough ? middle(pairs.map { degrees($0, $1, s.screen) }) : nil,
                         inside: pairs.isEmpty ? 0 : Double(pairs.filter { $1.inside }.count) / Double(pairs.count))
        }
        let measured = probes.compactMap(\.widths)
        let total = Double(probes.map(\.valid).reduce(0, +)) / Double(max(probes.map(\.scheduled).reduce(0, +), 1))
        let span = covered(probes.map(\.t), within: s.claimedSeconds)
        let usableTimes = probes.compactMap { $0.widths == nil ? nil : $0.t }
        let availability = covered(usableTimes, within: s.claimedSeconds)
        let longestGap = zip(usableTimes, usableTimes.dropFirst()).map { $1 - $0 }.max()
        let first = probes.first, last = probes.last
        let distinctEnds = probes.count >= 2 && first?.widths != nil && last?.widths != nil
            && first!.t <= gapCap / 2 + 1e-9 && last!.t >= s.claimedSeconds - gapCap / 2 - 1e-9
        var shortfalls = [Shortfall]()
        if span < 1 { shortfalls.append(.scheduleSpan) }
        if !distinctEnds { shortfalls.append(.endpoints) }
        if availability < minimumShare { shortfalls.append(.availability) }
        if total < minimumShare { shortfalls.append(.totalCoverage) }
        if let longestGap, longestGap > gapCap { shortfalls.append(.referenceGap) }
        let verdict: Verdict
        if opening.map({ $0 > threshold }) ?? true { verdict = .failedOpening }
        else if measured.contains(where: { $0 > threshold }) { verdict = .drifted }
        else if !shortfalls.isEmpty { verdict = .inconclusive }
        else { verdict = .validated }
        let openingOnly = opening.map { $0 <= threshold } ?? false
        let ends = distinctEnds ? [first!.widths, last!.widths].compactMap { $0 } : []
        return Outcome(kind: kind, condition: s.condition, claimedSeconds: s.claimedSeconds, opening: opening,
                       referenceFaceCoverage: face, totalCoverage: total, availability: availability, scheduleSpan: span,
                       longestReferenceGap: longestGap, probes: probes,
                       medianWidths: measured.isEmpty ? nil : middle(measured), worstWidths: measured.max(),
                       worstDegrees: probes.compactMap(\.degrees).max(), verdict: verdict, shortfalls: shortfalls,
                       openingOnlyAccepts: openingOnly && face >= Report.minimumCoverage,
                       bracketAccepts: openingOnly && ends.count == 2 && ends.allSatisfy { $0 <= threshold })
    }

    static func line(_ o: Outcome) -> String {
        func f(_ v: Double?) -> String { v.map { String(format: "%.3f", $0) } ?? "-" }
        return "\(o.kind.uppercased()) \(o.condition): verdict=\(o.verdict.rawValue) opening=\(f(o.opening)) claimed=\(Int(o.claimedSeconds))s referenceFace=\(f(o.referenceFaceCoverage)) readings=\(f(o.totalCoverage)) availability=\(f(o.availability)) longestReferenceGapSeconds=\(f(o.longestReferenceGap)) shortfalls=\(o.shortfalls.map(\.rawValue).joined(separator: ",")) median=\(f(o.medianWidths))w worst=\(f(o.worstWidths))w \(f(o.worstDegrees))deg openingOnly=\(o.openingOnlyAccepts) bracket=\(o.bracketAccepts)"
    }

    static func suite() -> [Outcome] {
        conditions.enumerated().map { i, c in evaluate(synthetic(c, seed: 0x5EED + UInt64(i)), kind: "synthetic") }
    }

    static func main() throws {
        setvbuf(stdout, nil, _IONBF, 0)
        precondition(CommandLine.arguments.count > 1, "usage: driftchecks <empty folder>")
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let existing = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        precondition(existing.isEmpty)
        let outcomes = suite()
        outcomes.forEach { print(line($0)) }
        let by = Dictionary(uniqueKeysWithValues: outcomes.map { ($0.condition, $0) })
        held()
        stable(by["stable"]!)
        unsafeOpening(by["slow eye drift"]!)
        unsafeOpening(by["vertical collapse"]!)
        precondition(by["vertical collapse"]!.probes.allSatisfy { $0.inside == 1 })
        excursion(by["midsession excursion"]!)
        for name in ["lean in", "head turn", "tracking dropout"] { unmeasured(by[name]!) }
        precondition(by["tracking dropout"]!.referenceFaceCoverage < 0.6)
        try rejections()
        try longGap()
        sparse()
        precondition(suite() == outcomes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let written = folder.appendingPathComponent("synthetic-results.json")
        try encoder.encode(outcomes).write(to: written)
        let readBack = try JSONDecoder().decode([Outcome].self, from: Data(contentsOf: written))
        precondition(readBack == outcomes)
        if let path = ProcessInfo.processInfo.environment[fixtureVariable], !path.isEmpty {
            let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            try validate(fixture, requireMeasured: true)
            let measured = fixture.sessions.map { evaluate($0, kind: "measured") }
            measured.forEach { print(line($0)) }
            try encoder.encode(measured).write(to: folder.appendingPathComponent("measured-results.json"))
        } else {
            print("MEASURED none: set \(fixtureVariable) to a measured fixture to benchmark it")
        }
        print("PASS drift checks (synthetic only, \(outcomes.count) conditions)")
    }

    static func held() {
        for p in heldOut { precondition(Calibration.path.allSatisfy { hypot($0.x - p.x, $0.y - p.y) >= 0.05 }) }
    }

    static func stable(_ o: Outcome) {
        precondition(o.verdict == .validated && (o.worstWidths ?? 1) < 0.05 && o.referenceFaceCoverage == 1)
        precondition(o.probes.allSatisfy { $0.valid == $0.readings } && o.availability == 1 && o.shortfalls.isEmpty)
    }

    static func unsafeOpening(_ o: Outcome) {
        precondition((o.opening ?? 1) <= threshold && o.referenceFaceCoverage == 1 && o.openingOnlyAccepts)
        precondition(o.verdict == .drifted && (o.worstWidths ?? 0) > threshold)
        precondition((o.probes.first?.widths ?? 1) <= threshold)
    }

    static func excursion(_ o: Outcome) {
        precondition(o.openingOnlyAccepts && o.bracketAccepts && o.verdict == .drifted)
    }

    static func unmeasured(_ o: Outcome) {
        precondition(o.verdict == .inconclusive && o.probes.contains { $0.widths == nil } && !o.shortfalls.isEmpty)
        precondition(o.probes.compactMap(\.widths).allSatisfy { $0 <= threshold })
    }

    static func with(_ base: Session, _ name: String, claimed: Double? = nil, schedule: [Scheduled]? = nil,
                     calibration: [Calibrated]? = nil, references: [Reference]? = nil, screen: Screen? = nil) -> Session {
        Session(condition: name, screen: screen ?? base.screen, claimedSeconds: claimed ?? base.claimedSeconds, schedule: schedule ?? base.schedule,
                calibration: calibration ?? base.calibration, references: references ?? base.references)
    }

    static func rejections() throws {
        let base = synthetic(conditions[0], seed: 1)
        func rejected(_ f: Fixture, _ expected: Rejection) {
            do { try validate(f, requireMeasured: true); preconditionFailure("accepted \(expected)") }
            catch { precondition(error as? Rejection == expected, "\(error) != \(expected)") }
        }
        func rejected(_ s: Session, _ expected: Rejection) { rejected(Fixture(kind: "measured", sessions: [s]), expected) }
        rejected(Fixture(kind: "synthetic", sessions: [base]), .notMeasured("synthetic"))
        rejected(Fixture(kind: "measured", sessions: []), .empty)
        let leak = Target(x: Calibration.path[9].x, y: Calibration.path[9].y)
        var plan = base.schedule
        plan[0] = Scheduled(probe: 0, t: 60, target: leak, readings: 8)
        rejected(with(base, "leak", schedule: plan, references: base.references.map { $0.probe == 0 ? Reference(probe: 0, t: $0.t, target: leak, capture: $0.capture) : $0 }), .notHeldOut(0))
        var early = base.references
        early[0] = Reference(probe: 0, t: 0, target: early[0].target, capture: early[0].capture)
        rejected(with(base, "early", references: early), .beforeCalibration(0))
        rejected(with(base, "index", calibration: base.calibration + [Calibrated(index: 13, capture: base.calibration[0].capture)]), .calibrationIndex(13))
        var mixed = base.references
        mixed[1] = Reference(probe: 0, t: mixed[1].t, target: heldOut[1], capture: mixed[1].capture)
        rejected(with(base, "mixed targets", references: mixed), .targetMismatch(0))
        var stray = base.references
        stray[0] = Reference(probe: 42, t: 60, target: stray[0].target, capture: stray[0].capture)
        rejected(with(base, "unscheduled", references: stray), .unscheduled(42))
        var late = base.references
        late[0] = Reference(probe: 0, t: 300, target: late[0].target, capture: late[0].capture)
        rejected(with(base, "outside window", references: late), .outsideWindow(0))
        rejected(with(base, "overfull", references: base.references + [base.references[0]]), .overfull(0))
        var twice = base.schedule
        twice[1] = Scheduled(probe: 0, t: 120, target: twice[1].target, readings: 8)
        rejected(with(base, "duplicate", schedule: twice), .duplicateProbe(0))
        var sameTime = base.schedule
        sameTime[1] = Scheduled(probe: 1, t: 60, target: sameTime[1].target, readings: 8)
        rejected(with(base, "same time", schedule: sameTime), .unorderedSchedule(1))
        rejected(with(base, "beyond", claimed: 300), .beyondClaim(5))
        var nan = base.references
        nan[3] = Reference(probe: 0, t: .nan, target: nan[3].target, capture: nan[3].capture)
        rejected(with(base, "nan time", references: nan), .nonfinite("nan time"))
        var inf = base.references
        inf[3] = Reference(probe: 0, t: inf[3].t, target: inf[3].target, capture: Capture(features: [0, 0, .infinity, 0, 0, 0], depth: 0.6, tracked: true, closed: false))
        rejected(with(base, "inf feature", references: inf), .nonfinite("inf feature"))
        rejected(with(base, "nan claim", claimed: .nan), .nonfinite("nan claim"))
        rejected(with(base, "nan screen", screen: Screen(widthCm: .infinity, heightCm: 33.75, distanceCm: 65)), .nonfinite("nan screen"))
        var short = base.references
        short[3] = Reference(probe: 0, t: short[3].t, target: short[3].target, capture: Capture(features: [0, 0], depth: 0.6, tracked: true, closed: false))
        rejected(with(base, "short features", references: short), .features("short features"))
        rejected(with(base, "no schedule", schedule: []), .shape("no schedule"))
        rejected(with(base, "no calibration", calibration: []), .shape("no calibration"))
        var zero = base.schedule
        zero[0] = Scheduled(probe: 0, t: 60, target: zero[0].target, readings: 0)
        rejected(with(base, "zero readings", schedule: zero), .shape("zero readings"))
        try validate(Fixture(kind: "measured", sessions: [base]), requireMeasured: true)
        let decoded = try JSONDecoder().decode(Fixture.self, from: JSONEncoder().encode(Fixture(kind: "measured", sessions: [base])))
        try validate(decoded, requireMeasured: true)
        let legacy = Data(#"{"kind":"measured","sessions":[{"condition":"old","screen":{"widthCm":30,"heightCm":20,"distanceCm":60},"calibration":[],"references":[]}]}"#.utf8)
        precondition((try? JSONDecoder().decode(Fixture.self, from: legacy)) == nil)
    }

    static func longGap() throws {
        let full = synthetic(conditions[0], seed: 1, probeCount: 120)
        let fragment = with(full, "37-minute gap", references: full.references.filter { !(42...77).contains($0.probe) })
        try validate(fragment)
        let result = evaluate(fragment, kind: "synthetic")
        print(line(result))
        precondition(result.scheduleSpan == 1 && result.totalCoverage == 0.70)
        precondition(abs(result.availability - 5100 / 7200.0) < 1e-9)
        precondition(result.longestReferenceGap == 2220 && result.shortfalls == [.referenceGap])
        precondition(result.verdict == .inconclusive, "37 minutes without an intermediate usable probe")
        let boundary = with(full, "one missed check", references: full.references.filter { $0.probe != 42 })
        let accepted = evaluate(boundary, kind: "synthetic")
        precondition(accepted.longestReferenceGap == gapCap && accepted.verdict == .validated)
        let dispersed = with(full, "36 isolated gaps", references: full.references.filter {
            $0.probe > 107 || $0.probe % 3 != 1
        })
        let control = evaluate(dispersed, kind: "synthetic")
        precondition(control.totalCoverage == result.totalCoverage)
        precondition(control.longestReferenceGap == gapCap && control.verdict == .validated)
    }

    static func sparse() {
        let base = synthetic(conditions[0], seed: 1)
        precondition(evaluate(base, kind: "synthetic").verdict == .validated)
        let copied = base.schedule.flatMap { p in
            Array(repeating: base.references.first { $0.probe == p.probe }!, count: p.readings)
        }
        let repeated=with(base,"copied samples",references:copied)
        precondition((try? validate(repeated)) == nil,"repeating one captured timestamp cannot validate a probe")
        let noEnd = with(base, "no end reading", references: base.references.filter { $0.probe != 9 })
        precondition(evaluate(noEnd,kind:"synthetic").verdict == .inconclusive, "scheduled endpoints need usable measurements")
        let singleton = base.schedule.map { Scheduled(probe: $0.probe, t: $0.t, target: $0.target, readings: 1) }
        let singleReadings = base.references.filter { $0.t == floor($0.t) }
        let sparseReadings = with(base, "one reading per target",schedule: singleton,references: singleReadings)
        precondition(evaluate(sparseReadings,kind:"synthetic").verdict == .inconclusive,"one sample cannot validate a target")
        let half = base.references.map { r in
            Reference(probe: r.probe, t: r.t, target: r.target,
                      capture: Capture(features: r.capture.features, depth: r.capture.depth, tracked: r.t - floor(r.t) < 0.35, closed: false))
        }
        let halved = evaluate(with(base, "four of eight", references: half), kind: "synthetic")
        precondition(halved.probes.allSatisfy { $0.valid == 4 && $0.widths == nil })
        precondition(halved.verdict == .inconclusive && halved.shortfalls.contains(.availability) && halved.shortfalls.contains(.totalCoverage))
        let six = base.references.map { r in
            Reference(probe: r.probe, t: r.t, target: r.target,
                      capture: Capture(features: r.capture.features, depth: r.capture.depth, tracked: r.t - floor(r.t) < 0.55, closed: false))
        }
        let most = evaluate(with(base, "six of eight", references: six), kind: "synthetic")
        precondition(most.probes.allSatisfy { $0.valid == 6 && $0.widths != nil } && most.verdict == .validated)
        let one = Array(base.schedule.prefix(1))
        let lone = evaluate(with(base, "one probe", schedule: one, references: base.references.filter { $0.probe == 0 }), kind: "synthetic")
        precondition(lone.verdict == .inconclusive && !lone.bracketAccepts)
        precondition(lone.shortfalls.contains(.endpoints) && lone.shortfalls.contains(.scheduleSpan) && lone.shortfalls.contains(.availability))
        let packed = base.schedule.enumerated().map { i, p in Scheduled(probe: p.probe, t: 60 + Double(i) * 6, target: p.target, readings: 8) }
        let packedRefs = base.references.map { r in Reference(probe: r.probe, t: 60 + Double(r.probe) * 6 + (r.t - floor(r.t / 60) * 60), target: r.target, capture: r.capture) }
        let tiny = evaluate(with(base, "tiny window", schedule: packed, references: packedRefs), kind: "synthetic")
        precondition(tiny.verdict == .inconclusive && tiny.availability < minimumShare && tiny.totalCoverage == 1 && tiny.referenceFaceCoverage == 1)
        let gappy = evaluate(with(base, "long claim", claimed: 7200), kind: "synthetic")
        precondition(gappy.verdict == .inconclusive && gappy.availability < 0.1 && gappy.referenceFaceCoverage == 1 && gappy.openingOnlyAccepts)
        let thin = base.schedule.filter { $0.probe % 3 == 0 }
        let thinRefs = base.references.filter { r in thin.contains { $0.probe == r.probe } }
        let skipped = evaluate(with(base, "two minute gaps", schedule: thin, references: thinRefs), kind: "synthetic")
        precondition(skipped.verdict == .inconclusive && skipped.shortfalls == [.scheduleSpan, .referenceGap] && skipped.availability >= minimumShare)
        let unread = base.references.filter { $0.probe != 4 && $0.probe != 5 }
        let gap = evaluate(with(base, "two unread probes", references: unread), kind: "synthetic")
        precondition(gap.probes[4].readings == 0 && gap.probes[5].widths == nil && abs(gap.availability - 0.9) < 1e-9 && gap.verdict == .inconclusive && gap.shortfalls == [.referenceGap])
        let cut = base.references.filter { ![3, 4, 5, 6].contains($0.probe) }
        let hole = evaluate(with(base, "four unread probes", references: cut), kind: "synthetic")
        precondition(abs(hole.availability - 0.7) < 1e-9 && abs(hole.totalCoverage - 0.6) < 1e-9 && hole.verdict == .inconclusive && hole.shortfalls == [.totalCoverage, .referenceGap])
    }
}
