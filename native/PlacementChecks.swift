import Foundation
import AVFoundation

@main enum PlacementChecks {
    static func check(_ ok:Bool,_ what:String) {if !ok {print("FAILED",what);exit(1)}}
    static func after(_ pose:Pose,_ seat:HeadPlace?,seconds:Double=3.5,neutral:HeadPlace?=nil)->Placement {
        var p=Placement(pose,neutral:neutral)
        for i in 0...Int(seconds*30) {p.see(seat,at:Double(i)/30)}
        return p
    }
    static func eye(_ p:Point,_ seat:HeadPlace?,_ clock:Double)->Reading {
        Reading(features:[p.x*0.3,p.y*0.2,0,0,0,0],depth:0.6,closed:false,mouth:0.1,brow:0.1,clock:clock,seat:seat)
    }
    static func seats(){
        let centre=(x:-0.13,y:0.0)
        let ideal=HeadPlace.measured(eye:(-0.13,HeadPlace.rise),depth:HeadPlace.distance,normal:(0,-sin(atan2(HeadPlace.rise,HeadPlace.distance)),cos(atan2(HeadPlace.rise,HeadPlace.distance))),centre:centre)
        check(abs(ideal.x)<0.001 && abs(ideal.y)<0.001 && abs(ideal.near-1)<0.001 && abs(ideal.turn)<0.001 && abs(ideal.nod)<0.001,"a head in front of the screen's middle is in place, wherever the camera sits")
        check(HeadPlace.measured(eye:(0.02,0.06),depth:0.58,normal:(0,0,1),centre:centre).x>0.9,"right of the middle is positive")
        check(HeadPlace.measured(eye:(-0.13,0.06),depth:0.58,normal:(0.26,0,0.97),centre:centre).turn>14,"a turn to the right is positive")
        check(HeadPlace.measured(eye:(-0.13,0),depth:0.58,normal:(0,0.26,0.97),centre:centre).nod>14 && HeadPlace.boxed(midX:0.5,midY:0.5,width:0.17,yaw:0,pitch:0.2).nod < -11,"a look up is positive on both cameras")
        check(HeadPlace.boxed(midX:0.3,midY:0.5,width:0.17,yaw:0,pitch:0).x>1,"the picture's left is the viewer's right on the Mac")
    }
    static func cues(){
        check(after(.centre,HeadPlace()).done,"a still head in place finishes")
        check(!after(.centre,HeadPlace(),seconds:2).done && after(.left,HeadPlace(turn:-14),seconds:2).done,"the first hold leaves time to look, a pose is quicker")
        for (seat,cue) in [(HeadPlace(x:1.2),Placement.Cue.left),(HeadPlace(x:-1.2),.right),(HeadPlace(y:1.4),.down),(HeadPlace(y:-1.4),.up),(HeadPlace(near:0.6),.closer),(HeadPlace(near:1.6),.back),(HeadPlace(turn:25),.ahead)] {
            let p=after(.centre,seat)
            check(p.cue==cue && p.progress==0,"\(seat) asks for \(cue), got \(p.cue)")
        }
        check(after(.centre,nil).cue == .find,"no face asks the viewer to look at the screen")
        check(after(.left,HeadPlace()).cue == .turnLeft && after(.right,HeadPlace()).cue == .turnRight,"a pose asks for its own turn")
        check(after(.left,HeadPlace(turn:15)).cue == .turnLeft && !after(.left,HeadPlace(turn:15)).done,"the wrong way never counts")
        check(after(.left,HeadPlace(turn:-14)).done && after(.right,HeadPlace(turn:14)).done && after(.right,HeadPlace(turn:40)).cue == .turnLeft,"a pose is held, not overshot")
        let near=HeadPlace(near:1.1)
        check(after(.back,near,neutral:near).cue == .back && after(.back,HeadPlace(near:0.9),neutral:near).done,"leaning back is measured from the viewer's own seat")
        var p=Placement()
        for i in 0...20 {p.see(HeadPlace(),at:Double(i)/30)}
        let before=p.progress
        for i in 21...26 {p.see(nil,at:Double(i)/30)}
        check(before>0.2 && p.progress==before,"a blink of the tracker keeps the ring")
        for i in 27...45 {p.see(nil,at:Double(i)/30)}
        check(p.progress==0 && p.cue == .find,"a lost face empties the ring")
    }
    // A viewer who copies the gold head with their own delay, from their own seat.
    static func copy(_ delay:Double,seat:HeadPlace=HeadPlace(),limit:Double=60,_ slip:(Double)->HeadPlace?={_ in HeadPlace()})->(p:Placement,seconds:Double,trail:[HeadPlace]) {
        var p=Placement(.circle,neutral:seat),head=seat,t=0.0,trail=[HeadPlace]()
        while !p.done && t<limit {
            head.turn+=(seat.turn+p.guide.turn-head.turn)*min(1,1/30/delay);head.nod+=(seat.nod+p.guide.nod-head.nod)*min(1,1/30/delay)
            var shown=slip(t).map{HeadPlace(x:head.x,y:head.y,near:head.near,turn:head.turn+$0.turn,nod:head.nod+$0.nod)}
            shown?.x=seat.x
            p.see(shown,at:t);trail.append(p.guide);t+=1.0/30
        }
        return (p,t,trail)
    }
    static func circles(){
        let good=copy(0.2)
        check(good.p.done && (9...13).contains(good.seconds) && good.p.typicalGap!<5,"a viewer who follows is done in about ten seconds: \(good.seconds) at \(good.p.typicalGap ?? -1) degrees")
        let turns=good.trail.map(\.turn),nods=good.trail.map(\.nod)
        check(turns.min()! < -15 && turns.max()!>15 && nods.min()! < -9 && nods.max()!>9 && abs(turns.last!)<0.01 && abs(nods.last!)<0.01,"the gold head looks every way and ends in the middle")
        check(turns.firstIndex{$0 < -8}!<turns.firstIndex{$0>8}!,"it starts to the viewer's left")
        let odd=copy(0.2,seat:HeadPlace(x:0.3,near:1.1,turn:7,nod:-12))
        check(odd.p.done && abs(odd.seconds-good.seconds)<0.5,"a viewer who sits crooked follows as easily: \(odd.seconds)")
        let slow=copy(0.9)
        check(slow.p.done && slow.seconds>good.seconds+1,"the gold head slows down for a slow viewer: \(slow.seconds)")
        var stuck=Placement(.circle,neutral:HeadPlace())
        for i in 0..<300 {stuck.see(HeadPlace(turn:20),at:Double(i)/30)}
        check(stuck.progress==0 && stuck.guide==HeadPlace() && stuck.cue == .turnLeft && !stuck.done,"it waits for a viewer who is lost, and says the way back")
        for i in 300..<310 {stuck.see(HeadPlace(nod:-20),at:Double(i)/30)}
        for i in 310..<330 {stuck.see(HeadPlace(nod:-20),at:Double(i)/30)}
        check(stuck.cue == .lookUp,"up and down have their own words: \(stuck.cue)")
        var seen=0.0
        let blink=copy(0.2){t in let gone=(5.0..<6.5).contains(t);if gone {seen=t};return gone ? nil:HeadPlace()}
        check(blink.p.done && seen>6 && blink.seconds<good.seconds+2.5,"a lost face pauses the circle and does not start it again: \(blink.seconds)")
        for bad in [Double.nan,.infinity] {
            var odd=Placement(.circle,neutral:HeadPlace())
            odd.see(HeadPlace(turn:bad),at:0);odd.see(HeadPlace(nod:bad),at:0.1);odd.see(HeadPlace(),at:bad)
            check(odd.viewer==nil && !odd.done && odd.gap==nil,"a number that is not a number never reaches the drawing")
        }
        var aside=Placement(.circle,neutral:HeadPlace())
        for i in 0..<30 {aside.see(HeadPlace(x:0.4,turn:-15),at:Double(i)/30)}
        check(aside.cue == .turnRight && aside.viewer!.x==0 && aside.viewer!.turn<aside.guide.turn,"a small shift to the side does not change which way is back")
        var wander=Placement(.circle,neutral:HeadPlace()),t=0.0
        while t<20 {wander.see(HeadPlace(x:wander.progress<1 ? 0.1:0.75,near:1.0,turn:wander.guide.turn,nod:wander.guide.nod),at:t);t+=1.0/30}
        check(wander.progress==1 && !wander.done && wander.cue == .left && wander.viewer!.x>0.7,"the lights wait until the viewer is back in the seat: \(wander.cue)")
        for _ in 0..<60 {wander.see(HeadPlace(x:0.1),at:t);t+=1.0/30}
        check(wander.done,"and start when they are")
        var jitter=Placement()
        for i in 0..<30 {jitter.see(HeadPlace(),at:i%2==0 ? 90:90.2)}
        check(jitter.progress<0.2,"a clock that jumps back does not fill the ring: \(jitter.progress)")
        let wrong=copy(0.2,limit:20){_ in HeadPlace(turn:14)}
        check(!wrong.p.done && wrong.p.progress==0,"a head that stays off never fills the ring")
    }
    static func bells(){
        let notes=(0..<13).map{Bell.note($0,of:13)}
        check(notes==notes.sorted() && Set(notes).count==13,"each opening light has its own higher note")
        let tone=Bell.tone([(523.25,0)])
        check(tone.map(abs).max()!<0.9 && tone.map(abs).max()!>0.1 && abs(tone[0])<0.001 && abs(tone.last!)<0.001,"a bell neither clips nor clicks")
        check((try? AVAudioPlayer(data:Bell.wave(tone))) != nil,"the player reads the bell")
    }
    @MainActor static func room(_ scratch:URL,_ film:URL) throws -> Screening {
        let run=Screening(store:SessionStore(root:scratch.appendingPathComponent("store-"+UUID().uuidString)))
        run.consent=true;run.source=film;run.player.isMuted=true
        run.report=Report(id:UUID(),title:film.lastPathComponent,camera:"Synthetic")
        run.report.signature=try identity(film)
        run.player.replaceCurrentItem(with:AVPlayerItem(url:film))
        try run.record()
        return run
    }
    @MainActor static func lights(_ run:Screening) {
        for n in 0..<13 {
            run.started=run.now-(Double(n)+0.5)*Calibration.step
            run.update()
        }
        run.started=run.now-13*Calibration.step-0.05
        for n in 0..<13 {
            for i in 0..<9 {run.read(eye(Calibration.path[n],HeadPlace(),run.started+(Double(n)+0.5+Double(i)*0.045)*Calibration.step))}
        }
        run.update()
    }
    @MainActor static func flow(_ scratch:URL,_ clip:URL) async throws {
        let film=scratch.appendingPathComponent("Two poses.mp4")
        try FileManager.default.copyItem(at:clip,to:film)
        let key=#"{"lights":[{"part":1,"from":0.5,"to":2.5,"x":0.2,"y":0.3}],"shots":[],"faces":[],"parts":[],"duration":24,"cuts":[0],"cards":[],"poses":[{"at":1.0,"pose":"left"},{"at":2.0,"pose":"back"}]}"#
        try Data(key.utf8).write(to:scratch.appendingPathComponent("Two poses.key.json"))
        let run=try room(scratch,film)
        run.duration=24
        run.place()
        run.update()
        check(run.phase == .placing && run.chime.played.isEmpty,"the head comes before the lights")
        for i in 0..<90 {run.read(eye(Point(x:0.5,y:0.5),HeadPlace(),run.now+Double(i)/30))}
        run.update()
        check(run.phase == .placing && run.placement?.pose == .circle && run.chime.played==[.placed] && run.neutral != nil,"a placed head goes on to the circle with a sound")
        // Replayed from the recent past, so the clocks still run forward into the film.
        var clock=run.now-20
        while run.placement?.pose == .circle && run.placement?.done == false && clock<run.now {
            let g=run.placement!.guide
            run.read(eye(Point(x:0.5,y:0.5),HeadPlace(turn:g.turn,nod:g.nod),clock));clock+=1.0/30
        }
        run.update()
        check(run.phase == .opening && run.placement==nil && run.chime.played==[.placed,.placed],"a finished circle starts the lights: \(run.phase)")
        run.chime.forget()
        lights(run)
        check(run.phase == .film,"the lights lead to the film")
        check(run.chime.played.filter{if case .light=$0 {return true};return false}.count==13 && run.chime.played.last == .finished,"every light sounds once: \(run.chime.played.count)")
        func watch(until done:@autoclosure ()->Bool) async throws {
            let limit=run.now+12
            while !done() && run.now<limit {run.read(eye(Point(x:0.5,y:0.5),HeadPlace(),run.now));run.update();try await Task.sleep(for:.milliseconds(33))}
            check(done(),"timed out at \(run.elapsed)")
        }
        try await watch(until:run.placement != nil)
        let held=run.player.currentTime().seconds
        check(run.placement?.pose == .left && run.player.rate==0,"the film waits at a pose")
        run.toggle()
        check(run.player.rate==0,"the pause button cannot start the film past a pose")
        try await Task.sleep(for:.milliseconds(700))
        run.update()
        check(abs(run.player.currentTime().seconds-held)<0.05 && run.placement != nil,"the film stands still while the viewer turns")
        let turning=run.now+5
        while run.placement != nil && run.now<turning {run.read(eye(Point(x:0.5,y:0.5),HeadPlace(turn:-15),run.now));run.update();try await Task.sleep(for:.milliseconds(33))}
        check(run.placement==nil,"a held pose lets the film go on")
        try await watch(until:run.placement != nil)
        check(run.placement?.pose == .back,"the second pose follows")
        run.warmup=run.now-Screening.posingSeconds-1
        run.update()
        check(run.placement==nil && run.phase == .film,"a pose nobody can hold never blocks the film")
        try await watch(until:run.elapsed>3)
        run.finish()
        let id=run.report.id,limit=run.now+20
        while run.saving && run.now<limit {try await Task.sleep(for:.milliseconds(50))}
        check(run.receipt.hasPrefix("Saved and verified"),run.receipt)
        let session=run.store!.layout(id).folder,known=EyeTest.key(beside:film)!
        let read=try EyeTest.session(session,known)
        let times=read.film.map(\.t),steps=zip(times,times.dropFirst()).map{$1-$0}
        check(times.count>20 && steps.allSatisfy{$0 > -0.12 && $0<0.4} && times.last!<3.3,"readings made in a pose stay out of the film: \(times.count) \(steps.min()!) \(steps.max()!) \(times.last!)")
        check(read.setups.last?.count==13,"the setup lights are found again")
        let page=scratch.appendingPathComponent("page")
        let html=clip.deletingLastPathComponent().appendingPathComponent("reveal.html")
        try await Reveal.build(session:session,film:film,key:known,page:html,into:page)
        let names=Set(try FileManager.default.contentsOfDirectory(atPath:page.path)),stills=try FileManager.default.contentsOfDirectory(atPath:page.appendingPathComponent("frames").path)
        let script=try String(contentsOf:page.appendingPathComponent("reveal.js"),encoding:.utf8)
        check(names==["index.html","reveal.js","film.mp4","frames"] && stills.count==48 && script.hasPrefix("const DATA={"),"the reveal is complete: \(names) \(stills.count)")
        do {try await Reveal.make(session,films:scratch.appendingPathComponent("page/frames"),into:page);check(false,"a missing film is reported")}
        catch {check(error.localizedDescription.contains("no longer on this device"),"\(error)")}
    }
    @MainActor static func patience(_ scratch:URL,_ film:URL) throws {
        let run=try room(scratch,film)
        run.place()
        run.warmup=run.now-Screening.placingSeconds-1
        run.update()
        check(run.phase == .opening,"a head that never fits still gets the lights")
        run.place()
        for i in 0..<90 {run.read(eye(Point(x:0.5,y:0.5),HeadPlace(),run.now+Double(i)/30))}
        run.update()
        check(run.placement?.pose == .circle,"the circle follows the seat")
        run.warmup=run.now-Screening.circlingSeconds-1
        run.update()
        check(run.phase == .opening,"a viewer who cannot follow the circle still gets the lights")
        run.place()
        check(run.neutral==nil,"a new start forgets the seat of the last one")
        let opened=run.warmup
        for _ in 0..<4 {run.geometryChanged()}
        check(run.phase == .placing && run.warmup>=opened,"a changed picture looks for the seat again")
        run.placedBy=run.now-1
        run.geometryChanged();run.update()
        check(run.phase == .opening,"changing the picture again and again cannot hold the film back")
        run.read(Reading(features:[.nan,0,0,0,0,0],depth:0.6,closed:false,mouth:0,brow:0,clock:run.now))
        check(run.started==0 && run.calibration.groups[0].isEmpty,"a broken reading counts as a lost face")
        run.retried=true;run.place()
        for i in 0..<90 {run.read(eye(Point(x:0.5,y:0.5),HeadPlace(),run.now+Double(i)/30))}
        run.update()
        check(run.phase == .opening,"a second try skips the circle")
        run.home()
        let stopped=try room(scratch,film)
        stopped.place();stopped.stopCapture()
        check(stopped.phase == .film && stopped.placement==nil,"stopping while placing plays the film without capture")
        stopped.home()
    }
    @MainActor static func developer(_ scratch:URL) throws {
        let name="placement-"+UUID().uuidString,settings=UserDefaults(suiteName:name)!
        defer {settings.removePersistentDomain(forName:name)}
        let guest=Screening(store:nil)
        guest.prepare([],documents:scratch,settings:settings)
        check(!guest.developer && guest.source==nil && !guest.keeps,"a guest device stays a guest device")
        let first=Screening(store:nil)
        first.prepare(["app","--developer"],documents:scratch,settings:settings)
        check(first.developer && first.keeps && first.movieURL.lastPathComponent=="Two poses.mp4" && first.films().map(\.scored)==[true] && first.films().allSatisfy(first.chosen),"the developer version opens on a test film")
        let again=Screening(store:nil)
        again.prepare([],documents:scratch,settings:settings)
        check(again.developer && again.source != nil,"and stays that way when opened by its icon")
        check(!again.consent && !again.recordVideo && !again.recordAudio,"it switches nothing on for the viewer")
        again.chooseOwn()
        check(again.consent && again.recordVideo && !again.recordAudio && !again.analyzeVideo && !again.transferConsent,"one tap takes the developer's own choices")
        again.own(.video,false);again.own(.analysis,true);again.own(.eyes,false)
        check(again.own==[.video,.analysis],"analysis brings its video")
        again.forgetChoices()
        check(!again.inputs.any && !again.analyzeVideo,"nothing stays on for a guest")
        let later=Screening(store:nil)
        later.prepare([],documents:scratch,settings:settings)
        later.chooseOwn()
        check(!later.consent && later.recordVideo && later.analyzeVideo,"the choices are kept for the next test")
        guest.chooseOwn()
        check(!guest.inputs.any,"a guest device never takes them")
        again.prepare(["app","--viewer"],documents:scratch,settings:settings)
        check(!again.developer,"and can be left")
    }
    @MainActor static func main() async throws {
        let scratch=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let clip=URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("rehearsal.mp4")
        seats();cues();circles();bells()
        try patience(scratch,clip)
        try await flow(scratch,clip)
        try developer(scratch)
        print("PASS head placement, cues, bells, poses in a film, reveal page and the developer version")
    }
}
