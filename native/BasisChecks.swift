import SwiftUI
import AVFoundation

@MainActor @main enum BasisChecks {
    static var failures=0
    static func check(_ ok:Bool,_ label:@autoclosure ()->String) {
        print(ok ? "PASS":"FAIL",label())
        if !ok {failures+=1}
    }
    static func settle(_ seconds:Double=30,_ done:()->Bool) async {
        let deadline=Date().addingTimeInterval(seconds)
        while !done() && Date()<deadline {try? await Task.sleep(for:.milliseconds(20))}
    }
    nonisolated static let clip=URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("rehearsal.mp4")
    nonisolated static let day=Date(timeIntervalSince1970:1_800_000_000),film=String(repeating:"a",count:64)
    nonisolated static let length=240
    static func guest(_ person:String?,_ cut:String="A",_ site:String="north",at hours:Double=0,signature:String?=film,lost:Range<Int> = 0..<0,eyes:Bool=false,until:Date?=nil,seed:Int=0)->StudioPackage {
        var random=SeededGenerator((person ?? "").utf8.reduce(UInt64(seed)){$0*31+UInt64($1)})
        let bins=(0..<length).map{s in
            let gone=lost.contains(s),on=eyes && !gone ? 0.9:0
            return StudioBin(second:s,span:1,on:on,unknown:1-on,face:gone ? 0:0.95,headTurn:!gone && random.next()%40==0,mouthChange:!gone && random.next()%30==0)
        }
        return StudioPackage(id:UUID(),study:"S",cut:cut,site:site,participant:person,made:day.addingTimeInterval(hours*3600),duration:Double(length),complete:true,signature:signature,bins:bins,
            retention:until.map{.guest(until:$0)} ?? .indefinite)
    }
    static let now=day.addingTimeInterval(20*86_400)

    static func mixed() throws -> AudienceCatalog {
        var c=AudienceCatalog()
        func take(_ p:StudioPackage) throws {_=try c.take(p,at:now)}
        for i in 0..<12 {try take(guest("P\(i)",at:Double(i)/10,lost:i<2 ? 20..<230:i<5 ? 100..<120:0..<0))}
        for i in 0..<4 {try take(guest(nil,at:2,seed:50+i))}
        try take(guest("P0",at:30));try take(guest("P0",at:40))
        try take(guest("P20","B",at:1));try take(guest("P20","A",at:50))
        for i in 0..<3 {try take(guest("S\(i)","A","south"))}
        for i in 0..<2 {try take(guest("D\(i)",at:-100))}
        for i in 0..<2 {try take(guest("U\(i)",signature:String(repeating:"b",count:64)))}
        try take(guest("N",signature:nil))
        for i in 0..<4 {try take(guest("B\(i)","B"))}
        try take(guest("E0",until:now.addingTimeInterval(-60)))
        for i in 0..<2 {let p=guest("W\(i)");try take(p);_=c.withdraw(p.id,at:now)}
        let broken=guest("X"),held=guest("H")
        c.receipts[broken.id]=AudienceReceipt(id:broken.id,digest:"d",received:day,standing:.stored(StoredSession(digest:"d",print:nil,retention:.indefinite)))
        var bare=held;bare.retention=nil
        c.receipts[held.id]=AudienceReceipt(id:held.id,digest:"h",received:day,standing:.active(bare))
        return c
    }

