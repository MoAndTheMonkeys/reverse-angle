import Foundation
import AVFoundation
import Accelerate

enum RelinkError: Error, Equatable {
    case noAudio
    case unreadable
    case unsupportedVersion
    case malformed
    case tooLong
}

struct FilmFingerprint: Codable, Equatable {
    static let currentVersion = 1
    static let frameDuration = 0.04
    static let bands = 16
    static let maxFrames = 6 * 3600 * 25
    var version = FilmFingerprint.currentVersion
    var timecode: Double?
    var features: Data

    var frames: Int { features.count / Self.bands }
    var duration: Double { Double(frames) * Self.frameDuration }

    static func extract(_ url: URL) async throws -> FilmFingerprint {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw RelinkError.noAudio }
        let timecode = try await FileTimecode.read(asset)?.seconds
        let reader = try AVAssetReader(asset: asset)
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Mono
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Analyzer.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? RelinkError.unreadable }
        var analyzer = Analyzer()
        var scratch = [Float]()
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            scratch.removeAll(keepingCapacity: true)
            scratch.append(contentsOf: repeatElement(0, count: count))
            let status = scratch.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { throw RelinkError.unreadable }
            analyzer.append(scratch)
            guard analyzer.frames <= maxFrames else { reader.cancelReading(); throw RelinkError.tooLong }
            try Task.checkCancellation()
        }
        guard reader.status == .completed else { throw reader.error ?? RelinkError.unreadable }
        return FilmFingerprint(timecode: timecode, features: analyzer.features)
    }

    func validate() throws {
        guard version == Self.currentVersion else { throw RelinkError.unsupportedVersion }
        guard features.count % Self.bands == 0 else { throw RelinkError.malformed }
        guard frames <= Self.maxFrames else { throw RelinkError.tooLong }
        if let timecode, !(timecode.isFinite && timecode >= 0 && timecode < 86400) { throw RelinkError.malformed }
        try features.withUnsafeBytes { raw in
            let values = raw.bindMemory(to: Int8.self)
            for frame in 0..<frames {
                var energy = 0, sum = 0
                for value in values[frame * Self.bands..<(frame + 1) * Self.bands] {
                    guard value != .min else { throw RelinkError.malformed }
                    energy += Int(value) * Int(value)
                    sum += Int(value)
                }
                guard energy == 0 || (15625...16641).contains(energy) && abs(sum) <= 8 else { throw RelinkError.malformed }
            }
        }
    }

    func match(master: FilmFingerprint) -> CutMap {
        Matcher(source: features.map { Int8(bitPattern: $0) }, master: master.features.map { Int8(bitPattern: $0) }).map(sourceTimecode: timecode, masterTimecode: master.timecode)
    }
}

struct CutMap: Codable, Equatable {
    struct Anchor: Codable, Equatable {
        var source: Double
        var master: Double
    }
    struct Segment: Codable, Equatable {
        var sourceStart: Double
        var sourceEnd: Double
        var anchors: [Anchor]
        var score: Double

        func offset(at time: Double) -> Double {
            guard let next = anchors.firstIndex(where: { $0.source > time }) else { return anchors[anchors.count - 1].master - anchors[anchors.count - 1].source }
            guard next > 0 else { return anchors[0].master - anchors[0].source }
            let a = anchors[next - 1], b = anchors[next]
            let fraction = (time - a.source) / (b.source - a.source)
            return (a.master - a.source) * (1 - fraction) + (b.master - b.source) * fraction
        }
        var masterStart: Double { sourceStart + offset(at: sourceStart) }
        var masterEnd: Double { sourceEnd + offset(at: sourceEnd) }
    }
    var segments: [Segment]
    var sourceTimecode: Double?
    var masterTimecode: Double?

    func masterTime(forSource time: Double) -> Double? {
        let hits = segments.filter { $0.sourceStart <= time && time < $0.sourceEnd }
        guard hits.count == 1 else { return nil }
        return time + hits[0].offset(at: time)
    }

    func sourceTime(forMaster time: Double) -> Double? {
        let hits = segments.filter { $0.masterStart <= time && time < $0.masterEnd }
        guard hits.count == 1 else { return nil }
        var source = time - hits[0].offset(at: hits[0].sourceStart)
        for _ in 0..<3 { source = time - hits[0].offset(at: source) }
        guard hits[0].sourceStart <= source && source < hits[0].sourceEnd else { return nil }
        return masterTime(forSource: source) == nil ? nil : source
    }
}

