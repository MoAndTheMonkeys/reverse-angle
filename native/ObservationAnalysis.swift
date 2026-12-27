import Foundation
import AVFoundation
import Vision
import ImageIO

enum ObservationAnalysis {
    static let version = 2
    static let resultName = "observation-v\(version).json"
    static let limits = [
        "Each observation describes the visible position of the largest face, hands and upper body in sampled frames of the viewer video.",
        "No observation measures attention, interest, comprehension or emotion.",
        "Face absent means Vision analyzed the frame and found no face. Unknown means the frame was not analyzed or no frame was decoded. Neither is a look away.",
        "Events of different kinds can overlap. Times are seconds from the start of each recorded segment. Adding the segment's host start gives the recorder's host clock. Film time comes from clock mapping.",
    ]

    struct Rules: Codable, Sendable, Equatable {
        var sampleInterval = 0.5
        var maxSamplesPerSegment = 20_000
        var faceAbsentMinimum = 1.0
        var handNearFaceMinimum = 0.5
        var handMargin = 0.5
        var pointConfidence = 0.3
        var shiftWindow = 1.0
        var headMove = 0.08
        var headTurn = 0.35
        var postureMove = 0.06
    }

    struct Point: Codable, Sendable, Equatable {
        var x: Double
        var y: Double
        func distance(to other: Point) -> Double { hypot(x - other.x, y - other.y) }
    }

    struct Box: Codable, Sendable, Equatable {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        var center: Point { Point(x: x + width / 2, y: y + height / 2) }
        func contains(_ p: Point, margin: Double) -> Bool {
            let dx = width * margin, dy = height * margin
            return p.x >= x - dx && p.x <= x + width + dx && p.y >= y - dy && p.y <= y + height + dy
        }
    }

    struct Face: Sendable, Equatable {
        var box: Box
        var yaw: Double?
        var pitch: Double?
        var confidence: Double
    }

    struct Part: Sendable, Equatable {
        var center: Point
        var confidence: Double
    }

    static func posture(neck: Part?, left: Part?, right: Part?, rules: Rules) -> Part? {
        guard let neck, let left, let right else { return nil }
        let confidence = min(neck.confidence, left.confidence, right.confidence)
        guard confidence >= rules.pointConfidence else { return nil }
        return Part(center: Point(x: (neck.center.x + left.center.x + right.center.x) / 3,
                                  y: (neck.center.y + left.center.y + right.center.y) / 3),
                    confidence: confidence)
    }

    struct Sighting: Sendable, Equatable {
        var face: Face?
        var hands: [Part]
        var posture: Part?
    }

    enum Reading: Sendable, Equatable {
        case measured(Sighting)
        case unmeasured(String)
    }

    struct Frame: Sendable, Equatable {
        var t: Double
        var reading: Reading
    }

    struct Span: Codable, Sendable, Equatable {
        var start: Double
        var end: Double
    }

    struct Unknown: Codable, Sendable, Equatable, Identifiable {
        var start: Double
        var end: Double
        var reason: String
        var id: Double { start }
    }

    enum Kind: String, Codable, Sendable, CaseIterable {
        case faceAbsent, handNearFace, headShift, postureShift

        var title: String {
            switch self {
            case .faceAbsent: "Face absent"
            case .handNearFace: "Hand near face"
            case .headShift: "Head shift"
            case .postureShift: "Posture shift"
            }
        }

        func minimum(_ r: Rules) -> Double {
            switch self {
            case .faceAbsent: r.faceAbsentMinimum
            case .handNearFace: r.handNearFaceMinimum
            case .headShift, .postureShift: 0
            }
        }

        func lookback(_ r: Rules) -> Double {
            switch self {
            case .faceAbsent, .handNearFace: 0
            case .headShift, .postureShift: r.shiftWindow
            }
        }

        func rule(_ r: Rules) -> String {
            switch self {
            case .faceAbsent:
                "Vision analyzed every sampled frame in this interval and found no face for at least \(r.faceAbsentMinimum) s. The viewer may have moved out of frame or turned away from the camera."
            case .handNearFace:
                "The center of a detected hand fell inside the face box widened by \(Int(r.handMargin * 100))% on each side for at least \(r.handNearFaceMinimum) s. Eating, drinking, touching the face and a hand passing between face and camera all match."
            case .headShift:
                "The face center moved more than \(r.headMove) of the frame, or head yaw or pitch changed more than \(r.headTurn) rad, compared with the frame \(r.shiftWindow) s earlier."
            case .postureShift:
                "The center of the neck and shoulders moved more than \(r.postureMove) of the frame compared with the frame \(r.shiftWindow) s earlier."
            }
        }

