#if os(macOS)
import SwiftUI
import AVKit
import UniformTypeIdentifiers

enum StudioRole:String,CaseIterable {
    case director="Director",editor="Editor",colorist="Colorist",studio="Studio",research="Research"
}

struct StudioDraft:Codable,Equatable {
    var text:String
    var verdict:Verdict
    var time,end:Double?
    var edits:[AudienceNote]?
    var suggested:String?
    static func read(_ file:URL)->(drafts:[String:StudioDraft],aside:String?) {
        guard FileManager.default.fileExists(atPath:file.path) else {return ([:],nil)}
        if let found=try? JSONDecoder().decode([String:StudioDraft].self,from:Data(contentsOf:file)) {return (found,nil)}
        let aside=file.deletingPathExtension().appendingPathExtension("unread-\(UUID().uuidString.prefix(8)).json")
        return ([:],(try? FileManager.default.moveItem(at:file,to:aside))==nil ? nil:aside.path)
    }
}

struct StudioQuestion {
    let sessions:[StudioPackage]
    let catalog:AudienceCatalog
    let selection:AudienceSelection
    let master:String?
    let compareCut:String?
    func align(_ p:StudioPackage)->AudienceAlignment {catalog.alignment(p,master:master)}
}
struct StudioReview {
    let selection:AudienceSelection
    let summary:AudienceSummary
    let moments:[AudienceMoment]
    let comparison:AudienceComparison?
    let basis:AudienceBasis
    init(_ q:StudioQuestion) {
        var alone:AudienceSummary?,pair:AudienceComparison?
        DispatchQueue.concurrentPerform(iterations:2){part in
            if part==0 {alone=AudienceSummary(q.sessions,selection:q.selection,align:q.align)}
            else {pair=q.compareCut.map{AudienceComparison(q.sessions,first:q.selection,other:$0,master:q.master,align:q.align)}}
        }
        selection=q.selection
        summary=alone!
        moments=summary.moments()
        comparison=pair
        basis=AudienceBasis(q.catalog,sessions:q.sessions,selection:q.selection,master:q.master)
    }
}
@MainActor final class Latest<Question,Answer> {
    private let work:(Question)->Answer
    private let changed:(_ busy:Bool,_ answer:Answer?)->Void
    private var waiting:Question?
    private var round=0
    private var running:Task<Void,Never>?
    init(_ work:@escaping (Question)->Answer,changed:@escaping (Bool,Answer?)->Void) {self.work=work;self.changed=changed}
    func ask(_ question:Question) {
        waiting=question
        guard running==nil else {return}
        changed(true,nil)
        running=Task {
            while let question=waiting {
                waiting=nil
                let asked=round,work=work
                let answer=await Task.detached(priority:.userInitiated){work(question)}.value
                if waiting==nil,asked==round {changed(true,answer)}
            }
            running=nil
            changed(false,nil)
        }
    }
    func forget() {waiting=nil;round+=1}
    func settled() async {await running?.value}
}

