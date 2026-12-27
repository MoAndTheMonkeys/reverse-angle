import Foundation
import AVFoundation

@main enum ObservationChecks {
    typealias O = ObservationAnalysis

    static func face(_ x: Double = 0.4, yaw: Double = 0) -> O.Face {
        O.Face(box: O.Box(x: x, y: 0.5, width: 0.2, height: 0.25), yaw: yaw, pitch: 0, confidence: 0.9)
    }

    static func seen(_ t: Double, face: O.Face? = face(), hands: [O.Part] = [], posture: Double = 0.3) -> O.Frame {
        O.Frame(t: t, reading: .measured(O.Sighting(face: face, hands: hands, posture: O.Part(center: O.Point(x: 0.5, y: posture), confidence: 0.8))))
    }

    static func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

    static func main() async throws {
        absenceIsNotUnknown()
        overlappingEvents()
        postureShift()
        try persisted()
        let base = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1]) : FileManager.default.temporaryDirectory
        try await blankFilm(base.appendingPathComponent(UUID().uuidString))
        print("PASS observation checks")
    }

    static func absenceIsNotUnknown() {
        var frames: [O.Frame] = []
        for i in 0..<20 {
            let t = Double(i) * 0.5
            switch t {
            case 2.0, 2.5, 4.0, 5.0, 5.5: frames.append(seen(t, face: nil))
            case 6.0, 6.5, 7.0: frames.append(O.Frame(t: t, reading: .unmeasured("Vision failed: synthetic")))
            case 8.0, 8.5: break
            default: frames.append(seen(t))
            }
        }
        let s = O.observe(name: "video-0000.mov", hostStart: 100, frames: frames.shuffled(), step: 0.5, duration: 10)
        let absent = s.events.filter { $0.kind == .faceAbsent }
        precondition(absent.count == 2, "a single 0.5 s absence stays below the 1 s rule")
        precondition(near(absent[0].start, 2) && near(absent[0].end, 3) && absent[0].samples == 2)
        precondition(absent[0].startWithin == O.Span(start: 1.5, end: 2) && absent[0].endWithin == O.Span(start: 2.5, end: 3))
        precondition(near(absent[1].start, 5) && near(absent[1].end, 6) && absent[1].startWithin == O.Span(start: 4.5, end: 5))
        precondition(absent[1].endWithin == nil, "an absence running into an unmeasured frame has an unknown end")
        precondition(s.unknown == [O.Unknown(start: 6, end: 7.5, reason: "Vision failed: synthetic"), O.Unknown(start: 8, end: 9, reason: "No frame decoded")])
        precondition(!s.events.contains { $0.kind == .faceAbsent && $0.end > 6 && $0.start < 9 }, "unknown time is never face absent")
        let c = s.coverage
        precondition(near(c.measured, 7.5) && near(c.unknown, 2.5) && near(c.measured + c.unknown, c.duration))
        precondition(near(c.faceAbsent, 2.5) && near(c.faceVisible, 5) && c.samples == 18 && c.unmeasuredSamples == 3)
        precondition(s.events.allSatisfy { $0.kind != .handNearFace && $0.kind != .postureShift })
    }

    static func overlappingEvents() {
        let frames = (0..<12).map { i -> O.Frame in
            let t = Double(i) * 0.5
            let f = face(t < 3 ? 0.4 : 0.6)
            let hands = (2...4).contains(t) ? [O.Part(center: f.box.center, confidence: 0.7)] : [O.Part(center: O.Point(x: 0.95, y: 0.05), confidence: 0.9)]
            return seen(t, face: f, hands: hands)
        }
        let s = O.observe(name: "video-0001.mov", hostStart: 160, frames: frames, step: 0.5, duration: 6)
        let hand = s.events.filter { $0.kind == .handNearFace }, head = s.events.filter { $0.kind == .headShift }
        precondition(hand.count == 1 && near(hand[0].start, 2) && near(hand[0].end, 4.5) && near(hand[0].confidence ?? 0, 0.7))
        precondition(head.count == 1 && near(head[0].start, 3) && near(head[0].end, 4), "a move is reported while the 1 s comparison spans it")
        precondition(head[0].evidence == O.Span(start: 2, end: 4) && head[0].startWithin == O.Span(start: 2.5, end: 3))
        precondition(hand[0].start < head[0].end && head[0].start < hand[0].end, "events of different kinds overlap")
        precondition(!s.events.contains { $0.kind == .faceAbsent || $0.kind == .postureShift })
        let turn = (0..<6).map { i in seen(Double(i) * 0.5, face: face(yaw: i >= 3 ? 0.6 : 0)) }
        precondition(O.observe(name: "turn", hostStart: 0, frames: turn, step: 0.5, duration: 3).events.map(\.kind) == [.headShift])
    }

    static func postureShift() {
        let neck = O.Part(center: .init(x: 0.5, y: 0.5), confidence: 0.9)
        let left = O.Part(center: .init(x: 0.3, y: 0.5), confidence: 0.9)
        let right = O.Part(center: .init(x: 0.7, y: 0.5), confidence: 0.9)
        let rules = O.Rules()
        let complete = O.posture(neck: neck, left: left, right: right, rules: rules)
        precondition(complete?.center == neck.center)
        let weak = O.Part(center: right.center, confidence: rules.pointConfidence / 2)
        for missing in [nil, weak] {
            let occluded = O.posture(neck: neck, left: left, right: missing, rules: rules)
            precondition(occluded == nil, "Losing a shoulder must not move a stationary torso")
            let observations = (0..<8).map { i in
                O.Frame(t: Double(i)/2, reading: .measured(.init(face: face(), hands: [], posture: i < 4 ? complete : occluded)))
            }
            let result = O.observe(name: "occlusion",hostStart: 0,frames: observations,step: 0.5,duration: 4)
            precondition(!result.events.contains { $0.kind == .postureShift })
        }
        let frames = (0..<10).map { i in seen(Double(i) * 0.5, posture: i >= 4 ? 0.4 : 0.3) }
        let s = O.observe(name: "posture", hostStart: 0, frames: frames, step: 0.5, duration: 5)
        precondition(s.events.map(\.kind) == [.postureShift] && near(s.events[0].start, 2) && near(s.events[0].end, 3))
        precondition(s.events[0].rule.contains("neck and shoulders"))
        let still = (0..<10).map { i in seen(Double(i) * 0.5) }
        precondition(O.observe(name: "still", hostStart: 0, frames: still, step: 0.5, duration: 5).events.isEmpty)
    }

    static func persisted() throws {
        let findings = O.Findings(version: O.version, created: Date(), models: O.Models(face: 3, hand: 1, body: 1, system: "synthetic"), rules: O.Rules(),
            segments: [O.observe(name: "video-0000.mov", hostStart: 100, frames: (0..<4).map { seen(Double($0) * 0.5, face: nil) }, step: 0.5, duration: 2)], limits: O.limits)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(O.Findings.self, from: encoder.encode(findings))
        precondition(back.segments == findings.segments && back.models == findings.models && back.rules == findings.rules)
        precondition(O.limits.contains { $0.contains("attention") && $0.contains("emotion") })
        precondition(O.resultName == "observation-v2.json")
    }

    static func blankFilm(_ dir: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        func refused(_ media: MediaManifest) async throws -> Bool {
            try media.write(dir)
            return (try? await O.analyze(folder: dir)) == nil
        }
        let film = dir.appendingPathComponent("video-0000.mov")
        try await write(film, seconds: 4)
        try fm.copyItem(at: film, to: dir.appendingPathComponent("video-0009.mov"))
        try Data("not a movie".utf8).write(to: dir.appendingPathComponent("video-0001.mov"))
        try fm.createSymbolicLink(at: dir.appendingPathComponent("video-0003.mov"), withDestinationURL: film)
        var media = MediaManifest(streams: [.video], clock: .now())
        func recorded(_ index: Int, _ file: String, _ status: MediaManifest.Status, stream: MediaStream = .video) -> MediaManifest.Segment {
            var s = MediaManifest.Segment(stream: stream, index: index, file: file, first: 1000 + Double(index) * 60, last: 1004 + Double(index) * 60)
            if index==0 && stream == .video {
                let bytes=try! Data(contentsOf:film)
                s.sha256=digest(bytes)
                s.bytes=Int64(bytes.count)
            }
            s.status = status
            return s
        }
        media.segments = [recorded(0, "video-0000.mov", .sealed), recorded(1, "video-0001.mov", .sealed), recorded(2, "video-0002.mov", .failed),
                          recorded(3, "video-0003.mov", .sealed), recorded(4, "../video-0000.mov", .sealed), recorded(0, "audio-0000.mov", .sealed, stream: .audio)]
        var declined = media
        declined.streams = [.audio]
        let withoutConsent = try await refused(declined)
        precondition(withoutConsent, "no analysis without video consent")
        var recording = media
        recording.state = .recording
        let unsealed = try await refused(recording)
        precondition(unsealed, "no analysis before the recorder seals")
        media.state = .sealed
        try media.write(dir)
        let id=UUID(uuidString:dir.lastPathComponent)!
        let layout=Layout(folder:dir)
        var consent=Manifest(id:id,video:true,camera:true,header:Report(id:id,title:"Fixture",camera:"Synthetic"),stage:.complete)
        try layout.write(consent)
        let declinedAnalysis=try await refused(media)
        precondition(declinedAnalysis,"Video permission alone must not permit model analysis")
        consent.analyzeVideo=true
        try layout.write(consent)
        let refusedAudio=try await refused(declined)
        precondition(refusedAudio)
        let refusedRecording=try await refused(recording)
        precondition(refusedRecording)
        try media.write(dir)
        let inputs = try snapshot(dir)
        let start = Date()
        let findings = try await O.analyze(folder: dir)
        let elapsed = Date().timeIntervalSince(start)
        precondition(findings.segments.map(\.name) == ["video-0000.mov", "video-0001.mov", "video-0002.mov", "video-0003.mov", "../video-0000.mov"], "only video segments the recorder listed")
        let blank = findings.segments[0]
        precondition(blank.failure == nil && blank.hostStart == 1000 && blank.coverage.samples == 8 && blank.coverage.unmeasuredSamples == 0)
        precondition(abs(blank.coverage.measured - 4) < 0.05 && blank.coverage.unknown < 0.05 && near(blank.coverage.faceVisible, 0))
        precondition(blank.events.map(\.kind) == [.faceAbsent], "blank film yields one face absence and nothing invented")
        precondition(blank.events[0].startWithin == nil && blank.events[0].endWithin == nil, "absence at the recording edges has unknown bounds")
        precondition(findings.segments.dropFirst().allSatisfy { $0.failure != nil && $0.events.isEmpty }, "unreadable, failed, linked and escaping segments are reported, not read")
        precondition(findings.segments[4].failure == O.Failure.outsideFolder("../video-0000.mov").localizedDescription)
        precondition(findings.models.face > 0 && findings.models.hand > 0 && findings.models.body > 0)
        let loaded = try O.load(folder: dir)
        precondition(loaded?.segments == findings.segments, "the saved result reopens")
        let again = try await O.analyze(folder: dir)
        precondition(again.segments == findings.segments, "a retry converges to the same result")
        let after = try snapshot(dir).filter { $0.key != O.resultName }
        precondition(after == inputs, "analysis leaves its inputs untouched")
        print("PASS blank film", blank.coverage.samples, "frames", String(format: "%.2f", elapsed), "seconds", findings.models)
        for s in findings.segments.dropFirst() { print("  refused", s.name, "-", s.failure ?? "") }
    }

    static func snapshot(_ dir: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for name in try FileManager.default.subpathsOfDirectory(atPath: dir.path) {
            let url = dir.appendingPathComponent(name)
            if let data = try? Data(contentsOf: url) { out[name] = data }
        }
        return out
    }

    static func write(_ url: URL, seconds: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240])
        writer.add(input)
        precondition(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0..<(seconds * 30) {
            try await SampleStudy.ready(writer,input)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixels = buffer!
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), 0x30, CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            precondition(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds * 30), timescale: 30))
        await writer.finishWriting()
        precondition(writer.status == .completed, "blank film written")
    }
}
