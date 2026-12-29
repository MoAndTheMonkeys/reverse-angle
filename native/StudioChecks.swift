import SwiftUI
import AVFoundation

@MainActor @main enum StudioChecks {
    static var failures=0
    static func check(_ ok:Bool,_ message:String) {
        if !ok {failures+=1}
        print(ok ? "ok  ":"FAIL",message)
    }
    static let start=Date(timeIntervalSince1970:1_790_000_000)
    static func session(_ i:Int,person:String?,site:String="north",at:Double=0,seconds:Int=60,_ bin:(Int)->StudioBin={StudioBin(second:$0,span:1,unknown:1,face:1)})->StudioPackage {
        StudioPackage(id:UUID(uuid:(UInt8(0x10+i),2,3,4,0,0,0x40,0,0x80,0,0,0,0,0,0,UInt8(i))),study:"S",cut:"A",site:site,participant:person,made:start.addingTimeInterval(at),duration:Double(seconds),complete:true,
            bins:(0..<seconds).map(bin),retention:.indefinite)
    }
    static func seed(_ file:URL,_ sessions:[StudioPackage]) throws {
        var library=try AudienceLibrary(file:file)
        _=try library.ingest(sessions.indices.map{URL(fileURLWithPath:"/\($0)")},read:{sessions[Int($0.lastPathComponent)!]})
    }
    static func settle(_ seconds:Double=20,until done:()->Bool) async throws {
        let deadline=Date().addingTimeInterval(seconds)
        while !done() && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
    }

    static func scenes() {
        let shots=ShotList(duration:60,fps:24,starts:[0,30],fades:[],proposal:[0,30])
        let alone=(0..<6).map{i in session(i,person:"one",at:Double(i)*86_400){StudioBin(second:$0,span:1,unknown:1,face:1,headTurn:$0>=30 && $0%2==0)}}
        let repeats=SceneTable(shots.scenes,shots:shots,sessions:alone,selection:AudienceSelection(cut:"A",viewing:.repeated)){_ in .own}
        check(repeats.viewers==1 && repeats.rows.allSatisfy{$0.figures.values.allSatisfy{$0.share==nil && $0.compared==nil}},"one person's repeat viewings never pass for a group in a scene")
        let blind=(0..<6).map{i in session(i,person:"p\(i)"){StudioBin(second:$0,span:1,unknown:1,face:1,movementTested:false)}}
        let figures=SceneTable(shots.scenes,shots:shots,sessions:blind,selection:AudienceSelection(cut:"A")){_ in .own}.rows[0].figures
        check(figures[.mouth]?.share==nil && figures[.head]?.share==nil && figures[.face]?.share==1,"movement that was never tested is unknown in a scene, not zero")
        let mixed=(0..<5).map{i in session(i,person:"p\(i)"){StudioBin(second:$0,span:1,unknown:1,face:1,mouthChange:$0%2==0)}}+[session(6,person:"p0",at:60){StudioBin(second:$0,span:1,unknown:1,face:1)}]
        let first=SceneTable(shots.scenes,shots:shots,sessions:mixed,selection:AudienceSelection(cut:"A")){_ in .own},line=AudienceSummary(mixed,selection:AudienceSelection(cut:"A")){_ in .own}
        let tested=line.seconds.filter{$0.second<30 && $0.tested>0},mean=tested.reduce(0){$0+($1.mouthChange ?? 0)}/Double(tested.count)
        check(first.viewers==line.viewers && abs((first.rows[0].figures[.mouth]?.share ?? -1)-mean)<1e-9,"a scene and the timeline agree on the same seconds")
    }

