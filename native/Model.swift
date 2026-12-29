import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import CryptoKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

func identity(_ url:URL) throws -> String {
    let f=try FileHandle(forReadingFrom:url)
    defer {try? f.close()}
    let length=try f.seekToEnd()
    var hash=SHA256()
    hash.update(data:Data(String(length).utf8))
    for offset in [0,length/2,length-min(length,65536)] {
        try f.seek(toOffset:offset)
        hash.update(data:try f.read(upToCount:65536) ?? Data())
    }
    return hash.finalize().map{String(format:"%02x",$0)}.joined()
}

func middle(_ xs:[Double]) -> Double {
    let s=xs.sorted()
    return s.isEmpty ? 0 : (s[(s.count-1)/2]+s[s.count/2])/2
}
struct Point:Codable {
    let x,y:Double
    var inside:Bool { (0...1).contains(x) && (0...1).contains(y) }
}
struct Sample:Codable {
    let t:Double
    var point:Point?
    let mouth,brow,yaw,pitch:Double?
    var across:Double?=nil
    var side:Double? {point?.x ?? across}
}
struct Moment:Codable, Identifiable, Equatable {
    let time:Double
    let signal:String
    var note=""
    var id:Double {time}
}
struct Calibration {
    static let path:[Point]=[(0.5,0.5),(0.12,0.19),(0.85,0.76),(0.52,0.86),(0.11,0.78),
        (0.86,0.16),(0.5,0.12),(0.12,0.49),(0.9,0.52),
        (0.26,0.28),(0.73,0.68),(0.72,0.29),(0.27,0.7)].map{Point(x:$0.0,y:$0.1)}
    static let step=1.35
    static let fitting=0..<9
    static let checks=9..<path.count
    static func showsInstruction(targetY:Double,height:Double)->Bool {targetY+34<height-86}
    func hold(at progress:Double,closing:Bool)->Bool {
        let index=Int(progress)+(closing ? Self.checks.lowerBound:0)
        return groups.indices.contains(index) && progress-floor(progress)>=0.9 && groups[index].count<4
    }
    func predictors(_ f:[Double])->[Double] {
        #if os(iOS)
        return [f[0],f[1],0,0,0,0]
        #else
        return f
        #endif
    }
    var groups=Array(repeating:[Reading](),count:13)
    var model=[Double]()
    var center=[Double]()
    var depth=0.0
    mutating func collect(_ r:Reading,_ i:Int){
        guard r.tracked,!r.closed,r.features.count==6,r.features.allSatisfy({$0.isFinite}),groups.indices.contains(i) else{return}
        groups[i].append(r)
    }
    mutating func fit(){
        var rows=[Double]()
        for i in Self.fitting where groups[i].count>=4 {
            rows += predictors((0..<6).map{j in middle(groups[i].map{$0.features[j]})})
            rows += [Self.path[i].x,Self.path[i].y]
        }
        guard rows.count>=64 else{return}
        let train=groups[Self.fitting].flatMap{$0}
        center=(0..<6).map{j in middle(train.map{$0.features[j]})}
        depth=middle(train.map{$0.depth})
        var m=[Double](repeating:0,count:26)
        if ra_fit(rows,Int32(rows.count/8),&m)==1 {model=m}
    }
    func estimate(_ r:Reading)->Point? {
        guard !model.isEmpty,r.tracked,!r.closed,r.features.count==6,
              r.features.allSatisfy({$0.isFinite}),depth>0, abs(r.depth/depth-1)<0.22,
              abs(r.features[2]-center[2])<0.4,abs(r.features[3]-center[3])<0.35,
              abs(r.features[4]-center[4])<0.10,abs(r.features[5]-center[5])<0.10 else{return nil}
        var v=[0.0,0.0]
        ra_gaze(model,predictors(r.features),&v)
        return Point(x:v[0],y:v[1])
    }
    // One light against the rule for both axes. No distance means it was missed.
    private func distance(_ i:Int,_ points:[Point],_ aspect:Double)->Double? {
        let p=Self.path[i]
        guard middle(points.map{abs($0.x-p.x)})<=0.12,
              middle(points.map{abs($0.y-p.y)})<=0.16 else{return nil}
        return middle(points.map{hypot($0.x-p.x,($0.y-p.y)/aspect)})
    }
    func check(aspect:Double)->Double? {
        var errors=[Double]()
        for i in Self.checks {
            let points=groups[i].compactMap(estimate)
            guard points.count>=4,let e=distance(i,points,aspect) else{return nil}
            errors.append(e)
        }
        return errors.max()
    }
    func across()->Double? {
        var errors=[Double]()
        for i in Self.checks {
            let e=groups[i].compactMap(estimate).map{abs($0.x-Self.path[i].x)}
            guard e.count>=4 else{return nil}
            errors.append(middle(e))
        }
        return errors.max()
    }
    // The closing check may stop halfway. A light that was already missed still counts against it,
    // and so does a finished light without enough usable readings.
    func missedCheck(finished:Int,full:Bool,aspect:Double)->Bool {
        Self.checks.contains{i in
            let points=groups[i].compactMap(estimate)
            guard points.count>=4 else{return i<Self.checks.lowerBound+finished}
            return full ? !Report.within(distance(i,points,aspect)):!Report.within(middle(points.map{abs($0.x-Self.path[i].x)}))
        }
    }
}

