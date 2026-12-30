import SwiftUI
import AVFoundation
import LocalAuthentication
import UniformTypeIdentifiers
import Combine

@MainActor final class OperatorGate:ObservableObject {
    @Published private(set) var open=false
    @Published var refusal=""
    private var context:LAContext?
    func unlock(_ reason:String) async -> Bool {
        guard context==nil else{return false}
        open=false
        let context=LAContext()
        self.context=context
        defer{if self.context===context {self.context=nil}}
        var problem:NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication,error:&problem) else{
            refusal="Operator tools need a device passcode or password. Set one in Settings, then try again."
            return false
        }
        do{
            let passed=try await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:reason)
            guard self.context===context else{return false}
            open=passed
        }catch let error as LAError where [.userCancel,.systemCancel,.appCancel].contains(error.code){
            open=false
        }catch{
            open=false
            refusal=error.localizedDescription
        }
        return open
    }
    func lock(){context?.invalidate();context=nil;open=false}
}

extension Screening {
    var streaming:Bool {
        #if os(iOS)
        remote != nil
        #else
        false
        #endif
    }
}

enum TransferState {
    case none
    case withheld(String)
    case saved
    case queued(String)
    case pending(String,DeliveryTrouble)
    case delivered(DeliveryReceipt)
}

@MainActor final class TransferDesk:ObservableObject {
    let pairing:PairingDesk
    let courier:DeliveryCourier
    let interval:Duration
    @Published private(set) var failures=[UUID:DeliveryTrouble]()
    @Published private(set) var sending=Set<UUID>()
    @Published private(set) var revision=0
    @Published private(set) var recovered=Set<UUID>()
    @Published var problem:String?
    private var sessions:@MainActor ()->[UUID]={[]}
    private var retry:Task<Void,Never>?
    private var watch:AnyCancellable?
    private var checked=false
    init(pairing:PairingDesk?=nil,courier:DeliveryCourier?=nil,interval:Duration = .seconds(20)){
        self.pairing=pairing ?? PairingDesk(.sender)
        self.courier=courier ?? DeliveryCourier(store:.standard)
        self.interval=interval
        watch=self.pairing.$enrollment.dropFirst().sink{[weak self] next in
            MainActor.assumeIsolated {
                self?.reconcile(next)
                self?.revision+=1
            }
        }
    }
    func recover() async {
        guard !checked else{return}
        checked=true
        let store=courier.store,faults=Screening.faults
        recovered=Set(await Task.detached(priority:.utility){DeliveryWriter.recover(in:store,faults:faults)}.value)
        revision+=1
    }
    func refresh() {revision+=1}
    var approval:DeliveryCourier.Approval? {
        _=revision
        return courier.approval
    }
    func approve(_ folder:URL,study:String,sessions:@escaping @MainActor ()->[UUID]){
        let code=study.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !code.isEmpty else{revoke();return}
        let route:DeliveryRoute
        do {route=try pairing.route(study:code,folder:folder)}
        catch {problem=DeliveryTrouble(error,nil).reason;return}
        courier.approve(route,study:code)
        self.sessions=sessions
        failures=[:]
        problem=nil
        revision+=1
        retry?.cancel()
        retry=Task{[weak self] in
            while !Task.isCancelled,let wait=await self?.deliverWaiting() {
                try? await Task.sleep(for:wait)
            }
        }
    }
    func revoke(){
        retry?.cancel()
        retry=nil
        courier.revoke()
        failures=[:]
        sessions={[]}
        revision+=1
    }
    private func reconcile(_ next:Enrollment?){
        guard let lost=courier.reconcile(next) else{return}
        revoke()
        problem="Delivery stopped because study \(lost.study) is no longer assigned to the studio it was approved for. Choose the folder again."
    }
    func destination(study:String)->URL? {
        _=revision
        return courier.destination(study:study)
    }
    func state(_ id:UUID)->TransferState {
        _=revision
        let folder=courier.store.layout(id).folder
        if let proof=try? DeliveryWriter.receipt(in:folder),proof.session==id {return .delivered(proof)}
        guard FileManager.default.fileExists(atPath:folder.appendingPathComponent(DeliveryWriter.name).path) else{return withheld(id)}
        guard let study=courier.study(id),let target=destination(study:study) else{return .saved}
        if let reason=failures[id] {return .pending(target.lastPathComponent,reason)}
        return .queued(target.lastPathComponent)
    }
    private func withheld(_ id:UUID)->TransferState {
        let layout=courier.store.layout(id)
        guard let session=try? layout.load(),session.transfer else{return .none}
        if session.stage == .interrupted {return .withheld("Not sent: the recording was interrupted.")}
        if session.stage == .complete,layout.stored()?.damaged.isEmpty == false {return .withheld("Not sent: the saved session could not be verified.")}
        return .none
    }
    func send(_ id:UUID) async {
        guard !sending.contains(id),let study=courier.study(id),let target=destination(study:study) else{return}
        let route:DeliveryRoute
        do {route=try pairing.route(study:study,folder:target)}
        catch {failures[id]=DeliveryTrouble(error,id);revision+=1;return}
        sending.insert(id)
        let courier=courier
        let result=await Task.detached(priority:.utility){
            Result{try courier.send(id,through:route)}
        }.value
        sending.remove(id)
        switch result {
        case .success: failures[id]=nil
        case .failure(let error): failures[id]=DeliveryTrouble(error,id)
        }
        revision+=1
    }
    func deliverWaiting() async -> Duration {
        for id in sessions() {
            switch state(id) {
            case .queued,.pending: await send(id)
            default: break
            }
        }
        return interval
    }
}

