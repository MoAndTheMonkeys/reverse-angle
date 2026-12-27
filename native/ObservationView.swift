import SwiftUI
import AVKit

struct ObservationView: View {
    let folder: URL
    @State private var findings: ObservationAnalysis.Findings?
    @State private var status = Status.idle
    @State private var player: AVPlayer?
    @State private var playing: String?
    @State private var timeMap: ReplayTimeMap?

    enum Status: Equatable {
        case idle, running
        case failed(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Observations").font(.title2.bold())
                    Text("Apple Vision on this device. The video and results stay in this session folder.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if status == .running {
                    ProgressView("Analyzing").controlSize(.small)
                } else {
                    Button(findings == nil ? "Analyze" : "Analyze again") { Task { await run() } }
                }
            }
            if case .failed(let message) = status {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if let player {
                VideoPlayer(player: player).frame(minHeight: 220)
            }
            if let findings {
                results(findings)
            } else if status != .running {
                Text("No observation analysis has run for this session.").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding()
        .task {
            load()
            let session=folder
            timeMap=await Task.detached {
                guard let media=try? MediaManifest.read(session) else{return nil as ReplayTimeMap?}
                let inputs=Layout(folder:session).read()
                guard inputs.damaged.isEmpty else{return nil}
                return ReplayTimeMap(entries:inputs.entries,clock:media.clock)
            }.value
        }
        .onDisappear { player?.pause() }
    }

    private func results(_ f: ObservationAnalysis.Findings) -> some View {
        List {
            Section("Reading these results") {
                ForEach(f.limits, id: \.self) { Text($0).font(.caption) }
                Text("Analysis v\(f.version) · Vision face \(f.models.face), hand \(f.models.hand), body \(f.models.body) · \(f.models.system) · \(f.created.formatted())")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(f.segments) { segment in
                Section(segment.name) {
                    if let failure = segment.failure {
                        Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    } else {
                        Text(coverage(segment)).font(.caption)
                        if segment.unknown.isEmpty && segment.events.isEmpty {
                            Text("No events met a rule.").foregroundStyle(.secondary)
                        }
                        ForEach(segment.unknown) { gap in
                            row(segment.name, at: gap.start) {
                                Text("Unknown · \(clock(gap.start))–\(clock(gap.end)) · \(seconds(gap.end - gap.start))").font(.headline)
                                Text(gap.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(segment.events) { event in
                            row(segment.name, at: event.start) {
                                Text("\(event.kind.title) · \(clock(event.start))–\(clock(event.end)) · \(seconds(event.duration))").font(.headline)
                                Text(bounds(event)).font(.caption)
                                if let map=timeMap {
                                    switch map.movie(event,in:segment) {
                                    case .known(let span):
                                        Text("Film time \(clock(span.lowerBound)) to \(clock(span.upperBound))").font(.caption.monospacedDigit())
                                    case .unknown(let reason):
                                        Text("Film time unknown. \(reason.rawValue)").font(.caption)
                                    }
                                }
                                Text(event.rule).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func row<Content: View>(_ segment: String, at t: Double, @ViewBuilder _ content: () -> Content) -> some View {
        Button { play(segment, at: t) } label: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) { content() }
                Spacer()
                Image(systemName: playing == segment ? "play.circle.fill" : "play.circle")
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func coverage(_ s: ObservationAnalysis.Segment) -> String {
        let c = s.coverage
        return "\(seconds(c.duration)) recorded · \(seconds(c.measured)) measured · \(seconds(c.unknown)) unknown · face visible \(seconds(c.faceVisible)) · face absent \(seconds(c.faceAbsent)) · one frame every \(seconds(s.sampleInterval))"
    }

    private func bounds(_ e: ObservationAnalysis.Event) -> String {
        let start = e.startWithin.map { "began between \(clock($0.start)) and \(clock($0.end))" } ?? "start unknown"
        let end = e.endWithin.map { "ended between \(clock($0.start)) and \(clock($0.end))" } ?? "end unknown"
        let confidence = e.confidence.map { "Vision confidence \(String(format: "%.2f", $0))" } ?? "no Vision confidence for this rule"
        return "\(start) · \(end) · \(e.samples) frames · evidence \(clock(e.evidence.start))–\(clock(e.evidence.end)) · \(confidence)"
    }

    private func clock(_ t: Double) -> String {
        String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60))
    }

    private func seconds(_ t: Double) -> String { String(format: "%.1f s", t) }

    private func load() {
        do { findings = try ObservationAnalysis.load(folder: folder) } catch { status = .failed("The saved analysis could not be read. \(error.localizedDescription)") }
    }

    @MainActor private func run() async {
        status = .running
        do {
            findings = try await ObservationAnalysis.analyze(folder: folder)
            status = .idle
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func play(_ segment: String, at t: Double) {
        if playing != segment {
            player?.pause()
            guard ObservationAnalysis.permitted(in: folder),
                  let media = try? MediaManifest.read(folder),
                  let saved = media.segments.first(where: { $0.stream == .video && $0.file == segment }),
                  let url = try? ObservationAnalysis.file(saved, in: folder) else {
                status = .failed("This clip is unavailable.")
                return
            }
            player = AVPlayer(url: url)
            playing = segment
        }
        player?.seek(to: CMTime(seconds: max(0, t - 2), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player?.play()
    }
}
