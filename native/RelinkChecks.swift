import Foundation
import AVFoundation

@main enum RelinkChecks {
    static let rate = 22050.0

    static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        let film = URL(fileURLWithPath: CommandLine.arguments[1])
        let scratch = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let x = try await samples(film)
        func at(_ seconds: Double) -> Int { Int(seconds * rate) }
        func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: at(seconds)) }
        func cut(_ a: Double, _ b: Double) -> [Float] { Array(x[at(a)..<min(x.count, at(b))]) }
        func room(_ y: [Float]) -> [Float] {
            var seed: UInt32 = 7
            return y.indices.map { i in
                seed = seed &* 1664525 &+ 1013904223
                let echo = i >= at(0.065) ? 0.15 * y[i - at(0.065)] : 0
                return 0.6 * (y[i] + echo) + 0.004 * (Float(seed) / Float(UInt32.max) - 0.5)
            }
        }
        func fingerprint(_ name: String, _ y: [Float]) async throws -> FilmFingerprint {
            let url = scratch.appendingPathComponent(name + ".m4a")
            try write(y, url)
            let print = try await FilmFingerprint.extract(url)
            try print.validate()
            return print
        }

        var start = Date()
        let master = try await FilmFingerprint.extract(film)
        let extractSeconds = Date().timeIntervalSince(start)
        try master.validate()
        precondition(abs(master.duration - 24) < 0.2, "rehearsal fingerprint spans the film")
        precondition(master.features.count == master.frames * 16, "sixteen bytes per 40 ms frame")
        precondition(master.timecode == nil, "rehearsal has no timecode track")
        let json = try JSONEncoder().encode(master)
        let decoded = try JSONDecoder().decode(FilmFingerprint.self, from: json)
        precondition(decoded == master, "fingerprint survives JSON")
        try decoded.validate()
        print("fingerprint", master.frames, "frames", master.features.count, "bytes", json.count, "json bytes", String(format: "extract %.3f s", extractSeconds))

        var failures = [String]()
        func audit(_ name: String, _ map: CutMap, _ duration: Double, minCoverage: Double, _ truth: (Double) -> Double?) {
            var wrong = 0, expected = 0, mapped = 0, inverseWrong = 0
            for t in stride(from: 0.02, to: duration, by: 0.04) {
                let want = truth(t)
                if want != nil { expected += 1 }
                guard let got = map.masterTime(forSource: t) else { continue }
                mapped += 1
                if want == nil || abs(got - want!) > 0.08 { wrong += 1 }
            }
            for m in stride(from: 0.02, to: 24, by: 0.04) {
                guard let s = map.sourceTime(forMaster: m) else { continue }
                if let want = truth(s), abs(want - m) <= 0.08 { continue }
                inverseWrong += 1
            }
            let coverage = expected == 0 ? (mapped == 0 ? 1 : 0) : Double(mapped) / Double(expected)
            let spans = map.segments.map { String(format: "[%.2f,%.2f)%+.2f", $0.sourceStart, $0.sourceEnd, $0.offset(at: $0.sourceStart)) }.joined(separator: " ")
            print(name, "segments", map.segments.count, "wrong", wrong, "inverseWrong", inverseWrong, String(format: "coverage %.2f", coverage), spans)
            if wrong > 0 || inverseWrong > 0 || coverage < minCoverage { failures.append(name) }
        }

        audit("identity", master.match(master: master), master.duration, minCoverage: 0.9) { $0 }

        let shifted = try await fingerprint("shifted", silence(2) + room(x))
        audit("shifted-room", shifted.match(master: master), shifted.duration, minCoverage: 0.85) { $0 < 2 ? nil : $0 - 2 }

        let recut = try await fingerprint("recut", cut(0, 8) + cut(11, 24))
        audit("recut", recut.match(master: master), recut.duration, minCoverage: 0.75) { $0 < 8 ? $0 : $0 + 3 }
        precondition(recut.match(master: master).sourceTime(forMaster: 9.5) == nil, "removed scene has no source time")

        let paused = try await fingerprint("paused", room(cut(0, 9) + silence(4) + cut(9, 17) + silence(2.5) + cut(17, 24)))
        audit("pauses-variable-offset", paused.match(master: master), paused.duration, minCoverage: 0.6) { t in
            switch t {
            case ..<9: t
            case ..<13: nil
            case ..<21: t - 4
            case ..<23.5: nil
            default: t - 6.5
            }
        }

        let replayed = try await fingerprint("replayed", x + x)
        let replayMap = replayed.match(master: master)
        audit("source-replay", replayMap, replayed.duration, minCoverage: 0.8) { $0 < 24 ? $0 : $0 - 24 }
        precondition(stride(from: 1.0, to: 23, by: 0.5).allSatisfy { replayMap.sourceTime(forMaster: $0) == nil }, "replayed source abstains on master to source")

        let doubled = try await fingerprint("doubled", x + x)
        audit("master-repeat", master.match(master: doubled), master.duration, minCoverage: 0) { _ in nil }

        let quiet = try await fingerprint("silence", silence(24))
        precondition(quiet.features.allSatisfy { $0 == 0 }, "silence yields no features")
        audit("silence", quiet.match(master: master), quiet.duration, minCoverage: 0) { _ in nil }

        let reversed = try await fingerprint("reversed", Array(x.reversed()))
        audit("reversed-false-positive", reversed.match(master: master), reversed.duration, minCoverage: 0) { _ in nil }

        var seed: UInt32 = 99
        let noise = try await fingerprint("noise", (0..<x.count).map { _ in
            seed = seed &* 1664525 &+ 1013904223
            return 0.3 * (Float(seed) / Float(UInt32.max) - 0.5)
        })
        audit("noise-false-positive", noise.match(master: master), noise.duration, minCoverage: 0) { _ in nil }

        var tampered = master
        tampered.version = 2
        precondition((try? tampered.validate()) == nil, "unknown version rejected")
        tampered = master
        tampered.features.append(1)
        precondition((try? tampered.validate()) == nil, "partial frame rejected")
        tampered = master
        tampered.features.replaceSubrange(0..<16, with: [Int8](repeating: 127, count: 16).map { UInt8(bitPattern: $0) })
        precondition((try? tampered.validate()) == nil, "unnormalized frame rejected")
        tampered = master
        tampered.timecode = .nan
        precondition((try? tampered.validate()) == nil, "non-finite timecode rejected")
        tampered = FilmFingerprint(features: Data(count: (FilmFingerprint.maxFrames + 1) * 16))
        precondition((try? tampered.validate()) == nil, "oversized fingerprint rejected")

        let frames = 2 * 3600 * 25
        var random: UInt32 = 5
        var bytes = Data(capacity: frames * 16)
        for _ in 0..<frames {
            var v = (0..<16).map { _ -> Float in
                random = random &* 1664525 &+ 1013904223
                return Float(random) / Float(UInt32.max) - 0.5
            }
            let mean = v.reduce(0, +) / 16
            v = v.map { $0 - mean }
            let norm = v.map { $0 * $0 }.reduce(0, +).squareRoot()
            bytes.append(contentsOf: v.map { UInt8(bitPattern: Int8(($0 / norm * 127).rounded())) })
        }
        let longMaster = FilmFingerprint(features: bytes)
        try longMaster.validate()
        let excerpt = FilmFingerprint(features: bytes.subdata(in: 60000 * 16..<75000 * 16))
        start = Date()
        let longMap = excerpt.match(master: longMaster)
        let matchSeconds = Date().timeIntervalSince(start)
        let probe = longMap.masterTime(forSource: 300).map { abs($0 - 2700) < 0.05 } ?? false
        print(String(format: "two-hour master, ten-minute source: match %.2f s", matchSeconds), "segments", longMap.segments.count)
        if !probe { failures.append("long-synthetic") }

        let looped = scratch.appendingPathComponent("looped.m4a")
        try write(Array([[Float]](repeating: x, count: 25).joined()), looped)
        start = Date()
        let loopedPrint = try await FilmFingerprint.extract(looped)
        print(String(format: "ten-minute AAC extract %.2f s for %.0f s audio", Date().timeIntervalSince(start), loopedPrint.duration))

        precondition(failures.isEmpty, "failed: \(failures)")
        print("RELINK_OK")
    }

    static func samples(_ url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: try await asset.loadTracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        precondition(reader.startReading())
        var all = [Float]()
        while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
            var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            _ = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            all += chunk
        }
        return all
    }

    static func write(_ y: [Float], _ url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000])
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(y.count))!
        buffer.frameLength = AVAudioFrameCount(y.count)
        y.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: y.count) }
        try file.write(from: buffer)
    }
}