        func test(_ i: Int, in line: Timeline, _ r: Rules) -> Bool? {
            guard let now = line.sighting(i) else { return nil }
            switch self {
            case .faceAbsent:
                return now.face == nil
            case .handNearFace:
                guard let face = now.face else { return nil }
                return now.hands.contains { face.box.contains($0.center, margin: r.handMargin) }
            case .headShift:
                guard let face = now.face, let j = line.earlier(i, by: r.shiftWindow), let before = line.sighting(j)?.face else { return nil }
                let turned = [(face.yaw, before.yaw), (face.pitch, before.pitch)].contains { pair in
                    guard let a = pair.0, let b = pair.1 else { return false }
                    return abs(a - b) > r.headTurn
                }
                return turned || face.box.center.distance(to: before.box.center) > r.headMove
            case .postureShift:
                guard let posture = now.posture, let j = line.earlier(i, by: r.shiftWindow), let before = line.sighting(j)?.posture else { return nil }
                return posture.center.distance(to: before.center) > r.postureMove
            }
        }

        func confidence(_ s: Sighting, _ r: Rules) -> Double? {
            switch self {
            case .faceAbsent: nil
            case .handNearFace: s.face.map { face in min(face.confidence, s.hands.map(\.confidence).max() ?? 0) }
            case .headShift: s.face?.confidence
            case .postureShift: s.posture?.confidence
            }
        }
    }

    struct Event: Codable, Sendable, Equatable, Identifiable {
        var kind: Kind
        var start: Double
        var end: Double
        var evidence: Span
        var startWithin: Span?
        var endWithin: Span?
        var samples: Int
        var confidence: Double?
        var rule: String
        var id: String { "\(kind.rawValue)@\(start)" }
        var duration: Double { end - start }
    }

    struct Coverage: Codable, Sendable, Equatable {
        var duration = 0.0
        var measured = 0.0
        var unknown = 0.0
        var faceVisible = 0.0
        var faceAbsent = 0.0
        var samples = 0
        var unmeasuredSamples = 0
    }

    struct Segment: Codable, Sendable, Equatable, Identifiable {
        var name: String
        var hostStart: Double
        var duration: Double
        var sampleInterval: Double
        var coverage: Coverage
        var unknown: [Unknown]
        var events: [Event]
        var failure: String?
        var id: String { name }
    }

    struct Models: Codable, Sendable, Equatable {
        var face: Int
        var hand: Int
        var body: Int
        var system: String
    }

    struct Findings: Codable, Sendable, Equatable {
        var version: Int
        var created: Date
        var models: Models
        var rules: Rules
        var segments: [Segment]
        var limits: [String]

