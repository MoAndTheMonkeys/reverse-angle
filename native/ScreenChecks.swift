import SwiftUI
import AVFoundation
import Vision

@main enum ScreenChecks {
    @MainActor static func main() async throws {
        _=NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let output=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let scratch=FileManager.default.temporaryDirectory.appendingPathComponent("screens-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:scratch)}

        try await door(scratch,output)
        let film=scratch.appendingPathComponent("sample.mp4")
        let began=Date()
        try await SampleStudy.film(to:film)
        let asset=AVURLAsset(url:film)
        let length=try await asset.load(.duration).seconds
        precondition(abs(length-SampleStudy.duration)<0.1,"the sample film runs for its declared length")
        precondition(Date().timeIntervalSince(began)<60)

        let library=try SampleStudy.library(in:scratch,film:film,arranged:false)
        precondition(library.catalog.sessions.count==48 && library.catalog.label(SampleStudy.names.keys.first!)==SampleStudy.names.values.first!)
        let studio=Studio(file:library.file)
        try shoot(StudioView(studio:studio),CGSize(width:960,height:700),"studio-opening-960",output)
        studio.selection=AudienceSelection(cut:StudioPackage.code(study:SampleStudy.study,cut:SampleStudy.fullCut))
        studio.open(film)
        let deadline=Date().addingTimeInterval(10)
        while studio.duration==0 && Date()<deadline {try await Task.sleep(for:.milliseconds(50))}
        await studio.settled()
        precondition(studio.duration>0 && studio.summary?.sessions==28)
        while studio.testing && Date()<deadline {try await Task.sleep(for:.milliseconds(50))}
        precondition((studio.reactions?.moments.count ?? 0)>=3,"the sample study's shared moments reach the studio")
        let resolve=studio.export(.resolve,moments:true).first?.text ?? "",sheet=studio.export(.csv,moments:true).first?.text.components(separatedBy:"\r\n") ?? []
        precondition(resolve.contains("28 of 28 viewers changed mouth position") && sheet.filter{$0.contains("Moved together")}.count==studio.reactions!.moments.count,"shared moments reach the edit")
        precondition(sheet[0].hasSuffix(",tested,mouth_changes,head_turns,face_visible_pct,end_timecode"),"the sheet carries movement counts")
        let patience=Date().addingTimeInterval(30)
        while studio.scenes.table==nil && Date()<patience {try await Task.sleep(for:.milliseconds(50))}
        precondition(studio.scenes.shots?.starts.count==SampleStudy.shotStarts.count && studio.scenes.table?.viewers==28,"opening a master finds its shots and measures each scene")
        for t in studio.scenes.scenes.map(\.start)+studio.scenes.shots!.starts {_=await studio.scenes.still(studio.scenes.shots!.still(t))}
        for m in studio.reactions!.moments {_=await studio.scenes.still(Double(m.start)+ReportDraft.settle)}
        studio.seek(Double(SampleStudy.reactions[0].seconds.lowerBound+1))
        for role in StudioRole.allCases {
            studio.role=role
            for width in [1240.0,960] {
                try shoot(StudioView(studio:studio),CGSize(width:width,height:1500),"studio-\(role.rawValue.lowercased())-\(Int(width))",output)
            }
        }
        precondition(studio.basis?.sentence=="28 people counted of 48 imported sessions.","the sample says who is counted: \(studio.basis?.sentence ?? "nothing")")
        try shoot(BasisPanel(studio:studio,basis:studio.basis!),CGSize(width:460,height:560),"studio-basis-460",output)
        studio.role = .editor
        studio.mark(moments:false)
        precondition(studio.exportHold(moments:studio.marksMoments)?.contains("no notes yet")==true,"an empty export says what is missing")
        for width in [900.0,630] {try shoot(NotesPanel(studio:studio),CGSize(width:width,height:360),"notes-held-\(Int(width))",output)}
        studio.mark(moments:true)
        for (seconds,text,verdict) in [(24.0,"Hold two frames longer on the envelope",Verdict.note),(67.5,"Leave room before the next line. Two theatres covered it.",.keep),
            (89,"Trim the second half of the walk and keep the footsteps. The door sound still has to land on the cut.",.revise),(110,"الصمت هنا أطول من اللازم\nTry the shorter take",.retest)] {
            precondition(studio.save(AudienceNote(master:seconds,text:text,verdict:verdict,made:Date())))
        }
        precondition(studio.timing?.needs != nil,"the sample film carries no timecode")
        for width in [900.0,630] {try shoot(NotesPanel(studio:studio),CGSize(width:width,height:620),"notes-first-\(Int(width))",output)}
        studio.use(FilmClock(rate:FrameRate(24),starting:"01:00:00:00",drop:false))
        studio.seek(92)
        studio.draft="The cut feels late"
        studio.seek(95.5)
        studio.edits[studio.notes[2].id]=studio.notes[2]
        for width in [900.0,630] {try shoot(NotesPanel(studio:studio),CGSize(width:width,height:620),"notes-editing-\(Int(width))",output)}
        studio.draft="";studio.edits=[:]
        for width in [1240.0,960] {try shoot(StudioView(studio:studio),CGSize(width:width,height:1700),"studio-notes-\(Int(width))",output)}
        let reel=FilmClock(rate:FrameRate(30000,1001),starting:"01:00:00:00",drop:true)!
        for width in [860.0,560] {
            try shoot(EditExport(clock:reel,timing:FilmTiming(),chosen:true,hold:nil,use:{_ in},files:{_ in []},failed:{_ in},steps:EditTarget.resolve.steps(reel),setting:true,label:reel.label(0),drop:true,rate:reel.rate).padding(24),CGSize(width:width,height:320),"export-setting-\(Int(width))",output)
        }
        try shoot(StudioView(studio:studio),CGSize(width:1240,height:820),"studio-notes-window",output) {window in press(window,"=",24,.command);press(window,"=",24,.command)}
        studio.begin(studio.reactions!.moments[0])
        try shoot(StudioView(studio:studio),CGSize(width:960,height:820),"studio-notes-wide",output) {window in press(window,"s",1,[.command,.control])}
        try shoot(StudioView(studio:studio),CGSize(width:960,height:820),"studio-notes-moment",output) {window in press(window,"m",46)}
        studio.draft=""
        studio.compareCut=StudioPackage.code(study:SampleStudy.study,cut:SampleStudy.shortCut)
        await studio.settled()
        precondition(studio.comparison != nil && studio.comparison?.refusal==nil,"the sample cuts compare on one master")
        await studio.changes.settled()
        let changes=studio.changes.found
        precondition(changes?.rows.map(\.verdict)==[.changed,.absent(.other),.similar,.similar],"the sample cuts differ at the joke and in the removed scene: \(changes?.rows.map(\.verdict) ?? [])")
        for width in [1240.0,960] {try shoot(StudioView(studio:studio),CGSize(width:width,height:2500),"studio-compare-\(Int(width))",output)}
        try verdicts(output)
        let whole=studio.selection
        studio.selection?.sites=[studio.sites[0]]
        precondition(studio.busy != nil && studio.summary?.sessions==28,"the last result stays on screen while the next is calculated")
        precondition(studio.changes.found==nil && studio.changes.testing,"a new pair of audiences never shows the last pair's changes")
        try shoot(StudioView(studio:studio),CGSize(width:1240,height:900),"studio-updating-1240",output)
        studio.selection=whole
        await studio.settled()
        studio.compareCut=nil
        precondition(studio.changes.found==nil && !studio.changes.testing)
        try await follows(studio,output)
        studio.arrange(zip(SampleStudy.starts,SampleStudy.scenes).map{FilmScene(start:$0,name:$1.name)})
        studio.scenes.order = .mouth
        let settled=Date().addingTimeInterval(10)
        while studio.scenes.table?.rows.map(\.title) != SampleStudy.scenes.map(\.name) && Date()<settled {try await Task.sleep(for:.milliseconds(50))}
        precondition(studio.scenes.table?.ordered(.mouth,falling:true).first?.title=="The joke","the scene with the planted reaction leads its figure")
        for t in SampleStudy.starts {_=await studio.scenes.still(studio.scenes.shots!.still(t))}
        for width in [1240.0,960] {try shoot(StudioView(studio:studio),CGSize(width:width,height:1500),"studio-scenes-\(Int(width))",output)}
        let walkout=SceneRow(number:4,scene:FilmScene(start:SampleStudy.starts[3],name:"The joke"),end:SampleStudy.starts[4],shots:3,moments:1,figures:[
            .face:SceneFigure(share:0.93,viewers:28,compared:.init(share:0.94,usual:0.92,viewers:18)),.head:SceneFigure(share:0.05,viewers:28,compared:.init(share:0.05,usual:0.05,viewers:18)),
            .mouth:SceneFigure(share:0.12,viewers:28,compared:.init(share:0.05,usual:0.04,viewers:18))])
        try shoot(HStack(alignment:.top,spacing:14) {
            ForEach([walkout,studio.scenes.table!.rows[4]]) {SceneCard(desk:studio.scenes,row:$0,still:SampleStudy.starts[3]+2,clock:studio.clock,current:false,chosen:false,people:28,open:{},extend:{})}
        }.padding(20),CGSize(width:560,height:360),"scene-card-walkout",output)
        studio.scenes.order = .film
        studio.scenes.choose(from:SampleStudy.starts[3],to:SampleStudy.starts[5])
        for (window,panel) in [(1240,922.0),(960,642)] {
            let host=mount(ScenePanel(studio:studio).padding(1),CGSize(width:panel,height:760))
            for _ in 0..<12 {host.layoutSubtreeIfNeeded();try await Task.sleep(for:.milliseconds(50))}
            try capture(host,"studio-range-\(window)",output)
        }
        let found=studio.reactions,full=studio.selection!
        studio.selection=AudienceSelection(cut:full.cut,viewing:.repeated)
        precondition(studio.reactions?.state == .repeats && !studio.testing,"repeat viewings are not tested")
        studio.selection=AudienceSelection(cut:full.cut,sites:[studio.sites[0]])
        precondition(studio.reactions==nil && studio.testing,"a new audience never shows the last one's moments")
        studio.selection=full
        precondition(studio.reactions==found && !studio.testing,"a tested audience comes back without a second test")
        for id in studio.sessions.filter({$0.cut==full.cut}).dropFirst(4).map(\.id) {studio.withdraw(id)}
        while studio.testing {try await Task.sleep(for:.milliseconds(20))}
        precondition(studio.reactions?.state == .tooFew && studio.reactions?.moments.isEmpty==true,"four remaining viewers give no moments")
        studio.close()
        precondition(!studio.testing && studio.reactions==nil,"closing the studio leaves no test running")
        let again=Studio(file:library.file)
        await again.settled()
        again.open(film)
        precondition(again.scenes.shots?.starts.count==SampleStudy.shotStarts.count && again.scenes.progress==nil && again.scenes.scenes.first?.name==SampleStudy.scenes[0].name,"a reopened film has its shots and scenes at once")
        let left=again.sessions
        again.close()
        let kept=scratch.appendingPathComponent("sample-catalog.audience/sessions")
        let files=left.prefix(2).map{kept.appendingPathComponent($0.id.uuidString+".json")}
        try FileManager.default.removeItem(at:files[0])
        try Data("damaged".utf8).write(to:files[1])
        let hurt=Studio(file:library.file)
        await hurt.settled()
        precondition(hurt.damage.count==2 && hurt.sessions.count==left.count-2)
        try shoot(StudioView(studio:hurt),CGSize(width:960,height:900),"studio-damaged-960",output)
        hurt.close()
        try await lanes(output)
        try await firstUse(scratch,film,output)

        let store=SessionStore(root:scratch.appendingPathComponent("store"),reserve:0)
        let report=SampleStudy.report(signature:try identity(film))
        let recorder=try store.open(Manifest(id:report.id,camera:true,header:report))
        _=try recorder.sealNow(report)
        store.ended(report.id)
        let run=Screening(store:store)
        run.source=film
        run.player.isMuted=true
        await run.restore(report.id)
        precondition(run.phase == .review && !run.report.moments.isEmpty)
        for width in [1150.0,680] {try shoot(ReportView(run:run),CGSize(width:width,height:1250),"review-\(Int(width))",output)}
        run.seek(12)
        let placed=run.markHere()
        run.report.moments[run.report.moments.firstIndex{$0.time==placed}!].note="The harbour shot runs long"
        run.edited()
        for width in [1150.0,680] {
            let host=mount(ReportView(run:run),CGSize(width:width,height:1450))
            try await Task.sleep(for:.seconds(1))
            try capture(host,"review-marker-\(Int(width))",output)
        }
        var sided=run.report
        sided.startError=nil;sided.endError=nil;sided.startAcross=0.06;sided.endAcross=0.08
        for i in sided.samples.indices {sided.samples[i].point=Point(x:0.5+0.35*sin(sided.samples[i].t/9),y:0.5)}
        sided.analyze()
        precondition(sided.sides && !sided.gaze && sided.samples.allSatisfy{$0.point==nil})
        run.report=sided
        run.seek(14)
        let banded=mount(ReportView(run:run),CGSize(width:1150,height:1250))
        try await Task.sleep(for:.seconds(1))
        try capture(banded,"review-sides-1150",output)
        sided.endAcross=nil
        run.report=sided.reviewed()
        let open=mount(ReportView(run:run),CGSize(width:1150,height:1250))
        try await Task.sleep(for:.seconds(1))
        try capture(open,"review-unchecked-1150",output)
        let told=try words("review-unchecked-1150",output)
        precondition(told.contains{$0.contains("Not checked at the end")},"the picture says the positions are unchecked")
        run.stop()
        try await sessions(scratch,film,output)
        print("SCREENS_OK",try FileManager.default.contentsOfDirectory(atPath:output.path).filter{$0.hasSuffix(".png")}.count)
    }

    @MainActor static func press(_ window:NSWindow,_ key:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags=[]) {
        let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:window.windowNumber,context:nil,characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:code)!
        if flags.isEmpty {NSApp.sendEvent(event)} else {_=window.performKeyEquivalent(with:event)}
    }