    static func ledger() async throws {
        let c=try mixed(),sessions=c.sessions(at:now)
        let selection=AudienceSelection(cut:"A",sites:["north"],from:day.addingTimeInterval(-3600))
        let basis=AudienceBasis(c,sessions:sessions,selection:selection,master:film)
        let told=Dictionary(uniqueKeysWithValues:basis.left.map{($0.reason,$0.count)})
        check(basis.imported==37 && basis.sessions+basis.left.map(\.count).reduce(0,+)==37,"the groups add up to every imported session: \(basis.sessions) + \(told) of \(basis.imported)")
        check(told==[.cut:5,.site:3,.dates:2,.viewing:3,.unaligned:2,.unsigned:1,.withdrawn:2,.expired:1,.damaged:1,.held:1],"each group left out has its own number: \(told)")
        check(basis.sentence=="12 people and 4 anonymous sessions counted of 37 imported sessions.","the sentence tells people from anonymous sessions: \(basis.sentence)")
        let summary=AudienceSummary(sessions,selection:selection){c.alignment($0,master:film)}
        check(summary.viewers==basis.counted && summary.sessions==basis.sessions,"the panel counts who the figures count: \(summary.viewers) and \(basis.counted)")
        check(summary.at(110)?.tested==11 && summary.at(60)?.tested==14 && summary.at(110)?.eligible==16,"people with untested seconds leave only those seconds: \(summary.at(110)?.tested ?? -1), \(summary.at(60)?.tested ?? -1)")

        var again=selection
        again.viewing = .repeated;again.from=nil
        let repeats=AudienceBasis(c,sessions:sessions,selection:again,master:film)
        check(repeats.counted==2 && repeats.sessions==3 && repeats.sentence=="2 people counted, in 3 of 37 imported sessions.","one person with several sessions counts once: \(repeats.sentence)")
        check(repeats.sessions+repeats.left.map(\.count).reduce(0,+)==37,"repeat viewings add up too")
        check(AudienceBasis(c,sessions:sessions,selection:nil,master:nil).left.map(\.count).reduce(0,+)==5,"with nothing chosen, only removed and unreadable sessions are told")

        var random=SeededGenerator(4)
        var uneven=0
        for _ in 0..<200 {
            let s=AudienceSelection(cut:random.next()%2==0 ? "A":"B",sites:random.next()%2==0 ? []:["south"],from:random.next()%2==0 ? nil:day.addingTimeInterval(Double(random.next()%80)*3600-3600),through:random.next()%2==0 ? nil:day.addingTimeInterval(Double(random.next()%60)*3600),viewing:random.next()%2==0 ? .first:.repeated)
            let master=random.next()%2==0 ? film:nil
            let b=AudienceBasis(c,sessions:sessions,selection:s,master:master)
            let figures=AudienceSummary(sessions,selection:s){c.alignment($0,master:master)}
            if b.sessions+b.left.map(\.count).reduce(0,+) != 37 || b.counted != figures.viewers {uneven+=1}
        }
        check(uneven==0,"200 filters all add up and match the figures: \(uneven) do not")

        let chosen=cohort(sessions,selection){c.alignment($0,master:film)}.chosen
        let reactions=try await SharedReactions.test(ReactionViewer.rows(chosen))
        let lines=reactions.coverage.joined(separator:" ")
        check(lines.contains("14 of 16 viewers tested") && lines.contains("2 left out") && lines.contains("of the film’s "+stamp(Double(length))),"movement says who and how much of the film was tested: \(lines)")
        check(summary.eyes=="No viewer passed the eye checks, so where they looked is not known.","eye position takes one line: \(summary.eyes)")
    }

    static func gaps() async throws {
        func kinds(_ lines:[String?],_ name:String) {
            let begin=["Not measured.","Too few people.","Tested, nothing found."]
            check(lines.count==3 && zip(lines,begin).allSatisfy{$0?.hasPrefix($1)==true},"\(name) tells not measured, too few and nothing found apart: \(lines.map{$0 ?? "nothing"})")
        }
        func shared(_ people:Int,lost:Range<Int> = 0..<0) async throws -> String? {
            try await SharedReactions.test(ReactionViewer.rows((0..<people).map{(guest("G\($0)",lost:lost),.own)})).empty(.mouth)
        }
        kinds([try await shared(12,lost:0..<length),try await shared(4),try await shared(12)],"moments moved together")
        func summary(_ people:Int,eyes:Int,_ cut:String="A")->AudienceSummary {
            AudienceSummary((0..<people).map{guest("\(cut)\($0)",cut,eyes:$0<eyes)},selection:AudienceSelection(cut:cut)){_ in .own}
        }
        let guests=summary(12,eyes:0),few=summary(12,eyes:3),steady=summary(12,eyes:12)
        kinds([guests,few,steady].map{$0.eyeLine($0.moments())},"moments left the picture")
        check(steady.eyeLine([])?.contains("12")==true && steady.eyeLine([])?.contains(stamp(Double(length)))==true,"nothing found names people and film time: \(steady.eyeLine([]) ?? "")")
        func compare(_ eyes:Int)->String? {
            let all=(0..<8).map{guest("A\($0)","A",eyes:$0<eyes)}+(0..<8).map{guest("B\($0)","B",eyes:$0<eyes)}
            return AudienceComparison(all,first:AudienceSelection(cut:"A"),other:"B",master:film){_ in .signature}.gap?.line
        }
        kinds([compare(0),compare(3),compare(8)],"the comparison of two cuts")
        let shots=ShotList(duration:Double(length),fps:24,starts:[0],fades:[],proposal:[0])
        func figure(_ people:Int,lost:Range<Int> = 0..<0)->String? {
            SceneTable([FilmScene(start:0)],shots:shots,sessions:(0..<people).map{i in var p=guest("F\(i)",lost:lost);for s in p.bins.indices {p.bins[s].headTurn=false};return p},selection:AudienceSelection(cut:"A")){_ in .own}.rows[0].figures[.head]?.reading
        }
        let words=[figure(12,lost:0..<length),figure(3),figure(12)]
        check(words==["not measured","too few people","none seen"],"scene figures tell the three apart: \(words.map{$0 ?? "nothing"})")
        let lane=[(guests.at(0),"Not measured"),(summary(3,eyes:0).at(60),"Too few people"),(guests.at(60),"of 12")]
        check(lane.allSatisfy{Lane.head.reading($0,5).contains($1)},"the timeline tells the three apart: \(lane.map{Lane.head.reading($0.0,5)})")
    }