        func write(to folder: URL) throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(self)
            let url = folder.appendingPathComponent(ObservationAnalysis.resultName)
            try data.write(to: url, options: .atomic)
            guard try Data(contentsOf: url) == data else { throw Failure.unreadable }
        }
    }

    enum Failure: LocalizedError {
        case noResearchVideo, noPermission, notSealed, noVideoTrack, unreadable
        case unusable(String, String)
        case outsideFolder(String)
        var errorDescription: String? {
            switch self {
            case .noResearchVideo: "This session has no consented research video to analyze."
            case .noPermission: "This viewer did not permit video analysis."
            case .notSealed: "Research media is still recording. Analyze it after the recorder seals it."
            case .unusable(let file, let reason): "\(file) is not readable research video. \(reason)"
            case .outsideFolder(let file): "\(file) is not a regular file inside this session folder."
            case .noVideoTrack: "The recording has no video track."
            case .unreadable: "The recording could not be read."
            }
        }
    }

    struct Timeline {
        let frames: [Frame]
        let step: Double
        let duration: Double
        let block: [Int]

        init(frames: [Frame], step: Double, duration: Double) {
            let sorted = frames.sorted { $0.t < $1.t }
            var blocks: [Int] = []
            for i in sorted.indices {
                let b = blocks.last ?? 0
                blocks.append(i > 0 && sorted[i].t - sorted[i - 1].t > step * 1.5 ? b + 1 : b)
            }
            self.frames = sorted
            self.step = step
            self.duration = duration
            self.block = blocks
        }

        func sighting(_ i: Int) -> Sighting? {
            if case .measured(let s) = frames[i].reading { return s }
            return nil
        }

        func end(_ i: Int) -> Double {
            i + 1 < frames.count && block[i + 1] == block[i] ? frames[i + 1].t : min(frames[i].t + step, duration)
        }

        func earlier(_ i: Int, by window: Double) -> Int? {
            var j = i
            while j > 0, block[j - 1] == block[i], frames[i].t - frames[j].t < window - 1e-9 { j -= 1 }
            return frames[i].t - frames[j].t >= window - step / 2 ? j : nil
        }

        var unknown: [Unknown] {
            var out: [Unknown] = []
            func add(_ start: Double, _ end: Double, _ reason: String) {
                guard end - start > 1e-9 else { return }
                if let last = out.last, last.reason == reason, abs(last.end - start) < 1e-9 {
                    out[out.count - 1].end = end
                } else {
                    out.append(Unknown(start: start, end: end, reason: reason))
                }
            }
            let missing = "No frame decoded"
            add(0, frames.first?.t ?? duration, missing)
            for i in frames.indices {
                if case .unmeasured(let reason) = frames[i].reading { add(frames[i].t, end(i), reason) }
                add(end(i), i + 1 < frames.count ? frames[i + 1].t : duration, missing)
            }
            return out
        }

        var coverage: Coverage {
            var c = Coverage(duration: duration, samples: frames.count)
            for i in frames.indices {
                let span = end(i) - frames[i].t
                switch frames[i].reading {
                case .unmeasured: c.unmeasuredSamples += 1
                case .measured(let s):
                    c.measured += span
                    if s.face == nil { c.faceAbsent += span } else { c.faceVisible += span }
                }
            }
            c.unknown = unknown.reduce(0) { $0 + $1.end - $1.start }
            return c
        }

        func events(_ kind: Kind, _ r: Rules) -> [Event] {
            let tests = frames.indices.map { kind.test($0, in: self, r) }
            var out: [Event] = []
            var i = 0
            while i < frames.count {
                guard tests[i] == true else { i += 1; continue }
                var last = i
                while last + 1 < frames.count, block[last + 1] == block[i], tests[last + 1] == true { last += 1 }
                let start = frames[i].t, stop = end(last)
                if stop - start >= kind.minimum(r) - 1e-9 {
                    let opened = i > 0 && block[i - 1] == block[i] && tests[i - 1] == false
                    let closed = last + 1 < frames.count && block[last + 1] == block[last] && tests[last + 1] == false
                    let scores = (i...last).compactMap { sighting($0).flatMap { kind.confidence($0, r) } }
                    out.append(Event(
                        kind: kind, start: start, end: stop,
                        evidence: Span(start: max(0, start - kind.lookback(r)), end: stop),
                        startWithin: opened ? Span(start: frames[i - 1].t, end: start) : nil,
                        endWithin: closed ? Span(start: frames[last].t, end: frames[last + 1].t) : nil,
                        samples: last - i + 1,
                        confidence: scores.isEmpty ? nil : scores.reduce(0, +) / Double(scores.count),
                        rule: kind.rule(r)))
                }
                i = last + 1
            }
            return out
        }
    }

    static func observe(name: String, hostStart: Double, frames: [Frame], step: Double, duration: Double, rules: Rules = Rules()) -> Segment {
        let line = Timeline(frames: frames, step: step, duration: duration)
        let events = Kind.allCases.flatMap { line.events($0, rules) }.sorted { ($0.start, $0.kind.rawValue) < ($1.start, $1.kind.rawValue) }
        return Segment(name: name, hostStart: hostStart, duration: duration, sampleInterval: step, coverage: line.coverage, unknown: line.unknown, events: events, failure: nil)
    }

    static func file(_ recorded: MediaManifest.Segment, in folder: URL) throws -> URL {
        guard recorded.status == .sealed || recorded.status == .interrupted else {
            throw Failure.unusable(recorded.file, recorded.error ?? "The recorder marked it \(recorded.status.rawValue).")
        }
        let url = folder.appendingPathComponent(recorded.file)
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard recorded.file == (recorded.file as NSString).lastPathComponent, !recorded.file.hasPrefix("."),
              values?.isRegularFile == true, values?.isSymbolicLink != true else { throw Failure.outsideFolder(recorded.file) }
        guard recorded.verifiedFile(in:folder) != nil else {
            throw Failure.unusable(recorded.file,"The recorded file failed its integrity check.")
        }
        return url
    }

    static func permitted(in folder: URL) -> Bool {
        guard let session = try? Layout(folder: folder).load() else { return false }
        return session.video && session.analyzeVideo && session.stage != .recording
            && (session.keepUntil.map { $0 > Date() } ?? true)
    }

    static func load(folder: URL) throws -> Findings? {
        guard permitted(in: folder) else { throw Failure.noPermission }
        let url = folder.appendingPathComponent(resultName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Findings.self, from: Data(contentsOf: url))
    }

    static func analyze(folder: URL, rules: Rules = Rules()) async throws -> Findings {
        guard permitted(in: folder) else { throw Failure.noPermission }
        let media = try MediaManifest.read(folder)
        let recorded = media.segments.filter { $0.stream == .video }
        guard media.streams.contains(.video), !recorded.isEmpty else { throw Failure.noResearchVideo }
        guard media.state != .recording else { throw Failure.notSealed }
        let detectors = Detectors(rules)
        var segments: [Segment] = []
        for r in recorded {
            try Task.checkCancellation()
            guard permitted(in: folder) else { throw Failure.noPermission }
            do {
                let (frames, step, duration) = try await read(file(r, in: folder), detectors)
                segments.append(observe(name: r.file, hostStart: r.first, frames: frames, step: step, duration: duration, rules: rules))
            } catch {
                segments.append(Segment(name: r.file, hostStart: r.first, duration: 0, sampleInterval: rules.sampleInterval, coverage: Coverage(), unknown: [], events: [], failure: error.localizedDescription))
            }
        }
        let findings = Findings(version: version, created: Date(), models: detectors.models, rules: rules, segments: segments, limits: limits)
        guard permitted(in: folder) else { throw Failure.noPermission }
        try findings.write(to: folder)
        return findings
    }

    static func read(_ url: URL, _ detectors: Detectors) async throws -> ([Frame], Double, Double) {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideoTrack }
        let duration = try await asset.load(.duration).seconds
        let orientation = orientation(try await track.load(.preferredTransform))
        let step = max(detectors.rules.sampleInterval, duration / Double(detectors.rules.maxSamplesPerSegment))
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure.unreadable }
        var frames: [Frame] = []
        var next = 0.0
        while let buffer = output.copyNextSampleBuffer() {
            let t = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            guard t.isFinite, t + 1e-6 >= next, CMSampleBufferGetNumSamples(buffer) > 0 else { continue }
            next = (floor((t + 1e-6) / step) + 1) * step
            let reading = autoreleasepool { CMSampleBufferGetImageBuffer(buffer).map { detectors.see($0, orientation) } ?? .unmeasured("Frame had no image") }
            frames.append(Frame(t: t, reading: reading))
        }
        if reader.status == .failed, frames.isEmpty { throw reader.error ?? Failure.unreadable }
        return (frames, step, duration)
    }

    static func orientation(_ t: CGAffineTransform) -> CGImagePropertyOrientation {
        switch (Int((atan2(Double(t.b), Double(t.a)) * 2 / .pi).rounded()) + 4) % 4 {
        case 1: .right
        case 2: .down
        case 3: .left
        default: .up
        }
    }

    final class Detectors {
        let rules: Rules
        let face = VNDetectFaceLandmarksRequest()
        let hands = VNDetectHumanHandPoseRequest()
        let body = VNDetectHumanBodyPoseRequest()

        init(_ rules: Rules) {
            self.rules = rules
            hands.maximumHandCount = 2
        }

        var models: Models {
            Models(face: face.revision, hand: hands.revision, body: body.revision, system: ProcessInfo.processInfo.operatingSystemVersionString)
        }

        func see(_ pixels: CVPixelBuffer, _ orientation: CGImagePropertyOrientation) -> Reading {
            do {
                try VNImageRequestHandler(cvPixelBuffer: pixels, orientation: orientation).perform([face, hands, body])
            } catch {
                return .unmeasured("Vision failed: \(error.localizedDescription)")
            }
            let viewer = (face.results ?? []).max { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }
            return .measured(Sighting(
                face: viewer.map { f in
                    let b = f.boundingBox
                    return Face(box: Box(x: Double(b.minX), y: Double(b.minY), width: Double(b.width), height: Double(b.height)), yaw: f.yaw?.doubleValue, pitch: f.pitch?.doubleValue, confidence: Double(f.confidence))
                },
                hands: (hands.results ?? []).compactMap { part(try? $0.recognizedPoints(.all)) },
                posture: torso()))
        }

        private func torso() -> Part? {
            guard let bodies = body.results, bodies.count == 1,
                  let points = try? bodies[0].recognizedPoints(.torso) else { return nil }
            func joint(_ key: VNHumanBodyPoseObservation.JointName) -> Part? {
                guard let p = points[key] else { return nil }
                return Part(center: Point(x: p.location.x, y: p.location.y), confidence: Double(p.confidence))
            }
            return ObservationAnalysis.posture(neck: joint(.neck), left: joint(.leftShoulder),
                                               right: joint(.rightShoulder), rules: rules)
        }

        private func part<K>(_ points: [K: VNRecognizedPoint]?) -> Part? {
            let kept = (points ?? [:]).values.filter { Double($0.confidence) >= rules.pointConfidence }
            guard !kept.isEmpty else { return nil }
            let n = Double(kept.count)
            return Part(
                center: Point(x: kept.reduce(0) { $0 + Double($1.location.x) } / n, y: kept.reduce(0) { $0 + Double($1.location.y) } / n),
                confidence: kept.reduce(0) { $0 + Double($1.confidence) } / n)
        }
    }
}
