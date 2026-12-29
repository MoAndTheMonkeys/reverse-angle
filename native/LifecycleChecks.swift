import Foundation
import AVFoundation

@main enum LifecycleChecks {
    static let clip=URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("rehearsal.mp4")

    @MainActor static func make(_ store:SessionStore,diagnosticTest:Bool=false) throws -> Screening {
        let run=Screening(store:store)
        run.consent=true
        run.diagnosticTest=diagnosticTest
        run.source=clip
        run.report=Report(id:UUID(),title:clip.lastPathComponent,camera:"Synthetic")
        run.report.signature=try identity(clip)
        run.duration=24
        run.player.isMuted=true
        return run
    }
    static func reading(at clock:Double)->Reading {
        Reading(features:[0.1,0.1,0,0,0,0],depth:0.6,closed:false,mouth:0.1,brow:0.1,clock:clock)
    }
    static func samples(_ seconds:Double)->[Sample] {
        stride(from:0.0,to:seconds,by:0.1).map{Sample(t:$0,point:nil,mouth:$0<6 ? 0.1:0.7,brow:0.1,yaw:0,pitch:0)}
    }
    @MainActor static func settle(_ run:Screening,_ done:()->Bool) async throws {
        let deadline=run.now+20
        while !done() && run.now<deadline {try await Task.sleep(for:.milliseconds(50))}
        precondition(done(),"timed out with receipt \(run.receipt)")
    }
    @MainActor static func finished(_ store:SessionStore,diagnosticTest:Bool=false,transfer:Bool=false) throws -> Screening {
        let run=try make(store,diagnosticTest:diagnosticTest)
        run.transferConsent=transfer
        run.studyCode="S1";run.cutCode="C1";run.siteCode="L1";run.participantCode="P1"
        try run.record()
        run.readings=samples(10)
        run.elapsed=10
        run.finish()
        return run
    }