    @MainActor static func sided(_ scratch:URL,_ film:URL,_ output:URL) async throws {
        let signature=try identity(film),now=Date()
        let people=SampleStudy.sessions(signature:signature,made:now.addingTimeInterval(-86_400)).prefix(12).enumerated().map{i,p in
            var p=p
            for k in p.bins.indices where i<9 {p.bins[k].side=(k/8)%3==0 ? .left:(k/8)%3==1 ? (i<7 ? .right:.middle):i%2==0 ? .middle:.unclear}
            return p
        }
        var library=try AudienceLibrary(file:scratch.appendingPathComponent("sided/catalog.json"),now:now)
        try library.seed(people,mapping:SampleStudy.mapping(master:signature,at:now),names:SampleStudy.names,at:now)
        let studio=Studio(file:library.file)
        await studio.settled()
        studio.selection=AudienceSelection(cut:people[0].cut)
        await studio.settled()
        studio.open(film)
        let deadline=Date().addingTimeInterval(20)
        while studio.duration==0 && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
        await studio.settled()
        while studio.testing && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
        studio.seek(12)
        try shoot(StudioView(studio:studio,explore:{}),CGSize(width:1240,height:1500),"studio-sides-1240",output)
        let seen=try words("studio-sides-1240",output)
        precondition(seen.contains{$0.contains("Most looked here")} && !seen.contains{$0.contains("7 of 9")} && seen.contains{$0.contains("Left to right")},"the studio names the shared side: \(seen)")
        studio.close()
    }