struct DeliveryTrouble:Equatable {
    let reason,next:String
    private static let again=" Sending repeats by itself."
    @MainActor init(_ error:Error,_ id:UUID?) {
        if let enrollment=error as? EnrollmentError {
            reason=PairingDesk.reason(enrollment);next="Open Studio pairing and put it right, then press Retry.";return
        }
        switch error as? DeliveryError {
        case .unapprovedDestination?:
            reason="The studio folder is offline or unavailable.";next="Reconnect the studio folder."+Self.again
        case .conflict?:
            reason="The studio folder refused this session: a different file with its name is already there. Nothing was overwritten."
            next="Move \(id.map{$0.uuidString.lowercased()+".reverse"} ?? "that file") out of the studio folder."+Self.again
        case .integrity?:
            reason="The copy in the studio folder did not match this device.";next="Check the disk that holds the studio folder."+Self.again
        case .malformed?,.unsupportedVersion?,.invalidPackage?:
            reason="The package made for the studio can’t be read.";next="Close the app and open it again. The package is then made again."
        case .unauthorized?:
            reason="Delivery approval changed before the copy was placed.";next="Choose the studio folder again."
        case .expired?:
            reason="The guest’s keep period has ended.";next="Nothing to do. This device deletes the session when the app next opens."
        default:
            reason="The session could not be copied. \(error.localizedDescription)";next="Check that the studio folder opens and has space."+Self.again
        }
    }
}

struct SessionFacts {
    var manifest:Manifest?
    var failures=[String]()
    var damaged=[String]()
    var missing=Set<MediaStream>()
    var queued=false
    var free:Int64?
    static func read(_ folder:URL)->SessionFacts {
        let layout=Layout(folder:folder),media=try? MediaManifest.read(folder)
        var facts=SessionFacts()
        facts.manifest=try? layout.load()
        facts.failures=media?.failures ?? []
        facts.damaged=layout.stored()?.damaged ?? []
        for (stream,wanted) in [(MediaStream.audio,facts.manifest?.audio),(.video,facts.manifest?.video)] where wanted==true {
            let sealed=media?.segments.contains{$0.stream==stream && $0.status == .sealed} ?? false
            if !sealed || facts.failures.contains(where:{$0.hasPrefix(stream.rawValue)}) {facts.missing.insert(stream)}
        }
        facts.queued=FileManager.default.fileExists(atPath:folder.appendingPathComponent(DeliveryWriter.name).path)
        facts.free=StorageBudget.free()
        return facts
    }
    func faulty(_ r:Report)->Bool {!damaged.isEmpty || Screening.faults.contains{r.info.contains($0)}}
    func preparing(_ r:Report,now:Date=Date())->Bool {
        guard let m=manifest,m.stage == .complete,DeliveryCourier.shareable(m,at:now),!queued,!faulty(r) else {return false}
        return SessionStory.missing(study:m.study,cut:m.cut,site:m.site)==nil
    }
}