    struct Station {
        let desk:TransferDesk,reader:((URL) throws -> StudioPackage)?,folder:URL,store:SessionStore
    }
    static func station(_ root:URL) throws -> Station {
        try FileManager.default.createDirectory(at:root.appendingPathComponent("studio folder"),withIntermediateDirectories:true)
        let senderKeys=DeviceKeys.generate(),studioKeys=DeviceKeys.generate(),senderBook=root.appendingPathComponent("sender.book"),studioBook=root.appendingPathComponent("studio.book")
        var sender=try Enrollment(role:.sender,keys:senderKeys,book:senderBook),studio=try Enrollment(role:.studio,keys:studioKeys,book:studioBook)
        try sender.confirm(sender.inspect(studio.export(to:root)),code:studio.code)
        try studio.confirm(studio.inspect(sender.export(to:root)),code:sender.code)
        try sender.bind(study:"DEMO",destination:studio.id)
        try studio.authorize(study:"DEMO",sender:sender.id,until:Date().addingTimeInterval(3600))
        let store=SessionStore(root:root.appendingPathComponent("sessions"),reserve:0)
        let pairing=PairingDesk(.sender,load:{try Enrollment(role:.sender,keys:senderKeys,book:senderBook)})
        _=pairing.prepare()
        return Station(desk:TransferDesk(pairing:pairing,courier:DeliveryCourier(store:store),interval:.milliseconds(200)),
            reader:PairingDesk(.studio,load:{try Enrollment(role:.studio,keys:studioKeys,book:studioBook)}).reader(),folder:root.appendingPathComponent("studio folder"),store:store)
    }
    static func run(_ store:SessionStore,sharing:Bool=true,voice:Bool=false,site:String="Lisbon") throws -> Screening {
        let run=Screening(store:store)
        run.consent=true;run.transferConsent=sharing;run.recordAudio=voice
        run.studyCode="DEMO";run.cutCode="Director v3";run.siteCode=site
        run.source=clip
        run.report=Report(id:UUID(),title:clip.lastPathComponent,camera:"Synthetic")
        run.report.signature=try identity(clip)
        run.duration=24
        run.player.isMuted=true
        try run.record()
        run.phase = .film
        return run
    }
    static func watch(_ run:Screening,_ seconds:Double) {
        run.readings=(0..<Int(seconds*30)).map{Sample(t:Double($0)/30,point:nil,mouth:0.1,brow:0.1,yaw:0,pitch:0)}
        for sample in run.readings {run.recorder?.append(.sample(sample))}
        run.elapsed=seconds
    }
    static func ready(_ store:SessionStore,_ id:UUID) async {
        await settle{FileManager.default.fileExists(atPath:store.layout(id).folder.appendingPathComponent(DeliveryWriter.name).path)}
    }