    static func repaired(_ folder:URL) throws {
        let file=folder.appendingPathComponent("repair.json"),good=session(1,person:"p"),id=good.id
        var other=good
        for i in other.bins.indices {other.bins[i].mouthChange=true}
        try seed(file,[good])
        try Data("bad".utf8).write(to:folder.appendingPathComponent("repair.audience/sessions/\(id.uuidString).json"))
        var library=try AudienceLibrary(file:file)
        let batch=[other,good],result=try library.ingest([URL(fileURLWithPath:"/0"),URL(fileURLWithPath:"/1")],read:{batch[Int($0.lastPathComponent)!]})
        let again=try AudienceLibrary(file:file)
        check(result.tally[.conflict]==1 && library.catalog.sessions.first?.bins.contains(where:\.mouthChange)==false && again.catalog.sessions.first?.bins.contains(where:\.mouthChange)==false && again.damage.isEmpty,"a damaged session is repaired only by its own copy, also after a restart")
    }

    static func library(_ folder:URL) async throws {
        let site=folder.appendingPathComponent("site.json")
        try seed(site,(0..<7).map{session($0,person:"p\($0)",site:$0==0 ? "north":"south")})
        var studio=Studio(file:site)
        await studio.settled()
        studio.selection=AudienceSelection(cut:"A",sites:["north"])
        await studio.settled()
        studio.withdraw(studio.chosen[0].id)
        await studio.settled()
        check(studio.summary?.sessions==6 && studio.sites.allSatisfy{studio.selection!.shows($0)} && studio.message?.contains("every site")==true,"withdrawing the last session of the only chosen site shows the rest and says so")
        studio.close()

        let slow=folder.appendingPathComponent("slow.json"),shelf=folder.appendingPathComponent("slow.audience/sessions")
        try seed(slow,(0..<6).map{session($0,person:"p\($0)")})
        studio=Studio(file:slow)
        await studio.settled()
        try FileManager.default.setAttributes([.posixPermissions:0o500],ofItemAtPath:shelf.path)
        studio.withdraw(studio.sessions[0].id)
        let outcome=studio.name("A","Director cut",study:nil)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:shelf.path)
        check(outcome == .own && studio.label("A")=="Director cut","a name saved while a deleted file lingers is reported as saved")
        studio.close()

        let held=folder.appendingPathComponent("held.json")
        try seed(held,(0..<6).map{i in session(i,person:"p\(i)",seconds:200){StudioBin(second:$0,span:1,unknown:1,face:1,mouthChange:$0==100)}})
        studio=Studio(file:held)
        await studio.settled()
        try await settle{!studio.testing && studio.reactions != nil}
        for p in studio.sessions {studio.withdraw(p.id);await studio.settled()}
        await studio.settled()
        let kept=Mirror(reflecting:studio).children.first{$0.label=="reactionsHeld"}.map{Mirror(reflecting:$0.value).children.count}
        check(kept==0 && studio.reactions==nil,"nothing measured from withdrawn viewers stays in memory: \(kept ?? -1)")
        studio.close()