struct SessionStory:Equatable {
    let happened,kept,next:String
    init(happened:String,kept:String,next:String) {self.happened=happened;self.kept=kept;self.next=next}
    private static let seen=0.5
    private static let rerun="Run the guest again. Quit only after the goodbye screen says it is saved."
    static func missing(study:String,cut:String,site:String)->String? {
        let blank=[("study",study),("cut",cut),("site",site)].filter{$0.1.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.map(\.0)
        return blank.isEmpty ? nil:blank.joined(separator:" or ")+" code"
    }
    static func facts(_ r:Report,store:SessionStore?) async -> SessionFacts? {
        guard let folder=store?.layout(r.id).folder else {return nil}
        return await Task.detached(priority:.utility){SessionFacts.read(folder)}.value
    }
    @MainActor static func tell(_ r:Report,store:SessionStore?,desk:TransferDesk,unrecovered:String?) async -> SessionStory? {
        await facts(r,store:store).flatMap{SessionStory(r,$0,desk.state(r.id),unrecovered:unrecovered)}
    }
    init?(_ r:Report,_ facts:SessionFacts,_ state:TransferState,unrecovered:String?=nil,now:Date=Date()) {
        guard let story=Self.read(r,facts,state,unrecovered,now) else {return nil}
        self=story
    }
    private static func read(_ r:Report,_ facts:SessionFacts,_ state:TransferState,_ unrecovered:String?,_ now:Date)->SessionStory? {
        let m=facts.manifest,says=r.info+" "+(facts.failures+facts.damaged).joined(separator:" ")
        let faulty=facts.faulty(r)
        let interrupted=m?.stage == .interrupted,shared=m?.transfer==true
        let blank=m.flatMap{missing(study:$0.study,cut:$0.cut,site:$0.site)}
        let ended=m?.keepUntil.map{$0<=now} ?? false
        var trouble:DeliveryTrouble?
        if case .pending(_,let t)=state {trouble=t}

        let fate:String
        if !shared {fate="It stays on this device because the guest did not choose sharing."}
        else if case .delivered=state {fate="It was sent to the studio folder."}
        else if interrupted {fate="It will not be sent: the recording was interrupted."}
        else if faulty {fate="It will not be sent: the recording could not be verified."}
        else if ended {fate="It will not be sent: its keep period has ended."}
        else if let blank {fate="It cannot be sent: it has no \(blank)."}
        else if let trouble {fate="It is not sent yet: "+trouble.reason}
        else if case .queued(let folder)=state {fate="It will be sent to \(folder)."}
        else if facts.queued {fate="It will be sent when delivery is on for study \(m?.study.trimmingCharacters(in:.whitespacesAndNewlines) ?? "")."}
        else {fate="It is being prepared for sending."}
        let part="The first \(stamp(r.duration)) is kept, marked incomplete. "+fate
        func tell(_ happened:String,_ kept:String,_ next:String)->SessionStory {SessionStory(happened:happened,kept:kept,next:next)}

        if let unrecovered {return tell("The recording could not be recovered. "+unrecovered,"Its files stay on this device. They will not be sent.","Close the app and open it again. Recovery then runs again.")}
        else if r.info.contains("Damaged session") {return tell("The saved report cannot be read.","Its files stay on this device. They will not be sent.","Run the guest again.")}
        else if interrupted {return tell("The app closed before this session was finished.",part,rerun)}
        else if says.contains("Not enough storage") || says.contains("MB free, below") {
            let need=r.complete && m != nil ? StorageBudget.required(seconds:r.duration,inputs:CaptureInputs(measure:m!.camera,video:m!.video,audio:m!.audio)):nil
            let short=need.flatMap{n in facts.free.map{n-$0}}
            return tell("Storage ran out during the film.","What was saved is kept on this device. "+fate,short.map{$0>0 ? "Free \(StorageBudget.text($0)), then run the guest again.":"There is enough space now. Run the guest again."} ?? "Free up space, then run the guest again.")
        }
        else if !r.complete {
            if r.info.contains("was quit") || r.info.contains("was closed") {return tell("The app was closed during the film.",part,rerun)}
            else if r.info.contains("Capture stopped") {return tell("Recording was stopped from the guest’s screen.",part,"Nothing to do. The guest may choose to stop.")}
            else if r.info.contains("Movie decoding failed") || r.info.contains("Playback interrupted") {return tell("The film file stopped playing.",part,"Check the film file and run the guest again.")}
            else if r.info.contains(Screening.cameraStopped) {return tell("The camera stopped, so the film stopped too.",part,"Check the camera and its permission, then run the guest again.")}
            else if r.info.isEmpty {return tell("The film was ended early.",part,"Run the guest again if you need the whole film.")}
            else {return tell("The film stopped early. "+r.info,part,"Check the film and the camera, then run the guest again.")}
        }
        else if !facts.missing.isEmpty {
            let voice=facts.missing.contains(.audio),picture=facts.missing.contains(.video)
            let device=voice && picture ? "camera recording and the microphone":voice ? "microphone":"camera recording"
            let lost=voice && picture ? "video and voice recordings are":voice ? "voice recording is":"video recording is"
            return tell("The \(device) stopped, so the \(lost) missing or cut short.",
                (m?.camera==true ? "The measurements of the whole film are kept. ":"What was recorded is kept. ")+fate.replacingOccurrences(of:"It will",with:m?.camera==true ? "They will":"It will"),
                "Check the \(voice && picture ? "camera, the microphone and their permissions":voice ? "microphone and its permission":"camera and its permission"). Run the guest again if the studio needs this session.")
        }
        else if faulty {return tell("The saved copy could not be verified. "+brief(facts.damaged),"What was saved is kept on this device. "+fate,"Run the guest again if the studio needs this session.")}
        else if let blank,shared {return tell("This session has no \(blank), so it cannot be sent.","The whole session is safe on this device.","Fill in the study, cut and site codes before the next guest.")}
        else if let trouble {return tell(trouble.reason,"The whole session is safe on this device. It is not sent yet.",trouble.next)}
        else if m?.camera==true,r.duration>0,r.faceSeconds<r.duration*seen {
            return tell("The guest’s face was visible for \(Int(r.faceSeconds/r.duration*100))% of the film.","The whole film is kept. The studio leaves a guest out of the seconds without a clear face. "+fate,
                "Before the next guest, check the light, and that the camera points at the face.")
        }
        else if r.invalidated {return tell("Finished without eye tracking. "+r.info,"The whole film is kept, with face and movement measurements. "+fate,"If you need eye positions, run another viewer. Before the lights, wait until the face matches the outline.")}
        return m?.camera==true && r.opened ? eyes(r,fate,shared):nil
    }
    private static func eyes(_ r:Report,_ fate:String,_ shared:Bool)->SessionStory? {
        let moves="Face and movement measurements of the whole film are kept. "+fate
        func studio(_ words:String)->String {shared ? words+" ":""}
        switch r.eyeStatus {
        case .checked: return nil
        case .leftRight: return SessionStory(happened:"Eye tracking gives left and right only.",kept:"The replay shows it. "+studio("The studio counts it.")+fate,next:"Nothing to do.")
        case .unchecked,.leftRightUnchecked:
            return SessionStory(happened:"The closing eye check was not finished.",kept:"The replay shows the eye positions, marked as not checked at the end. "+studio("The studio counts none of them.")+fate,next:"Ask the next guest to follow the last light. It takes 6 seconds.")
        case .unknown,nil: break
        }
        if r.info.contains(Screening.unmatched) {return SessionStory(happened:"The closing eye check missed, so eye positions are hidden.",kept:moves,next:"If you need eye positions, run another viewer. It can happen when the viewer changes position.")}
        if r.info.contains(Screening.sparse) {return SessionStory(happened:"The camera saw the eyes for less than 70% of the film, so eye positions are hidden.",kept:moves,next:"Before the next guest, check the light, and that nothing covers the eyes.")}
        if r.info.contains("No closing check") {return SessionStory(happened:"The closing eye check did not run.",kept:"Open the session to see whether the replay has eye positions. "+moves,next:"Ask the next guest to follow the last light. It takes 6 seconds.")}
        return nil
    }
}

struct SessionStoryView<Delivery:View>:View {
    private struct Key:Equatable {let info:String;let revision:Int;let unrecovered:String?}
    let report:Report
    let store:SessionStore?
    @ObservedObject var desk:TransferDesk
    let unrecovered:String?
    @ViewBuilder let delivery:(_ told:Bool)->Delivery
    @State private var story:SessionStory?
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            if let story {
                VStack(alignment:.leading,spacing:3) {
                    Text(story.happened).foregroundStyle(gold)
                    Text(story.kept).foregroundStyle(.secondary)
                    Text("Next: "+story.next)
                }.font(.callout).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            }
            delivery(story != nil)
        }
        .task(id:Key(info:report.info,revision:desk.revision,unrecovered:unrecovered)){await follow()}
    }
    @MainActor private func follow() async {
        guard var facts=await SessionStory.facts(report,store:store) else {return}
        story=SessionStory(report,facts,desk.state(report.id),unrecovered:unrecovered)
        guard facts.preparing(report) else {return}
        while facts.preparing(report) {
            try? await Task.sleep(for:.seconds(2))
            guard !Task.isCancelled,let next=await SessionStory.facts(report,store:store) else {return}
            facts=next
        }
        desk.refresh()
    }
}