    static func withdrawal(_ root:URL) async throws {
        let s=try station(root),guest=try run(s.store)
        watch(guest,24)
        guest.endMovie()
        await settle{!guest.saving}
        let code=guest.farewell.code,id=guest.report.id
        await ready(s.store,id)
        s.desk.approve(s.folder,study:"DEMO"){[id]}
        await settle{if case .delivered=s.desk.state(id) {return true};return false}
        s.desk.revoke()
        let sent=s.folder.appendingPathComponent(id.uuidString.lowercased()+".reverse"),file=root.appendingPathComponent("catalog.json")
        var studio=Studio(file:file)
        await studio.settled()
        studio.ingest([sent],read:s.reader)
        await studio.settled()
        check(code.count==8 && studio.sessions.map(\.id)==[id],"the guest's session reaches the studio")
        for role in StudioRole.allCases {
            studio.role=role
            check(studio.find(code).map(\.id)==[id] && studio.basis?.sentence.contains("1 imported session")==true,"\(role.rawValue) finds the receipt code \(code) and sees who is counted: \(studio.basis?.sentence ?? "nothing")")
        }
        check(studio.find("Session "+code.lowercased()).count==1 && studio.find(String(code.map{$0=="0" ? "O":$0=="1" ? "l":$0})).count==1,"the code is found as copied from the receipt, and with O and l for 0 and 1")
        studio.withdraw(id)
        await studio.settled()
        check(studio.sessions.isEmpty && studio.basis?.left==[.init(reason:.withdrawn,count:1)],"the withdrawn session leaves every figure and stays accounted for: \(studio.basis?.sentence ?? "nothing")")
        check(studio.find(code).first.map{$0.standing.held}==false,"typing the code again shows it is already withdrawn")
        studio.ingest([sent],read:s.reader)
        await studio.settled()
        check(studio.sessions.isEmpty && studio.message?.contains("withdrawn and cannot return")==true,"the same file is refused afterwards: \(studio.message ?? "")")
        studio.close()
        studio=Studio(file:file)
        await studio.settled()
        check(studio.sessions.isEmpty && studio.find(code).count==1,"the withdrawal survives reopening")
        studio.close()

        let shelf=root.appendingPathComponent("damaged.json"),packages=(0..<2).map{Self.guest("Guest-D\($0)")}
        var library=try AudienceLibrary(file:shelf)
        for p in packages {_=try library.ingest(root,read:{_ in p})}
        let audience=shelf.deletingPathExtension().appendingPathExtension("audience"),lost=audience.appendingPathComponent("sessions/"+packages[0].id.uuidString+".json")
        func traces()->[String] {
            let files=FileManager.default.enumerator(at:root,includingPropertiesForKeys:nil)?.compactMap{$0 as? URL} ?? []
            return files.filter{(try? Data(contentsOf:$0))?.range(of:Data("Guest-D0".utf8)) != nil}.map(\.lastPathComponent)
        }
        try (Data(contentsOf:lost)+Data(" ".utf8)).write(to:lost)
        check(traces()==[lost.lastPathComponent] && (try? JSONDecoder().decode(StudioPackage.self,from:Data(contentsOf:lost)))?.participant=="Guest-D0","the damaged file still opens and still holds the participant code")
        studio=Studio(file:shelf)
        await studio.settled()
        check(studio.basis?.left==[.init(reason:.damaged,count:1)],"a damaged session is counted as damaged: \(studio.basis?.sentence ?? "nothing")")
        let found=studio.find(packages[0].id.code)
        check(found.map(\.id)==[packages[0].id] && found.first.map(studio.line)?.contains("its file is damaged")==true,"its code still finds it, shown as damaged: \(found.first.map(studio.line) ?? "nothing")")
        studio.withdraw(packages[1].id)
        await studio.settled()
        check(studio.sessions.isEmpty && studio.withdrawable,"withdrawal stays on offer when only a damaged session is left")
        studio.withdraw(packages[0].id)
        await studio.settled()
        check(studio.basis?.left==[.init(reason:.withdrawn,count:2)] && !FileManager.default.fileExists(atPath:lost.path) && traces().isEmpty,"withdrawing a damaged session takes its file and participant code off the disk: \(traces())")
        studio.close()
        studio=Studio(file:shelf)
        await studio.settled()
        check(studio.damage.isEmpty && studio.find(packages[0].id.code).first.map{$0.standing.held}==false,"it stays withdrawn after reopening")
        studio.close()
    }

