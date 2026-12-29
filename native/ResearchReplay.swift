import Foundation
import AVFoundation
import AVKit
import SwiftUI

enum ReplayUnknown:String,Equatable {
    case unanchored="No clock anchor covers this moment."
    case paused="The film was paused here."
    case discontinuity="Playback jumped here."
    case ambiguous="The viewer saw this moment more than once."
    case noMedia="No sealed viewer recording covers this moment."
    case mediaGap="The viewer recording dropped samples here."
    case notRecorded="This stream was not recorded."
}

enum Mapped<Value:Equatable>:Equatable {
    case known(Value)
    case unknown(ReplayUnknown)
    func map<T>(_ transform:(Value)->T)->Mapped<T> {
        switch self {
        case .known(let value): .known(transform(value))
        case .unknown(let reason): .unknown(reason)
        }
    }
}

enum ReplayRefusal:LocalizedError,Equatable {
    case unsigned,wrongMaster,noViewerMedia,unreadable(String)
    var errorDescription:String? {
        switch self {
        case .unsigned: "This screening has no film signature. Replay is unavailable."
        case .wrongMaster: "The open film is not the one this viewer watched. Replay is unavailable."
        case .noViewerMedia: "This session has no sealed viewer recording."
        case .unreadable(let why): "The film could not be read. \(why)"
        }
    }
}

struct ReplayTimeMap {
    struct Span {
        let clock:ClosedRange<Double>
        let movie:ClosedRange<Double>
        func movie(at t:Double)->Double {
            movie.lowerBound+(t-clock.lowerBound)*(movie.upperBound-movie.lowerBound)/(clock.upperBound-clock.lowerBound)
        }
        func clock(at m:Double)->Double {
            clock.lowerBound+(m-movie.lowerBound)*(clock.upperBound-clock.lowerBound)/(movie.upperBound-movie.lowerBound)
        }
    }
    struct Hole {
        let clock:ClosedRange<Double>
        let movie:ClosedRange<Double>?
        let reason:ReplayUnknown
    }
    static let anchorGap=2.5
    static let sameMoment=0.05
    static let breaks:[String:ReplayUnknown]=["pause":.paused,"seek":.discontinuity,"geometry":.discontinuity,"capture.stop":.discontinuity]
    static func reason(_ event:String)->ReplayUnknown? {event.hasPrefix("issue.") ? .paused : breaks[event]}

    let spans:[Span]
    let holes:[Hole]
    let hostOffset:Double

    init(entries:[Entry],clock:MediaManifest.Clock) {
        var anchors=[Anchor](),events=[Event]()
        for entry in entries {
            switch entry {
            case .anchor(let a): anchors.append(a)
            case .event(let e): events.append(e)
            case .reading,.sample,.screen,.light: break
            }
        }
        anchors.sort{$0.clock<$1.clock}
        var spans=[Span](),holes=[Hole]()
        for (a,b) in zip(anchors,anchors.dropFirst()) where b.clock>a.clock {
            let dc=b.clock-a.clock,dm=b.media-a.media
            let cut=events.lazy.filter{a.clock<=$0.clock && $0.clock<b.clock}.compactMap{Self.reason($0.name)}.first
            let drift=abs(dm-dc)>0.15+0.02*dc
            let reason:ReplayUnknown?=cut ?? (dm<=0 ? .discontinuity : drift ? (dm<dc ? .paused : .discontinuity) : dc>Self.anchorGap ? .unanchored : nil)
            if let reason {holes.append(Hole(clock:a.clock...b.clock,movie:dm>0 ? a.media...b.media : nil,reason:reason))}
            else {spans.append(Span(clock:a.clock...b.clock,movie:a.media...b.media))}
        }
        self.spans=spans
        self.holes=holes
        hostOffset=clock.host-clock.uptime
    }