enum StorageBudget {
    static let reserve:Int64=750_000_000
    static let measurementRate=28_000.0
    static let videoRate=1_500_000.0
    static let audioRate=24_000.0
    static let margin=1.25
    static let unknownLength=4*3600.0
    static func required(seconds:Double?,inputs:CaptureInputs)->Int64 {
        guard inputs.any else{return 0}
        let length=seconds.flatMap{$0.isFinite && $0>0 ? $0:nil} ?? unknownLength
        let rate=measurementRate+(inputs.video ? videoRate:0)+(inputs.audio ? audioRate:0)
        let bytes=length*rate*margin+Double(reserve)
        guard bytes<Double(Int64.max) else{return Int64.max}
        return max(Int64(bytes),inputs.video ? 1<<30:0)
    }
    static func length(of url:URL?) async -> Double? {
        guard let url else{return nil}
        guard let time=try? await AVURLAsset(url:url).load(.duration) else{return nil}
        let seconds=time.seconds
        return seconds.isFinite && seconds>0 ? seconds:nil
    }
    static func free()->Int64? {
        let url=URL(fileURLWithPath:NSHomeDirectory(),isDirectory:true)
        return try? url.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }
    static func text(_ bytes:Int64)->String {ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)}
}

struct SessionHealth {
    var warnings=[String]()
    var gaps=0,videoFrames=0,droppedFrames=0
    var verified=false
    var chunks=0
    var seal=""
    var audioFrames=0
    var bytes:Int64=0
    static func read(_ folder:URL)->SessionHealth {
        let layout=Layout(folder:folder)
        var health=SessionHealth()
        guard let session=try? layout.load() else{
            health.warnings.append("Session manifest unreadable")
            return health
        }
        if let receipt=layout.stored() {
            health.verified=session.stage == .complete && receipt.damaged.isEmpty
            health.chunks=receipt.chunks
            health.seal=String(receipt.report.prefix(12))
            health.warnings=receipt.damaged
        }
        guard session.video || session.audio else{return health}
        let media=try? MediaManifest.read(folder)
        for stream in [MediaStream.audio,.video] where stream == .audio ? session.audio : session.video {
            guard let media,media.segments.contains(where:{$0.stream==stream && $0.status == .sealed}) else{
                health.warnings.append(stream == .video ? "Video missing":"Audio missing")
                health.verified=false
                continue
            }
            if media.state != .sealed {health.verified=false}
        }
        if let media {
            health.warnings+=media.failures
            for segment in media.segments {
                if segment.stream == .video { health.videoFrames+=segment.samples }
                else {health.audioFrames+=segment.samples}
                health.bytes+=segment.bytes ?? 0
            }
            health.gaps=media.gaps.count
            health.droppedFrames=media.gaps.filter{$0.stream == .video}.reduce(0){$0+$1.samples}
            health.warnings+=Set(media.gaps.map(\.reason)).sorted()
        }
        return health
    }
}