@MainActor final class Studio:ObservableObject {
    @Published private(set) var library:AudienceLibrary?
    @Published var selection:AudienceSelection? {didSet {
        guard selection != oldValue else {return}
        if compareCut==selection?.cut {compareCut=nil}
        refresh()
    }}
    @Published private(set) var master:String? {didSet {if master != oldValue {review=nil};refresh()}}
    @Published private(set) var review:StudioReview?
    @Published private(set) var reviewing=false
    @Published private(set) var opening=true
    @Published private(set) var importing:(done:Int,total:Int)?
    @Published private(set) var reactions:SharedReactions? {didSet {scenes.moments=reactions?.moments.map{Double($0.start)...Double($0.end)} ?? []}}
    @Published private(set) var testing=false
    private(set) var revision=0
    private var reactionKey:ReactionKey?
    private var reactionTask:Task<Void,Never>?
    private var reactionsHeld=[(key:ReactionKey,result:SharedReactions)]()
    @Published var compareCut:String? {didSet {if compareCut != oldValue {refresh()}}}
    @Published var role:StudioRole = .director {didSet {clean=role == .colorist}}
    @Published var clean=false
    @Published var time=0.0
    @Published private(set) var duration=0.0
    @Published private(set) var masterName=""
    @Published private(set) var timing:FilmTiming?
    @Published private(set) var picture=CGSize(width:1920,height:1080)
    @Published private(set) var aspect=16.0/9
    @Published private(set) var messages=[StudioMessage]()
    @Published private(set) var imports:ImportHistory
    @Published var draft="" {didSet {
        if draft.isEmpty {draftTime=nil;draftEnd=nil;suggested=nil;dismiss(.draft)} else if draftTime==nil {draftTime=time}
        if draft != oldValue {keepDraft()}
    }}
    @Published private(set) var draftTime:Double?
    @Published private(set) var draftEnd:Double?
    private var suggested:String?
    private var dropped=[(note:AudienceNote,depth:Int)]()
    @Published var edits=[UUID:AudienceNote]() {didSet {if edits != oldValue {keepDraft()}}}
    @Published var verdict=Verdict.note {didSet {if verdict != oldValue {keepDraft()}}}
    @Published private(set) var proposal:CutProposal?
    @Published private(set) var matching:String?
    let player=AVPlayer()
    let scenes:SceneDesk
    let changes=CutChangeDesk()
    private var access:URL?
    private var masterURL:URL?
    private var masterPrint:FilmFingerprint?
    private var matchTask:Task<Void,Never>?
    private var observer:Any?
    private let now:()->Date
    private var sweep:Task<Void,Never>?
    private var latest:Latest<StudioQuestion,StudioReview>?
    private var loading:Task<Void,Never>?
    private var intake:Task<Void,Never>?
    private var queued=0
    private var transfer:Task<AudienceDelivery,Never>?
    private var closed=false
    private var unread:String?
    private var landing=0
    private var starting:Task<Void,Never>?
    private var stopping:Double?
    // Stretches of the film still to play in a row, first one next.
    private var ahead:[ClosedRange<Double>]=[]
    @Published private(set) var showing=false
    private let draftFile:URL
    private var drafts:[String:StudioDraft]
    private var restoring=false
    init(file:URL=AudienceLibrary.standard,now:@escaping ()->Date={Date()}) {
        self.now=now
        scenes=SceneDesk(catalog:file)
        imports=ImportHistory(beside:file)
        draftFile=file.deletingPathExtension().appendingPathExtension("drafts.json")
        let (found,aside)=StudioDraft.read(draftFile)
        drafts=found
        latest=Latest(StudioReview.init){[weak self] busy,answer in
            guard let self else {return}
            if let answer {self.review=answer;self.revision+=1}
            if self.reviewing != busy {self.reviewing=busy}
        }
        if let aside {say(.edit,"Notes you had not added yet could not be read. They were kept as \(aside).")}
        let opened=now()
        loading=Task {[weak self] in
            let (result,imports)=await Task.detached(priority:.userInitiated){
                let result=Result{try AudienceLibrary(file:file,now:opened)}
                return (result,ImportHistory(reading:file,withdrawn:(try? result.get())?.catalog.removedSessions ?? []))
            }.value
            self?.loaded(result,imports)
        }
        observer=player.addPeriodicTimeObserver(forInterval:CMTime(value:1,timescale:10),queue:.main){[weak self] t in
            MainActor.assumeIsolated {self?.passed(t.seconds)}
        }
        sweep=Task{@MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:30_000_000_000)
                guard let self else {return}
                if self.purge() {self.recalculate()}
            }
        }
    }
    var message:String? {
        get {messages.isEmpty ? nil:messages.map(\.text).joined(separator:"\n")}
        set {if let newValue {say(.notice,newValue)} else {messages=[]}}
    }
    func say(_ kind:StudioMessage.Kind,_ text:String) {
        let next=StudioMessage(id:kind,text:text)
        if let i=messages.firstIndex(where:{$0.id==kind}) {messages[i]=next} else {messages.append(next)}
    }
    func dismiss(_ kind:StudioMessage.Kind) {messages.removeAll{$0.id==kind}}
    private func loaded(_ result:Result<AudienceLibrary,Error>,_ past:ImportHistory) {
        opening=false
        guard !closed else {return}
        imports=past
        if let problem=past.problem {say(.history,problem)}
        switch result {
        case .success(let opened):
            library=opened
            if opened.purgePending {say(.storage,"Expired sessions are hidden. Their removal from disk will retry.")}
        case .failure(let error):
            let reason="The studio catalog could not be read and was left untouched, so nothing can be saved or imported. "+error.localizedDescription
            unread=reason
            say(.storage,reason)
        }
        if selection==nil {selection=cuts.first.map{AudienceSelection(cut:$0)}}
        refresh()
    }
    var busy:String? {
        if opening {return "Opening the studio catalog…"}
        if let importing {return "Importing \(min(importing.done+1,importing.total)) of \(importing.total)…"}
        return reviewing ? "Updating this view…" : nil
    }
    var damage:[String] {library?.damage.map(\.line) ?? []}
    var summary:AudienceSummary? {review?.summary}
    var moments:[AudienceMoment] {review?.moments ?? []}
    var comparison:AudienceComparison? {review?.comparison}
    var basis:AudienceBasis? {
        if let review {return review.basis}
        guard selection==nil,let catalog=library?.catalog,!catalog.receipts.isEmpty else {return nil}
        return AudienceBasis(catalog,sessions:sessions,selection:nil,master:master)
    }
    func settled() async {
        while opening || intake != nil || reviewing {
            await loading?.value
            await intake?.value
            await latest?.settled()
            await reactionTask?.value
        }
    }
    var sessions:[StudioPackage] {library?.catalog.sessions(at:now()) ?? []}
    var cuts:[String] {Set(sessions.map(\.cut)).sorted()}
    var sites:[String] {Set(sessions.filter{$0.cut==selection?.cut}.map(\.site)).sorted()}
    var studies:[String] {Set(sessions.filter{$0.cut==selection?.cut}.map(\.study)).sorted()}
    func label(_ code:String)->String {library?.catalog.label(code) ?? code}
    func carriers(_ signature:String)->String {
        Set(sessions.filter{$0.signature==signature}.map(\.cut)).map(label).sorted().joined(separator:", ")+" · picture "+signature.prefix(12)+"…"
    }
    static func sessionKey(_ text:String)->String {
        let alike:[Character:Character]=["O":"0","I":"1","L":"1"]
        return String(text.uppercased().replacingOccurrences(of:"SESSION",with:"").map{alike[$0] ?? $0}.filter(\.isHexDigit))
    }
    func find(_ text:String)->[AudienceReceipt] {
        let key=Self.sessionKey(text)
        return key.count<8 ? [] : (library?.catalog.receipts.values.filter{Self.sessionKey($0.id.uuidString).hasPrefix(key)} ?? []).sorted{$0.id.uuidString<$1.id.uuidString}
    }
    var matchable:Bool {master != nil && (!pendingSignatures.isEmpty || proposal != nil)}
    var notes:[AudienceNote] {master.flatMap{library?.catalog.notes[$0]} ?? []}
    var chosenClock:FilmClock? {master.flatMap{library?.catalog.clock(master:$0)}}
    var clock:FilmClock {chosenClock ?? timing?.clock ?? FilmClock()}
    var chosen:[StudioPackage] {selection.map{s in sessions.filter(s.admits)} ?? []}
    var pendingSignatures:[String] {
        guard let master,let library else {return []}
        return Set(chosen.filter{library.catalog.alignment($0,master:master) == .unaligned}.compactMap(\.signature)).sorted()
    }
    private func react(_ chosen:[(StudioPackage,AudienceAlignment)],_ viewing:Viewing,live:Set<UUID>) {
        reactionsHeld.removeAll{!$0.key.holds(only:live)}
        if viewing == .repeated {forgetReactions();reactions = .repeats(chosen.count);return}
        let key=ReactionKey(chosen)
        guard key != reactionKey else {return}
        forgetReactions()
        reactionKey=key
        if let held=reactionsHeld.first(where:{$0.key==key}) {reactions=held.result;return}
        testing=true
        reactionTask=Task.detached(priority:.userInitiated){[weak self] in
            guard let found=try? await SharedReactions.test(ReactionViewer.rows(chosen)) else {return}
            await self?.reacted(found,key)
        }
    }
    private func reacted(_ found:SharedReactions,_ key:ReactionKey) {
        guard key==reactionKey else {return}
        reactionsHeld=[(key,found)]+reactionsHeld.prefix(7)
        reactions=found
        testing=false
        revision+=1
    }
    private func forgetReactions() {
        if showing {release()}
        reactionTask?.cancel()
        reactionTask=nil
        reactionKey=nil
        reactions=nil
        testing=false
    }
    func refresh() {
        guard !closed else {return}
        purge()
        recalculate()
    }
    @discardableResult
    private func purge()->Bool {
        guard var next=library else {return false}
        do {guard try next.expire(at:now()) else {return false}}
        catch AudienceWriteError.lingering(let n) {say(.storage,AudienceWriteError.lingering(n).localizedDescription)}
        catch {say(.storage,"Sessions past their keep period are hidden but could not yet be removed from the catalog. "+error.localizedDescription)}
        let gone=next.catalog.removedSessions.subtracting(library?.catalog.removedSessions ?? [])
        library=next
        if !gone.isEmpty {unname(gone)}
        return true
    }
    private func recalculate() {
        let cuts=cuts
        if library != nil,let cut=compareCut,!cuts.contains(cut) {compareCut=nil}
        if library != nil,let cut=selection?.cut,!cuts.contains(cut) {
            selection=cuts.first.map{AudienceSelection(cut:$0)}
            return
        }
        if library != nil,let chosen=selection?.sites,!chosen.isSubset(of:sites) {
            selection?.sites=chosen.intersection(sites)
            if selection?.sites.isEmpty==true {say(.notice,"The chosen site has no sessions left, so every site is shown.")}
            return
        }
        guard let selection,let library else {
            latest?.forget()
            review=nil
            forgetReactions()
            reactionsHeld=[]
            changes.ask(nil)
            scenes.measure([],selection,library?.catalog)
            return
        }
        let current=sessions,held=library.catalog,film=master
        scenes.measure(current,selection,held)
        react(cohort(current,selection){held.alignment($0,master:film)}.chosen,selection.viewing,live:Set(current.map(\.id)))
        changes.ask(compareCut.map{CutPair(current,first:selection,other:$0,master:film){held.alignment($0,master:film)}})
        latest?.ask(StudioQuestion(sessions:current,catalog:library.catalog,selection:selection,master:master,compareCut:compareCut))
    }
    @discardableResult
    private func change(_ failure:String="",recalculating:Bool=true,_ edit:(inout AudienceLibrary) throws -> Void)->Bool {
        guard var next=library else {say(.storage,unread ?? "The studio catalog is still opening. Try again in a moment.");return false}
        var saved=true
        do {try edit(&next)}
        catch AudienceWriteError.lingering(let n) {say(.storage,AudienceWriteError.lingering(n).localizedDescription)}
        catch {say(.edit,failure+error.localizedDescription);saved=false}
        library=next
        if recalculating {refresh()}
        return saved
    }
    func ingest(_ urls:[URL],read:((URL) throws -> StudioPackage)?) {
        guard let read else {say(.imports,"Nothing was imported. Open Sender pairing first: results import only from paired devices.");return}
        let scoped=urls.filter{$0.startAccessingSecurityScopedResource()},prior=intake
        queued+=1
        importing=importing ?? (0,urls.count)
        intake=Task {[weak self] in
            await prior?.value
            await self?.loading?.value
            await self?.receive(urls,read)
            scoped.forEach{$0.stopAccessingSecurityScopedResource()}
            self?.arrived()
        }
    }
    private func arrived() {
        queued-=1
        if queued==0 {intake=nil;importing=nil}
    }
    private func receive(_ urls:[URL],_ read:@escaping (URL) throws -> StudioPackage) async {
        guard !closed else {return}
        guard let library else {if let unread {say(.storage,unread)};return}
        importing=(0,urls.count)
        let time=now()
        let job=Task.detached(priority:.userInitiated){
            library.receive(urls,read:read,at:time){done in Task{@MainActor [weak self] in if self?.importing != nil {self?.importing=(done,urls.count)}}}
        }
        transfer=job
        let delivery=await job.value
        guard var next=self.library else {return}
        guard !closed else {next.abandon(delivery);return}
        do {
            let result:AudienceImport
            do {result=try next.accept(delivery,at:now())} catch {self.library=next;throw error}
            self.library=next
            if selection == nil {selection=cuts.first.map{AudienceSelection(cut:$0)}}
            refresh()
            let line=PastImport.line(added:result.tally[.added] ?? 0,known:result.tally[.duplicate] ?? 0,refused:result.refused.count)
            say(.imports,([line]+result.reasons).joined(separator:"\n"))
            if result.lingering>0 {say(.storage,AudienceWriteError.lingering(result.lingering).localizedDescription)}
            keepImports{try $0.record(result,at:now(),withdrawn:next.catalog.removedSessions)}
        } catch is CancellationError {
        } catch {say(.imports,"Nothing was imported because the catalog could not be saved. "+error.localizedDescription)}
    }
    private func keepImports(_ edit:(inout ImportHistory) throws->Void) {
        do {try edit(&imports)} catch {say(.history,ImportHistory.unsaved(error))}
    }
    private func unname(_ sessions:Set<UUID>) {
        keepImports{try $0.forget(sessions)}
        dismiss(.imports)
    }
    func clearImports() {keepImports{try $0.clear()}}
    func withdraw(_ id:UUID) {
        guard change("The session was not withdrawn. ",{try $0.withdraw(id)}) else {return}
        unname([id])
    }
    func open(_ url:URL) {
        let opened=url.startAccessingSecurityScopedResource() ? url : nil
        do {
            let signature=try identity(url)
            access?.stopAccessingSecurityScopedResource()
            access=opened
            let asset=AVURLAsset(url:url)
            player.replaceCurrentItem(with:AVPlayerItem(asset:asset))
            matchTask?.cancel()
            matching=nil
            proposal=nil
            masterPrint=nil
            masterURL=url
            masterName=url.lastPathComponent
            timing=nil
            duration=0
            aspect=16.0/9
            picture=CGSize(width:1920,height:1080)
            time=0
            draftTime=nil
            draftEnd=nil
            scenes.open(url,signature)
            master=signature
            dismiss(.film)
            let kept=drafts[signature]
            dropped=[]
            dismiss(.draft)
            restoring=true
            verdict=kept?.verdict ?? .note
            draftTime=kept?.time
            draft=kept?.text ?? ""
            suggested=kept?.suggested
            if !draft.isEmpty {draftEnd=kept?.end}
            edits=Dictionary(uniqueKeysWithValues:(kept?.edits ?? []).map{($0.id,$0)})
            restoring=false
            Task {@MainActor in
                let found=(try? await FilmTiming.read(asset)) ?? FilmTiming()
                guard let length=try? await asset.load(.duration).seconds,
                      let track=try? await asset.loadTracks(withMediaType:.video).first,
                      let (size,transform)=try? await track.load(.naturalSize,.preferredTransform) else {
                    guard masterURL==url else{return}
                    timing=FilmTiming()
                    say(.film,"The master's duration and frame rate could not be read. Notes use 24 fps.")
                    return
                }
                guard masterURL==url else{return}
                let shown=size.applying(transform)
                duration=length
                timing=found
                if shown.width != 0,shown.height != 0 {
                    aspect=abs(shown.width/shown.height)
                    picture=CGSize(width:abs(shown.width).rounded(),height:abs(shown.height).rounded())
                }
            }
        } catch {
            opened?.stopAccessingSecurityScopedResource()
            say(.film,"The master could not be opened. "+error.localizedDescription)
        }
    }
    private func keepDraft() {
        guard let master,!restoring else {return}
        let changed=edits.values.sorted{$0.id.uuidString<$1.id.uuidString}
        let kept=draft.isEmpty && changed.isEmpty ? nil:StudioDraft(text:draft,verdict:verdict,time:draftTime,end:draftEnd,edits:changed.isEmpty ? nil:changed,suggested:suggested)
        guard drafts[master] != kept else {return}
        drafts[master]=kept
        do {
            try FileManager.default.createDirectory(at:draftFile.deletingLastPathComponent(),withIntermediateDirectories:true)
            try JSONEncoder().encode(drafts).write(to:draftFile,options:.atomic)
        } catch {say(.edit,"The unsaved note will be lost when this window closes. "+error.localizedDescription)}
    }
    func close() {
        closed=true
        review=nil
        latest?.forget()
        transfer?.cancel()
        cancelMatch()
        scenes.close()
        sweep?.cancel()
        sweep=nil
        starting?.cancel()
        if let observer {player.removeTimeObserver(observer);self.observer=nil}
        player.pause()
        player.replaceCurrentItem(with:nil)
        access?.stopAccessingSecurityScopedResource()
        access=nil
        masterURL=nil
        masterPrint=nil
        master=nil
        proposal=nil
        forgetReactions()
        changes.ask(nil)
    }
    func seek(_ t:Double) {
        release()
        time=held(t.isFinite ? max(0,t,clock.seconds(clock.frame(at:t))):0)
        guard player.currentItem != nil else {return}
        landing+=1
        player.seek(to:filmTime(time),toleranceBefore:.zero,toleranceAfter:.zero){[weak self] _ in
            Task {@MainActor in self?.landed()}
        }
    }
    // AVPlayer can report that it plays and stay on one frame when it was playing during a jump. Setting the speed again frees it, so that is done until the film moves.
    // Each wait is twice as long as the last, so a slow machine gets the time to start.
    private func landed() {
        landing-=1
        guard landing==0 else {return}
        let start=player.currentTime()
        starting?.cancel()
        starting=Task{@MainActor [weak self] in
            var wait=300
            while let self,!Task.isCancelled,self.landing==0,self.player.rate != 0,self.player.currentTime()==start {
                let speed=self.player.rate
                self.player.rate=0
                self.player.rate=speed
                try? await Task.sleep(for:.milliseconds(wait))
                wait*=2
            }
        }
    }
    private var lastFrame:Double {let rate=timing?.steps ?? clock.rate;return rate.seconds(rate.last(duration))}
    private func held(_ t:Double)->Double {duration>0 ? min(t,lastFrame):t}
    private func passed(_ t:Double) {
        guard landing==0 else {return}
        time=held(t)
        guard let end=stopping,t>=end else {return}
        guard !ahead.isEmpty else {release();player.pause();return}
        play(ahead)
    }
    func watch(from t:Double,to end:Double) {
        seek(t)
        guard master != nil else {return}
        stopping=end
        player.play()
    }
    func watch(_ moments:[SharedMoment]) {
        guard master != nil else {return}
        play(moments.map(\.stretch).sorted{$0.lowerBound<$1.lowerBound}.reduce(into:[]) {out,next in
            guard let last=out.last,next.lowerBound<=last.upperBound else {out.append(next);return}
            out[out.count-1]=last.lowerBound...max(last.upperBound,next.upperBound)
        })
    }
    private func play(_ stretches:[ClosedRange<Double>]) {
        guard let next=stretches.first else {return}
        watch(from:next.lowerBound,to:max(next.lowerBound,held(next.upperBound)))
        ahead=Array(stretches.dropFirst())
        showing=true
    }
    func watch(_ m:SharedMoment) {watch(from:m.stretch.lowerBound,to:m.stretch.upperBound)}
    func toggle() {
        if !showing {stopping=nil}
        guard player.rate==0 else {player.pause();return}
        if duration>0 && time>=lastFrame {seek(0)}
        player.play()
    }
    func propose(_ signature:String) {
        guard let master,let url=masterURL else {return}
        guard let package=sessions.first(where:{$0.signature==signature && $0.fingerprint != nil}),let source=package.fingerprint else {
            say(.matching,"No session of this cut carries a sound fingerprint, so it cannot be matched to the master.")
            return
        }
        matchTask?.cancel()
        proposal=nil
        matching=signature
        let known=masterPrint,duration=package.duration
        matchTask=Task.detached(priority:.userInitiated){[weak self] in
            do {
                let print:FilmFingerprint
                if let known {print=known} else {print=try await FilmFingerprint.extract(url)}
                try Task.checkCancellation()
                let found=CutProposal(source.match(master:print),source:signature,master:master,duration:duration)
                try Task.checkCancellation()
                await self?.matched(found,print:print)
            } catch is CancellationError {
            } catch {
                await self?.unmatched(signature,master:master,error:error)
            }
        }
    }
    private func matched(_ found:CutProposal,print:FilmFingerprint) {
        guard found.master == master,matching == found.source else {return}
        masterPrint=print
        matching=nil
        proposal=found.spans.isEmpty ? nil : found
        if found.spans.isEmpty {say(.matching,"No unambiguous match between this cut and the master. Nothing was mapped.")}
    }
    private func unmatched(_ signature:String,master:String,error:Error) {
        guard master == self.master,matching == signature else {return}
        matching=nil
        say(.matching,"The master's sound could not be read, so nothing was mapped. "+error.localizedDescription)
    }
    func cancelMatch() {matchTask?.cancel();matching=nil}
    func discard() {proposal=nil}
    func confirm(_ proposal:CutProposal,by name:String,picture:Bool) {
        guard let mapping=proposal.mapping(confirmedBy:name,at:Date(),picture:picture) else {return}
        guard change("The mapping was not saved. ",{try $0.confirm(mapping)}) else {return}
        self.proposal=nil
        say(.matching,"Mapping confirmed for \(mapping.spans.count) spans."+(picture ? "" : " Timing is aligned. The overlay stays off until the framing is confirmed."))
    }
    func confirm(_ mapping:CutMapping) {change{try $0.confirm(mapping)}}
    func arrange(_ scenes:[FilmScene]?) {
        guard let master else {return}
        change{try $0.arrange(scenes,master:master)}
    }
    func note(_ text:String,_ verdict:Verdict)->Bool {
        save(AudienceNote(master:draftTime ?? time,end:draftEnd,text:text,verdict:verdict,made:Date()))
    }
    func save(_ note:AudienceNote)->Bool {
        guard let master else {return false}
        return change("The note was not saved. ",recalculating:false){try $0.note(note,master:master)}
    }
    func name(_ code:String,_ text:String,study:String?)->NameOutcome? {
        var outcome:NameOutcome?
        guard change("The name was not saved. ",recalculating:false,{outcome=try $0.name(code,text,study:study)}),let catalog=library?.catalog else {return nil}
        return outcome ?? (catalog.names?[code]==nil ? .cleared:catalog.confirmed(code) ? .matched:.own)
    }
    func drop(_ id:UUID) {
        guard let master,let note=notes.first(where:{$0.id==id}) else {return}
        if change(recalculating:false,{try $0.drop(id,master:master)}) {dropped.append((note,scenes.history.past.count))}
    }
    @discardableResult func undo()->Bool {
        guard let last=dropped.last,last.depth>=scenes.history.past.count else {return retrace(back:true)}
        guard save(last.note) else {return true}
        dropped.removeLast()
        return true
    }
    func moveDraft() {
        guard draftTime != nil else {return}
        if let words=suggested,draft.hasPrefix(words) {
            draft=String(draft.dropFirst(words.count))
            guard !draft.isEmpty else {return}
        }
        suggested=nil
        draftTime=time;draftEnd=nil
        keepDraft()
    }
    func endDraft() {
        guard let draftTime,time>draftTime else {return}
        draftEnd=time
        keepDraft()
    }
    @discardableResult func begin(_ m:SharedMoment)->Bool {begin(m.start...m.end,m.counted+". ")}
    @discardableResult func begin(_ seconds:ClosedRange<Int>,_ words:String)->Bool {
        guard draft==suggested || draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            say(.draft,"You are still writing a note at \(clock.span(draftTime ?? time,draftEnd)). Add it or clear its text, then choose the moment again.")
            return false
        }
        player.pause()
        seek(Double(seconds.lowerBound))
        draft=words
        suggested=words
        draftTime=time;draftEnd=Double(seconds.upperBound+1)
        dismiss(.draft)
        keepDraft()
        return true
    }
    func release() {stopping=nil;ahead=[];showing=false}
    func use(_ clock:FilmClock?) {
        guard let master else {return}
        change(recalculating:false){try $0.keep(clock,master:master)}
    }
    func mark(moments:Bool) {
        guard let master else {return}
        change("The choice was not saved. ",recalculating:false){try $0.mark(moments,master:master)}
    }
}

struct StudioBusy:View {
    @ObservedObject var studio:Studio
    var body:some View {
        if let busy=studio.busy {
            HStack(spacing:8) {
                ProgressView().controlSize(.small)
                Text(busy).font(.callout)
            }
            .padding(.horizontal,14).padding(.vertical,8)
            .background(.black.opacity(0.8),in:Capsule())
            .padding(16)
            .allowsHitTesting(false)
        }
    }
}
#endif