    func movie(uptime t:Double)->Mapped<Double> {
        if let span=spans.first(where:{$0.clock.contains(t)}) {return .known(span.movie(at:t))}
        if let hole=holes.first(where:{$0.clock.contains(t)}) {return .unknown(hole.reason)}
        return .unknown(.unanchored)
    }
    func movie(host:Double)->Mapped<Double> {movie(uptime:host-hostOffset)}
    func movie(uptime range:ClosedRange<Double>)->Mapped<ClosedRange<Double>> {
        switch (movie(uptime:range.lowerBound),movie(uptime:range.upperBound)) {
        case (.unknown(let reason),_),(_,.unknown(let reason)): return .unknown(reason)
        case (.known(let start),.known(let end)):
            if let hole=holes.first(where:{$0.clock.lowerBound<range.upperBound && range.lowerBound<$0.clock.upperBound}) {return .unknown(hole.reason)}
            return start<=end ? .known(start...end) : .unknown(.discontinuity)
        }
    }
    func movie(_ event:ObservationAnalysis.Event,in segment:ObservationAnalysis.Segment)->Mapped<ClosedRange<Double>> {
        guard event.end>=event.start else{return .unknown(.discontinuity)}
        let start=segment.hostStart+event.start-hostOffset
        return movie(uptime:start...(start+event.end-event.start))
    }
    func uptime(movie m:Double)->Mapped<Double> {
        let found=spans.filter{$0.movie.contains(m)}.map{$0.clock(at:m)}
        if let first=found.first {
            return found.allSatisfy{abs($0-first)<Self.sameMoment} ? .known(first) : .unknown(.ambiguous)
        }
        if let hole=holes.first(where:{$0.movie?.contains(m)==true}) {return .unknown(hole.reason)}
        return .unknown(.unanchored)
    }
    func host(movie m:Double)->Mapped<Double> {uptime(movie:m).map{$0+hostOffset}}
}

struct ReplayPlan {
    struct Located:Equatable {
        let file:URL
        let offset:Double
    }
    struct Cue:Equatable {
        let movie:Double
        let video:Mapped<Located>
        let audio:Mapped<Located>
    }
    let map:ReplayTimeMap
    let media:MediaManifest
    let folder:URL

    init(entries:[Entry],media:MediaManifest,folder:URL) {
        map=ReplayTimeMap(entries:entries,clock:media.clock)
        self.media=media
        self.folder=folder
    }
    static func open(folder:URL,master:URL,signature:String?) throws -> ReplayPlan {
        guard let signature else{throw ReplayRefusal.unsigned}
        let found:String
        do {found=try identity(master)} catch {throw ReplayRefusal.unreadable(error.localizedDescription)}
        guard found==signature else{throw ReplayRefusal.wrongMaster}
        let layout=Layout(folder:folder)
        guard let session=try? layout.load(),session.keepUntil.map({$0>Date()}) ?? true,
              var media=try? MediaManifest.read(folder) else{throw ReplayRefusal.noViewerMedia}
        media.segments.removeAll{ s in
            let consent=s.stream == .video ? session.video:session.audio
            let partial=session.stage == .interrupted && s.status == .interrupted
            return !consent || (!partial && s.status != .sealed) || s.verifiedFile(in:folder)==nil
        }
        guard !media.segments.isEmpty else{throw ReplayRefusal.noViewerMedia}
        return ReplayPlan(entries:layout.read().entries,media:media,folder:folder)
    }
    func locate(_ stream:MediaStream,host:Double)->Mapped<Located> {
        guard media.streams.contains(stream) else{return .unknown(.notRecorded)}
        if media.gaps.contains(where:{$0.stream==stream && $0.from<=host && host<=$0.to}) {return .unknown(.mediaGap)}
        guard let s=media.segments.first(where:{$0.stream==stream && ($0.status == .sealed || $0.status == .interrupted) && $0.first<=host && host<=$0.last}) else{return .unknown(.noMedia)}
        return .known(Located(file:folder.appendingPathComponent(s.file),offset:host-s.first))
    }
    func cue(movie:Double)->Cue {
        switch map.host(movie:movie) {
        case .unknown(let reason): Cue(movie:movie,video:.unknown(reason),audio:.unknown(reason))
        case .known(let host): Cue(movie:movie,video:locate(.video,host:host),audio:locate(.audio,host:host))
        }
    }
}

@MainActor final class ReplayDeck:ObservableObject {
    let plan:ReplayPlan
    let video=AVPlayer()
    let audio=AVPlayer()
    @Published private(set) var cue:ReplayPlan.Cue?
    @Published var viewerSound=false {didSet {audio.isMuted = !viewerSound}}
    private var loaded=[MediaStream:URL]()
    private var seeking=Set<MediaStream>()
    private var left=false