    @MainActor static func lights(_ run:Screening,_ first:Int,shift:Double=0,flat:Bool=false) {
        run.started=run.now-Double(13-first)*Calibration.step-0.05
        for n in first..<13 {
            for i in 0..<9 {
                let p=Calibration.path[n]
                run.read(Reading(features:[(p.x+shift)*0.3,flat ? 0.1:p.y*0.2,0,0,0,0],depth:0.6,closed:false,mouth:0.1,brow:0.1,
                    clock:run.started+(Double(n-first)+0.5+Double(i)*0.045)*Calibration.step))
            }
        }
        run.update()
    }
    @MainActor static func watched(_ store:SessionStore,known:Double=24,flat:Bool=false) throws -> Screening {
        let run=try make(store)
        try run.record()
        run.phase = .opening
        lights(run,0,flat:flat)
        precondition(run.phase == .film && !run.report.invalidated && (run.report.startAcross ?? 1)<0.03,"opening check passes at the first try")
        precondition(Report.within(run.report.startError) != flat,"up and down fails its check only without a vertical signal")
        run.readings=samples(24).map{Sample(t:$0.t,point:$0.t<known ? Point(x:0.4,y:0.5):nil,mouth:$0.mouth,brow:$0.brow,yaw:$0.yaw,pitch:$0.pitch)}
        run.elapsed=24
        run.endMovie()
        return run
    }
    @MainActor static func guestCheck(_ store:SessionStore) async throws {
        func unknown(_ run:Screening,_ why:String) async throws {
            precondition(run.phase == .done && run.issue==nil && run.stopped.isEmpty,"\(why): the guest is done")
            precondition(!run.report.gaze && !run.report.invalidated && run.report.complete && run.report.faceSeconds>20,"\(why): only eye positions are lost")
            precondition(run.report.trouble.isEmpty && [Screening.sparse,Screening.unmatched].contains(where:{run.report.info.contains($0)}),"\(why): \(run.report.info)")
            try await settle(run){run.receipt.hasPrefix("Saved and verified")}
            let saved=try store.load(run.report.id)
            precondition(!saved.placed && saved.samples.allSatisfy{$0.point==nil && $0.across==nil} && saved.faceSeconds>20,"\(why): saved without eye positions")
            run.home()
        }
        func unchecked(_ run:Screening,_ why:String,full:Bool=true) async throws {
            precondition(run.phase == .done && run.issue==nil && run.stopped.isEmpty,"\(why): the guest is done")
            precondition(run.report.trouble.isEmpty && run.report.info.contains(Screening.unchecked),"\(why): \(run.report.info)")
            try await settle(run){run.receipt.hasPrefix("Saved and verified")}
            let saved=try store.load(run.report.id)
            precondition(saved.unchecked && saved.pointed==full && !saved.gaze && !saved.sides && saved.placedSeconds>23,"\(why): the measured positions are kept as unchecked")
            precondition(saved.at(5)?.side==0.4 && (saved.at(5)?.point != nil)==full && saved.eyeSummary.contains("Not checked at the end"),"\(why): the replay shows them with a label: \(saved.eyeSummary)")
            precondition(saved.on==0 && saved.off==0 && saved.unknown==24,"\(why): totals stay unknown")
            let sent=try StudioPackage(report:saved,study:"S",cut:"C",site:"L",participant:"")
            precondition(sent.bins.allSatisfy{$0.on==0 && $0.outside==0 && $0.unknown==$0.span && $0.x==nil && $0.y==nil && $0.side==nil},"\(why): the studio receives no unchecked position")
            run.home()
        }
        let passed=try watched(store)
        precondition(passed.phase == .offer && passed.receipt.isEmpty,"a guest is offered the closing check")
        passed.warmup=passed.now-6
        passed.update()
        precondition(passed.phase == .offer && (5...7).contains(passed.offerLeft),"the offer waits long enough to read it")
        passed.warmup=passed.now-Screening.offerSeconds-1
        passed.update()
        precondition(passed.phase == .closing && passed.issue==nil,"the check starts by itself when nobody answers")
        lights(passed,9)
        precondition(passed.phase == .done && passed.report.gaze && passed.report.on>23,"a passed check makes the guest's eye positions count")
        try await settle(passed){passed.receipt.hasPrefix("Saved and verified")}
        let kept=try store.load(passed.report.id)
        precondition(kept.gaze && kept.on>23 && kept.at(5)?.point != nil,"the saved session keeps the positions")
        passed.home()

        let skipped=try watched(store)
        skipped.skipCheck()
        try await unchecked(skipped,"skipped")
        let half=try watched(store,flat:true)
        half.skipCheck()
        try await unchecked(half,"skipped with left and right only",full:false)
        let silent=try watched(store)
        silent.warmup=silent.now-Screening.offerSeconds-1
        silent.update()
        silent.warmup=silent.now-7
        silent.update()
        try await unchecked(silent,"left before the light")
        let eager=try watched(store)
        eager.acceptCheck()
        precondition(eager.phase == .closing,"a guest can start the check at once")
        eager.home()
        let missed=try watched(store)
        missed.acceptCheck()
        lights(missed,9,shift:0.3)
        try await unknown(missed,"failed check")
        let gone=try watched(store)
        gone.acceptCheck()
        gone.warmup=gone.now-7
        gone.update()
        try await unchecked(gone,"walked away")
        func part(_ run:Screening,lights:Int,x:Double=0,y:Double=0,depth:Double=0.6) {
            run.started=run.now-0.05
            for n in 0..<lights {
                for i in 0..<6 {
                    let p=Calibration.path[9+n]
                    run.read(Reading(features:[(p.x+x)*0.3,(p.y+y)*0.2,0,0,0,0],depth:depth,closed:false,mouth:0.1,brow:0.1,clock:run.started+(Double(n)+0.5+Double(i)*0.045)*Calibration.step))
                }
            }
        }
        for (count,x,y,why) in [(1,0.3,0.0,"stopped after a missed light"),(1,0,0.4,"stopped after a light missed up and down"),(1,0.1105,0.1462,"stopped after a light missed on the diagonal"),(1,0,0,"stopped after a good light"),(4,0,0,"stopped during the last light")] {
            for skip in [false,true] {
                let run=try watched(store)
                run.acceptCheck()
                part(run,lights:count,x:x,y:y)
                precondition(run.canSkipCheck,"the guest can skip while the light moves")
                if skip {run.skipCheck()} else {run.stopCapture()}
                if x==0 && y==0 {try await unchecked(run,why)} else {try await unknown(run,why)}
            }
        }
        let moved=try watched(store)
        moved.acceptCheck()
        part(moved,lights:1,depth:0.8)
        moved.progress=1.2
        moved.skipCheck()
        try await unknown(moved,"skipped after a light the camera could not measure")
        for late in ["missed","retried","timed out"] {
            let run=try make(store,diagnosticTest:true)
            try run.record()
            run.phase = .opening
            lights(run,0)
            run.readings=samples(24).map{Sample(t:$0.t,point:Point(x:0.4,y:0.5),mouth:$0.mouth,brow:$0.brow,yaw:$0.yaw,pitch:$0.pitch)};run.elapsed=24
            run.endMovie()
            precondition(run.report.endError==nil && run.phase == .closing,"a personal test goes on to its closing check")
            if late=="timed out" {
                run.warmup=run.now-7
                run.update()
                precondition(run.issue == .closing,"no face asks for another try")
                run.retryCheck()
            } else if late=="retried" {
                lights(run,9,shift:0.3)
                precondition(run.phase == .closing && run.issue == .closing,"a failed check asks for another try")
                run.retryCheck()
            } else {part(run,lights:1,x:0.3)}
            run.finish()
            precondition(!run.report.placed && run.report.eyeStatus == .unknown,"a personal test remembers a missed light")
            try await settle(run){run.receipt.hasPrefix("Saved and verified")}
            let saved=try store.load(run.report.id)
            precondition(!saved.placed && saved.samples.allSatisfy{$0.side==nil},"a missed check stays hidden after reopening")
            run.home()
        }
        for accepted in [false,true] {
            let events:[(String,(Screening)->Void)]=[("camera failure",{$0.failure("The camera stopped.")}),("moved screen",{$0.geometryChanged()}),
                ("app in background",{$0.interrupt("Screening interrupted. Partial results only.")}),("stop recording",{$0.stopCapture()})]
            for (why,event) in events {
                let run=try watched(store)
                if accepted {run.acceptCheck()}
                event(run)
                precondition(!run.report.info.contains("Partial"),"the whole film was kept")
                try await unchecked(run,why)
            }
        }
        for (flatStart,flatEnd) in [(true,true),(true,false),(false,true)] {
            let run=try watched(store,flat:flatStart)
            precondition(run.phase == .offer,"left and right alone earn the closing check")
            run.acceptCheck()
            lights(run,9,flat:flatEnd)
            precondition(run.phase == .done && !run.report.gaze && run.report.sides && run.report.placedSeconds>23,"left and right count when only up and down fails")
            precondition(run.report.info.contains(Screening.sidesOnly) && run.report.trouble.isEmpty && run.report.eyeSummary.hasPrefix("Left and right only"),"the report says what is missing: \(run.report.info) \(run.report.eyeSummary)")
            try await settle(run){run.receipt.hasPrefix("Saved and verified")}
            let saved=try store.load(run.report.id)
            precondition(saved.sides && !saved.gaze && saved.on==0 && saved.unknown==24 && saved.samples.allSatisfy{$0.point==nil && $0.across==0.4},"no up or down position is saved")
            precondition(saved.at(5)?.point==nil && saved.smoothed(5)==nil && saved.smoothedSide(5)==0.4 && saved.horizontalTrack.compactMap{$0}.count>700,"replay has left and right only")
            let sent=try StudioPackage(report:saved,study:"S",cut:"C",site:"L",participant:"")
            precondition(sent.bins.allSatisfy{$0.on==0 && $0.outside==0 && $0.unknown==$0.span && $0.x==nil && $0.y==nil && $0.side == .middle},"the studio receives left and right only")
            var stale=saved
            stale.endAcross=0.13
            precondition(!stale.sides && stale.at(5)?.across==nil && stale.reviewed().samples.allSatisfy{$0.across==nil},"a failed left and right check hides the positions")
            stale=saved
            stale.samples=stride(from:0,to:stale.samples.count,by:10).map{stale.samples[$0]}
            precondition(!stale.sides && stale.horizontalTrack.isEmpty,"sparse readings do not count")
            run.home()
        }
        let sideMissed=try watched(store,flat:true)
        sideMissed.acceptCheck()
        lights(sideMissed,9,shift:0.3,flat:true)
        try await unknown(sideMissed,"left and right fails at the end")
        let sparse=try watched(store,known:12)
        try await unknown(sparse,"too little measured time to offer the check")
        let left=try watched(store)
        let id=left.report.id
        left.home()
        await left.recovery?.value
        precondition(store.ids().contains(id),"leaving at the offer keeps the session")
        print("PASS guest closing check: starts by itself, passed, skipped, left, failed, interrupted, not offered")
    }

