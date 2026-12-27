import SwiftUI
import AVFoundation

@MainActor @main enum FirstUseChecks {
    static var failures=[String]()
    static func check(_ ok:Bool,_ message:@autoclosure ()->String) {if !ok {failures.append(message())}}
    static func settle(_ seconds:Double=20,until done:()->Bool) async throws {
        let deadline=Date().addingTimeInterval(seconds)
        while !done() && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
    }
    static func session(_ id:UInt8,_ study:String,_ cut:String,_ site:String,made:Date=Date(),signature:String?=nil)->StudioPackage {
        StudioPackage(id:UUID(uuid:(id,0,0,0,0,0,0x40,0,0x80,0,0,0,0,0,0,id)),study:StudioPackage.code(study:study),cut:StudioPackage.code(study:study,cut:cut),site:StudioPackage.code(study:study,site:site),
            participant:nil,made:made,duration:3,complete:true,signature:signature,bins:(0..<3).map{StudioBin(second:$0,span:1,unknown:1,face:1)},retention:.indefinite)
    }
    static func seeded(_ file:URL,_ sessions:[StudioPackage]) throws {
        var library=try AudienceLibrary(file:file)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("seed-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:folder)}
        let urls=try sessions.map{p->URL in let u=folder.appendingPathComponent(p.id.uuidString);try JSONEncoder().encode(p).write(to:u);return u}
        _=try library.ingest(urls,read:{try JSONDecoder().decode(StudioPackage.self,from:Data(contentsOf:$0))})
    }
    static func snapshot(_ folder:URL) throws -> [String:Data] {
        var out=[String:Data]()
        for case let url as URL in FileManager.default.enumerator(at:folder,includingPropertiesForKeys:[.isRegularFileKey])! where try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile==true {
            out[url.path]=try Data(contentsOf:url)
        }
        return out
    }

    static func sample(_ folder:URL,keeping film:URL) async throws {
        let real=AudienceLibrary.standard,support=real.deletingLastPathComponent()
        check(real.path.hasPrefix(NSHomeDirectory()) && NSHomeDirectory().contains("home-"),"this check must run in a throwaway home")
        try seeded(real,[session(1,"Private","Locked cut","Lisbon")])
        let before=try snapshot(support)
        let home=folder.appendingPathComponent("caches"),room=SampleRoom(home:home)
        var seen=[Double]()
        let watch=room.$state.sink{if case .making(let part)=$0 {seen.append(part)}}
        room.enter()
        try await settle(60){room.studio != nil || room.problem != nil}
        guard let studio=room.studio else {return check(false,"the sample did not open: \(room.problem ?? "no reason")")}
        await studio.settled()
        check(seen.count>5 && seen==seen.sorted() && seen.last!>0.9,"the film reports its progress: \(seen.count) steps")
        try await settle{studio.duration>0}
        check(studio.sessions.count==48 && studio.duration>200 && studio.message==nil,"the sample opens with its film: \(studio.sessions.count) \(studio.duration) \(studio.message ?? "")")
        check(!studio.sessions.contains{$0.study==StudioPackage.code(study:"Private")},"real sessions stay out of the sample")
        check(studio.label(studio.selection!.cut)==SampleStudy.fullCut,"the sample starts on the full cut")
        studio.seek(60)
        check(studio.note("Hold the pause",.keep) && studio.notes.count==1,"a sample note is kept while you are inside")
        studio.draft="Half a thought"
        _=studio.name(StudioPackage.code(study:SampleStudy.study,site:SampleStudy.sites[0]),"Another name",study:nil)
        studio.withdraw(studio.sessions[0].id)
        await studio.settled()
        check(studio.sessions.count==47,"the sample answers like a real study")
        room.leave()
        check(room.studio==nil,"leaving closes the sample")
        check(try snapshot(support)==before,"the sample changed the real catalog")
        check(try FileManager.default.contentsOfDirectory(atPath:home.path)==["Sample film.mp4"],"notes from the sample are thrown away")

        try Data("not a catalog".utf8).write(to:real)
        let again=Date()
        room.enter()
        try await settle{room.studio != nil || room.problem != nil}
        let wait=Date().timeIntervalSince(again)
        await room.studio?.settled()
        check(wait<2,"reopening took \(wait) s")
        check(room.studio?.message==nil && room.studio?.sessions.count==48 && room.studio?.notes.isEmpty==true && room.studio?.draft=="","the sample starts clean and never reads the real catalog")
        room.leave()
        check(try Data(contentsOf:real)==Data("not a catalog".utf8),"an unreadable real catalog is left alone")

        try FileManager.default.moveItem(at:home.appendingPathComponent("Sample film.mp4"),to:film)
        try FileManager.default.removeItem(at:home)
        room.enter()
        try await settle{(room.progress ?? 0)>0}
        room.leave()
        try await settle(5){(try? FileManager.default.contentsOfDirectory(atPath:home.path).isEmpty)==true}
        check(room.studio==nil && room.progress==nil,"cancelling returns to the locked studio")
        check(try FileManager.default.contentsOfDirectory(atPath:home.path).isEmpty,"a cancelled film leaves nothing behind")
        watch.cancel()
        try FileManager.default.removeItem(at:real)
        print("sample reopens in",String(format:"%.2f s",wait))
    }

    static func steps() {
        let fresh=FirstSteps(paired:false,granted:false,sessions:0,film:"")
        check(fresh.next == .pair && !fresh.done(.results),"a new studio starts with pairing")
        check(FirstSteps(paired:true,granted:false,sessions:0,film:"").next == .pair,"pairing without a study is not finished")
        check(FirstSteps(paired:true,granted:true,sessions:0,film:"").next == .results,"then results")
        check(FirstSteps(paired:false,granted:false,sessions:4,film:"").next == .film,"imported results prove the pairing")
        check(FirstSteps(paired:true,granted:true,sessions:4,film:"a.mov").next==nil,"then the steps are done")
    }

    static func traps(_ folder:URL,_ film:URL) async throws {
        let file=folder.appendingPathComponent("traps.json"),calendar=Calendar.current
        let morning=calendar.date(bySettingHour:9,minute:0,second:0,of:Date())!,evening=calendar.date(bySettingHour:19,minute:0,second:0,of:Date())!
        let tomorrow=calendar.date(byAdding:.day,value:1,to:morning)!
        try seeded(file,[session(1,"S","A","north",made:morning),session(2,"S","A","south",made:evening),session(3,"S","B","north",made:tomorrow)])
        let a=StudioPackage.code(study:"S",cut:"A"),b=StudioPackage.code(study:"S",cut:"B")
        var studio=Studio(file:file)
        await studio.settled()
        studio.selection=AudienceSelection(cut:a)
        var day=AudienceSelection(cut:a)
        day.end(on:calendar.date(bySettingHour:10,minute:30,second:0,of:Date())!)
        check(studio.sessions.filter(day.admits).count==2,"Through keeps the evening of that day")
        day.end(on:nil);day.start(on:calendar.date(bySettingHour:10,minute:30,second:0,of:Date())!)
        check(studio.sessions.filter(day.admits).count==2,"From keeps the morning of that day")
        var next=AudienceSelection(cut:b)
        next.end(on:morning)
        check(studio.sessions.filter(next.admits).isEmpty,"Through still ends with its day")

        var sites=AudienceSelection(cut:a)
        let all=studio.sites
        sites.show(all[0],false,of:all)
        check(sites.sites==[all[1]] && sites.only(all[1],of:all),"one site is left")
        sites.show(all[1],false,of:all)
        check(sites.sites==[all[1]],"turning off the last site keeps it on")

        studio.compareCut=b
        studio.selection=AudienceSelection(cut:b)
        check(studio.compareCut==nil,"a cut is never compared with itself")
        studio.withdraw(session(3,"S","B","north").id)
        await studio.settled()
        check(studio.selection?.cut==a && studio.summary?.sessions==2,"withdrawing a cut's last session moves to a cut that has some")

        check(studio.find("02000000").map(\.id)==[session(2,"S","A","south").id] && studio.find("0200").isEmpty && studio.find("02000000-0000-4000").count==1,"a session is found by the first 8 characters of its ID")

        studio.open(folder.appendingPathComponent("absent.mov"))
        check(studio.message != nil,"a film that will not open says so")
        studio.open(film)
        check(studio.message==nil && studio.master != nil,"a good film clears the old film error: \(studio.message ?? "")")
        studio.message="2 added"
        studio.open(film)
        check(studio.message=="2 added","opening a film keeps other messages")

        try await settle{studio.duration>0}
        studio.seek(1.5)
        studio.draft="Tighten the pause";studio.verdict = .revise
        studio.close()
        studio=Studio(file:file)
        await studio.settled()
        check(studio.draft=="","a draft waits for its film")
        studio.open(film)
        check(studio.draft=="Tighten the pause" && studio.verdict == .revise && studio.draftTime==1.5,"closing the window keeps a typed note and its time: \(studio.draftTime ?? -1)")
        check(studio.note(studio.draft,studio.verdict),"the kept words can be saved")
        studio.draft=""
        studio.close()
        studio=Studio(file:file)
        await studio.settled()
        studio.open(film)
        check(studio.draft=="" && studio.notes.count==1,"a saved note leaves no draft behind")
        studio.close()

        let loose=folder.appendingPathComponent("loose.json")
        try seeded(loose,(0..<6).map{session(UInt8(10+$0),"S","A","north",signature:String(repeating:"9",count:64))})
        studio=Studio(file:loose)
        await studio.settled()
        studio.open(film)
        for role in StudioRole.allCases {
            studio.role=role
            check(studio.pendingSignatures.count==1 && studio.matchable,"\(role.rawValue) is told to confirm a mapping it cannot see")
        }
        studio.close()
    }

    static func refusals(_ folder:URL) async throws {
        let files=FileManager.default,keys=DeviceKeys.generate(),box=folder.appendingPathComponent("refusals")
        for name in ["", "good","other","stranger","ended","unnamed"] {try files.createDirectory(at:box.appendingPathComponent(name),withIntermediateDirectories:true)}
        var home=try Enrollment(role:.studio,keys:keys,book:box.appendingPathComponent("studio.book"))
        var away=try Enrollment(role:.studio,keys:.generate(),book:box.appendingPathComponent("away.book"))
        func pair(_ studio:inout Enrollment,_ name:String) throws -> Enrollment {
            var sender=try Enrollment(role:.sender,keys:.generate(),book:box.appendingPathComponent(name+".book"))
            let card=try studio.export(to:box)
            try sender.confirm(sender.inspect(card),code:studio.code)
            try studio.confirm(studio.inspect(sender.export(to:box)),code:sender.code)
            return sender
        }
        func deliver(_ sender:inout Enrollment,to studio:Enrollment,_ study:String,_ name:String) throws -> URL {
            try sender.bind(study:study,destination:studio.id)
            let queue=box.appendingPathComponent(name+"-queue"),target=box.appendingPathComponent(name)
            var report=Report(id:UUID(),title:"Synthetic",camera:"Synthetic, Vision scale")
            report.duration=3;report.complete=true
            report.samples=(0..<90).map{Sample(t:Double($0)/30,point:nil,mouth:0.1,brow:0,yaw:0,pitch:0)}
            try DeliveryWriter.enqueue(report:report,study:study,cut:"A",site:"north",participant:"",folder:queue)
            let sent=try DeliveryWriter.publish(folder:queue,through:sender.route(study:study,folder:target))
            let url=box.appendingPathComponent(name+".reverse")
            try files.moveItem(at:target.appendingPathComponent(sent.file),to:url)
            return url
        }
        var sender=try pair(&home,"sender"),lost=try pair(&home,"lost"),foreign=try pair(&away,"foreign")
        try home.authorize(study:"DEMO",sender:sender.id,until:Date().addingTimeInterval(3600))
        try home.authorize(study:"OLD",sender:sender.id,until:Date().addingTimeInterval(1),at:Date().addingTimeInterval(-3600))
        let good=try deliver(&sender,to:home,"DEMO","good"),other=try deliver(&foreign,to:away,"DEMO","other")
        let stranger=try deliver(&lost,to:home,"DEMO","stranger"),unnamed=try deliver(&sender,to:home,"NEW","unnamed"),ended=try deliver(&sender,to:home,"OLD","ended")
        try home.revoke(peer:lost.id)
        let junk=box.appendingPathComponent("junk.reverse"),bent=box.appendingPathComponent("bent.reverse")
        try Data("x".utf8).write(to:junk)
        var bytes=try Data(contentsOf:good)
        let at=bytes.range(of:Data("\"signature\":\"".utf8))!.upperBound+4
        bytes[at]=bytes[at]==65 ? 66:65
        try bytes.write(to:bent)
        Thread.sleep(forTimeInterval:1.1)
        let book=box.appendingPathComponent("studio.book"),desk=PairingDesk(.studio,load:{try Enrollment(role:.studio,keys:keys,book:book)})
        let studio=Studio(file:folder.appendingPathComponent("refusals.json"))
        await studio.settled()
        studio.ingest([good,other,stranger,unnamed,ended,junk,bent],read:desk.reader())
        await studio.settled()
        let lines=(studio.message ?? "").components(separatedBy:"\n")
        check(lines.first=="1 added · 6 not imported","the import is counted: \(lines.first ?? "")")
        for (name,words) in [("other","another studio"),("stranger","not paired"),("unnamed","not allowed"),("ended","ended"),("junk","not a results file"),("bent","changed after it was sealed")] {
            check(lines.contains{$0.hasPrefix(name+".reverse: ") && $0.contains(words)},"\(name).reverse has its own reason: \(lines.first{$0.hasPrefix(name)} ?? "missing")")
        }
        studio.ingest([good],read:desk.reader())
        await studio.settled()
        check(studio.message=="1 already received","a repeat is not a refusal: \(studio.message ?? "")")
        studio.withdraw(studio.sessions[0].id)
        await studio.settled()
        studio.ingest([good],read:desk.reader())
        await studio.settled()
        check(studio.message?.contains("good.reverse: This session was withdrawn") == true,"a withdrawn session names its file: \(studio.message ?? "")")
        studio.close()
    }

    static func press(_ code:UInt16,_ text:String,_ flags:NSEvent.ModifierFlags=[],in window:NSWindow) {
        NSApp.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:window.windowNumber,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)!)
    }
    static func keyboard(_ folder:URL,_ film:URL) async throws {
        let library=try SampleStudy.library(in:folder,film:film),studio=Studio(file:library.file)
        studio.open(film)
        await studio.settled()
        try await settle{studio.duration>0 && studio.player.currentItem?.status == .readyToPlay}
        studio.player.isMuted=true
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1240,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let host=NSHostingView(rootView:StudioView(studio:studio,leave:{}))
        window.contentView=host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(300))
        window.makeFirstResponder(nil)
        studio.watch(from:20,to:21)
        try await settle(10){studio.time>20.2 && studio.player.rate==0}
        check(studio.player.rate==0 && studio.time>=21 && studio.time<21.6,"a watched moment stops after its end: \(studio.time)")
        studio.watch(from:20,to:21);studio.toggle();studio.toggle()
        try await settle(10){studio.time>21.5}
        check(studio.player.rate==1 && studio.time>21.5,"playing on by hand is not cut short: \(studio.time)")
        studio.player.pause()
        studio.seek(10)
        press(124,"\u{F703}",in:window)
        check(studio.time==241.0/24,"right moves one frame: \(studio.time*24)")
        press(123,"\u{F702}",.shift,in:window)
        check(studio.time==217.0/24,"shift left moves one second: \(studio.time*24)")
        for _ in 0..<12 {press(124,"\u{F703}",in:window)}
        check(studio.time==229.0/24,"twelve quick presses are twelve frames: \(studio.time*24)")
        try await Task.sleep(for:.milliseconds(500))
        check(studio.time==229.0/24,"the film settles on that frame: \(studio.time*24)")
        press(37,"l",in:window)
        check(studio.player.rate==1,"L plays")
        press(49," ",in:window)
        check(studio.player.rate==0,"space pauses")
        press(40,"\u{05DC}",in:window)
        press(37,"\u{05DA}",in:window)
        check(studio.player.rate==1,"J K L keep their places on a Hebrew keyboard")
        press(40,"k",in:window)

        let at=studio.time
        let text=NSTextField(frame:NSRect(x:0,y:0,width:200,height:24))
        host.addSubview(text)
        window.makeFirstResponder(text)
        check(KeyCatcherView.focus(in:window) == .text,"a text field is recognised")
        for (code,key) in [(49," "),(37,"l"),(46,"m"),(124,"\u{F703}")] as [(UInt16,String)] {press(code,key,in:window)}
        check(studio.time==at && studio.player.rate==0,"typing never moves the film")
        press(53,"\u{1B}",in:window)
        check(KeyCatcherView.focus(in:window) == .film,"Escape gives the keys back")
        text.removeFromSuperview()

        press(46,"m",in:window)
        try await settle(5){KeyCatcherView.focus(in:window) == .text}
        check(KeyCatcherView.focus(in:window) == .text,"M puts the cursor in a note")
        press(53,"\u{1B}",in:window)
        try await Task.sleep(for:.milliseconds(300))
        studio.begin(SharedMoment(movement:.mouth,start:58,end:61,peak:59,moved:28,tested:28,expected:4,chance:0.001,screenings:[]))
        press(46,"m",in:window)
        try await settle(5){KeyCatcherView.focus(in:window) == .text}
        try await Task.sleep(for:.milliseconds(700))
        (window.firstResponder as? NSTextView)?.insertText("Hold.",replacementRange:NSRange(location:NSNotFound,length:0))
        check(studio.draft=="28 of 28 changed mouth position. Hold.","typing goes after a moment's count: \(studio.draft)")
        window.contentView=nil
        studio.close()
    }

    static func main() async throws {
        setvbuf(stdout,nil,_IONBF,0)
        _=NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let film=folder.appendingPathComponent("film.mp4"),began=Date()
        func lap(_ name:String) {print(name,String(format:"%.1f s",Date().timeIntervalSince(began)))}
        steps()
        try await refusals(folder);lap("refusals")
        try await sample(folder,keeping:film);lap("sample")
        try await traps(folder,film);lap("traps")
        try await keyboard(folder,film);lap("keyboard")
        for f in failures {print("FAIL",f)}
        precondition(failures.isEmpty,"\(failures.count) first-use checks failed")
        print("PASS sample isolation, first steps, import reasons, studio traps and live keys")
    }
}