struct Report:Codable,Identifiable {
    let id:UUID
    init(id:UUID,title:String,camera:String) {
        self.id=id;self.title=title;self.camera=camera
    }
    var title:String
    var signature:String?
    var streamID:String?
    var series:[Double?]?
    var made=Date()
    var camera:String
    var duration=0.0 {didSet {support=nil;sideSupport=nil}}
    var aspect=16.0/9
    var startError:Double?
    var endError:Double?
    var startAcross:Double?
    var endAcross:Double?
    // Set when a closing check ran and was not passed, or stopped after a missed light. Only a later pass clears it.
    var closingMissed:Bool?
    var invalidated=false
    var complete=false
    var samples=[Sample]() {didSet {support=nil;sideSupport=nil}}
    var moments=[Moment]()
    var recall=""
    var feeling="Skip"
    var submitted=false
    private var support:EyeTime?=nil
    private var sideSupport:EyeTime?=nil
    private var savedOn=0.0,savedOff=0.0,savedUnknown=0.0
    enum EyeStatus:String,Codable {case checked,leftRight="left and right",unchecked,leftRightUnchecked="left and right, unchecked",unknown}
    // Travels with every copy, so a list without samples and a reader of the JSON know what the positions are worth.
    private(set) var eyeStatus:EyeStatus?
    enum CodingKeys:String,CodingKey {
        case id,title,signature,streamID,series,made,camera,duration,aspect,startError,endError,startAcross,endAcross,closingMissed,invalidated,complete
        case samples,moments,recall,feeling,submitted,faceSeconds,info
        case savedOn="on",savedOff="off",savedUnknown="unknown",eyeStatus="eyes"
    }
    var faceSeconds=0.0
    var info=""
    mutating func record(_ issue:String) {
        if !info.contains(issue) {info += (info.isEmpty ? "" : " ") + issue}
    }
    static let minimumCoverage=0.70
    static let tolerance=0.12
    // On lights and faces at known places, 8 of 10 moments fell within each reach alone, and 6 of 10 within both. See docs/DETAILS.md.
    static let reach=Point(x:0.19,y:0.18)
    // A replay knows what comes next, so the middle of half a second around the moment steadies the mark without delay.
    static let steady=0.5
    private struct EyeTime {
        var on=0.0,off=0.0
        init(_ samples:[Sample],duration:Double,sides:Bool=false) {
            guard duration.isFinite,duration>0,!samples.isEmpty else{return}
            var data=[Double]()
            data.reserveCapacity(3*samples.count)
            var last = -1.0
            for s in samples {
                guard s.t>=0,s.t<duration,s.t>last else{return}
                last=s.t
                let p=sides ? s.side.map{Point(x:$0,y:0.5)}:s.point
                if let p, !p.x.isFinite || !p.y.isFinite {return}
                data += [s.t,p?.x ?? .nan,p?.y ?? .nan]
            }
            var totals=[0.0,0.0,0.0]
            ra_stats(data,Int32(samples.count),duration,&totals)
            on=totals[0];off=totals[1]
        }
    }
    private struct Eyes {
        let full,checked:Bool
        let time:EyeTime
        var seconds:Double {time.on+time.off}
    }
    // A missing closing check leaves the positions unchecked. A failed one hides them.
    private var eyes:Eyes? {
        guard whole else{return nil}
        func enough(full:Bool,checked:Bool)->Eyes? {
            let time=full ? support ?? EyeTime(samples,duration:duration):sideSupport ?? EyeTime(samples,duration:duration,sides:true)
            let found=Eyes(full:full,checked:checked,time:time)
            return found.seconds>=Self.minimumCoverage*duration ? found:nil
        }
        let start=Self.within(startError),across=Self.within(startAcross)
        if start,Self.within(endError),let found=enough(full:true,checked:true) {return found}
        if across,Self.within(endAcross),let found=enough(full:false,checked:true) {return found}
        guard endError==nil,endAcross==nil,closingMissed != true else{return nil}
        if start,let found=enough(full:true,checked:false) {return found}
        return across ? enough(full:false,checked:false):nil
    }
    private var whole:Bool {complete && !invalidated && camera != "Off" && duration.isFinite && duration>0}
    static func within(_ error:Double?)->Bool {error.map{(0...tolerance).contains($0)} ?? false}
    private var counted:EyeTime? {eyes.flatMap{$0.full && $0.checked ? $0.time:nil}}
    var gaze:Bool {counted != nil}
    var sides:Bool {eyes.map{!$0.full && $0.checked} ?? false}
    var placed:Bool {eyes != nil}
    var pointed:Bool {eyes?.full ?? false}
    var unchecked:Bool {eyes.map{!$0.checked} ?? false}
    var placedSeconds:Double {eyes?.seconds ?? 0}
    var on:Double {counted?.on ?? 0}
    var off:Double {counted?.off ?? 0}
    var unknown:Double {max(0,duration-on-off)}
    // The checks that ran were passed, so what is missing is readings.
    var scarce:Bool {whole && opened && closingMissed != true && !placed && (endError==nil && endAcross==nil || Self.within(endError) || Self.within(endAcross))}
    var opened:Bool {Self.within(startError) || Self.within(startAcross)}
    // Reports saved before unchecked positions were kept hold none, while their journal still does.
    var lostUnchecked:Bool {
        whole && endError==nil && endAcross==nil && closingMissed != true && opened
            && !samples.isEmpty && samples.allSatisfy{$0.side==nil}
    }
    func reviewed()->Report {
        var r=self
        let eyes=eyes,none=EyeTime([],duration:duration)
        if eyes?.full != true && samples.contains(where:{$0.side != nil}) {
            r.samples=samples.map{s in
                var s=s
                s.across=eyes==nil ? nil:s.side
                s.point=nil
                return s
            }
        }
        r.support=eyes.flatMap{$0.full ? $0.time:nil} ?? none
        r.sideSupport=eyes.flatMap{$0.full ? nil:$0.time} ?? none
        r.eyeStatus=eyes.map{$0.full ? ($0.checked ? .checked:.unchecked):$0.checked ? .leftRight:.leftRightUnchecked} ?? .unknown
        r.savedOn=r.on;r.savedOff=r.off;r.savedUnknown=r.unknown
        return r
    }
    mutating func analyze(){
        self=reviewed()
        var bins=[Int:[Sample]]()
        faceSeconds=0
        for (i,s) in samples.enumerated(){
            let next=i+1<samples.count ? samples[i+1].t : duration
            if s.yaw != nil {
                faceSeconds += ra_sample_duration(s.t,next)
                bins[Int(s.t),default:[]].append(s)
            }
        }
        let count=min(1000,max(1,Int(ceil(duration*2))))
        let baseline=middle(samples.compactMap(\.mouth))
        let scale=camera.contains("Vision") ? 0.12 : 0.6
        var timeline=[Double?](repeating:nil,count:count)
        for s in samples {
            if let v=s.mouth, duration>0 {
                let i=min(count-1,max(0,Int(s.t/duration*Double(count))))
                timeline[i]=max(timeline[i] ?? 0,min(1,abs(v-baseline)/scale))
            }
        }
        series=timeline
        var candidates=[(Double,Moment)]()
        for (t,b) in bins where t>=3 && b.count>=5 {
            let before=(t-3..<t).compactMap{bins[$0]}
            guard before.count==3,before.allSatisfy({$0.count>=5}) else{continue}
            let prior=before.flatMap{$0}
            let yaw=Movement.head.change(b,from:prior,camera:camera)
            let change=Movement.mouth.change(b,from:prior,camera:camera)
            if max(change,yaw)>=1 {
                candidates.append((max(change,yaw),Moment(time:Double(t),signal:(change>yaw ? Movement.mouth:.head).rawValue)))
            }
        }
        moments=[]
        for (_,m) in candidates.sorted(by:{$0.0>$1.0}) where moments.allSatisfy({abs($0.time-m.time)>=8}){
            moments.append(m)
            if moments.count==5 {break}
        }
        moments.sort{$0.time<$1.time}
    }
    func at(_ time:Double)->Sample?{
        var l=0,r=samples.count
        while l<r {let m=(l+r)/2;if samples[m].t<=time {l=m+1}else{r=m}}
        guard l>0,time<duration,time<samples[l-1].t+0.2 else{return nil}
        var sample=samples[l-1]
        if !pointed {
            sample.across=placed ? sample.side:nil
            sample.point=nil
        }
        return sample
    }
    private func around<T>(_ time:Double,_ value:(Sample)->T?)->[T] {
        var l=0,r=samples.count
        while l<r {let m=(l+r)/2;if samples[m].t<=time {l=m+1}else{r=m}}
        func gather(_ order:some Sequence<Int>)->[T] {
            var out=[T]()
            for i in order {
                guard abs(time-samples[i].t)<=Self.steady/2,let v=value(samples[i]) else{break}
                out.append(v)
            }
            return out
        }
        return gather((0..<l).reversed())+gather(l..<samples.count)
    }
    func smoothed(_ time:Double)->Point? {
        guard let latest=at(time)?.point else{return nil}
        let near=around(time,\.point)
        return Point(x:Self.settled(near.map(\.x),latest.x,Self.reach.x),y:Self.settled(near.map(\.y),latest.y,Self.reach.y))
    }
    func smoothedSide(_ time:Double)->Double? {
        guard let latest=at(time)?.side else{return nil}
        let near=around(time,\.side)
        return Self.settled(near,latest,Self.reach.x)
    }
    // Halfway through a jump the median falls between the two places, where nobody looked. The reading itself stands then.
    private static func settled(_ near:[Double],_ latest:Double,_ reach:Double)->Double {
        guard !near.isEmpty else{return latest}
        let steady=middle(near)
        return near.contains{abs($0-steady)<=reach/2} ? steady:latest
    }
}

struct Export:FileDocument,Sendable {
    static var readableContentTypes:[UTType]{[.json]}
    var bytes:Data
    init(_ report:Report) throws {
        let encoder=JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        bytes=try encoder.encode(report.reviewed())
    }
    init(configuration:ReadConfiguration) throws {bytes=configuration.file.regularFileContents ?? Data()}
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper {FileWrapper(regularFileWithContents:bytes)}
}