    static func stories(_ root:URL) async throws {
        let s=try station(root)
        func tell(_ run:Screening,_ id:UUID) async -> SessionStory? {
            guard let row=run.history.first(where:{$0.id==id}) else {return nil}
            return await SessionStory.tell(row,store:s.store,desk:s.desk,unrecovered:run.unrecovered[id])
        }
        func expect(_ name:String,_ story:SessionStory?,_ happened:String,_ kept:String,_ next:String) {
            check(story==SessionStory(happened:happened,kept:kept,next:next),"\(name): \(story.map{[$0.happened,$0.kept,$0.next].joined(separator:" | ")} ?? "nothing")")
        }
        func ended(_ run:Screening) async {await settle{!run.saving}}

        let film=try run(s.store)
        watch(film,10)
        let junk=root.appendingPathComponent("junk.mp4")
        try Data("not a film".utf8).write(to:junk)
        film.player.replaceCurrentItem(with:AVPlayerItem(url:junk))
        await settle{film.player.currentItem?.status == .failed}
        film.update()
        await ended(film)
        let broken=film.report.id
        await ready(s.store,broken)
        expect("film decoding",await tell(film,broken),"The film file stopped playing.","The first 00:00:10 is kept, marked incomplete. It will be sent when delivery is on for study DEMO.","Check the film file and run the guest again.")

        let camera=try run(s.store,sharing:false)
        watch(camera,12)
        camera.sensor.failed?("Sensor error 102.")
        await ended(camera)
        expect("camera lost",await tell(camera,camera.report.id),"The camera stopped, so the film stopped too.","The first 00:00:12 is kept, marked incomplete. It stays on this device because the guest did not choose sharing.","Check the camera and its permission, then run the guest again.")

        let voice=try run(s.store,voice:true)
        watch(voice,24)
        voice.sensor.tap.fail(.audio,"Microphone unavailable or not permitted.")
        voice.endMovie()
        await ended(voice)
        expect("microphone lost",await tell(voice,voice.report.id),"The microphone stopped, so the voice recording is missing or cut short.","The measurements of the whole film are kept. They will not be sent: the recording could not be verified.","Check the microphone and its permission. Run the guest again if the studio needs this session.")

        var free:Int64=1<<40
        let tight=SessionStore(root:s.store.root,limit:4,reserve:1<<20,space:{free}),full=try run(tight)
        full.recorder?.flush();free=0
        watch(full,24)
        full.recorder?.flush()
        full.endMovie()
        await ended(full)
        var facts=SessionFacts.read(tight.layout(full.report.id).folder)
        facts.free=0
        let row=full.history.first{$0.id==full.report.id}!
        let need=StorageBudget.text(StorageBudget.required(seconds:24,inputs:CaptureInputs(measure:true)))
        expect("low storage",SessionStory(row,facts,s.desk.state(row.id)),"Storage ran out during the film.","What was saved is kept on this device. It will not be sent: the recording could not be verified.","Free \(need), then run the guest again.")
        facts.free=1<<40
        check(SessionStory(row,facts,s.desk.state(row.id))?.next=="There is enough space now. Run the guest again.","low storage that was fixed says so: \(SessionStory(row,facts,s.desk.state(row.id))?.next ?? "")")

        let quit=try run(s.store)
        watch(quit,8)
        _=Screening.depart([quit]){}
        await ended(quit)
        await ready(s.store,quit.report.id)
        expect("app quit",await tell(quit,quit.report.id),"The app was closed during the film.","The first 00:00:08 is kept, marked incomplete. It will be sent when delivery is on for study DEMO.","Run the guest again. Quit only after the goodbye screen says it is saved.")

        let killed=try run(s.store),lost=killed.report.id
        watch(killed,9)
        killed.recorder?.flush()
        let relaunched=Screening(store:SessionStore(root:s.store.root,reserve:0))
        await relaunched.recovery?.value
        expect("app killed",await tell(relaunched,lost),"The app closed before this session was finished.","The first 00:00:08 is kept, marked incomplete. It will not be sent: the recording was interrupted.","Run the guest again. Quit only after the goodbye screen says it is saved.")

        let good=try run(s.store)
        watch(good,24)
        good.endMovie()
        await ended(good)
        let id=good.report.id
        await ready(s.store,id)
        check(await tell(good,id)==nil,"a finished session waiting for delivery has no trouble to tell")
        let sealed=good.history.first{$0.id==id}!
        let fate="It will be sent when delivery is on for study DEMO."
        func words(_ r:Report)->SessionStory? {SessionStory(r,SessionFacts.read(s.store.layout(id).folder),s.desk.state(id))}
        func measured(_ change:(inout Report)->Void)->Report {
            var r=sealed
            r.startError=nil;r.startAcross=0.05;r.info="";change(&r)
            r.samples=(0..<240).map{Sample(t:Double($0)/10,point:Point(x:0.4,y:0.5),mouth:0,brow:0,yaw:0,pitch:0)}
            r=r.reviewed();r.samples=[]
            return r
        }
        for (r,happened,kept,next) in [
            (measured{$0.closingMissed=true;$0.info=Screening.unmatched},"The closing eye check missed, so eye positions are hidden.","Face and movement","If you need eye positions, run another viewer. It can happen when the viewer changes position."),
            (measured{$0.closingMissed=true;$0.info=Screening.sparse},"The camera saw the eyes for less than 70% of the film, so eye positions are hidden.","Face and movement","Before the next guest, check the light, and that nothing covers the eyes."),
            (measured{$0.closingMissed=true;$0.info="No closing check. Eye tracking unknown."},"The closing eye check did not run.","Open the session to see","Ask the next guest to follow the last light. It takes 6 seconds."),
            (measured{_ in},"The closing eye check was not finished.","The replay shows the eye positions, marked as not checked at the end. The studio counts none of them.","Ask the next guest to follow the last light. It takes 6 seconds."),
            (measured{$0.endAcross=0.05},"Eye tracking gives left and right only.","The replay shows it. The studio counts it.","Nothing to do.")] {
            let story=words(r)
            check(story?.happened==happened && story?.next==next && story?.kept.hasPrefix(kept)==true && story?.kept.hasSuffix(fate)==true,"the operator reads what happened to the eyes: \(story.map{[$0.happened,$0.kept,$0.next].joined(separator:" | ")} ?? "nothing")")
        }
        check(words(measured{$0.startError=0.05;$0.endError=0.05})==nil,"a run whose eyes count needs no words")
        var alone=SessionFacts.read(s.store.layout(id).folder)
        alone.manifest?.transfer=false
        check(SessionStory(measured{$0.endAcross=0.05},alone,s.desk.state(id))?.kept.contains("studio")==false,"a guest who does not share is not promised to the studio")
        var turned=sealed
        turned.faceSeconds=sealed.duration*0.413
        expect("face rarely visible",SessionStory(turned,SessionFacts.read(s.store.layout(id).folder),s.desk.state(id)),"The guest’s face was visible for 41% of the film.","The whole film is kept. The studio leaves a guest out of the seconds without a clear face. It will be sent when delivery is on for study DEMO.","Before the next guest, check the light, and that the camera points at the face.")
        var early=SessionFacts.read(s.store.layout(id).folder)
        let packed=early.preparing(sealed)
        early.queued=false
        check(!packed && early.preparing(sealed),"a row waits only while its package is being made")
        let name=id.uuidString.lowercased()+".reverse",blocked=s.folder.appendingPathComponent(name)
        try Data("another file".utf8).write(to:blocked)
        s.desk.approve(s.folder,study:"DEMO"){[id,broken]}
        await settle{s.desk.failures[id] != nil}
        expect("delivery refused",await tell(good,id),"The studio folder refused this session: a different file with its name is already there. Nothing was overwritten.","The whole session is safe on this device. It is not sent yet.","Move \(name) out of the studio folder. Sending repeats by itself.")
        await settle{if case .delivered=s.desk.state(broken) {return true};return false}
        let after=await tell(film,broken)
        check(after?.kept=="The first 00:00:10 is kept, marked incomplete. It was sent to the studio folder.","a stopped session that was sent says so: \(after?.kept ?? "")")
        try FileManager.default.removeItem(at:s.folder)
        await settle{s.desk.failures[id]?.reason.contains("offline")==true}
        expect("delivery unreachable",await tell(good,id),"The studio folder is offline or unavailable.","The whole session is safe on this device. It is not sent yet.","Reconnect the studio folder. Sending repeats by itself.")
        try FileManager.default.createDirectory(at:s.folder,withIntermediateDirectories:true)
        await settle{if case .delivered=s.desk.state(id) {return true};return false}
        check(await tell(good,id)==nil,"the trouble goes once the session is delivered")
        s.desk.revoke()

        let nameless=try run(s.store,site:" ")
        watch(nameless,24)
        nameless.endMovie()
        await ended(nameless)
        expect("a missing code",await tell(nameless,nameless.report.id),"This session has no site code, so it cannot be sent.","The whole session is safe on this device.","Fill in the study, cut and site codes before the next guest.")
    }

    static func main() async throws {
        setvbuf(stdout,nil,_IONBF,0)
        _=NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        try await ledger()
        try await gaps()
        try await withdrawal(folder.appendingPathComponent("withdrawal"))
        try await stories(folder.appendingPathComponent("stories"))
        precondition(failures==0,"\(failures) basis checks failed")
        print("BASIS_OK")
    }
}