    @MainActor static func firstUse(_ scratch:URL,_ film:URL,_ output:URL) async throws {
        let small=CGSize(width:960,height:820),wide=CGSize(width:1240,height:820)
        for (name,progress) in [("studio-locked",nil),("studio-locked-making",0.43)] as [(String,Double?)] {
            try shoot(LockedStudio(refusal:"",progress:progress,problem:nil,unlock:{},explore:{},cancel:{}),small,name,output)
        }
        try shoot(LockedStudio(refusal:"",progress:nil,problem:nil,unlock:{},explore:{},cancel:{}),CGSize(width:960,height:660),"studio-locked-smallest",output)
        for name in ["studio-locked","studio-locked-smallest"] {
            let first=try words(name,output)
            precondition(["Reverse Angle","Unlock studio","Explore a sample study","Made by MO and The Monkeys"].allSatisfy{want in first.contains{$0.contains(want)}},"the studio's first screen carries the name, both ways in and the maker: \(first)")
        }
        let empty=Studio(file:scratch.appendingPathComponent("empty.json"))
        await empty.settled()
        for size in [small,wide] {try shoot(StudioView(studio:empty,explore:{}),size,"studio-empty-\(Int(size.width))",output)}
        empty.close()

        let folder=scratch.appendingPathComponent("tour")
        let named=Studio(file:try SampleStudy.library(in:folder,film:film).file)
        let full=StudioPackage.code(study:SampleStudy.study,cut:SampleStudy.fullCut)
        await named.settled()
        named.selection=AudienceSelection(cut:full)
        await named.settled()
        try shoot(StudioView(studio:named,explore:{}),wide,"studio-no-film-1240",output)
        named.open(film)
        let deadline=Date().addingTimeInterval(10)
        while named.duration==0 && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
        await named.settled()
        let ready=Date().addingTimeInterval(20)
        while named.scenes.table==nil && Date()<ready {try await Task.sleep(for:.milliseconds(50))}
        precondition(named.scenes.scenes.title(at:58)=="The joke" && named.scenes.scenes.count==SampleStudy.scenes.count,"the sample opens with its scenes named")
        for t in SampleStudy.starts {_=await named.scenes.still(named.scenes.shots!.still(t))}
        while named.testing && Date()<ready {try await Task.sleep(for:.milliseconds(20))}
        for m in named.reactions?.moments ?? [] {_=await named.scenes.still(Double(m.start)+ReportDraft.settle)}
        named.seek(62)
        for size in [small,wide,CGSize(width:1728,height:1080),CGSize(width:960,height:2600),CGSize(width:1240,height:2300)] {try shoot(StudioView(studio:named,leave:{}),size,"studio-sample-\(Int(size.width))\(size.height>1100 ? "-tall":"")",output)}
        let offered=try words("studio-sample-1240",output)
        precondition(offered.contains{$0.contains("Viewers shared 4 moments")} && offered.contains{$0.contains("Play all 4 in a row")},"the result opens with its headline and one button: \(offered)")
        named.player.isMuted=true
        named.watch(named.reactions?.moments ?? []);named.player.pause()
        try shoot(StudioView(studio:named,leave:{}),wide,"studio-in-a-row",output)
        let playing=try words("studio-in-a-row",output)
        precondition(playing.contains{$0.contains("Moment 1 of 4")} && playing.contains{$0.contains("Stop")},"the row says where it is: \(playing)")
        named.release();named.seek(62)
        try shoot(StudioView(studio:named,leave:{}),small,"studio-quick-note",output) {window in press(window,"m",46)}
        for code in SampleStudy.names.keys {_=named.name(code,"",study:nil)}
        precondition(named.label(full)=="Cut "+full.prefix(8))
        named.message="42 added · 2 not imported\nguest-07.reverse: Sealed for another studio.\nguest-31.reverse: The device is paired but not allowed to deliver this study. Allow it in Sender pairing."
        for size in [CGSize(width:960,height:1100),CGSize(width:1240,height:1100)] {try shoot(StudioView(studio:named,explore:{}),size,"studio-unnamed-\(Int(size.width))",output)}
        named.message=nil
        for kind in [StudioMessage.Kind.storage,.imports,.film] {named.say(kind,(1...9).map{"guest-0\($0).reverse: Sealed for another studio."}.joined(separator:"\n"))}
        try shoot(StudioView(studio:named,explore:{}),CGSize(width:960,height:660),"studio-three-messages",output)
        named.message=nil
        _=named.name(full,"Festival version",study:nil)
        try shoot(StudioView(studio:named,explore:{}),small,"studio-own-name",output)
        _=named.name(full,"",study:nil)
        try await sided(scratch,film,output)
        for (name,study,words) in [("name-blank","",""),("name-own",SampleStudy.study,"Festival version"),("name-confirmed",SampleStudy.study,SampleStudy.fullCut)] {
            try shoot(NameCard(studio:named,code:full,hint:study,words:words,close:{}),CGSize(width:380,height:430),name,output)
        }
        try shoot(SessionFinder(studio:named,typed:"5A000007",withdraw:{_ in}),CGSize(width:700,height:200),"studio-withdraw",output)
        named.withdraw(named.find("5A000007")[0].id)
        await named.settled()
        try shoot(SessionFinder(studio:named,typed:"5A000007",withdraw:{_ in}),CGSize(width:700,height:200),"studio-withdrawn",output)
        for viewing in Viewing.allCases {
            named.selection=AudienceSelection(cut:full,sites:[named.sites[0]],from:named.sessions[9].made,viewing:viewing)
            await named.settled()
            try shoot(BasisPanel(studio:named,basis:named.basis!),CGSize(width:460,height:640),"studio-basis-"+(viewing == .first ? "filtered":"repeats"),output)
        }
        named.close()
        try shoot(ShortcutList(mark:"Write a note at the playhead",stops:"scene, moment or note",more:StudioView.keys),CGSize(width:500,height:660),"shortcuts",output)
    }