enum Phase {case home,preparing,placing,opening,film,offer,closing,review,done}
enum TestIssue {
    case opening, tracking, closing, geometry, checkpoint, coverage
}
private extension Sample {
    func measured(until time:Double)->Double {
        point == nil ? 0 : ra_sample_duration(t,time)
    }
}
@MainActor final class Screening:ObservableObject {
    #if os(iOS)
    @Published var remote:FrameRoom?
    @Published var remoteReady=false
    @Published var linkText=""
    func browse(){
        guard let url=URL(string:linkText.trimmingCharacters(in:.whitespacesAndNewlines)),FrameRoom.allowed(url) else{
            status="Enter a valid HTTPS Frame.io share.";return
        }
        let room=FrameRoom(url)
        remoteReady=false
        status="Open the film. Wait for its length to appear."
        room.changed={ [weak self,weak room] in
            guard let self,let room else{return}
            self.remoteReady=room.ready
            self.status=room.ready ? "Frame.io ready" : "Waiting for the selected cut"
        }
        room.ended={ [weak self] in self?.endMovie() }
        room.failure={ [weak self] text in
            guard let self else{return}
            if self.phase == .home {self.status=text;self.remoteReady=false}
            else {self.failure(text)}
        }
        remote=room
    }
    func beginStream(_ room:FrameRoom) {
        guard room.ready,room.seconds>0 else{return}
        room.locked=true;room.rewind()
        let request=UUID()
        token=request
        phase = .preparing;status="Preparing the screening…"
        calibration=Calibration();readings=[];retried=false
        Task { @MainActor [self] in
            let chosen=inputs
            if chosen.camera {
                let allowed=await AVCaptureDevice.requestAccess(for:.video)
                guard request==token else{return}
                if !allowed {home();status="Camera access denied.";return}
            }
            guard request==token else{return}
            do{
                try AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
                try AVAudioSession.sharedInstance().setActive(true)
            }catch{home();status=error.localizedDescription;return}
            UIApplication.shared.isIdleTimerDisabled=true
            duration=room.seconds;elapsed=0;paused=false
            report=Report(id:UUID(),title:"Frame.io screening",camera:chosen.measure ? Sensor.label:"Off")
            report.streamID=SHA256.hash(data:Data(room.asset.utf8)).map{String(format:"%02x",$0)}.joined()
            report.aspect=room.aspect
            do{try record()}catch{home();status=error.localizedDescription;return}
            tick=Timer.scheduledTimer(withTimeInterval:1.0/30,repeats:true){[weak self] _ in MainActor.assumeIsolated {self?.update()}}
            if chosen.measure {place();sensor.start()}
            else {startMedia(chosen);play()}
        }
    }
    #endif
    @Published var phase=Phase.home
    @Published var report=Report(id:UUID(),title:"",camera:"")
    @Published var consent=false {didSet {if !consent {diagnosticTest=false} else if alwaysDiagnostic {diagnosticTest=true}}}
    @Published var diagnosticTest=false
    @Published var recordVideo=false
    @Published var recordAudio=false
    @Published var transferConsent=false
    @Published var analyzeVideo=false
    @Published var guestDays=7
    @Published var studyCode="" {didSet {remember()}}
    @Published var cutCode="" {didSet {remember()}}
    @Published var siteCode="" {didSet {remember()}}
    @Published var participantCode=""
    @Published var receipt=""
    @Published private(set) var issue:TestIssue?
    private var lastEstimate=0.0
    private var measuredSeconds=0.0
    static let trackingTimeout=5.0