private struct Analyzer {
    static let sampleRate = 8000
    static let frameLength = 320
    static let edges = [5, 8, 11, 14, 18, 22, 27, 32, 38, 45, 53, 62, 72, 83, 95, 108, 120]
    nonisolated(unsafe) private static let dft = vDSP_DFT_zrop_CreateSetup(nil, 256, .FORWARD)!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 256, isHalfWindow: false)
    private var pending = [Float]()
    private var history = [[Float]]()
    private var even = [Float](repeating: 0, count: 128)
    private var odd = [Float](repeating: 0, count: 128)
    private var real = [Float](repeating: 0, count: 128)
    private var imaginary = [Float](repeating: 0, count: 128)
    private(set) var features = Data()
    var frames: Int { features.count / FilmFingerprint.bands }

    mutating func append(_ samples: [Float]) {
        pending.append(contentsOf: samples)
        var start = 0
        while pending.count - start >= Self.frameLength {
            push(pending[start..<start + Self.frameLength])
            start += Self.frameLength
        }
        pending.removeFirst(start)
    }

    private mutating func push(_ frame: ArraySlice<Float>) {
        let total = vDSP.sumOfSquares(frame)
        let windowed = vDSP.multiply(frame[frame.startIndex + 32..<frame.startIndex + 288], window)
        for i in 0..<128 {
            even[i] = windowed[2 * i]
            odd[i] = windowed[2 * i + 1]
        }
        vDSP_DFT_Execute(Self.dft, even, odd, &real, &imaginary)
        let power = (0..<FilmFingerprint.bands).map { (band: Int) -> Float in
            var energy: Float = 0
            for bin in Self.edges[band]..<Self.edges[band + 1] {
                let re: Float = real[bin], im: Float = imaginary[bin]
                energy += (re * re + im * im) / 4
            }
            let floor: Float = total * 0.0001
            return log(1e-8 + energy + floor)
        }
        var quantized = [Int8](repeating: 0, count: FilmFingerprint.bands)
        if history.count == 3 && total > 0.00002 {
            var delta = vDSP.subtract(power, history[0])
            delta = vDSP.add(-vDSP.mean(delta), delta)
            let energy = vDSP.sumOfSquares(delta)
            if energy > 3 {
                quantized = delta.map { Int8(max(-127, min(127, ($0 / energy.squareRoot() * 127).rounded()))) }
            }
        }
        if history.count == 3 { history.removeFirst() }
        history.append(power)
        quantized.withUnsafeBytes { features.append(contentsOf: $0) }
    }
}

private struct Matcher {
    static let window = 100
    static let hop = 25
    static let minValid = 45
    static let minScore = 0.36
    static let minMargin = 0.085
    static let minAnchors = 3
    static let guardFrames = 6
    static let bands = FilmFingerprint.bands
    let source: [Int8]
    let master: [Int8]
    let sourceFrames: Int
    let masterFrames: Int
    let sourceValid: [Bool]
    let masterValid: [Bool]
    let bucketStart: [Int32]
    let bucketFrames: [Int32]

    init(source: [Int8], master: [Int8]) {
        self.source = source
        self.master = master
        sourceFrames = source.count / Self.bands
        masterFrames = master.count / Self.bands
        sourceValid = (0..<sourceFrames).map { f in (0..<Self.bands).contains { source[f * Self.bands + $0] != 0 } }
        masterValid = (0..<masterFrames).map { f in (0..<Self.bands).contains { master[f * Self.bands + $0] != 0 } }
        var counts = [Int32](repeating: 0, count: 65537)
        let keys = (0..<masterFrames).map { Self.key(master, $0) }
        for f in 0..<masterFrames where masterValid[f] { counts[Int(keys[f]) + 1] += 1 }
        for i in 1..<counts.count { counts[i] += counts[i - 1] }
        bucketStart = counts
        var fill = Array(counts.prefix(65536))
        var frames = [Int32](repeating: 0, count: Int(counts[65536]))
        for f in 0..<masterFrames where masterValid[f] {
            frames[Int(fill[Int(keys[f])])] = Int32(f)
            fill[Int(keys[f])] += 1
        }
        bucketFrames = frames
    }

    static func key(_ values: [Int8], _ frame: Int) -> UInt16 {
        (0..<bands).reduce(UInt16(0)) { values[frame * bands + $1] > 0 ? $0 | 1 << $1 : $0 }
    }

    func probes(_ frame: Int) -> [UInt16] {
        let base = Self.key(source, frame)
        let weak = (0..<Self.bands).sorted { abs(Int(source[frame * Self.bands + $0])) < abs(Int(source[frame * Self.bands + $1])) }.prefix(3)
        return (0..<8).map { mask in
            weak.enumerated().reduce(base) { mask & 1 << $1.offset != 0 ? $0 ^ 1 << $1.element : $0 }
        }
    }