private struct SessionHealthView:View {
    let folder:URL
    @State private var info:SessionHealth?
    var body:some View {
        DisclosureGroup("Recording health") {
            if let info {
                LabeledContent("At last save",value:info.verified ? "Verified":"Incomplete or unverified")
                LabeledContent("Journal chunks",value:String(info.chunks))
                if !info.seal.isEmpty {LabeledContent("Saved copy",value:info.seal)}
                LabeledContent("Recorded video frames",value:String(info.videoFrames))
                LabeledContent("Dropped video frames",value:String(info.droppedFrames))
                LabeledContent("Audio samples",value:String(info.audioFrames))
                LabeledContent("Media size",value:StorageBudget.text(info.bytes))
                LabeledContent("Logged gaps",value:String(info.gaps))
                ForEach(Array(info.warnings.enumerated()),id:\.offset){item in
                    Text(item.element).foregroundStyle(gold)
                }
                Text("Counts come from the local recording log. Verification checks saved data integrity. It cannot establish timing accuracy or explain an interruption.").font(.caption)
            }else{
                ProgressView().task {
                    let url=folder
                    info=await Task.detached{SessionHealth.read(url)}.value
                }
            }
        }.font(.callout)
    }
}

struct OperatorView:View {
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    @ObservedObject var run:Screening
    @ObservedObject var desk:TransferDesk
    let close:()->Void
    @State private var picking=false
    @State private var choosingFolder=false
    @State private var doomed:Report?
    @State private var length:Double?
    var body:some View {
        NavigationStack {
            Form {
                #if os(macOS)
                review
                #endif
                film
                study
                transfer
                diagnostics
                library
            }
            .formStyle(.grouped)
            .navigationTitle("Operator")
            .toolbar {ToolbarItem(placement:.confirmationAction){Button("Done",action:close)}}
        }
        .tint(coral)
        .onAppear {preparePairing()}
        .task(id:run.source){length=await StorageBudget.length(of:run.streaming ? nil:run.movieURL)}
        .fileImporter(isPresented:$picking,allowedContentTypes:[.movie,.mpeg4Movie,.quickTimeMovie]) { result in
            switch result {case .success(let url):run.choose(url);case .failure(let error):run.status=error.localizedDescription}
        }
        .fileImporter(isPresented:$choosingFolder,allowedContentTypes:[.folder]) { result in
            switch result {
            case .success(let url):desk.approve(url,study:run.studyCode){run.history.map(\.id)}
            case .failure(let error):if (error as? CocoaError)?.code != .userCancelled {run.message=error.localizedDescription}
            }
        }
        .alert("Delete this session?",isPresented:Binding(get:{doomed != nil},set:{if !$0{doomed=nil}}),presenting:doomed){r in
            Button("Delete",role:.destructive){if !busy(r.id){run.erase(r.id)};doomed=nil}
            Button("Cancel",role:.cancel){doomed=nil}
        } message:{_ in Text("Previously exported or delivered files stay where you saved them.")}
    }
    func preparePairing(){
        if desk.pairing.prepare()==nil {desk.problem=desk.pairing.problem}
    }
    #if os(macOS)
    var review:some View {
        Section("Studio review") {
            HStack(spacing:16) {
                Text("See how a test audience behaved against your own film. The studio has its own lock.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                Button("Open studio"){close();openWindow(id:"studio")}
            }
        }
    }
    #endif
    var film:some View {
        Section("Film") {
            LabeledContent("Source",value:run.filmName)
            HStack {
                Button("Choose movie…"){picking=true}
                if run.source != nil {Button("Use rehearsal"){run.choose(nil)}}
            }
            #if os(iOS)
            TextField("Frame.io share link",text:$run.linkText).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button("Open Frame.io"){run.browse();close()}.disabled(run.linkText.isEmpty)
            Text("Enter the passphrase on Frame.io. Keep the iPad in landscape. Streaming reports contain timestamps, not a copy of the film.").font(.caption).foregroundStyle(.secondary)
            #endif
        }
    }
    var study:some View {
        Section("Study") {
            TextField("Study code",text:$run.studyCode)
            TextField("Cut code",text:$run.cutCode)
            TextField("Site code",text:$run.siteCode)
            TextField("Participant code",text:$run.participantCode)
            Stepper("Delete guest sessions after \(run.guestDays) days",value:$run.guestDays,in:1...90)
        }
    }
    var studyCode:String {run.studyCode.trimmingCharacters(in:.whitespacesAndNewlines)}
    var transfer:some View {
        Section {
            NavigationLink("Studio pairing"){PairingView(desk:desk.pairing,study:$run.studyCode)}
            if let target=desk.destination(study:studyCode) {
                LabeledContent("Studio folder",value:target.lastPathComponent)
                if let studio=desk.pairing.studio(for:studyCode) {LabeledContent("Sealed for studio",value:PairingDesk.short(studio.id))}
                ViewThatFits {
                    HStack {deliveryButtons}
                    VStack(alignment:.leading) {deliveryButtons}
                }
            }else{
                Button("Turn on delivery…"){choosingFolder=true}.disabled(studyCode.isEmpty || desk.pairing.studio(for:studyCode) == nil)
            }
            if let problem=desk.problem {Text(problem).font(.caption).foregroundStyle(gold)}
        } header:{Text("Studio delivery")} footer:{
            Text(studyCode.isEmpty ? "Enter a study code first. Delivery is approved for one study at a time."
                 : desk.destination(study:studyCode) != nil ? "On for study \(studyCode) until you stop it or quit. Sessions whose guest chose sharing are sealed for the paired studio and sent automatically. Offline sessions retry every \(Int(desk.interval.components.seconds)) seconds."
                 : desk.pairing.studio(for:studyCode) == nil ? "Pair with the studio and assign study \(studyCode) to it first. Nothing is sent before that."
                 : "Choose the studio’s delivery folder to turn on automatic delivery for study \(studyCode).")
        }
    }
    @ViewBuilder var deliveryButtons:some View {
        Button(desk.sending.isEmpty ? "Retry now":"Sending…"){Task{_=await desk.deliverWaiting()}}.disabled(!desk.sending.isEmpty)
        Button("Change folder…"){choosingFolder=true}
        Button("Stop delivery",role:.destructive){desk.revoke()}
    }
    var estimate:Int64 {
        StorageBudget.required(seconds:length,inputs:run.inputs)
    }
    var diagnostics:some View {
        Section("Diagnostics") {
            LabeledContent("Camera",value:Sensor.available ? Sensor.label : "Unavailable")
            LabeledContent("Free space",value:StorageBudget.free().map(StorageBudget.text) ?? "Unknown")
            LabeledContent("Needed for current choices",value:StorageBudget.text(estimate)+(length==nil ? " · length unknown, 4 h assumed":" · "+stamp(length ?? 0)))
            Toggle("Diagnostic test · pause for tracking problems",isOn:$run.diagnosticTest).disabled(!run.consent)
            Text(run.consent ? "Retries failed checks and pauses after \(Int(Screening.trackingTimeout)) seconds without eye tracking. Results open only after operator unlock." : "Turn on eye tracking in the guest choices to run a diagnostic test.").font(.caption).foregroundStyle(.secondary)
        }
    }
    var sessions:[Report] {run.history.sorted{$0.made>$1.made}}
    var library:some View {
        Section("Saved sessions") {
            if !run.stopped.isEmpty && run.receipt.isEmpty {Text("The last film stopped early. \(run.stopped) Nothing was recorded. Check the film file, then run the guest again.").foregroundStyle(gold).fixedSize(horizontal:false,vertical:true)}
            if !run.sealing.isEmpty {Label("Saving the last session. Keep the app open.",systemImage:"hourglass").foregroundStyle(.secondary)}
            if sessions.isEmpty {Text("No saved sessions on this device.").foregroundStyle(.secondary)}
            ForEach(sessions){r in row(r)}
        }
    }
    func busy(_ id:UUID)->Bool {
        run.report.id==id && (run.saving || run.recorder != nil)
    }
    func row(_ r:Report)->some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:3){
                    Text(r.title.isEmpty ? "Untitled session":r.title).font(.headline)
                    Text(r.caption).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                if busy(r.id) {
                    Label("Saving",systemImage:"hourglass").font(.caption).foregroundStyle(.secondary)
                }else if run.recovering.contains(r.id) {
                    HStack(spacing:8){ProgressView().controlSize(.small);Text("Recovering")}.font(.caption).foregroundStyle(.secondary)
                }else{
                    if let folder=run.store?.layout(r.id).folder,ObservationAnalysis.permitted(in:folder) {
                        NavigationLink("Observe"){ObservationView(folder:folder)}
                    }
                    Button(run.opening==r.id ? "Opening…":"Open"){
                        Task {
                            await run.restore(r.id)
                            if run.report.id==r.id,run.phase == .review {close()}
                        }
                    }.disabled(run.opening != nil || run.unrecovered[r.id] != nil)
                    Button(role:.destructive){doomed=r} label:{Image(systemName:"trash")}.accessibilityLabel("Delete session")
                }
            }
            if !run.recovering.contains(r.id) {
                if busy(r.id) {delivery(r.id,told:false)}
                else {SessionStoryView(report:r,store:run.store,desk:desk,unrecovered:run.unrecovered[r.id]){delivery(r.id,told:$0)}}
                if let folder=run.store?.layout(r.id).folder,!busy(r.id) {SessionHealthView(folder:folder)}
            }
        }.buttonStyle(.bordered)
    }
    @ViewBuilder func delivery(_ id:UUID,told:Bool)->some View {
        switch desk.state(id) {
        case .none,.withheld: EmptyView()
        case .saved where told: EmptyView()
        case .saved:
            Label("Saved on this device · waits until delivery is on for its study",systemImage:"tray.full").font(.caption).foregroundStyle(.secondary)
        case .queued(let folder):
            HStack {
                VStack(alignment:.leading,spacing:2) {
                    if !told || desk.sending.contains(id) {Label(desk.sending.contains(id) ? "Sending to \(folder)…":"Queued for \(folder) · sends automatically",systemImage:"arrow.up.circle")}
                    if desk.recovered.contains(id) {Text("Film fingerprint unavailable · the app closed before it finished")}
                }.font(.caption).foregroundStyle(.secondary)
                Spacer()
                sendButton(id,"Send now")
            }
        case .pending(let folder,_):
            HStack {
                if !told {Label("Not delivered yet · \(folder)",systemImage:"exclamationmark.arrow.circlepath").font(.caption).foregroundStyle(gold)}
                Spacer()
                sendButton(id,"Retry")
            }
        case .delivered(let proof):
            VStack(alignment:.leading,spacing:2) {
                Label("Sealed copy verified in the studio folder · "+proof.received.formatted(date:.abbreviated,time:.shortened)+" · "+String(proof.sha256.prefix(12)),systemImage:"checkmark.circle.fill")
                    .foregroundStyle(mint).textSelection(.enabled)
                Text("The studio confirms receipt when it imports the file.").foregroundStyle(.secondary)
            }.font(.caption)
        }
    }
    func sendButton(_ id:UUID,_ title:String)->some View {
        Button(desk.sending.contains(id) ? "Sending…":title){Task{await desk.send(id)}}
            .disabled(desk.sending.contains(id) || busy(id))
    }
}