    @discardableResult private func prompt(_ problem:TestIssue)->Bool {
        guard diagnosticTest,consent,capturing else{return false}
        if problem == .checkpoint && phase != .film {return false}
        if phase == .film {
            #if os(iOS)
            remote?.pause()
            #endif
            player.pause()
            paused=true
        }
        if issue != .geometry {issue=problem}
        if problem == .closing {report.closingMissed=true}
        log("issue.\(problem)")
        return true
    }
    func checkTracking(at time:Double){
        guard diagnosticTest,consent,capturing,phase == .film,issue==nil,!report.invalidated else{return}
        let measured=measuredSeconds+(readings.last?.measured(until:time) ?? 0)
        if measured+max(0,duration-time)<Report.minimumCoverage*duration {
            report.invalidated=true
            report.record("Too many gaps for eye tracking at \(Int(time)) seconds.")
            prompt(.coverage)
        }else if time-lastEstimate>=Self.trackingTimeout {
            report.record("Eye tracking paused at \(Int(time)) seconds.")
            prompt(.tracking)
        }
    }
    func resumeTest(){
        guard phase == .film,issue == .tracking || issue == .checkpoint || issue == .coverage else{return}
        lastEstimate=elapsed
        issue=nil
        paused=false
        if placement != nil {return}
        log("resume")
        #if os(iOS)
        if let room=remote {room.play();return}
        #endif
        player.play()
    }
    func retryCheck(){
        guard issue == .opening || issue == .closing else{return}
        if phase == .opening {
            calibration=Calibration()
            report.startError=nil;report.startAcross=nil
        }else{
            for i in 9..<13 {calibration.groups[i]=[]}
            report.endError=nil;report.endAcross=nil
        }
        started=0;warmup=now;progress=0
        issue=nil
        log("retry")
    }
    @Published var status=""
    @Published var elapsed=0.0
    @Published var duration=24.0
    @Published var paused=false
    @Published var progress=0.0
    @Published var source:URL?
    @Published var history=[Report]()
    @Published var showGaze=true
    @Published var message=""
    let player=AVPlayer()
    let sensor=Sensor()
    let chime=Chime()
    let mirror=LivePicture()
    @Published private(set) var placement:Placement?
    private(set) var neutral:HeadPlace?
    private var rung = -1
    private var lastScreen:ScreenPlace?
    // Only the iPad knows where its camera sits beside the glass. A Mac leaves this unknown.
    var screenPlace:(_ aspect:Double,_ clock:Double)->ScreenPlace?={_,_ in nil}
    private var poses=[EyeTest.Key.PoseAt]()
    // A session with the test film's answers beside it can be scored and revealed on this device.
    var eyeKey:EyeTest.Key? {EyeTest.key(beside:movieURL)}
    let media=MediaSession()
    private var mediaSource:MediaCapturing?
    var inputs:CaptureInputs {CaptureInputs(measure:consent,video:recordVideo,audio:recordAudio)}
    var readings=[Sample]()
    var calibration=Calibration()
    var ended:NSObjectProtocol?
    var failedItem:NSObjectProtocol?
    var tick:Timer?
    var started=0.0
    private var waitingSince:Double?
    @Published private(set) var needsPosition=false
    var warmup=0.0
    var retried=false
    let store:SessionStore?
    private(set) var recorder:Recorder?
    private(set) var captureStopped=false
    @Published private(set) var sealing=Set<UUID>()
    @Published private(set) var recovering=Set<UUID>()
    @Published private(set) var unrecovered=[UUID:String]()
    @Published private(set) var opening:UUID?
    @Published private(set) var stopped=""
    @Published private(set) var departing=false
    private(set) var recovery:Task<Void,Never>?
    private var kept=[UUID:Recorder]()
    private var waiters=[CheckedContinuation<Void,Never>]()
    private var remembered:Codes?
    private var journalWarned=false
    private var notesWarned=false
    private static let open=NSHashTable<Screening>.weakObjects()
    static var rooms:[Screening] {open.allObjects}
    private var notes:(id:UUID,moments:[Moment])?
    @Published private(set) var notesDirty=false
    @Published private(set) var notesStatus=""
    var saving:Bool {sealing.contains(report.id)}
    nonisolated static let cameraStopped="The camera stopped."
    nonisolated static let faults=["Journal write failed.","Media recording failed."]
    private var lastAnchor = -1.0
    private var seekID=0
    private var seeking=false
    func leave(){
        save()
        interrupt("The app was closed during the film. Partial results only.")
        flushWrites()
        for recorder in kept.values {recorder.waitUntilKept()}
        store?.finishErasing()
        stop()
    }
    func interrupt(_ why:String){
        switch phase {
        case .preparing,.placing,.opening: home()
        case .offer: skipCheck()
        case .closing where !diagnosticTest: skipCheck()
        case .film,.closing: failure(why)
        case .home,.review,.done: break
        }
    }
    func settled() async {
        if sealing.isEmpty {return}
        await withCheckedContinuation{waiters.append($0)}
    }
    private func settle(_ id:UUID){
        sealing.remove(id)
        kept[id]=nil
        guard sealing.isEmpty else{return}
        let waiting=waiters
        waiters=[]
        for waiter in waiting {waiter.resume()}
    }
    private func notesHeld()->Bool {
        save()
        guard notesDirty,!saving,!notesWarned else{return false}
        notesWarned=true
        message=notesStatus+" Quit again to leave without them."
        return true
    }
    static func depart(_ rooms:[Screening],then:@escaping ()->Void)->Departure {
        if rooms.contains(where:{$0.notesHeld()}) {return .stay}
        for room in rooms {
            room.interrupt("The app was quit during the film. Partial results only.")
            room.message=""
        }
        let busy=rooms.filter{!$0.sealing.isEmpty}
        guard !busy.isEmpty else{return .now}
        for room in busy {room.departing=true}
        Task { @MainActor in
            for room in busy {await room.settled()}
            then()
        }
        return .wait
    }
    private func remember(){
        let codes=Codes(study:studyCode,cut:cutCode,site:siteCode)
        guard let store,let remembered,codes != remembered,(try? store.remember(codes)) != nil else{return}
        self.remembered=codes
    }
    private func repair(){
        guard let store else{return}
        let waiting=store.unfinished(),earlier=recovery
        recovering.formUnion(waiting)
        for id in waiting {unrecovered[id]=nil}
        recovery=Task { @MainActor [weak self] in
            await earlier?.value
            await Task.detached(priority:.utility){store.purge()}.value
            self?.history=store.reports()
            for id in waiting {
                let problem=await Task.detached(priority:.utility){ () -> String? in
                    do {try await store.repair(id);return nil} catch {return error.localizedDescription}
                }.value
                guard let self else{continue}
                if store.ids().contains(id) {unrecovered[id]=problem}
                recovering.remove(id)
                history=store.reports()
            }
        }
    }
    func geometryChanged(){
        log("geometry")
        if guestCheck {skipCheck();return}
        if phase == .placing || phase == .opening {calibration=Calibration();place()}
        if (phase == .film || phase == .closing) && capturing {
            report.invalidated=true
            report.record("Picture geometry changed. Eye tracking unavailable.")
            prompt(.geometry)
        }
    }
    var bounds=CGSize.zero
    var securityURL:URL?
    var token=UUID()
    let demo=Bundle.main.url(forResource:"rehearsal",withExtension:"mp4") ?? Bundle.main.bundleURL.appendingPathComponent("rehearsal.mp4")
    var now:Double {ProcessInfo.processInfo.systemUptime}
    var fixture=false
    var scrubbing=false
    var movieURL:URL {source ?? demo}
    var filmName:String {source?.lastPathComponent ?? "24-second light test"}
    private(set) var alwaysDiagnostic=false
    // One device used for both sides: capture as the viewer, then the reveal in the same app. Set once with --developer.
    @Published private(set) var developer=false
    private(set) var library=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
    private var settings=UserDefaults.standard
    struct Film:Identifiable {
        let url:URL,scored:Bool
        var id:URL {url}
        var name:String {url.deletingPathExtension().lastPathComponent}
    }
    func films()->[Film] {
        let found=(try? FileManager.default.contentsOfDirectory(at:library,includingPropertiesForKeys:nil)) ?? []
        return found.filter{Reveal.plays($0)}.sorted{$0.lastPathComponent<$1.lastPathComponent}.map{Film(url:$0,scored:EyeTest.key(beside:$0) != nil)}
    }
    func chosen(_ film:Film)->Bool {film.url.lastPathComponent==movieURL.lastPathComponent}
    // What the developer records when testing on themselves. A guest's page never reads it.
    enum OwnChoice:String,CaseIterable,Identifiable {
        case eyes="Eye tracking and movement",video="Video of me",voice="My voice",analysis="Analyze my video on this device"
        var id:String {rawValue}
    }
    @Published private(set) var own:Set<OwnChoice>=[.eyes,.video]
    func own(_ choice:OwnChoice,_ on:Bool){
        if on {own.insert(choice)} else {own.remove(choice)}
        if choice == .analysis && on {own.insert(.video)}
        if choice == .video && !on {own.remove(.analysis)}
        settings.set(OwnChoice.allCases.filter(own.contains).map(\.rawValue),forKey:"developer.choices")
    }
    func chooseOwn(){
        guard developer,phase == .home else{return}
        consent=own.contains(.eyes);recordVideo=own.contains(.video);recordAudio=own.contains(.voice);analyzeVideo=own.contains(.analysis)
        transferConsent=false
    }
    func forgetChoices(){
        consent=false;recordVideo=false;recordAudio=false;analyzeVideo=false;transferConsent=false
    }
    func pick(_ film:URL){choose(film);settings.set(film.lastPathComponent,forKey:"developer.film")}
    var keeps:Bool {diagnosticTest || developer}
    func prepare(_ arguments:[String],documents:URL=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0],settings:UserDefaults = .standard){
        alwaysDiagnostic=arguments.contains("--diagnostic")
        library=documents;self.settings=settings
        if arguments.contains("--developer") {settings.set(true,forKey:"developer")}
        if arguments.contains("--viewer") {settings.set(false,forKey:"developer")}
        developer=settings.bool(forKey:"developer")
        if let kept=settings.stringArray(forKey:"developer.choices") {own=Set(kept.compactMap(OwnChoice.init))}
        let asked=arguments.firstIndex(of:"--film").flatMap{arguments.indices.contains($0+1) ? arguments[$0+1]:nil}
        guard let name=asked ?? (developer ? settings.string(forKey:"developer.film") ?? films().first(where:\.scored)?.url.lastPathComponent:nil) else{return}
        let film=name.hasPrefix("/") ? URL(fileURLWithPath:name):documents.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath:film.path) {choose(film)}
    }
    var cameraActive:Bool {report.camera != "Off"}
    var capturing:Bool {cameraActive && !captureStopped}
    convenience init(){self.init(store:.standard)}
    init(store:SessionStore?){
        self.store=store
        try? store?.secure()
        history=store?.reports() ?? []
        let codes=store?.codes() ?? Codes()
        studyCode=codes.study;cutCode=codes.cut;siteCode=codes.site
        remembered=codes
        sensor.receive={ [weak self] r in self?.read(r) }
        #if os(iOS)
        sensor.rotated={ [weak self] in self?.geometryChanged() }
        screenPlace={ [weak self] aspect,clock in self?.sensor.screen(film:aspect,at:clock) }
        #endif
        sensor.failed={ [weak self] why in self?.failure(Self.cameraStopped+" "+why) }
        let mediaFailed:(String)->Void={ [weak self] why in
            guard let self,self.recorder != nil else{return}
            self.report.record("Media recording failed. "+why)
            self.log("media.failure")
            if self.diagnosticTest {self.message="Recording problem. "+why}
        }
        sensor.mediaFailed=mediaFailed
        media.mediaFailed=mediaFailed
        Self.open.add(self)
        repair()
    }
    func flushWrites(){recorder?.flush()}
    func log(_ name:String,_ value:Double?=nil){recorder?.append(.event(Event(clock:now,name:name,value:value)))}
    func record() throws {
        receipt="";stopped="";journalWarned=false
        lastAnchor = -1;lastScreen=nil
        captureStopped=false
        notes=nil;notesDirty=false
        let chosen=inputs
        guard let store,!fixture,chosen.any else{recorder=nil;return}
        var manifest=Manifest(id:report.id,keepUntil:keeps ? nil:Date().addingTimeInterval(Double(guestDays)*86400),
            video:chosen.video,audio:chosen.audio,transfer:chosen.measure && transferConsent,camera:chosen.measure,
            study:studyCode,cut:cutCode,site:siteCode,participant:participantCode,header:report)
        manifest.analyzeVideo=chosen.video && analyzeVideo
        let opened=try store.open(manifest)
        recorder=opened
        log("start")
        if chosen.media {
            let source:MediaCapturing=chosen.measure ? sensor:media
            do{try source.prepareMedia(in:opened.folder,video:manifest.video,audio:manifest.audio);mediaSource=source}
            catch{
                recorder=nil
                store.ended(manifest.id)
                try? store.erase(manifest.id)
                throw error
            }
        }
    }
    var keepAlive:(@escaping ()->Void)->(()->Void)=Screening.background
    #if os(iOS)
    static func background(_ expired:@escaping ()->Void)->(()->Void) {
        final class Task {var id=UIBackgroundTaskIdentifier.invalid}
        let task=Task()
        let end={
            guard task.id != .invalid else{return}
            UIApplication.shared.endBackgroundTask(task.id)
            task.id = .invalid
        }
        task.id=UIApplication.shared.beginBackgroundTask(withName:"Seal session"){expired();end()}
        return end
    }
    #else
    static func background(_ expired:@escaping ()->Void)->(()->Void) {
        let activity=ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.suddenTerminationDisabled,.automaticTerminationDisabled],reason:"Seal session")
        return {ProcessInfo.processInfo.endActivity(activity)}
    }
    #endif
    private func expired(_ id:UUID){
        guard report.id==id,saving else{return}
        receipt="Not verified. The app left before saving finished. The save resumes when the app opens again."
    }
    private static func journalFault(_ problem:String)->String {
        problem.hasPrefix(faults[0]) ? problem:faults[0]+" "+problem
    }
    private func seal(_ recorder:Recorder){
        let id=recorder.manifest.id
        receipt="Saving"
        sealing.insert(id)
        kept[id]=recorder
        let end=keepAlive{ [weak self] in MainActor.assumeIsolated {self?.expired(id)} }
        notes=(report.id,report.moments);notesDirty=false
        recorder.flush()
        var draft=report
        let fault=recorder.problem.map(Self.journalFault)
        if let fault {draft.record(fault)}
        recorder.keep(draft)
        let manifest=recorder.manifest
        let movie=report.signature == nil ? nil:movieURL
        let close:(String?)->Void = { [draft] mediaProblem in
            var final=draft
            if let mediaProblem {final.record(mediaProblem)}
            recorder.seal(final){ result in
                MainActor.assumeIsolated {self.sealed(result,final,manifest,recorder.folder,[fault,mediaProblem].compactMap{$0},movie)}
                end()
            }
        }
        if let source=mediaSource {
            mediaSource=nil
            source.finishMedia{ result in
                DispatchQueue.main.async {
                    if case .failure(let error)=result {close("Media recording failed. \(error.localizedDescription)")}
                    else {close(nil)}
                }
            }
        }else{close(nil)}
    }
    private func sealed(_ result:Result<Receipt,Error>,_ final:Report,_ manifest:Manifest,_ folder:URL,_ problems:[String],_ movie:URL?){
        store?.ended(final.id)
        defer {settle(final.id)}
        history=store?.reports() ?? history
        let current=report.id==final.id
        if current {report.info=final.info}
        let saved:Receipt
        switch result {
        case .success(let r): saved=r
        case .failure(let error):
            if current {
                receipt="Not verified. \(error.localizedDescription)"
                sealing.remove(final.id)
                save()
            }
            if manifest.transfer {note(final.id,"Transfer not queued. The session is not verified.")}
            repair()
            return
        }
        let faults=problems+saved.damaged
        if current {
            receipt=faults.isEmpty ? "Saved and verified · \(saved.chunks) chunks · \(saved.report.prefix(12))"
                : "Saved, not verified · \(brief(faults))"
            sealing.remove(final.id)
            save()
        }
        if manifest.transfer {
            if faults.isEmpty {deliver(final,manifest,folder,movie)}
            else {note(final.id,"Transfer not queued. The session is not verified.")}
        }
        if manifest.video && manifest.analyzeVideo {observe(final.id,folder)}
    }
    private func note(_ id:UUID,_ text:String,replacing old:String?=nil){
        guard report.id==id,!receipt.isEmpty else{return}
        if let old,receipt.contains(" · "+old) {receipt=receipt.replacingOccurrences(of:" · "+old,with:" · "+text)}
        else {receipt += " · "+text}
    }
    enum FingerprintGap:LocalizedError {
        case stream,changed
        var errorDescription:String? {
            switch self {
            case .stream: return "Streamed playback has no local film to fingerprint."
            case .changed: return "The film file changed after the screening."
            }
        }
    }
    private func deliver(_ final:Report,_ manifest:Manifest,_ folder:URL,_ movie:URL?){
        let pending="Preparing transfer"
        note(final.id,pending)
        guard let movie,let signature=final.signature else{
            enqueue(final,manifest,folder,.failure(FingerprintGap.stream),pending)
            return
        }
        Task { @MainActor [weak self] in
            let outcome=await Task.detached { () -> Result<FilmFingerprint,Error> in
                let access=movie.startAccessingSecurityScopedResource()
                defer {if access {movie.stopAccessingSecurityScopedResource()}}
                do{
                    guard try identity(movie)==signature else{throw FingerprintGap.changed}
                    return .success(try await FilmFingerprint.extract(movie))
                }catch{return .failure(error)}
            }.value
            self?.enqueue(final,manifest,folder,outcome,pending)
        }
    }
    private func enqueue(_ final:Report,_ manifest:Manifest,_ folder:URL,_ print:Result<FilmFingerprint,Error>,_ pending:String){
        guard FileManager.default.fileExists(atPath:folder.path) else{return}
        let fingerprint=try? print.get()
        do{
            try DeliveryWriter.enqueue(report:final,study:manifest.study,cut:manifest.cut,site:manifest.site,participant:manifest.participant,folder:folder,fingerprint:fingerprint,keepUntil:manifest.keepUntil)
            if case .failure(let error)=print {
                let why=(error as? RelinkError) == .noAudio ? "The film has no audio track." : error.localizedDescription
                note(final.id,"Transfer queued without film fingerprint. \(why)",replacing:pending)
            }else{note(final.id,"Transfer queued",replacing:pending)}
        }catch{note(final.id,"Transfer not queued. \(error.localizedDescription)",replacing:pending)}
    }
    private func observe(_ id:UUID,_ folder:URL){
        let pending="Video analysis running"
        note(id,pending)
        Task { @MainActor [weak self] in
            let outcome=await Task.detached { () -> Result<Int,Error> in
                do{return .success(try await ObservationAnalysis.analyze(folder:folder).segments.count)}
                catch{return .failure(error)}
            }.value
            guard let self,FileManager.default.fileExists(atPath:folder.path) else{return}
            switch outcome {
            case .success: self.note(id,"Video analysis saved",replacing:pending)
            case .failure(let error): self.note(id,"Video analysis failed. \(error.localizedDescription) Basic results kept.",replacing:pending)
            }
        }
    }
    func edited(){
        guard phase == .review || phase == .done,let notes,notes.id==report.id else{return}
        notesDirty=report.moments != notes.moments
        notesStatus=notesDirty ? "Unsaved changes":""
    }
    func save(){
        guard notesDirty,let store,let notes,notes.id==report.id,!saving else{return}
        do{
            try store.saveNotes(report)
            self.notes=(report.id,report.moments)
            notesDirty=false;notesWarned=false
            notesStatus="Notes saved and verified"
        }catch{notesStatus="Notes not saved. \(error.localizedDescription)";message=notesStatus}
    }
    private func abandon(_ open:Recorder){
        let id=open.manifest.id,guest=open.manifest.keepUntil != nil || developer
        let started=[.film,.offer,.closing].contains(phase)
        open.flush()
        sealing.insert(id)
        let close={
            self.store?.ended(id)
            if guest && !started {try? self.store?.erase(id)}
            self.history=self.store?.reports() ?? self.history
            self.settle(id)
            self.repair()
        }
        guard let source=mediaSource else{close();return}
        mediaSource=nil
        source.finishMedia{ _ in DispatchQueue.main.async{MainActor.assumeIsolated(close)} }
    }
    private var resting:Bool {phase == .home || phase == .review || phase == .done}
    func restore(_ id:UUID) async {
        guard resting,let store,opening==nil else{return}
        save()
        guard !notesDirty else{
            if saving {message="The open session is still being saved. Try again in a moment."}
            return
        }
        let request=token
        opening=id
        defer {opening=nil}
        let loaded=await Task.detached(priority:.userInitiated){Result{(try store.load(id),try? store.layout(id).load().stage)}}.value
        guard request==token,resting else{return}
        switch loaded {
        case .failure(let error): message=error.localizedDescription
        case .success(let (stored,stage)):
            stop()
            report=stored
            notesStatus=""
            notes=(id,stored.moments);notesDirty=false
            stopped=""
            review()
            verify(id,stage,store)
        }
    }
    private func verify(_ id:UUID,_ stage:Stage?,_ store:SessionStore){
        guard stage == .complete else{receipt="Not verified. The recording was interrupted.";return}
        if let fault=Self.faults.first(where:{report.info.contains($0)}) {receipt="Not verified. "+fault;return}
        receipt="Checking the saved copy"
        let request=token
        Task { @MainActor [weak self] in
            let saved=await Task.detached(priority:.userInitiated){store.receipt(id)}.value
            guard let self,request==token,report.id==id else{return}
            guard let saved else{receipt="Not verified. The save receipt is missing.";return}
            receipt=saved.damaged.isEmpty ? "Verified · \(saved.chunks) chunks · \(saved.report.prefix(12))":"Not verified. "+brief(saved.damaged)
        }
    }
    func erase(_ id:UUID){
        guard let store else{return}
        do{
            try store.erase(id)
            history=store.reports()
            if report.id==id && (phase == .review || phase == .done) {home()}
        }catch{message=error.localizedDescription}
    }
    func choose(_ url:URL?){
        securityURL?.stopAccessingSecurityScopedResource()
        securityURL=nil
        if let url,url.startAccessingSecurityScopedResource(){securityURL=url}
        source=url
        status=""
    }
    func home(){
        if let open=recorder {recorder=nil;abandon(open)}
        stop()
        fixture=false; player.isMuted=false
        scrubbing=false
        phase = .home; status="";showGaze=true
        forgetChoices()
        participantCode="";notesStatus=""
        receipt="";captureStopped=false;notes=nil;notesDirty=false
        report=Report(id:UUID(),title:"",camera:"")
    }
    func stop(){
        diagnosticTest=false;issue=nil
        placement=nil;poses=[];watchSelf(false)
        seekID+=1;seeking=false
        token=UUID()
        #if os(iOS)
        remote?.close();remote=nil;remoteReady=false
        #endif
        tick?.invalidate();tick=nil
        if let ended {NotificationCenter.default.removeObserver(ended);self.ended=nil}
        if let failedItem {NotificationCenter.default.removeObserver(failedItem);self.failedItem=nil}
        player.pause();player.replaceCurrentItem(with:nil)
        sensor.stop()
        media.stop()
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled=false
        // The last bell rings out first.
        DispatchQueue.main.asyncAfter(deadline:.now()+1.6){MainActor.assumeIsolated {if self.resting {try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)}}}
        #endif
    }
    func failure(_ text:String){
        log("failure")
        if guestCheck {report.record(text);skipCheck();return}
        if diagnosticTest {message=text}
        if phase == .film || phase == .closing {
            stopped=text
            if !captureStopped {report.invalidated=true;report.record(text)}
            finish()
        }
        else if [.preparing,.placing,.opening].contains(phase) {home();status=text}
    }
    func verifyPlayback(){
        if ProcessInfo.processInfo.arguments.contains("--verify-playback") && phase == .home {
            fixture=true
            consent=false
            player.isMuted=true
            begin()
        }
    }
    func begin(){
        guard phase == .home else{return}
        #if os(iOS)
        if let room=remote {beginStream(room);return}
        #endif
        let url=movieURL, chosen=inputs, request=UUID()
        guard source != nil || FileManager.default.fileExists(atPath:url.path) else{status="Film unavailable. Select a local movie.";return}
        calibration=Calibration()
        retried=false
        readings=[]
        token=request
        phase = .preparing;status="Preparing the movie…"
        Task { @MainActor [self] in
            do{
                let asset=AVURLAsset(url:url)
                guard let track=try await asset.loadTracks(withMediaType:.video).first else{throw CameraError.noMovie}
                let size=try await track.load(.naturalSize)
                let transform=try await track.load(.preferredTransform)
                let shape=size.applying(transform)
                let length=try await asset.load(.duration).seconds
                guard length.isFinite,length>0,abs(shape.height)>0,abs(shape.width)>0,try await asset.load(.isPlayable) else{throw CameraError.noMovie}
                if chosen.camera {
                    let granted=await AVCaptureDevice.requestAccess(for:.video)
                    guard token==request else{return}
                    if !granted {home();status="Camera permission denied. Enable it in Settings or watch without the camera.";return}
                }
                guard token==request else{return}
                duration=length;elapsed=0;paused=false
                report=Report(id:UUID(),title:url.lastPathComponent,camera:chosen.measure ? Sensor.label : "Off")
                report.signature=try identity(url)
                report.aspect=abs(shape.width/shape.height)
                do{try record()}catch{home();status="Cannot save this session. \(error.localizedDescription)";return}
                let item=AVPlayerItem(asset:asset)
                player.replaceCurrentItem(with:item)
                ended=NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:item,queue:.main){[weak self] _ in MainActor.assumeIsolated {self?.endMovie()}}
                failedItem=NotificationCenter.default.addObserver(forName:.AVPlayerItemFailedToPlayToEndTime,object:item,queue:.main){[weak self] _ in MainActor.assumeIsolated {self?.failure("Playback interrupted.")}}
                #if os(iOS)
                try AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
                try AVAudioSession.sharedInstance().setActive(true)
                UIApplication.shared.isIdleTimerDisabled=true
                #endif
                tick=Timer.scheduledTimer(withTimeInterval:1.0/30,repeats:true){[weak self] _ in MainActor.assumeIsolated {self?.update()}}
                if chosen.measure {
                    #if os(macOS)
                    if let window=NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where:{$0.isVisible && $0.canBecomeMain}),!window.styleMask.contains(.fullScreen) {
                        window.toggleFullScreen(nil)
                    }
                    #endif
                    place()
                    sensor.start()
                }else{startMedia(chosen);play()}
            }catch{if token==request {home();status="Cannot play this movie. Choose a local H.264 MP4 or MOV."}}
        }
    }
    enum CameraError:Error {case noMovie}
    private func startMedia(_ chosen:CaptureInputs){
        if !chosen.measure && mediaSource != nil {media.start(video:chosen.video,audio:chosen.audio)}
    }
    // The lights wait until the head is in place, but never for long: a viewer who cannot sit that way still gets the film.
    static let placingSeconds=25.0
    // Everything before the lights together, also when the picture changes and the seat has to be found again.
    var placedBy=0.0
    func place(){
        if phase != .placing {placedBy=now+Self.placingSeconds+Self.circlingSeconds}
        phase = .placing;placement=Placement();neutral=nil;started=0;warmup=now;progress=0;rung = -1
        chime.prepare()
        watchSelf(true)
    }
    private func watchSelf(_ on:Bool){
        sensor.glimpse=on ? { [weak self] image in MainActor.assumeIsolated {self?.mirror.show(image)} }:nil
        if !on {mirror.show(nil)}
    }
    static let circlingSeconds=22.0
    // Once the head is in place it follows one circle, so the recording also holds this viewer's head at known angles.
    private func circle(){
        neutral=placement?.seat
        placement=Placement(.circle,neutral:neutral);warmup=now
        log("circle");noteScreen()
    }
    private func seated(){
        if let placement,placement.pose == .circle {
            log("circle.done",placement.progress)
            if let gap=placement.typicalGap {log("circle.off",gap)}
        } else if let seat=placement?.seat {neutral=seat}
        placement=nil
        phase = .opening;started=0;warmup=now;progress=0;rung = -1
        watchSelf(false)
    }
    static let posingSeconds=15.0
    // A test film stops here, shows the viewer where to hold the head, and goes on by itself.
    private func posing()->Bool {
        if let placement {
            guard placement.done || now-warmup>Self.posingSeconds else{return true}
            self.placement=nil
            watchSelf(false)
            log("pose."+placement.pose.rawValue,placement.done ? 1:0)
            lastAnchor = -1
            chime.play(.placed)
            player.play()
            return true
        }
        guard capturing,!captureStopped,!paused,let next=poses.first,elapsed>=next.at else{return false}
        poses.removeFirst()
        player.pause()
        log("pose")
        placement=Placement(next.pose,neutral:neutral)
        warmup=now
        watchSelf(true)
        return true
    }
    private func ring(){
        let closing=phase == .closing,count=closing ? Calibration.checks.count:Calibration.path.count,index=Int(progress)
        guard started>0,now>=started,index != rung,index<count else{return}
        rung=index
        let shown=index+(closing ? Calibration.checks.lowerBound:0),place=Calibration.path[shown]
        chime.light(index,of:count,x:place.x)
        recorder?.append(.light(Light(clock:started+Double(index)*Calibration.step,index:shown,x:place.x,y:place.y)))
        noteScreen()
    }
    // Head and eyes only mean a place in the film together with where the film was, so every change is kept.
    private func noteScreen(){
        guard let place=screenPlace(report.aspect,now),place.moved(from:lastScreen) else{return}
        lastScreen=place
        recorder?.append(.screen(place))
    }
    func play(){
        placement=nil;watchSelf(false)
        poses=cameraActive ? (eyeKey?.poses ?? []):[]
        lastEstimate=0;measuredSeconds=0
        phase = .film;elapsed=0;paused=false
        log("play")
        #if os(iOS)
        if let room=remote {room.play();return}
        #endif
        player.play()
    }
    func toggle(){
        if phase == .film && placement != nil {return}
        #if os(iOS)
        if let room=remote {
            log(room.playing ? "pause":"resume")
            if room.playing {room.pause();paused=true} else {room.play();paused=false}
            return
        }
        #endif
        if phase == .film {log(paused ? "resume":"pause")}
        if player.rate != 0 {player.pause();paused=true}
        else if phase == .review && elapsed>=duration-0.05 {seek(0,resume:true)}
        else {player.play();paused=false}
    }
    func endMovie(){
        guard phase == .film else{return}
        issue=nil
        if captureStopped {finish();return}
        report.complete=true
        report.duration=duration
        log("end",duration)
        if cameraActive && !report.invalidated {
            if diagnosticTest {startClosing();return}
            if offersCheck {phase = .offer;warmup=now;log("offer");return}
            report.record(report.opened ? Self.sparse:Self.unchecked)
        }
        finish()
    }
    static let offerSeconds=12.0
    var offerLeft:Int {max(0,Int((warmup+Self.offerSeconds-now).rounded(.up)))}
    nonisolated static let sidesOnly="Left and right only. Up and down did not pass its check."
    nonisolated static let unchecked="No closing check, so the studio does not count the eye positions."
    nonisolated static let sparse="Too few eye readings. Eye tracking unknown."
    nonisolated static let unmatched="Closing check not passed. Eye tracking unknown."
    private var guestCheck:Bool {!diagnosticTest && (phase == .offer || phase == .closing)}
    private var offersCheck:Bool {
        var passed=report
        passed.samples=readings
        passed.endError=0;passed.endAcross=0
        return passed.gaze || passed.sides
    }
    private func startClosing(){
        for i in Calibration.checks {calibration.groups[i]=[]}
        phase = .closing;started=0;warmup=now;progress=0;rung = -1
        chime.prepare()
    }
    func acceptCheck(){
        guard phase == .offer else{return}
        log("offer.accepted")
        startClosing()
    }
    private func leaveClosing(){
        guard phase == .closing,report.endError==nil,report.endAcross==nil else{return}
        if issue == .closing || calibration.missedCheck(finished:Int(progress),full:Report.within(report.startError),aspect:report.aspect) {report.closingMissed=true}
    }
    var canSkipCheck:Bool {guestCheck && phase == .closing}
    func skipCheck(){
        guard guestCheck else{return}
        leaveClosing()
        report.record(report.closingMissed==true ? Self.unmatched:Self.unchecked)
        finish()
    }
    func finish(){
        let diagnostic=diagnosticTest
        leaveClosing()
        if captureStopped {
            stop()
        }else{
            if issue == .closing {report.record("Closing check unavailable. Eye tracking hidden.")}
            if !report.complete {report.duration=elapsed}
            log("finish",report.duration)
            stop()
            report.samples=readings
            readings=[]
            report.analyze()
            if let recorder {self.recorder=nil;seal(recorder)}
        }
        if diagnostic || fixture {review()} else {phase = .done}
    }
    func stopCapture(){
        guard !captureStopped,[.placing,.opening,.film,.offer,.closing].contains(phase) else{return}
        report.record("Capture stopped at \(Int(elapsed)) seconds.")
        if guestCheck {skipCheck();return}
        if phase == .closing {finish();return}
        log("capture.stop",elapsed)
        let blocked=phase == .film && (issue != nil || placement != nil)
        captureStopped=true
        placement=nil;poses=[];watchSelf(false)
        consent=false;recordVideo=false;recordAudio=false;analyzeVideo=false;transferConsent=false
        issue=nil
        sensor.stop()
        media.stop()
        report.duration=elapsed
        report.samples=readings
        readings=[]
        report.analyze()
        if let recorder {self.recorder=nil;seal(recorder)}
        if phase == .placing || phase == .opening {play();return}
        if blocked {
            paused=false
            #if os(iOS)
            if let room=remote {room.play();return}
            #endif
            player.play()
        }
    }
    private func anchor(_ media:Double){
        guard media-lastAnchor>=1 || media<lastAnchor else{return}
        lastAnchor=media
        recorder?.append(.anchor(Anchor(clock:now,media:media)))
        if cameraActive {noteScreen()}
    }
    func update(){
        guard issue==nil else{return}
        if !journalWarned,let problem=recorder?.problem {
            journalWarned=true
            if diagnosticTest {message="Could not save measurements. "+problem}
            if prompt(.checkpoint) {return}
        }
        #if os(iOS)
        if let room=remote,phase == .film {
            elapsed=room.clock
            paused = !room.playing && now-room.lastTick>1.2
            if room.playing {checkTracking(at:elapsed);anchor(elapsed)}
            return
        }
        #endif
        if phase == .offer {
            if now-warmup>Self.offerSeconds {acceptCheck()}
            return
        }
        if player.currentItem?.status == .failed {failure("Movie decoding failed.");return}
        if phase == .placing {
            let circling=placement?.pose == .circle
            if placement?.done == true {
                chime.play(.placed)
                // A second try goes straight to the lights.
                if circling || retried {seated()} else {circle()}
            } else if now>placedBy || now-warmup>(circling ? Self.circlingSeconds:Self.placingSeconds) {seated()}
            return
        }
        if phase == .opening || phase == .closing {
            if started==0 {
                waitingSince=nil
                needsPosition=false
                if now-warmup>6 {
                    if prompt(phase == .opening ? .opening:.closing) {return}
                    if guestCheck {skipCheck();return}
                    report.invalidated=true
                    if phase == .opening {
                        report.record("No stable face during the opening. Eye tracking unavailable.")
                        play()
                    } else {
                        report.record("Closing check unavailable. Eye tracking hidden.")
                        finish()
                    }
                }
                return
            }
            let clock=now
            progress=max(0,(clock-started)/Calibration.step)
            ring()
            if calibration.hold(at:progress,closing:phase == .closing) {
                let since=waitingSince ?? clock
                waitingSince=since
                if clock-since<2 {
                    progress=floor(progress)+0.9
                    started=clock-progress*Calibration.step
                    if !needsPosition {needsPosition=true;watchSelf(true)}
                    return
                }
            }else{
                waitingSince=nil
                if needsPosition {needsPosition=false;watchSelf(false)}
            }
            if phase == .opening && progress>=13 {
                calibration.fit()
                report.startError=calibration.check(aspect:report.aspect)
                report.startAcross=calibration.across()
                log("opening",report.startError)
                log("opening.across",report.startAcross)
                let usable=Report.within(report.startError) || Report.within(report.startAcross)
                if !usable && !retried {
                    retried=true;calibration=Calibration()
                    place()
                    return
                }
                if !usable {
                    if prompt(.opening) {return}
                    report.invalidated=true;report.record("Opening check unreliable. Movement only.")
                }else if !Report.within(report.startError) {report.record(Self.sidesOnly)}
                chime.play(.finished)
                play()
            } else if phase == .closing && progress>=4 {
                report.endError=calibration.check(aspect:report.aspect)
                report.endAcross=calibration.across()
                log("closing",report.endError)
                log("closing.across",report.endAcross)
                let full=Report.within(report.startError) && Report.within(report.endError)
                report.closingMissed=full || Report.within(report.startAcross) && Report.within(report.endAcross) ? nil:true
                if !full {
                    if Report.within(report.startAcross) && Report.within(report.endAcross) {report.record(Self.sidesOnly)}
                    else {
                        if prompt(.closing) {return}
                        report.record(Self.unmatched)
                    }
                }
                chime.play(.finished)
                finish()
            }
        }else if phase == .film || phase == .review {
            let t=player.currentTime().seconds
            if scrubbing || seeking {return}
            if t.isFinite {elapsed=t}
            if phase == .film && posing() {return}
            if phase == .film && player.timeControlStatus == .playing {checkTracking(at:elapsed);anchor(elapsed)}
            if phase == .review {
                paused=player.rate==0
                if paused,let item=player.currentItem,t>=item.forwardPlaybackEndTime.seconds-0.01 {
                    item.forwardPlaybackEndTime = .invalid
                }
            }
            if phase == .review && elapsed>=duration && player.rate>0 {player.pause()}
        }
    }
    func read(_ measured:Reading){
        guard !captureStopped,cameraActive,consent else{return}
        // A number that is not a number cannot be drawn or saved. It counts as a lost face.
        let r=measured.sound ? measured:.lost(.tracking,clock:measured.clock)
        guard r.clock.isFinite else{return}
        if cameraActive && ([.opening,.closing,.film].contains(phase) || placement?.pose == .circle) {recorder?.append(.reading(Raw(r)),at:r.clock)}
        guard issue==nil else{return}
        if phase == .placing || placement != nil {placement?.see(r.tracked ? r.seat:nil,at:r.clock);return}
        if phase == .opening || phase == .closing {
            if started==0 {
                guard r.tracked,!r.closed,r.clock>=warmup else{return}
                started=r.clock+(phase == .closing ? 0.7 : 0)
            }
            let t=(r.clock-started)/Calibration.step
            guard t>=0,t-floor(t)>0.42 else{return}
            calibration.collect(r,Int(t)+(phase == .closing ? 9 : 0))
        }else if phase == .film {
            let lag=now-r.clock
            let time:Double
            #if os(iOS)
            if let room=remote {
                guard let t=room.mediaTime(r.clock) else{return}
                time=t
            }else{
                guard player.timeControlStatus == .playing else{return}
                time=player.currentTime().seconds-lag
            }
            #else
            guard player.timeControlStatus == .playing else{return}
            time=player.currentTime().seconds-lag
            #endif
            guard lag >= 0 && lag < 0.3 && time.isFinite && time >= 0 else { return }
            guard time < self.duration else { return }
            guard time > (readings.last?.t ?? -1) else { return }
            let point=report.invalidated ? nil:calibration.estimate(r)
            measuredSeconds += readings.last?.measured(until:time) ?? 0
            if point != nil {lastEstimate=time}
            let sample=Sample(t:time,point:point,mouth:r.tracked ? r.mouth:nil,brow:r.tracked ? r.brow:nil,
                yaw:r.tracked ? r.features[2]:nil,pitch:r.tracked ? r.features[3]:nil)
            readings.append(sample)
            recorder?.append(.sample(sample),at:r.clock)
        }
    }
    func resize(_ size:CGSize){
        guard size.width>0 && size.height>0 else{return}
        defer{bounds=size}
        if bounds != .zero && (abs(bounds.width-size.width)>3 || abs(bounds.height-size.height)>3) {
            geometryChanged()
        }
    }
    func review(){
        phase = .review;paused=true;elapsed=0;duration=report.duration
        if let expected=report.signature, (try? identity(movieURL))==expected {
            player.replaceCurrentItem(with:AVPlayerItem(url:movieURL))
            tick=Timer.scheduledTimer(withTimeInterval:1.0/20,repeats:true){[weak self] _ in MainActor.assumeIsolated {self?.update()}}
        }
    }
    func scrub(_ active:Bool){
        scrubbing=active
        if active {player.pause();paused=true}
        else {seek(elapsed)}
    }
    func seek(_ t:Double,resume:Bool=false,until end:Double?=nil) {
        guard phase == .review,t.isFinite else{return}
        elapsed=min(duration,max(0,t))
        paused=true
        guard let item=player.currentItem else{return}
        item.forwardPlaybackEndTime = .invalid
        if let end,end.isFinite,end>elapsed {
            item.forwardPlaybackEndTime=CMTime(seconds:min(duration,end),preferredTimescale:600)
        }
        seekID+=1
        let request=seekID
        seeking=true
        player.pause()
        log("seek",elapsed)
        player.seek(to:filmTime(elapsed),toleranceBefore:.zero,toleranceAfter:.zero){ [weak self] success in
            Task { @MainActor in
                guard let self, request==self.seekID else{return}
                self.seeking=false
                if success && resume && !self.scrubbing {self.player.play();self.paused=false}
            }
        }
    }
}

struct Farewell:Equatable {
    let detail,note,code:String
}
enum Departure {case now,wait,stay}
extension UUID {
    var code:String {String(uuidString.prefix(8))}
}
extension Screening {
    var farewell:Farewell {
        let faulty=receipt.hasPrefix("Not verified") || receipt.hasPrefix("Saved, not verified")
        return Farewell(
            detail:stopped.isEmpty ? "You’re free to go.":"The film stopped early. Please tell the operator.",
            note:saving ? "Saving. Keep the app open.":receipt.isEmpty ? "No session was recorded."
                :faulty ? "The saved recording has a problem. Please tell the operator."
                :stopped.isEmpty ? "Recording has stopped. Your session is saved.":"What was recorded is saved.",
            code:receipt.isEmpty ? "":report.id.code)
    }
}
extension Report {
    var caption:String {[id.code,made.formatted(date:.abbreviated,time:.shortened),stamp(duration),camera].joined(separator:" · ")}
    var trouble:String {
        let partial=invalidated || !complete
        guard partial || info.contains("Saved with") || Screening.faults.contains(where:{info.contains($0)}) else{return ""}
        return [partial ? "Incomplete":"Not verified",info].filter{!$0.isEmpty}.joined(separator:" · ")
    }
}
