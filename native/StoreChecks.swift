import Foundation
import AVFoundation

@main enum StoreChecks {
    @MainActor static func main() async throws {
        let fm=FileManager.default
        let scratch=CommandLine.arguments.count>1 ? URL(fileURLWithPath:CommandLine.arguments[1]) : fm.temporaryDirectory
        let root=scratch.appendingPathComponent("store-"+UUID().uuidString)
        defer {try? fm.removeItem(at:root)}
        func fails(_ what:String,_ body:() throws -> Void,_ match:(Error)->Bool) {
            do {try body();preconditionFailure(what+" was accepted")}
            catch {precondition(match(error),what+" failed with \(error)")}
        }
        func header(_ title:String)->Report {
            var r=Report(id:UUID(),title:title,camera:"Synthetic")
            r.duration=10
            return r
        }
        func manifest(_ r:Report,keep:Date?=nil)->Manifest {Manifest(id:r.id,keepUntil:keep,camera:true,header:r)}
        func samples(_ recorder:Recorder,_ n:Int,from start:Int=0) {
            for i in start..<start+n {
                let t=Double(i)/30
                recorder.append(.reading(Raw(Reading(features:[0.1,0.1,0,0,0,0],depth:0.6,closed:false,mouth:0.1,brow:0.1,clock:t))),at:t)
                recorder.append(.sample(Sample(t:t,point:Point(x:0.4,y:0.5),mouth:0.1,brow:0.1,yaw:0,pitch:0)),at:t)
                if i%30==0 {recorder.append(.anchor(Anchor(clock:t,media:t)),at:t)}
            }
        }
        let store=SessionStore(root:root,limit:16,span:0.5)

        var a=header("A")
        let ra=try store.open(manifest(a))
        samples(ra,90)
        a.samples=(0..<90).map{Sample(t:Double($0)/30,point:Point(x:0.4,y:0.5),mouth:0.1,brow:0.1,yaw:0,pitch:0)}
        let receiptA=try ra.sealNow(a)
        store.ended(a.id)
        precondition(receiptA.chunks>=10 && receiptA.damaged.isEmpty && receiptA.entries==183)
        let bytesA=try Data(contentsOf:store.layout(a.id).report)

        var b=header("B")
        let rb=try store.open(manifest(b))
        samples(rb,30)
        b.samples=[]
        _ = try rb.sealNow(b)
        store.ended(b.id)
        let reopenedA=try Data(contentsOf:store.layout(a.id).report)
        precondition(reopenedA==bytesA && store.layout(a.id).read().damaged.isEmpty)
        print("PASS second session leaves the first readable and verified",receiptA.chunks,"chunks")

        for after in ["nothing","offer","closing","offer.accepted","light","reading","sample","lost chunk"] {
            var old=header("Old run")
            old.duration=4;old.complete=true;old.startAcross=0.05
            let recorder=try store.open(manifest(old)),place=Calibration.path[9]
            samples(recorder,120)
            recorder.append(.event(Event(clock:4,name:"end")),at:4)
            switch after {
            case "light": recorder.append(.light(Light(clock:5,index:9,x:place.x,y:place.y)),at:5)
            case "reading": recorder.append(.reading(Raw(Reading(features:[0.1,0.1,0,0,0,0],depth:0.6,closed:false,mouth:0.1,brow:0.1,clock:5))),at:5)
            case "sample": recorder.append(.sample(Sample(t:2,point:Point(x:0.9,y:0.5),mouth:0.1,brow:0.1,yaw:0,pitch:0)),at:5)
            case "nothing": break
            default: recorder.append(.event(Event(clock:5,name:after=="lost chunk" ? "closing":after)),at:5)
            }
            old.samples=(0..<120).map{Sample(t:Double($0)/30,point:nil,mouth:0.1,brow:0.1,yaw:0,pitch:0)}
            _=try recorder.sealNow(old)
            store.ended(old.id)
            let l=store.layout(old.id)
            if after=="lost chunk" {
                let last=try fm.contentsOfDirectory(atPath:l.chunks.path).compactMap{Int($0.split(separator:".")[0])}.max()!
                try fm.removeItem(at:l.chunk(last))
            }
            let sealed=try Data(contentsOf:l.report),again=try store.load(old.id),back=["nothing","offer"].contains(after)
            precondition(again.unchecked==back && (again.at(2)?.across==0.4)==back && again.at(2)?.point==nil,"an old run gets its measured positions back only when nothing was measured after the film: \(after)")
            let kept=try Data(contentsOf:l.report)
            precondition(kept==sealed,"the sealed report is not rewritten")
            try store.erase(old.id)
        }
        print("PASS positions an older version left in the journal come back, and never after a closing check")

        let c=header("C")
        let rc=try store.open(manifest(c))
        samples(rc,40)
        rc.append(.event(Event(clock:1,name:"opening",value:0.04)),at:1.34)
        rc.flush()
        let open=try fm.contentsOfDirectory(atPath:store.layout(c.id).chunks.path).filter{$0.hasSuffix(".open")}
        precondition(open.count==1)
        let h=try FileHandle(forWritingTo:store.layout(c.id).chunks.appendingPathComponent(open[0]))
        try h.seekToEnd();try h.write(contentsOf:Data("{\"sample\":{\"_0\":{\"t\":9".utf8));try h.close()
        let relaunch=SessionStore(root:root)
        relaunch.prepare()
        let recovered=try relaunch.load(c.id)
        let stageC=try relaunch.layout(c.id).load().stage
        precondition(stageC == .interrupted)
        precondition(recovered.samples.count==40 && recovered.invalidated && !recovered.gaze && recovered.startError==0.04)
        precondition(recovered.info.contains("Interrupted") && relaunch.receipt(c.id) != nil)
        print("PASS forced termination recovers committed and partial chunks, drops the torn entry",recovered.samples.count)

        precondition(relaunch.receipt(c.id)?.damaged.contains{$0.contains("torn entry")}==true,"recovery names the torn entry")
        fails("Recovering a finished run",{_ = try relaunch.recover(c.id)}){if case StoreError.exists=$0 {return true};return false}
        fails("Reopening an existing session",{_ = try store.open(manifest(a))}){if case StoreError.exists=$0 {return true};return false}
        let afterCollision=try Data(contentsOf:store.layout(a.id).report)
        let loadedA=try store.load(a.id)
        precondition(afterCollision==bytesA,"collision leaves the first run untouched")
        precondition(store.reports().first{$0.id==a.id}?.samples.isEmpty==true && loadedA.samples.count==90,"library reads headers only")
        var backup=try root.resourceValues(forKeys:[.isExcludedFromBackupKey])
        precondition(backup.isExcludedFromBackup==true,"research folder excluded from backup")
        print("PASS recovery is explicit, repeated open and re-recovery are refused, library lists headers, research folder skips backup")

        func sealed(_ title:String,in s:SessionStore=store)throws->Report {
            var r=header(title)
            let rec=try s.open(manifest(r))
            samples(rec,40)
            r.samples=(0..<40).map{Sample(t:Double($0)/30,point:Point(x:0.4,y:0.5),mouth:0.1,brow:0.1,yaw:0,pitch:0)}
            r.analyze()
            _ = try rec.sealNow(r)
            fails("Sealing twice",{_ = try rec.sealNow(r)}){if case StoreError.exists=$0 {return true};return false}
            s.ended(r.id)
            precondition(s.receipt(r.id)?.damaged.isEmpty==true,"\(title) verifies")
            return r
        }
        func damaged(_ id:UUID,_ text:String)->Bool {store.receipt(id)?.damaged.contains{$0.contains(text)}==true}

        let tampered=try sealed("Tampered")
        var bytes=try Data(contentsOf:store.layout(tampered.id).report)
        bytes[bytes.count/2] ^= 0x01
        try bytes.write(to:store.layout(tampered.id).report)
        fails("Loading a tampered report",{_ = try store.load(tampered.id)}){if case StoreError.mismatch=$0 {return true};return false}
        precondition(damaged(tampered.id,"Report changed after sealing"),"tampered report flagged")

        let badSeal=try sealed("Bad seal")
        let ledger=store.layout(badSeal.id).seals
        let h2=try FileHandle(forWritingTo:ledger);try h2.seekToEnd();try h2.write(contentsOf:Data("{\"index\":2,\"sha".utf8));try h2.close()
        precondition(damaged(badSeal.id,"Seal line"),"malformed seal flagged")

        let noSeal=try sealed("No seal")
        try fm.removeItem(at:store.layout(noSeal.id).seals)
        precondition(damaged(noSeal.id,"has no seal") && damaged(noSeal.id,"Journal holds 0 of"),"missing seals flagged")

        let lost=try sealed("Lost chunk")
        let lostLayout=store.layout(lost.id)
        let last=lostLayout.sealed().map(\.index).max()!
        try fm.removeItem(at:lostLayout.chunk(last))
        let kept=try Data(contentsOf:lostLayout.seals).split(separator:UInt8(ascii:"\n")).dropLast().map{Data($0)+Data("\n".utf8)}.reduce(Data(),+)
        try kept.write(to:lostLayout.seals)
        precondition(lostLayout.read().damaged.isEmpty && damaged(lost.id,"Journal holds"),"tail chunk loss flagged by receipt counts")

        let noManifest=try sealed("No manifest")
        try fm.removeItem(at:store.layout(noManifest.id).manifest)
        precondition(damaged(noManifest.id,"manifest is missing"),"missing manifest flagged")
        precondition(store.reports().first{$0.id==noManifest.id}?.info.contains("Damaged session")==true,"library shows missing manifest as damaged")
        print("PASS tampered report, malformed and missing seals, tail chunk loss and a missing manifest are never verified")

        var withVideo=header("Video")
        let videoRec=try store.open(Manifest(id:withVideo.id,video:true,camera:true,header:withVideo))
        fails("Sealing with no media manifest",{_ = try videoRec.sealNow(withVideo)}){if case StoreError.damaged(let d)=$0 {return d.contains{$0.contains("Research media manifest")}};return false}
        store.ended(withVideo.id)
        withVideo=header("Video 2")
        let video2=try store.open(Manifest(id:withVideo.id,video:true,camera:true,header:withVideo))
        let segment=Data(repeating:7,count:4096)
        try segment.write(to:video2.folder.appendingPathComponent("video-000.mov"))
        var mm=MediaManifest(streams:[.video],clock:.now())
        mm.state = .sealed
        mm.segments=[.init(stream:.video,index:0,file:"video-000.mov",first:0,last:1,samples:30,status:.sealed,bytes:4096,sha256:digest(segment))]
        try mm.write(video2.folder)
        _ = try video2.sealNow(withVideo)
        store.ended(withVideo.id)
        precondition(store.receipt(withVideo.id)?.damaged.isEmpty==true,"sealed media verifies")
        try Data(repeating:8,count:4096).write(to:video2.folder.appendingPathComponent("video-000.mov"))
        precondition(damaged(withVideo.id,"does not match the research media manifest"),"same-size corruption flagged")
        try segment.prefix(1000).write(to:video2.folder.appendingPathComponent("video-000.mov"))
        precondition(damaged(withVideo.id,"does not match the research media manifest"),"partial media flagged")
        try Data("{".utf8).write(to:video2.folder.appendingPathComponent(MediaManifest.file))
        precondition(damaged(withVideo.id,"Research media manifest"),"damaged media manifest flagged")
        print("PASS research media must have a sealed manifest whose segments match on disk")

        var noted=try sealed("Notes")
        let originalBytes=try Data(contentsOf:store.layout(noted.id).report)
        let chunkBytes=try Data(contentsOf:store.layout(noted.id).chunk(1))
        noted=try store.load(noted.id)
        noted.title="Notes · operator";noted.moments=[]
        noted.info="Operator: projector flicker at 0:05."
        try store.saveNotes(noted)
        let reloaded=try store.load(noted.id)
        let reportAfter=try Data(contentsOf:store.layout(noted.id).report)
        let chunkAfter=try Data(contentsOf:store.layout(noted.id).chunk(1))
        precondition(reloaded.title=="Notes · operator","notes load back")
        precondition(reportAfter==originalBytes && chunkAfter==chunkBytes,"original report and raw inputs preserved")
        var forged=noted
        forged.samples.removeLast()
        try store.saveNotes(forged)
        let unforged=try store.load(noted.id)
        precondition(unforged.samples.count==40 && unforged.title=="Notes · operator","notes cannot carry measurements")
        let sealedDigest=store.layout(noted.id).stored()!.report,full=try JSONEncoder().encode(forged)
        let earlier=try JSONSerialization.data(withJSONObject:["base":sealedDigest,"sha256":digest(full),"saved":0,"report":full.base64EncodedString()])
        try earlier.write(to:store.layout(noted.id).notes)
        let upgraded=try store.load(noted.id)
        precondition(upgraded.title=="Notes · operator" && upgraded.info==noted.info && upgraded.samples.count==40,"notes from an earlier build still open")
        try Data("{}".utf8).write(to:store.layout(noted.id).notes)
        let fallback=try store.load(noted.id)
        precondition(fallback.title=="Notes" && fallback.info.contains("Operator notes unreadable") && damaged(noted.id,"Operator notes"),"damaged notes fall back to the original")
        print("PASS operator notes are saved beside the sealed report and never alter measurements")

        let slow=SessionStore(root:root.appendingPathComponent("slow"),limit:16,span:100,backlog:4,reserve:0,space:{Thread.sleep(forTimeInterval:0.3);return .max})
        let flood=header("Flood")
        let fr=try slow.open(manifest(flood))
        samples(fr,50)
        fr.flush()
        precondition(fr.problem?.contains("journal entries were not written")==true,"backlog overflow is reported")
        fails("Sealing after dropped entries",{_ = try fr.sealNow(flood)}){if case StoreError.damaged=$0 {return true};return false}
        print("PASS journal backlog is bounded and overflow is never verified")

        var free:Int64=1<<30
        let tight=SessionStore(root:root.appendingPathComponent("tight"),limit:16,span:100,reserve:100<<20,space:{free})
        let kept1=try sealed("Before low storage",in:tight)
        let low=header("Low")
        let lr=try tight.open(manifest(low))
        samples(lr,10)
        lr.flush()
        free=10<<20
        samples(lr,30,from:10)
        lr.flush()
        precondition(lr.problem?.contains("Not enough storage")==true,"low storage is reported")
        fails("Sealing after low storage",{_ = try lr.sealNow(low)}){if case StoreError.damaged=$0 {return true};return false}
        tight.ended(low.id)
        precondition(tight.layout(low.id).read().chunks>=1 && tight.layout(low.id).read().damaged.isEmpty,"chunks written before low storage stay readable")
        precondition(tight.receipt(kept1.id)?.damaged.isEmpty==true,"earlier run untouched by low storage")
        let refused=header("Refused")
        fails("Opening below the storage reserve",{_ = try tight.open(manifest(refused))}){if case StoreError.storage=$0 {return true};return false}
        precondition(!fm.fileExists(atPath:tight.layout(refused.id).folder.path),"refused open leaves no folder")
        print("PASS low storage stops journaling, is never verified, keeps earlier data and refuses new runs")

        var old=try JSONSerialization.jsonObject(with:Data(contentsOf:tight.layout(kept1.id).manifest)) as! [String:Any]
        old.removeValue(forKey:"analyzeVideo")
        try JSONSerialization.data(withJSONObject:old).write(to:tight.layout(kept1.id).manifest)
        let older=try tight.layout(kept1.id).load()
        precondition(older.analyzeVideo==false,"older manifest without analyzeVideo decodes")
        precondition(Manifest(id:UUID(),header:header("x")).analyzeVideo==false,"analyzeVideo defaults off")
        backup=try tight.root.resourceValues(forKeys:[.isExcludedFromBackupKey])
        precondition(backup.isExcludedFromBackup==true)
        print("PASS manifest analyzeVideo defaults off and older manifests still decode")

        let first=store.layout(a.id).chunk(1)
        var torn=try Data(contentsOf:first)
        torn[torn.count/2] ^= 0x20
        try torn.write(to:first)
        let damaged=store.layout(a.id).read()
        precondition(damaged.damaged==["Chunk 1 damaged."] && damaged.chunks==receiptA.chunks-1)
        try fm.removeItem(at:store.layout(a.id).report)
        let shown=relaunch.reports().first{$0.id==a.id}
        precondition(shown?.info.contains("Damaged session")==true)
        print("PASS damaged chunk and unreadable report stay visible as damaged")

        let guest=header("Guest")
        _ = try store.open(manifest(guest,keep:Date().addingTimeInterval(7*86400))).sealNow(guest)
        store.ended(guest.id)
        store.purge(now:Date().addingTimeInterval(8*86400))
        precondition(!fm.fileExists(atPath:store.layout(guest.id).folder.path) && fm.fileExists(atPath:store.layout(b.id).folder.path))
        try store.erase(b.id)
        precondition(fm.fileExists(atPath:store.layout(c.id).folder.path) && !store.ids().contains(b.id))
        var future=try store.layout(c.id).load()
        future.version=99
        try store.layout(c.id).write(future)
        do {_ = try store.layout(c.id).load();preconditionFailure("unsupported version accepted")}
        catch StoreError.unsupported(99) {}
        print("PASS guest retention purges only expired guests, erase removes only the selected session, unsupported version rejected")

        let screenRoot=root.appendingPathComponent("screening")
        let screenStore=SessionStore(root:screenRoot)
        let run=Screening(store:screenStore)
        run.consent=true
        run.recordVideo=false
        run.transferConsent=true
        run.studyCode="Study A";run.cutCode="Cut 3";run.siteCode="Site 1";run.participantCode="P-001"
        run.report=Report(id:UUID(),title:"Guest run",camera:"Synthetic")
        run.report.startError=0.03
        run.duration=10
        try run.record()
        precondition(run.recorder?.manifest.keepUntil != nil && run.recorder?.manifest.transfer==true)
        run.phase = .film
        run.read(Reading(features:[0.1,0.1,0,0,0,0],depth:0.6,closed:false,mouth:0.1,brow:0.1))
        run.endMovie()
        precondition(run.phase == .done && run.issue==nil && run.receipt=="Saving")
        precondition(!run.report.gaze && run.report.info.contains(Screening.sparse))
        let deadline=Date().addingTimeInterval(5)
        while run.receipt=="Saving" && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
        precondition(run.receipt.hasPrefix("Saved and verified") && !run.receipt.contains("Transfer not queued"),run.receipt)
        precondition(run.history.map(\.id)==[run.report.id])
        precondition(fm.fileExists(atPath:screenStore.layout(run.report.id).folder.appendingPathComponent(DeliveryWriter.name).path))
        let guestBack=screenStore.layout(run.report.id).read()
        precondition(guestBack.entries.contains{if case .reading=$0 {return true};return false})
        print("PASS guest finish skips closing and recall, leaves eye tracking unknown, ends done and verifies after readback")

        let declined=Screening(store:screenStore)
        declined.report=Report(id:UUID(),title:"Declined",camera:"Off")
        declined.duration=10
        let declinedID=declined.report.id
        let before=Set(screenStore.ids())
        try declined.record()
        precondition(declined.recorder==nil,"all-off guest opens no recorder")
        declined.phase = .film
        declined.read(Reading(features:[0.1,0.1,0,0,0,0],depth:0.6,closed:false,mouth:0.1,brow:0.1))
        declined.elapsed=10
        declined.endMovie()
        precondition(declined.phase == .done && declined.receipt.isEmpty && !declined.saving,"all-off guest claims no save: \(declined.receipt)")
        precondition(Set(screenStore.ids())==before && !fm.fileExists(atPath:screenStore.layout(declinedID).folder.path),"all-off guest writes no session folder or journal")
        precondition(!declined.history.contains{$0.id==declinedID})
        declined.home()
        print("PASS all-off guest writes no folder or journal and claims no save")

        let left=Screening(store:screenStore)
        left.consent=true
        left.report=Report(id:UUID(),title:"Walked away",camera:"Synthetic")
        let leftID=left.report.id
        try left.record()
        left.phase = .film
        left.home()
        await left.recovery?.value
        let leftStage=try screenStore.layout(leftID).load().stage
        precondition(leftStage == .interrupted && screenStore.receipt(leftID) != nil)
        await left.restore(leftID)
        precondition(left.phase == .review && left.report.id==leftID && left.receipt=="Not verified. The recording was interrupted.","an interrupted run is never shown as verified")
        left.erase(leftID)
        precondition(left.phase == .home && !screenStore.ids().contains(leftID) && screenStore.ids().contains(run.report.id))
        print("PASS operator stop recovers the run, restore opens it for review, erase deletes only it")

        let keeper=Screening(store:screenStore)
        keeper.consent=true;keeper.diagnosticTest=true
        keeper.report=Report(id:UUID(),title:"Kept test",camera:"Synthetic")
        try keeper.record()
        precondition(keeper.recorder?.manifest.keepUntil==nil)
        keeper.phase = .film
        keeper.endMovie()
        precondition(keeper.phase == .closing)
        keeper.stop()
        print("PASS diagnostic test keeps its closing check and has no retention limit")
    }
}