    @MainActor static func main() async throws {
        let scratch=URL(fileURLWithPath:CommandLine.arguments[1])
        let store=SessionStore(root:scratch.appendingPathComponent("store"))
        try await guestCheck(SessionStore(root:scratch.appendingPathComponent("checks")))

        let ready=Screening(store:nil)
        ready.prepare(["app","--film",clip.path,"--diagnostic"])
        precondition(ready.source==clip && ready.filmName=="rehearsal.mp4" && !ready.consent && !ready.diagnosticTest && !ready.inputs.any,"a prepared film turns nothing on")
        ready.consent=true
        precondition(ready.diagnosticTest,"a prepared diagnostic test starts once the viewer agrees")
        ready.consent=false
        precondition(!ready.diagnosticTest,"declining turns it off")
        let named=Screening(store:nil)
        named.prepare(["app","--film",clip.lastPathComponent],documents:clip.deletingLastPathComponent())
        precondition(named.source?.path==clip.path,"a film copied into the app opens by its name")
        let plain=Screening(store:nil)
        plain.prepare(["app","--film","/no/such/film.mp4"])
        plain.consent=true
        precondition(plain.source==nil && plain.filmName=="24-second light test" && !plain.diagnosticTest,"a missing film keeps the light test")

        let live=try make(store)
        live.player.replaceCurrentItem(with:AVPlayerItem(url:clip))
        try live.record()
        live.play()
        let start=live.now
        while live.now-start<1.5 || (live.readings.count<=5 && live.now-start<15) {
            try await Task.sleep(for:.milliseconds(30))
            live.read(reading(at:live.now))
        }
        let count=live.readings.count
        precondition(count>5,"film samples collected before stop")
        live.stopCapture()
        precondition(!live.consent && !live.recordVideo && !live.recordAudio,"recording indicator clears immediately")
        precondition(live.captureStopped && live.readings.isEmpty && live.report.samples.count==count,"stop seals the collected samples")
        precondition(live.phase == .film && live.receipt=="Saving","film continues while the partial session seals")
        try await settle(live){live.receipt != "Saving"}
        precondition(live.receipt.hasPrefix("Saved and verified"),"partial session verified")
        let id=live.report.id
        let layout=store.layout(id)
        let sealedReceipt=try Data(contentsOf:layout.receipt)
        try await Task.sleep(for:.milliseconds(200))
        precondition(live.player.timeControlStatus == .playing,"movie keeps playing after capture stops")
        live.read(reading(at:live.now))
        live.stopCapture()
        precondition(live.readings.isEmpty,"no samples after stop")
        live.endMovie()
        precondition(live.phase == .done,"film end finishes without a closing check")
        try await Task.sleep(for:.milliseconds(300))
        let resealed=try Data(contentsOf:layout.receipt)
        let kept=try store.load(id)
        precondition(resealed==sealedReceipt,"film end does not reseal")
        precondition(kept.samples.count==count && live.report.samples.count==count,"film end keeps the partial report")
        let journaled=layout.read().entries.filter{if case .sample=$0 {return true};return false}.count
        precondition(journaled==count,"journal holds no samples after stop")
        precondition(kept.info.contains("Capture stopped"),"stop recorded in the saved report")
        live.home()

        let opening=try make(store)
        try opening.record()
        opening.phase = .opening
        opening.stopCapture()
        precondition(opening.phase == .film && opening.captureStopped,"stop during the opening plays the film without capture")
        try await settle(opening){opening.receipt.hasPrefix("Saved")}
        opening.home()

        let guest=try make(store)
        try guest.record()
        guest.phase = .opening;guest.started=0;guest.warmup=guest.now-7
        guest.update()
        precondition(guest.phase == .film && guest.issue == nil && guest.report.invalidated,"lost calibration plays on for a guest without a prompt")
        guest.finish()
        try await settle(guest){guest.receipt.hasPrefix("Saved")}

        guest.recordVideo=true;guest.recordAudio=true;guest.transferConsent=true;guest.analyzeVideo=true
        guest.participantCode="private-code"
        guest.home()
        precondition(guest.participantCode.isEmpty,"never assign the previous viewer to a new session")
        precondition(!guest.recordVideo && !guest.recordAudio && !guest.transferConsent && !guest.analyzeVideo && !guest.consent,"guest choices clear before the next screening")
        precondition(guest.receipt.isEmpty,"receipt clears before the next screening")

        let none=try make(store)
        none.consent=false
        precondition(none.inputs == CaptureInputs() && !none.inputs.any,"no choice means no camera, microphone or measurement")
        let voice=try make(store)
        voice.consent=false;voice.recordAudio=true
        precondition(!voice.inputs.camera && voice.inputs.audio && !voice.inputs.measure,"voice alone never needs the camera")
        voice.home()
        let filmed=try make(store)
        filmed.consent=false;filmed.recordVideo=true;filmed.transferConsent=true;filmed.analyzeVideo=true
        filmed.report.camera="Off"
        precondition(filmed.inputs.camera && !filmed.inputs.measure,"video alone runs the camera without measuring")
        try filmed.record()
        let filmedManifest=try store.layout(filmed.report.id).load()
        precondition(filmedManifest.video && !filmedManifest.camera && !filmedManifest.transfer && filmedManifest.analyzeVideo,"video alone saves video, no measurement and no transfer")
        filmed.phase = .film
        filmed.read(reading(at:filmed.now))
        precondition(filmed.readings.isEmpty,"no raw readings without eye tracking")
        filmed.stopCapture()
        precondition(!filmed.inputs.any && filmed.captureStopped,"stop clears every input")
        try await settle(filmed){filmed.receipt != "Saving"}
        precondition(!filmed.receipt.contains("Transfer"),"no transfer without eye tracking: \(filmed.receipt)")
        let filmedJournal=store.layout(filmed.report.id).read().entries.filter{if case .reading=$0 {return true};return false}.count
        precondition(filmedJournal==0,"journal holds no raw readings without eye tracking")
        filmed.home()

        let notes=try finished(store,diagnosticTest:true)
        precondition(notes.phase == .review && !notes.report.moments.isEmpty,"synthetic moment detected")
        precondition(notes.receipt=="Saving","notes edited while sealing")
        notes.report.moments[0].note="Laughed"
        notes.edited()
        notes.save()
        try await settle(notes){notes.receipt != "Saving"}
        precondition(notes.receipt.hasPrefix("Saved and verified"),"notes session verified")
        let first=try store.load(notes.report.id).moments[0].note
        precondition(first=="Laughed","note made during sealing saved after the seal")
        notes.report.moments[0].note="Laughed twice"
        notes.edited()
        notes.save()
        let second=try store.load(notes.report.id).moments[0].note
        precondition(second=="Laughed twice","note saved after review edit")
        notes.home()

        final class Tasks {var begun=0,ended=0,expire=[()->Void]()}
        let tasks=Tasks()
        let held={ (run:Screening) in
            run.keepAlive={ expired in
                tasks.begun+=1
                tasks.expire.append(expired)
                var open=true
                return {if open {open=false;tasks.ended+=1}}
            }
        }
        let played=try make(store)
        held(played)
        try played.record()
        played.phase = .film
        played.readings=samples(10);played.elapsed=10
        played.finish()
        precondition(tasks.begun==1 && tasks.ended==0,"a background task holds the playback seal")
        try await settle(played){played.receipt.hasPrefix("Saved")}
        precondition(tasks.ended==1,"the playback seal ends its background task")
        played.home()
        let stopped=try make(store)
        held(stopped)
        try stopped.record()
        stopped.phase = .film
        stopped.readings=samples(5);stopped.elapsed=5
        stopped.stopCapture()
        precondition(tasks.begun==2 && tasks.ended==1,"a background task holds the capture-stop seal")
        tasks.expire[1]()
        precondition(stopped.receipt.hasPrefix("Not verified") && !stopped.receipt.contains("Saved and verified"),"an expired seal is never shown as verified: \(stopped.receipt)")
        try await settle(stopped){tasks.ended==2}
        stopped.home()
        let newer=try make(store)
        held(newer)
        try newer.record()
        newer.phase = .film
        newer.readings=samples(5);newer.elapsed=5
        newer.finish()
        let earliest=newer.report.id
        newer.home()
        newer.consent=true
        newer.report=Report(id:UUID(),title:"Next",camera:"Synthetic")
        try newer.record()
        tasks.expire[2]()
        precondition(newer.receipt.isEmpty && newer.recorder != nil,"an old seal expiring leaves the newer session alone")
        try await settle(newer){tasks.ended==3}
        precondition(store.receipt(earliest) != nil,"the expired seal still finishes on disk")
        newer.home()

        let leak=try finished(store)
        let earlier=leak.report.id
        leak.home()
        precondition(leak.receipt.isEmpty,"no receipt after leaving")
        try await settle(leak){store.receipt(earlier) != nil}
        try await Task.sleep(for:.milliseconds(200))
        precondition(leak.receipt.isEmpty,"late seal does not leak into the next session")

        let damagedStore=SessionStore(root:scratch.appendingPathComponent("damaged"),limit:2)
        let damaged=try make(damagedStore)
        damaged.transferConsent=true
        damaged.studyCode="S1";damaged.cutCode="C1";damaged.siteCode="L1"
        try damaged.record()
        for n in 0..<5 {damaged.log("probe",Double(n))}
        damaged.flushWrites()
        try Data("broken".utf8).write(to:damagedStore.layout(damaged.report.id).chunk(1))
        damaged.readings=samples(10);damaged.elapsed=10
        damaged.finish()
        try await settle(damaged){damaged.receipt != "Saving"}
        precondition(!damaged.receipt.contains("verified ·") && damaged.receipt.localizedCaseInsensitiveContains("not verified") && damaged.receipt.contains("Transfer not queued"),"damaged journal is never verified: \(damaged.receipt)")
        let damagedFolder=damagedStore.layout(damaged.report.id).folder
        precondition(!FileManager.default.fileExists(atPath:damagedFolder.appendingPathComponent(DeliveryWriter.name).path),"damaged session not queued")
        await damaged.restore(damaged.report.id)
        try await settle(damaged){damaged.receipt.hasPrefix("Not verified")}
        precondition(damaged.receipt.contains("Chunk 1 damaged"),"reopened damaged session stays unverified")
        damaged.home()

        let sent=try finished(store,transfer:true)
        try await settle(sent){sent.receipt.contains("Transfer queued") || sent.receipt.contains("Transfer not queued")}
        precondition(sent.receipt.hasPrefix("Saved and verified") && sent.receipt.contains("Transfer queued") && !sent.receipt.contains("without"),"verified transfer queued with fingerprint: \(sent.receipt)")
        let package=try DeliveryWriter.read(store.layout(sent.report.id).folder.appendingPathComponent(DeliveryWriter.name))
        precondition((package.fingerprint?.frames ?? 0)>0,"queued package carries the film fingerprint")
        sent.home()

        let erased=try finished(store,transfer:true)
        let erasedID=erased.report.id
        try await settle(erased){erased.receipt.contains("Preparing transfer")}
        erased.erase(erasedID)
        try await Task.sleep(for:.seconds(3))
        precondition(!FileManager.default.fileExists(atPath:store.layout(erasedID).folder.path),"erased session folder does not reappear")

        print("PASS independent opt-ins, stop capture, opening stop, guest onboarding, guest reset, notes during seal, receipt isolation, damaged journal, fingerprinted transfer, erase during transfer",count,journaled)
    }
}