        let broken=folder.appendingPathComponent("broken.json")
        try Data("{".utf8).write(to:broken)
        studio=Studio(file:broken)
        await studio.settled()
        for (name,act) in [("a note",{_=studio.save(AudienceNote(master:1,text:"x",verdict:.note,made:start))}),("an import",{studio.ingest([broken]){_ in throw DeliveryError.integrity}})] as [(String,()->Void)] {
            studio.message=nil
            studio.open(folder.appendingPathComponent("film.mp4"))
            act()
            await studio.settled()
            check(studio.message?.contains("could not be read")==true,"\(name) on an unreadable catalog says why it was not saved")
        }
        studio.close()
    }

    static func notes(_ folder:URL,_ film:URL) async throws {
        let file=folder.appendingPathComponent("notes.json")
        var studio=Studio(file:file)
        func ready() async throws {
            await studio.settled()
            studio.open(film)
            try await settle{studio.duration>0 && studio.timing != nil}
        }
        try await ready()
        studio.seek(3)
        check(studio.note("Trim the pause",.note),"a note saves")
        let id=studio.notes[0].id
        studio.edits[id]=studio.notes[0]
        studio.edits[id]?.text="Trim the pause by eight frames"
        studio.close()
        studio=Studio(file:file)
        try await ready()
        check(studio.edits[id]?.text=="Trim the pause by eight frames" && studio.notes[0].text=="Trim the pause","closing the window keeps an edit in progress")
        studio.commit(id)
        check(studio.edits.isEmpty && studio.notes[0].text=="Trim the pause by eight frames","the kept edit can be saved")
        studio.draft="   "
        StudioView(studio:studio).keepNote()
        check(studio.notes.count==1,"a note of spaces is not saved")
        studio.draft=""

        let last=Int((studio.duration*studio.clock.rate.value).rounded())-1
        for t in [studio.duration,studio.duration+0.9] {
            studio.seek(t)
            check(studio.clock.frame(at:studio.time)==last,"the playhead stops on the last frame, \(last): \(studio.clock.frame(at:studio.time))")
        }
        studio.player.isMuted=true
        studio.toggle()
        check(studio.time==0 && studio.player.rate != 0,"play at the end starts again")
        studio.close()
        studio=Studio(file:file)
        try await ready()
        check(studio.edits.isEmpty && studio.draft.isEmpty,"nothing saved comes back as unfinished")
        studio.close()
    }

    static func arranging(_ folder:URL,_ film:URL) async throws {
        let place=folder.appendingPathComponent("arranging"),file=try SampleStudy.library(in:place,film:film,arranged:false).file,key=try identity(film)
        var studio=Studio(file:file)
        func ready() async throws {
            await studio.settled()
            studio.open(film)
            try await settle(40){studio.duration>0 && studio.scenes.shots?.ranked != nil && studio.scenes.progress==nil}
        }
        try await ready()
        let found=studio.scenes.scenes
        studio.scenes.regroup(1)
        let more=studio.scenes.scenes
        check(more.count>found.count && studio.scenes.stored==nil && studio.scenes.progress==nil && Set(found.map(\.start)).isSubset(of:more.map(\.start)),"more scenes come at once, with no search: \(found.count) to \(more.count)")
        try await settle{studio.scenes.table?.rows.count==more.count}
        check(studio.scenes.table?.rows.count==more.count,"the figures follow the new grouping")

        studio.rearrange("Rename",more.renamed(0,"Dawn"))
        let named=studio.scenes.scenes
        studio.rearrange("Merge",named.merged(0,through:named[2].start))
        let merged=studio.scenes.scenes
        studio.rearrange("Merge",merged)
        check(merged.count==more.count-2 && studio.scenes.history.past.map(\.name)==["Rename","Merge"],"an edit that changes nothing is not a step")
        studio.scenes.regroup(1);studio.scenes.regroup(-1)
        check(studio.scenes.scenes==merged && !studio.scenes.canRegroup(1) && !studio.scenes.canRegroup(-1),"fewer and more never touch scenes the team arranged")
        studio.rearrange("Return to suggestion",nil)
        check(studio.scenes.scenes==more && studio.scenes.stored==nil,"returning shows the suggestion")
        studio.retrace(back:true)
        check(studio.scenes.stored==merged,"a return to the suggestion can be undone")
        studio.retrace(back:true);studio.retrace(back:true)
        check(studio.scenes.stored==nil && studio.scenes.scenes==more && studio.scenes.history.past.isEmpty,"every step undoes, back to the suggestion")
        studio.scenes.regroup(-1)
        let fewer=studio.scenes.scenes
        check(!studio.retrace(back:false) && studio.scenes.scenes==fewer,"redo never brings back scenes from another grouping")
        studio.scenes.regroup(1)
        studio.rearrange("Rename",more.renamed(0,"Dawn"))
        studio.rearrange("Merge",studio.scenes.scenes.merged(0,through:named[2].start))
        studio.rearrange("Return to suggestion",nil)
        for _ in 0..<3 {studio.retrace(back:true)}
        studio.retrace(back:true)
        studio.retrace(back:false);studio.retrace(back:false)
        check(studio.scenes.stored==merged && studio.scenes.history.future.count==1,"redo walks forward again")
        check(try AudienceLibrary(file:file).catalog.scenes?[key]==merged,"an undone or redone arrangement is the one on disk")

        studio.scenes.choose(from:merged[2].start,to:merged[0].start)
        check(studio.scenes.chosen==0...2,"a range holds from either end")
        studio.scenes.choose(from:merged[1].start,to:merged[1].start)
        check(studio.scenes.chosen==nil,"one scene is no range")
        func card(_ i:Int,_ flags:NSEvent.ModifierFlags) {
            let panel=ScenePanel(studio:studio),row=SceneTable(merged,shots:studio.scenes.shots!,sessions:[],selection:nil){_ in .own}.rows[i]
            SceneCard(desk:studio.scenes,row:row,still:0,clock:studio.clock,current:false,chosen:false,people:0,open:{panel.visit(row.scene.start)},extend:{panel.extend(row.scene.start)}).press(flags)
        }
        card(2,[])
        check(studio.scenes.scenes.index(at:studio.time)==2 && studio.scenes.chosen==nil,"a click goes to the scene")
        let here=studio.time
        card(4,.shift)
        check(studio.scenes.chosen==2...4 && studio.time==here,"a shift-click chooses from the scene at the playhead and leaves the film there")
        card(0,.shift)
        check(studio.scenes.chosen==0...2,"another shift-click moves the far end")
        card(1,[])
        check(studio.scenes.chosen==nil,"a plain click clears the choice")
        let panel=ScenePanel(studio:studio)
        check(panel.back==merged[0].start && panel.ahead==merged[2].start,"the scene buttons lead to the neighbouring scenes")
        studio.scenes.choose(from:merged[0].start,to:merged[1].start)
        studio.rearrange("Merge",merged.merged(merged[0].start,through:merged[1].start))
        check(studio.scenes.chosen==nil && studio.scenes.scenes.count==merged.count-1,"a finished merge clears the range")

        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:900,height:700),styleMask:.borderless,backing:.buffered,defer:false),field=NSTextView(frame:NSRect(x:0,y:0,width:100,height:20)),keys=UndoCatcherView(),stage=NSView()
        window.contentView=stage;stage.addSubview(field);stage.addSubview(keys)
        keys.act={panel.key($0)}
        func press(_ text:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags) {
            NSApp.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:window.windowNumber,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)!)
        }
        window.makeFirstResponder(field)
        press("z",6,.command)
        check(studio.scenes.scenes.count==merged.count-1,"command Z stays with the text field being edited")
        window.makeFirstResponder(nil)
        press("z",6,[])
        check(studio.scenes.scenes.count==merged.count-1,"a plain Z undoes nothing")
        press("z",6,.command)
        check(studio.scenes.stored==merged,"command Z undoes a scene edit")
        press("Z",6,[.command,.shift])
        check(studio.scenes.scenes.count==merged.count-1,"shift command Z brings it back")
        press("ז",6,.command)
        check(studio.scenes.stored==merged,"command Z works on a Hebrew keyboard")
        _=studio.note("Hold the door",.keep)
        let kept=studio.notes
        studio.drop(kept.last!.id)
        check(studio.notes.count==kept.count-1,"a note is deleted")
        press("z",6,.command)
        check(studio.notes==kept && studio.scenes.stored==merged,"command Z brings back the deleted note and leaves the scenes alone")
        window.contentView=nil

        let shelf=file.deletingLastPathComponent(),steps=studio.scenes.history.past.count
        try FileManager.default.setAttributes([.posixPermissions:0o500],ofItemAtPath:shelf.path)
        studio.rearrange("Rename",merged.renamed(0,"Lost"))
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:shelf.path)
        check(studio.scenes.stored==merged && studio.scenes.history.past.count==steps && studio.message != nil,"an edit that was not saved is not a step")
        studio.rearrange("Return to suggestion",nil)
        studio.close()

        studio=Studio(file:file)
        try await ready()
        check(studio.scenes.scenes==more && studio.scenes.history.past.isEmpty,"the chosen grouping is there after a restart, and undo starts empty")
        studio.close()
        let held=place.appendingPathComponent("Shots/"+key+".json")
        var old=try JSONSerialization.jsonObject(with:Data(contentsOf:held)) as! [String:Any]
        old["ranked"]=nil
        try JSONSerialization.data(withJSONObject:old).write(to:held)
        studio=Studio(file:file)
        await studio.settled()
        studio.open(film)
        check(studio.scenes.shots?.proposal.count==more.count && studio.scenes.progress != nil,"shots kept by an older app show at once while the film is searched again")
        try await settle(40){studio.scenes.progress==nil}
        check(studio.scenes.shots?.ranked != nil && studio.scenes.canRegroup(1),"the new search brings the grouping control")
        studio.close()
    }

    static func zoom() {
        var w=LaneWindow(7200)
        check(w.whole && w.time(400,800)==3600 && w.x(3600,800)==400,"the whole film fills the timeline")
        w.show(3600,about:1800)
        check(w.length==3600 && w.x(1800,800)==200,"looking closer keeps the playhead where it is: \(w.x(1800,800))")
        for _ in 0..<20 {w.show(w.length/2,about:1800)}
        check(w.length==LaneWindow.closest && w.holds(1800),"zoom stops at \(w.length) s, on the playhead")
        w.follow(1800,1800+w.length*1.5)
        check(w.holds(1800+45) && w.length==30,"the timeline turns the page when the film runs off it")
        var away=w
        away.place(5000)
        let looking=away
        away.follow(1845,1845.1)
        check(away==looking,"playback does not pull the timeline back from the part being looked at")
        away.follow(1845,600)
        check(away.holds(600),"a jump to another moment brings the timeline along")
        check(looking.over(7200.4).start==5000 && looking.over(7200.4).length==30 && looking.over(500).whole,"a small change in length keeps the zoom, another film starts whole")
        w.place(9000)
        check(w.start==7170 && w.time(800,800)==7200,"the end of the film is the end of the timeline")
        w.show(1e6,about:7200)
        check(w.whole && w.start==0,"zooming out ends at the whole film")
        let short=LaneWindow(12)
        check(short.whole && short.least==12,"a short film cannot be zoomed past its length")
        let notes=[(100.0,Double?.none),(200,260)].map{AudienceNote(master:$0.0,end:$0.1,text:"x",verdict:.note,made:start)},all=LaneWindow(800)
        check(NoteLane.near(103,800,notes,all)?.master==100 && NoteLane.near(240,800,notes,all)?.master==200 && NoteLane.near(150,800,notes,all)==nil,"a click lands on the note under it")
        let nested=notes+[AudienceNote(master:150,end:300,text:"long",verdict:.note,made:start)]
        check(NoteLane.near(198,800,nested,all)?.master==200 && NoteLane.near(230,800,nested,all)?.master==200 && NoteLane.near(280,800,nested,all)?.master==150,"a note inside a longer one can be clicked")
    }

    static func spans(_ folder:URL,_ film:URL) async throws {
        let file=folder.appendingPathComponent("spans.json")
        var studio=Studio(file:file)
        func ready() async throws {
            await studio.settled()
            studio.open(film)
            try await settle{studio.duration>0 && studio.timing != nil}
        }
        try await ready()
        studio.player.isMuted=true
        let deck=Deck(studio),m=SharedMoment(movement:.mouth,start:58,end:61,peak:59,moved:28,tested:28,expected:4,chance:0.001,screenings:[])
        studio.begin(m)
        check(studio.draft=="28 of 28 changed mouth position. " && studio.draftTime==58 && studio.draftEnd==62,"a note from a moment covers it and carries its count: \(studio.draft)")
        studio.close()
        studio=Studio(file:file)
        try await ready()
        check(studio.draftTime==58 && studio.draftEnd==62,"the unsaved range survives closing")
        let turned=SharedMoment(movement:.head,start:70,end:72,peak:71,moved:9,tested:28,expected:3,chance:0.001,screenings:[])
        check(studio.begin(turned) && studio.draft.hasPrefix("9 of 28"),"after reopening, words nobody typed still make way for another moment: \(studio.draft)")
        studio.begin(m)
        check(studio.draft=="28 of 28 changed mouth position. " && studio.draftTime==58 && studio.draftEnd==62,"another moment replaces untouched words: \(studio.draft)")
        studio.draft+="Hold it"
        studio.seek(64);studio.moveDraft()
        check(studio.draft=="Hold it" && studio.draftTime==64 && studio.draftEnd==nil,"a moment's count does not travel to another time: \(studio.draft)")
        studio.draft=""
        studio.begin(m)
        studio.draft+="Hold the reaction"
        check(!studio.begin(turned) && studio.draft.hasSuffix("Hold the reaction") && studio.draftTime==58 && studio.draftEnd==62 && studio.message?.contains("still writing a note")==true,
            "a note in progress keeps its words and its place: \(studio.draft) at \(studio.draftTime ?? -1)")
        studio.add()
        check(studio.notes.first?.end==62 && studio.draftEnd==nil && studio.message==nil,"the range is saved with the note")
        let marker=EditMarker(studio.notes[0],clock:studio.clock)
        check(marker.frame==58*24 && marker.length==4*24,"the edit gets a marker as long as the note: \(marker.length) frames")
        var edit=studio.notes[0]
        edit.start(at:60);check(edit.master==60 && edit.end==62,"a note's start moves alone")
        edit.start(at:70);check(edit.master==70 && edit.end==nil,"a start past the end leaves one frame")
        edit.finish(at:69);check(edit.end==nil,"a note cannot end before it starts")
        edit.finish(at:75);check(studio.save(edit) && studio.notes.count==1 && studio.notes[0].master==70 && studio.notes[0].end==75,"a moved note replaces the old one")
        studio.seek(10);studio.draft="One frame";studio.seek(12);studio.endDraft();studio.moveDraft()
        check(studio.draftTime==12 && studio.draftEnd==nil,"moving a new note starts it again")
        studio.draft=""
        struct Old:Codable {let id:UUID,master:Double,text:String,verdict:Verdict,made:Date}
        let old=try JSONDecoder().decode(AudienceNote.self,from:JSONEncoder().encode(Old(id:UUID(),master:5,text:"old",verdict:.keep,made:start)))
        check(old.master==5 && old.end==nil,"notes from before ranges still open")

        let after=Deck(studio)
        studio.watch(from:20,to:21.5)
        try await settle(5){studio.time>20.3}
        _=after.perform(.shuttle(0))
        check(studio.player.rate==0,"K stops the film")
        _=after.perform(.shuttle(1))
        try await settle(6){studio.time>22.2 || studio.player.rate==0}
        check(studio.time>22.2 && studio.player.rate>0,"after K, L plays on past the moment's end: \(studio.time)")
        studio.watch(from:20,to:21.5)
        try await settle(8){studio.time>=21.5 && studio.player.rate==0}
        check(studio.player.rate==0 && studio.time<22.2,"a moment still stops by itself: \(studio.time)")
        func together(_ movement:Movement,_ start:Int,_ end:Int)->SharedMoment {SharedMoment(movement:movement,start:start,end:end,peak:start,moved:9,tested:28,expected:3,chance:0.001,screenings:[])}
        let row=[together(.mouth,40,40),together(.head,0,0),together(.mouth,2,2)]
        studio.watch(row)
        check(studio.showing && studio.time==0,"moments play in the order of the film: \(studio.time)")
        try await settle(15){studio.time>4.4}
        check(studio.showing && studio.time<6,"two moments that overlap play as one stretch: \(studio.time)")
        try await settle(15){studio.time>=35}
        check(studio.showing && studio.player.rate>0 && studio.time<36,"the next moment follows by itself: \(studio.time)")
        studio.toggle()
        check(studio.showing && studio.player.rate==0,"a pause keeps the place in the row")
        studio.toggle()
        studio.player.rate=2
        // Nine seconds of film. A busy machine lands the jump late and drops behind, so the wait allows for normal speed and more.
        let sped=Date()
        try await settle(20){studio.player.rate==0}
        check(!studio.showing && studio.time>=44 && studio.time<44.8,"the row stops after the last moment: \(studio.time), \(String(format:"%.1f",Date().timeIntervalSince(sped))) s later")
        studio.watch(row);studio.seek(20)
        check(!studio.showing && studio.time==20,"choosing another place leaves the row")
        studio.player.pause()
        studio.watch(row);_=after.perform(.shuttle(0))
        check(!studio.showing && studio.player.rate==0,"K leaves the row")
        var frozen=[Double]()
        for to in stride(from:30.0,to:42,by:1) {
            studio.watch(from:5,to:20)
            try await settle(3){studio.time>5.2}
            studio.watch(from:to,to:60)
            for way in [0,1,1] {_=after.perform(.shuttle(way))}
            check(studio.player.rate==2,"L twice doubles the speed")
            try await settle(8){studio.time>to}
            if studio.time<=to {frozen.append(to)}
        }
        check(frozen.isEmpty,"the film moves on after K, L, L during a jump: stuck at \(frozen)")
        studio.player.pause()
        _=deck
        studio.close()
    }

    static func names(_ folder:URL) async throws {
        final class Clock:@unchecked Sendable {var now=Date(timeIntervalSince1970:1_790_000_000)}
        let clock=Clock(),file=folder.appendingPathComponent("names.json"),kept=folder.appendingPathComponent("names.imports.json")
        func guest(_ id:UUID,_ seconds:Int,_ keep:StudioRetention)->StudioPackage {
            var p=session(1,person:"G",seconds:seconds);p=StudioPackage(id:id,study:p.study,cut:p.cut,site:p.site,participant:p.participant,made:p.made,duration:p.duration,complete:true,signature:p.signature,bins:p.bins,retention:keep);return p
        }
        let studio=Studio(file:file,now:{clock.now})
        await studio.settled()
        func take(_ name:String,_ p:StudioPackage) async {studio.ingest([folder.appendingPathComponent(name)]){_ in p};await studio.settled()}
        let first=UUID(),second=UUID(),until=StudioRetention.guest(until:clock.now.addingTimeInterval(86_400))
        await take("plain.reverse",guest(first,60,.indefinite))
        await take("Guest One.reverse",guest(first,50,.indefinite))
        check(studio.message?.contains("Guest One")==true,"a refused copy is named while its session is here")
        studio.clearImports();studio.withdraw(first)
        await studio.settled()
        check(studio.message?.contains("Guest One") != true,"withdrawal takes the file name off the screen, list or no list: \(studio.message ?? "")")
        await take("plain two.reverse",guest(second,60,until))
        await take("Guest Two.reverse",guest(second,50,until))
        clock.now+=10*86_400
        studio.refresh()
        await studio.settled()
        let left=(try? String(contentsOf:kept,encoding:.utf8)) ?? ""
        check(studio.message?.contains("Guest Two") != true && !left.isEmpty && !left.contains("Guest Two"),"the end of the keep period takes the file name off the screen and the disk: \(studio.message ?? "") \(left)")
        studio.close()
        let drafts=folder.appendingPathComponent("names.drafts.json")
        try Data("{broken".utf8).write(to:drafts)
        let again=Studio(file:file,now:{clock.now})
        let aside=try FileManager.default.contentsOfDirectory(atPath:folder.path).filter{$0.hasPrefix("names.drafts.unread-")}
        check(aside.count==1 && again.message?.contains(aside.first ?? "none")==true && !FileManager.default.fileExists(atPath:drafts.path),"unread notes are set aside, not overwritten: \(again.message ?? "")")
        await again.settled()
        again.close()
    }

    static func main() async throws {
        setvbuf(stdout,nil,_IONBF,0)
        _=NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true),film=folder.appendingPathComponent("film.mp4")
        scenes()
        try repaired(folder)
        try await SampleStudy.film(to:film)
        try await library(folder)
        try await notes(folder,film)
        zoom()
        try await names(folder)
        try await spans(folder,film)
        try await arranging(folder,film)
        print(failures==0 ? "STUDIO_OK":"STUDIO_FAILED \(failures)")
        exit(failures==0 ? 0:1)
    }
}