    func score(_ start: Int, _ candidate: Int, _ valid: Int) -> Double {
        var sum = 0
        for j in 0..<Self.window where sourceValid[start + j] && masterValid[candidate + j] {
            let s = (start + j) * Self.bands, m = (candidate + j) * Self.bands
            for k in 0..<Self.bands { sum += Int(source[s + k]) * Int(master[m + k]) }
        }
        return Double(sum) / (127 * 127 * Double(valid))
    }

    func locate(_ start: Int) -> (master: Int, score: Double)? {
        let valid = (start..<start + Self.window).filter { sourceValid[$0] }.count
        guard valid >= Self.minValid else { return nil }
        var votes = [Int: Int]()
        for j in 0..<Self.window where sourceValid[start + j] {
            for probe in probes(start + j) {
                let bucket = Int(bucketStart[Int(probe)])..<Int(bucketStart[Int(probe) + 1])
                guard bucket.count <= 512 else { continue }
                for index in bucket {
                    let candidate = Int(bucketFrames[index]) - j
                    if candidate >= 0 && candidate + Self.window <= masterFrames { votes[candidate, default: 0] += 1 }
                }
            }
        }
        var chosen = [Int]()
        for (candidate, count) in votes.sorted(by: { $0.value > $1.value || $0.value == $1.value && $0.key < $1.key }) where count >= 3 {
            if chosen.count == 24 { break }
            if !chosen.contains(where: { abs($0 - candidate) <= 2 }) { chosen.append(candidate) }
        }
        let scored = chosen.map { candidate in
            (max(0, candidate - 2)...min(masterFrames - Self.window, candidate + 2)).map { ($0, score(start, $0, valid)) }.max { $0.1 < $1.1 }!
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }) else { return nil }
        let second = scored.filter { abs($0.0 - best.0) > 5 }.map(\.1).max() ?? 0
        return best.1 >= Self.minScore && best.1 - second >= Self.minMargin ? (best.0, best.1) : nil
    }

    func agreement(_ frames: ClosedRange<Int>, _ offset: Int) -> Double {
        var sum = 0, pairs = 0
        for f in frames.clamped(to: 0...sourceFrames - 1) {
            let m = f + offset
            guard m >= 0 && m < masterFrames && sourceValid[f] && masterValid[m] else { continue }
            for k in 0..<Self.bands { sum += Int(source[f * Self.bands + k]) * Int(master[m * Self.bands + k]) }
            pairs += 1
        }
        return pairs > 0 && pairs * 2 >= frames.count ? Double(sum) / (127 * 127 * Double(pairs)) : 0
    }

    func map(sourceTimecode: Double?, masterTimecode: Double?) -> CutMap {
        guard sourceFrames >= Self.window && masterFrames >= Self.window else {
            return CutMap(segments: [], sourceTimecode: sourceTimecode, masterTimecode: masterTimecode)
        }
        let found = stride(from: 0, through: sourceFrames - Self.window, by: Self.hop).compactMap { start in
            locate(start).map { (source: start, master: $0.master, score: $0.score) }
        }
        var groups = [[(source: Int, master: Int, score: Double)]]()
        for anchor in found {
            if let last = groups.last?.last, abs((anchor.master - anchor.source) - (last.master - last.source)) <= 1,
               anchor.source - last.source <= Self.window {
                groups[groups.count - 1].append(anchor)
            } else {
                groups.append([anchor])
            }
        }
        let frame = FilmFingerprint.frameDuration
        let half = Double(Self.window) / 2
        let segments = groups.filter { $0.count >= Self.minAnchors }.compactMap { group -> CutMap.Segment? in
            let anchors = group.map { CutMap.Anchor(source: (Double($0.source) + half) * frame, master: (Double($0.master) + half) * frame) }
            let draft = CutMap.Segment(sourceStart: 0, sourceEnd: 0, anchors: anchors, score: group.map(\.score).reduce(0, +) / Double(group.count))
            let offset = { (f: Int) in Int((draft.offset(at: (Double(f) + 0.5) * frame) / frame).rounded()) }
            var first = group[0].source, last = group[group.count - 1].source + Self.window - 1
            while first <= last && min(agreement(first...first, offset(first)), agreement(first...first + 6, offset(first))) < Self.minScore { first += 1 }
            while last >= first && min(agreement(last...last, offset(last)), agreement(last - 6...last, offset(last))) < Self.minScore { last -= 1 }
            first += Self.guardFrames
            last -= Self.guardFrames
            guard last - first >= Self.window / 2 else { return nil }
            var segment = draft
            segment.sourceStart = Double(first) * frame
            segment.sourceEnd = Double(last + 1) * frame
            return segment
        }
        return CutMap(segments: segments, sourceTimecode: sourceTimecode, masterTimecode: masterTimecode)
    }
}