    init(_ plan:ReplayPlan) {
        self.plan=plan
        video.isMuted=true
        audio.isMuted=true
        video.actionAtItemEnd = .pause
        audio.actionAtItemEnd = .pause
    }
    func follow(movie:Double,playing:Bool) {
        guard !left else{return}
        let next=plan.cue(movie:movie)
        cue=next
        drive(video,.video,next.video,playing)
        drive(audio,.audio,next.audio,playing)
    }
    private func drive(_ player:AVPlayer,_ stream:MediaStream,_ place:Mapped<ReplayPlan.Located>,_ playing:Bool) {
        guard case .known(let at)=place else{player.pause();return}
        if loaded[stream] != at.file {
            player.replaceCurrentItem(with:AVPlayerItem(url:at.file))
            loaded[stream]=at.file
            seeking.remove(stream)
        }
        let drift=abs(player.currentTime().seconds-at.offset)
        if !seeking.contains(stream) && !(drift<=(playing ? 0.2 : 0.04)) {
            seeking.insert(stream)
            player.seek(to:CMTime(seconds:at.offset,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero){ [weak self] _ in
                DispatchQueue.main.async {MainActor.assumeIsolated {_ = self?.seeking.remove(stream)}}
            }
        }
        if playing {player.play()} else {player.pause()}
    }
    func stop() {
        left=true
        for player in [video,audio] {
            player.pause()
            player.replaceCurrentItem(with:nil)
        }
        loaded=[:]
        seeking=[]
        cue=nil
    }
}

struct ResearchReplay:View {
    @ObservedObject var run:Screening
    @State private var deck:ReplayDeck?
    @State private var refusal:String?

    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("Viewer replay").font(.headline)
            if let deck {ReplayDeckView(deck:deck)}
            else if let refusal {Label(refusal,systemImage:"exclamationmark.triangle").foregroundStyle(.secondary)}
            else {ProgressView()}
        }
        .task(id:run.report.id) {await open()}
        .onChange(of:run.elapsed){ _,t in deck?.follow(movie:t,playing:!run.paused) }
        .onChange(of:run.paused){ _,paused in deck?.follow(movie:run.elapsed,playing:!paused) }
        .onDisappear {
            deck?.stop()
            deck=nil
        }
    }
    private func open() async {
        deck?.stop()
        deck=nil
        refusal=nil
        guard let folder=run.store?.layout(run.report.id).folder else{refusal="This screening has no saved session.";return}
        let master=run.movieURL,signature=run.report.signature
        let result=await Task.detached{Result{try ReplayPlan.open(folder:folder,master:master,signature:signature)}}.value
        guard !Task.isCancelled else{return}
        switch result {
        case .success(let plan):
            let opened=ReplayDeck(plan)
            opened.follow(movie:run.elapsed,playing:!run.paused)
            deck=opened
        case .failure(let error):
            refusal=error.localizedDescription
        }
    }
}

private struct ReplayDeckView:View {
    @ObservedObject var deck:ReplayDeck
    private var recordedVideo:Bool {deck.plan.media.streams.contains(.video)}
    private var recordedAudio:Bool {deck.plan.media.streams.contains(.audio)}

    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            if recordedVideo {
                VideoPlayer(player:deck.video)
                    .allowsHitTesting(false)
                    .frame(minHeight:180)
                    .overlay {
                        if case .unknown(let reason)=deck.cue?.video {
                            Text("Unknown. \(reason.rawValue)").padding(8).background(.black.opacity(0.75)).foregroundStyle(.white)
                        }
                    }
            }
            if recordedAudio {
                Toggle(isOn:$deck.viewerSound) {
                    Label(deck.viewerSound ? "Viewer sound on" : "Viewer sound off",systemImage:deck.viewerSound ? "speaker.wave.2.fill" : "speaker.slash.fill")
                }
                if case .unknown(let reason)=deck.cue?.audio {Text("Viewer sound unknown. \(reason.rawValue)").font(.caption).foregroundStyle(.secondary)}
            }else{
                Text("No viewer sound was recorded.").font(.caption).foregroundStyle(.secondary)
            }
            if deck.cue==nil {Text("Move the playhead to replay the viewer.").font(.caption).foregroundStyle(.secondary)}
        }
    }
}