    @MainActor static func lanes(_ output:URL) async throws {
        let shared=[1500,2700,4020,6300]
        func audience(_ viewers:Int,_ planted:Bool,eyes:Bool=false)->[StudioPackage] {
            (0..<viewers).map{i in
                var random=SeededGenerator(UInt64(300+i)),head=[Int:Bool](),mouth=[Int:Bool]()
                for s in 0..<7200 {
                    if random.next()%70==0 {head[s]=true;head[s+1]=true}
                    if random.next()%50==0 {mouth[s]=true;mouth[s+1]=true}
                }
                for (n,s) in shared.enumerated() where planted && (i*7+n*3)%10<6 {
                    let at=s+Int(random.next()%3)
                    if n%2==0 {mouth[at]=true;mouth[at+1]=true} else {head[at]=true;head[at+1]=true}
                }
                let away=Int(random.next()%7000)
                return StudioPackage(id:UUID(),study:"S",cut:"C",site:"site \(i%2)",participant:"P\(i)",made:Date(timeIntervalSince1970:Double(i)*60),duration:7200,
                    bins:(0..<7200).map{s in
                        let lost=(away..<away+150).contains(s) || i>=4 && (5000..<5200).contains(s),on=eyes && !lost ? (s/400%3==0 ? 0.6:0.85):0
                        return StudioBin(second:s,span:1,on:on,outside:eyes && !lost ? 0.9-on:0,unknown:eyes && !lost ? 0.1:1,face:lost ? 0:0.95,x:on>0 ? 0.5:nil,y:on>0 ? 0.5:nil,
                            headTurn:!lost && head[s]==true,mouthChange:!lost && mouth[s]==true)
                    },retention:.indefinite)
            }
        }
        for (name,packages) in [("moments",audience(30,true)),("quiet",audience(12,false)),("eyes",audience(30,true,eyes:true))] {
            let summary=AudienceSummary(packages,selection:AudienceSelection(cut:"C")){_ in .own}
            let reactions=try await SharedReactions.test(packages.map{ReactionViewer($0,.own)})
            precondition(reactions.moments.map{$0.peak/10}==(name=="quiet" ? []:shared.map{$0/10}),"\(name): \(reactions.moments.map(\.sentence))")
            for width in name=="moments" ? [922.0,642]:[642.0] {
                let view=VStack(alignment:.leading,spacing:18) {
                    LaneStack(lanes:[.mouth,.head,.face]+(summary.measured ? [.eyes]:[]),summary:summary,reactions:reactions,span:7200,time:2701,clock:FilmClock(),revision:0,seek:{_ in})
                    SharedMomentsPanel(reactions:reactions,testing:false,time:2701,clock:FilmClock(),place:{"Scene \(Int($0)/600+1)"},watch:{_ in})
                    ReactionDetails(reactions:reactions).panel()
                }.padding(24)
                try shoot(view,CGSize(width:width+48,height:920),"lanes-\(name)-\(Int(width))",output)
            }
        }
    }
    @MainActor static func verdicts(_ output:URL) throws {
        func row(_ start:Int,_ movement:Movement,_ first:(Int,Int)?,_ other:(Int,Int)?,_ verdict:CutChange.Verdict,beside:CutSide?=nil)->CutChange {
            func count(_ c:(Int,Int)?)->CutChange.Count? {c.map{CutChange.Count(moved:$0.0,tested:$0.1,expected:1)}}
            return CutChange(movement:movement,start:start,end:start+2,peak:start+1,first:count(first),other:count(other),verdict:verdict,chance:nil,beside:beside)
        }
        let rows=[row(61,.mouth,(24,28),(5,20),.changed),row(640,.head,(13,25),nil,.absent(.other)),row(672,.head,(12,28),(11,20),.similar,beside:.other),
            row(1810,.mouth,nil,(16,19),.tooFew),row(4031,.mouth,(19,28),nil,.unmatched(.other)),row(5022,.mouth,nil,(14,20),.elsewhere(.other)),row(5100,.head,nil,(11,20),.unplaced(.other))]
        for width in [900.0,600] {
            let view=VStack(alignment:.leading,spacing:18) {
                CutChangeList(changes:CutChanges(.compared,sessions:[28,20],viewers:[28,20],rounds:999,rows:rows),first:"Festival version",other:"Shorter version for the May screening",time:62,clock:FilmClock(),watch:{_,_ in}).panel()
                CutChangeList(changes:CutChanges(.seenBoth(3),sessions:[28,20]),first:"A",other:"B",time:0,clock:FilmClock(),watch:{_,_ in}).panel()
                CutChangeList(changes:CutChanges(.compared,sessions:[28,20],viewers:[28,20],rounds:999),first:"A",other:"B",time:0,clock:FilmClock(),watch:{_,_ in}).panel()
                CutChangeDetails(changes:CutChanges(.compared,sessions:[28,20],viewers:[28,20],rounds:999)).panel()
            }.padding(24)
            try shoot(view,CGSize(width:width,height:1400),"compare-verdicts-\(Int(width))",output)
        }
    }
    @MainActor static func follows(_ studio:Studio,_ output:URL) async throws {
        struct Host:View {
            @ObservedObject var studio:Studio
            var body:some View {ScenePanel(studio:studio).equatable().background(paper).foregroundStyle(.white).tint(coral).environment(\.colorScheme,.dark)}
        }
        let host=NSHostingView(rootView:Host(studio:studio).frame(width:640,height:900)),window=NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView=host
        defer {window.contentView=nil}
        func strip(_ v:NSView)->NSScrollView? {
            if let s=v as? NSScrollView,s.frame.height>200 {return s}
            return v.subviews.lazy.compactMap(strip).first
        }
        func offset() async throws->Double {
            for _ in 0..<20 {host.layoutSubtreeIfNeeded();try await Task.sleep(for:.milliseconds(50))}
            return Double(strip(host)?.documentVisibleRect.minX ?? -1)
        }
        studio.seek(1)
        let start=try await offset()
        studio.seek(studio.duration-1)
        let end=try await offset()
        precondition(start>=0 && end>start+100,"the strip follows the playhead: \(start) to \(end)")
        let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("studio-scenes-end-640.png"))
        studio.seek(Double(SampleStudy.reactions[0].seconds.lowerBound+1))
    }
    @MainActor static func sessions(_ scratch:URL,_ film:URL,_ output:URL) async throws {
        let store=SessionStore(root:scratch.appendingPathComponent("guests"),reserve:0)
        func guest(_ consent:Bool=true,voice:Bool=false) throws -> Screening {
            let run=Screening(store:store)
            run.source=film;run.consent=consent;run.recordAudio=voice;run.player.isMuted=true
            run.studyCode="DEMO";run.cutCode="Director v3";run.siteCode="Lisbon";run.transferConsent=true
            run.report=Report(id:UUID(),title:film.lastPathComponent,camera:"Synthetic")
            run.report.signature=try identity(film)
            run.duration=SampleStudy.duration
            try run.record()
            run.phase = .film;run.readings=SampleStudy.report(signature:"").samples
            return run
        }
        func finish(_ run:Screening) async throws {
            let deadline=Date().addingTimeInterval(60)
            while run.saving && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
            precondition(!run.saving)
        }
        let size=CGSize(width:1050,height:760)
        let watched=try guest()
        watched.elapsed=SampleStudy.duration
        watched.endMovie()
        try shoot(RoomView(run:watched),size,"done-saving-1050",output)
        try await finish(watched)
        let broken=try guest()
        broken.elapsed=96;broken.readings.removeAll{$0.t>=96}
        broken.failure("Movie decoding failed.")
        try await finish(broken)
        try shoot(RoomView(run:broken),size,"done-stopped-1050",output)
        let lost=try guest()
        for sample in lost.readings.prefix(900) {lost.recorder?.append(.sample(sample))}
        lost.recorder?.flush()
        let relaunched=SessionStore(root:store.root,reserve:0),run=Screening(store:relaunched)
        let desk=TransferDesk(pairing:PairingDesk(.sender,load:{throw EnrollmentError.notBound}),courier:DeliveryCourier(store:relaunched))
        try shoot(RoomView(run:run),CGSize(width:1050,height:900),"home-recovering-1050",output)
        try shoot(Form{OperatorView(run:run,desk:desk,close:{}).library}.formStyle(.grouped),CGSize(width:760,height:820),"operator-recovering-760",output)
        await run.recovery?.value
        try shoot(Form{OperatorView(run:run,desk:desk,close:{}).library}.formStyle(.grouped),CGSize(width:760,height:820),"operator-library-760",output)
        await run.restore(broken.report.id)
        try shoot(ReportView(run:run).safeAreaInset(edge:.top,spacing:0){RecordStatus(run:run)},CGSize(width:1150,height:700),"review-checking-1150",output)
        run.stop()
        try await troubles(store,output,{try guest(voice:$0)},finish)
    }
    @MainActor static func troubles(_ store:SessionStore,_ output:URL,_ guest:(Bool) throws->Screening,_ finish:(Screening) async throws->Void) async throws {
        let root=store.root.deletingLastPathComponent().appendingPathComponent("pairing"),folder=root.appendingPathComponent("Demo results")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let keys=DeviceKeys.generate(),book=root.appendingPathComponent("sender.book")
        var sender=try Enrollment(role:.sender,keys:keys,book:book)
        let studio=try Enrollment(role:.studio,keys:.generate(),book:root.appendingPathComponent("studio.book"))
        try sender.confirm(sender.inspect(studio.export(to:root)),code:studio.code)
        try sender.bind(study:"DEMO",destination:studio.id)
        let desk=TransferDesk(pairing:PairingDesk(.sender,load:{try Enrollment(role:.sender,keys:keys,book:book)}),courier:DeliveryCourier(store:store))
        let refused=try guest(false)
        refused.elapsed=SampleStudy.duration;refused.endMovie();try await finish(refused)
        let id=refused.report.id,queued=store.layout(id).folder.appendingPathComponent(DeliveryWriter.name),deadline=Date().addingTimeInterval(20)
        while !FileManager.default.fileExists(atPath:queued.path) && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
        try Data("another file".utf8).write(to:folder.appendingPathComponent(id.uuidString.lowercased()+".reverse"))
        let camera=try guest(false)
        camera.elapsed=70;camera.readings.removeAll{$0.t>=70}
        camera.sensor.failed?("Camera interrupted");try await finish(camera)
        let voice=try guest(true)
        voice.elapsed=SampleStudy.duration;voice.recorder?.flush()
        voice.sensor.tap.fail(.audio,"Microphone unavailable or not permitted.")
        voice.endMovie();try await finish(voice)
        desk.approve(folder,study:"DEMO"){[id]}
        while desk.failures[id]==nil && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
        let run=Screening(store:store)
        await run.recovery?.value
        for width in [760.0,1050] {
            let host=mount(Form{OperatorView(run:run,desk:desk,close:{}).library}.formStyle(.grouped),CGSize(width:width,height:1250))
            for _ in 0..<4 {host.layoutSubtreeIfNeeded();try await Task.sleep(for:.milliseconds(250))}
            try capture(host,"operator-troubles-\(Int(width))",output)
        }
        desk.revoke()
    }

    @MainActor static func door(_ scratch:URL,_ output:URL) async throws {
        let home=Screening(store:nil),watched=Screening(store:SessionStore(root:scratch.appendingPathComponent("door"),reserve:0))
        for width in [1050.0,780] {try shoot(RoomView(run:home),CGSize(width:width,height:900),"guest-home-\(Int(width))",output)}
        watched.consent=true
        watched.report=Report(id:UUID(),title:"Synthetic",camera:"Synthetic")
        watched.duration=SampleStudy.duration
        try watched.record()
        watched.phase = .film;watched.readings=SampleStudy.report(signature:"").samples;watched.elapsed=SampleStudy.duration
        watched.endMovie()
        let sealing=Date().addingTimeInterval(30)
        while watched.saving && Date()<sealing {try await Task.sleep(for:.milliseconds(20))}
        try shoot(RoomView(run:watched),CGSize(width:1050,height:760),"done-saved-1050",output)
        for width in [1050.0,560] {
            let offered=Screening(store:nil)
            offered.consent=true;offered.recordVideo=true
            offered.report=Report(id:UUID(),title:"Synthetic",camera:"Synthetic")
            offered.phase = .offer;offered.warmup=offered.now-3
            try shoot(RoomView(run:offered),CGSize(width:width,height:760),"guest-offer-\(Int(width))",output)
            let following=Screening(store:nil)
            following.consent=true;following.report=Report(id:UUID(),title:"Synthetic",camera:"Synthetic")
            following.phase = .closing;following.started=following.now
            try shoot(RoomView(run:following),CGSize(width:width,height:760),"guest-closing-\(Int(width))",output)
        }
        for (name,pose,seat) in [("centre",Pose.centre,HeadPlace(x:1.2)),("closer",.centre,HeadPlace(near:0.6)),("left",.left,HeadPlace()),("hold",.right,HeadPlace(turn:15))] {
            var placement=Placement(pose)
            for i in 0...20 {placement.see(seat,at:Double(i)/30)}
            try shoot(PlacementView(placement:placement,mirror:LivePicture()),CGSize(width:1050,height:760),"placing-\(name)",output)
        }
        var circle=Placement(.circle,neutral:HeadPlace())
        for i in 0..<200 {circle.see(HeadPlace(turn:circle.guide.turn*0.93,nod:circle.guide.nod*0.93),at:Double(i)/30)}
        try shoot(PlacementView(placement:circle,mirror:LivePicture()),CGSize(width:1050,height:760),"circle-together",output)
        for i in 200..<215 {circle.see(HeadPlace(turn:circle.guide.turn-15,nod:circle.guide.nod+9),at:Double(i)/30)}
        try shoot(PlacementView(placement:circle,mirror:LivePicture()),CGSize(width:1050,height:760),"circle-behind",output)
        var aside=Placement(.circle,neutral:HeadPlace())
        for i in 0..<30 {aside.see(HeadPlace(x:0.4,turn:-15),at:Double(i)/30)}
        precondition(aside.cue == .turnRight && HeadDrawing(aside.viewer!,side:400).nose.x<HeadDrawing(aside.guide,side:400).nose.x-20,"the arrow points the way the words say")
        let along=try words("circle-together",output,bottom:0.16),behind=try words("circle-behind",output,bottom:0.16)
        precondition(along.contains{$0.contains("Follow the gold head")} && along.contains{$0.contains("Keep your eyes on the dot")},"the circle says what to do: \(along)")
        precondition(behind.contains{$0.contains("Turn right")} && behind.contains{$0.contains("waits for you")},"and which way is back: \(behind)")
        let asked=try words("placing-left",output,bottom:0.16)
        precondition(asked.contains{$0.contains("Turn left")},"the viewer reads one short instruction: \(asked)")
        let films=scratch.appendingPathComponent("films"),settings=UserDefaults(suiteName:"screens-developer")!
        defer {settings.removePersistentDomain(forName:"screens-developer")}
        try FileManager.default.createDirectory(at:films,withIntermediateDirectories:true)
        try Data("film".utf8).write(to:films.appendingPathComponent("Sample.mp4"))
        let both=Screening(store:nil)
        both.prepare(["app","--developer"],documents:films,settings:settings)
        both.pick(films.appendingPathComponent("Sample.mp4"))
        try shoot(RoomView(run:both,side:.viewer),CGSize(width:1050,height:900),"developer-viewer-1050",output)
        try shoot(RoomView(run:both),CGSize(width:1050,height:900),"developer-home-1050",output)
        let sides=try words("developer-viewer-1050",output),tools=try words("developer-home-1050",output)
        precondition(["Viewer","Developer","Settle in"].allSatisfy{want in sides.contains{$0.contains(want)}},"both points of view are one tap apart: \(sides)")
        precondition(["Sample","RECORD ME","Begin","Open the guest","Unlock past runs"].allSatisfy{want in tools.contains{$0.contains(want)}},"past runs stay locked: \(tools)")
        for width in [1050.0,600] {
            try shoot(VStack(spacing:0) {SideBar(side:.constant(.developer),home:{},action:("New run",{}));Waiting(words:"Reading where the eyes went").frame(maxHeight:.infinity)},CGSize(width:width,height:500),"developer-reading-\(Int(width))",output)
        }
        let offer=try words("guest-offer-1050",output)
        precondition(["Start now","Skip and finish","MEASURING","in 9 seconds"].allSatisfy{want in offer.contains{$0.contains(want)}},"the offer shows both answers and that recording continues: \(offer)")
        let light=try words("guest-closing-1050",output)
        precondition(["CLOSING CHECK","Skip and finish"].allSatisfy{want in light.contains{$0.contains(want)}},"the guest can skip while the light moves: \(light)")
        let guest=try words("guest-home-1050",output),bye=try words("done-saved-1050",output)
        let desk=TransferDesk(pairing:PairingDesk(.sender,load:{throw EnrollmentError.notBound}),courier:DeliveryCourier(store:SessionStore(root:FileManager.default.temporaryDirectory.appendingPathComponent("door-"+UUID().uuidString),reserve:0)))
        for width in [760.0,960] {try shoot(OperatorView(run:home,desk:desk,close:{}),CGSize(width:width,height:820),"operator-top-\(Int(width))",output)}
        let top=try words("operator-top-760",output)
        var wrong=[String]()
        if !guest.contains(where:{$0.hasSuffix("Team")}) {wrong.append("the guest's screen has no worded way in for the team: \(guest)")}
        if !guest.contains(where:{$0.contains("24-second light test")}) {wrong.append("the first screen does not name the film: \(guest)")}
        if guest.contains(where:{$0.localizedCaseInsensitiveContains("open studio")}) {wrong.append("the guest's screen names the studio's door")}
        for (name,seen) in [("the guest's first screen",guest),("the guest's last screen",bye),("the developer's first screen",tools)] where !seen.contains(where:{$0.contains("Reverse Angle")}) {wrong.append("\(name) does not name the app: \(seen)")}
        if try !lit("guest-home-1050",output) {wrong.append("the main button is dark when the window is not in front")}
        if bye.contains(where:{$0.contains("chunk") || $0.contains("verified")}) {wrong.append("the guest reads technical text: \(bye)")}
        if !bye.contains(where:{$0.contains("saved")}) {wrong.append("the guest is not told the session is saved: \(bye)")}
        let door=top.firstIndex{$0.contains("Open studio")},film=top.firstIndex{$0.contains("Choose movie")}
        if door==nil || film==nil || door!>film! {wrong.append("Open studio is not at the top of Operator: \(top)")}
        if !bye.contains(where:{Studio.sessionKey($0).contains(Studio.sessionKey(watched.report.id.code))}) {wrong.append("the guest has no code: \(bye)")}
        precondition(wrong.isEmpty,wrong.joined(separator:"\n"))
        try await imports(scratch,output)
    }
    @MainActor static func imports(_ scratch:URL,_ output:URL) async throws {
        let packages=SampleStudy.sessions(signature:"a",made:Date()).prefix(42)
        func names(_ range:Range<Int>)->[URL] {range.map{URL(fileURLWithPath:"/results/theatre-\($0).reverse")}}
        let studio=Studio(file:scratch.appendingPathComponent("imports.json"))
        await studio.settled()
        for range in [0..<40,38..<46] {
            studio.ingest(names(range)){url in
                let n=Int(url.deletingPathExtension().lastPathComponent.dropFirst(8))!
                if n==43 {throw DeliveryError.integrity}
                if n>43 {throw DeliveryError.unauthorized}
                return packages[min(n,41)]
            }
            await studio.settled()
        }
        studio.open(URL(fileURLWithPath:"/results/missing.mov"))
        precondition(studio.messages.count==2,"the import result and the film error stand together: \(studio.message ?? "")")
        try shoot(ImportList(studio:studio),CGSize(width:460,height:560),"studio-imports-460",output)
        for width in [1240.0,960] {try shoot(StudioView(studio:studio,explore:{}),CGSize(width:width,height:1000),"studio-import-messages-\(Int(width))",output)}
        studio.close()
    }
    // The reader misses words beside a moving drawing in some frames, so a check can name the share of the picture, from the bottom, that holds them.
    static func words(_ name:String,_ output:URL,bottom:Double=1) throws->[String] {
        let request=VNRecognizeTextRequest()
        request.regionOfInterest=CGRect(x:0,y:0,width:1,height:bottom)
        request.usesLanguageCorrection=false
        try VNImageRequestHandler(url:output.appendingPathComponent(name+".png")).perform([request])
        return (request.results ?? []).sorted{$0.boundingBox.maxY>$1.boundingBox.maxY}.compactMap{$0.topCandidates(1).first?.string}
    }
    static func lit(_ name:String,_ output:URL) throws->Bool {
        let bitmap=NSBitmapImageRep(data:try Data(contentsOf:output.appendingPathComponent(name+".png")))!
        var bright=0
        for y in stride(from:bitmap.pixelsHigh/2,to:bitmap.pixelsHigh,by:4) {
            for x in stride(from:0,to:bitmap.pixelsWide,by:4) {
                if let c=bitmap.colorAt(x:x,y:y),c.redComponent>0.9,c.greenComponent>0.3,c.greenComponent<0.55,c.blueComponent<0.55 {bright+=1}
            }
        }
        return bright>400
    }
    @MainActor static func shoot<V:View>(_ view:V,_ size:CGSize,_ name:String,_ output:URL,then act:(NSWindow)->Void={_ in}) throws {
        let host=mount(view,size)
        for pass in 0..<2 {
            if pass==1 {act(host.window!)}
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        }
        try capture(host,name,output)
    }
    @MainActor static func mount<V:View>(_ view:V,_ size:CGSize)->NSView {
        let host=NSHostingView(rootView:view.frame(width:size.width,height:size.height).background(paper).foregroundStyle(.white).tint(coral).environment(\.colorScheme,.dark))
        let bounds=NSRect(origin:.zero,size:size)
        let window=NSWindow(contentRect:bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.appearance=NSAppearance(named:.darkAqua)
        window.contentView=host
        host.frame=bounds
        windows.append(window)
        return host
    }
    @MainActor static var windows=[NSWindow]()
    @MainActor static func capture(_ host:NSView,_ name:String,_ output:URL) throws {
        let bounds=host.bounds
        host.layoutSubtreeIfNeeded()
        guard let bitmap=host.bitmapImageRepForCachingDisplay(in:bounds) else {preconditionFailure("no bitmap for \(name)")}
        host.cacheDisplay(in:bounds,to:bitmap)
        windows.removeLast().contentView=nil
        var tones=Set<Int>()
        for y in stride(from:0,to:bitmap.pixelsHigh,by:9) {
            for x in stride(from:0,to:bitmap.pixelsWide,by:9) {
                guard let c=bitmap.colorAt(x:x,y:y) else {continue}
                tones.insert(Int(c.redComponent*15)<<8|Int(c.greenComponent*15)<<4|Int(c.blueComponent*15))
            }
        }
        precondition(tones.count>8,"\(name) rendered blank")
        try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+".png"))
    }
}
