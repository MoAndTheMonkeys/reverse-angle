import SwiftUI
import AVFoundation
import CoreVideo

@main enum SafetyChecks {
    static var failures=0
    static func check(_ ok:Bool,_ label:String) {
        print(ok ? "PASS":"FAIL",label)
        if !ok {failures+=1}
    }
    static let clip=URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("rehearsal.mp4")

    final class Watch:@unchecked Sendable {
        private let lock=NSLock()
        private var longest=0.0,on=true
        init() {
            Thread.detachNewThread { [self] in
                while running {
                    let sent=ProcessInfo.processInfo.systemUptime,answered=DispatchSemaphore(value:0)
                    DispatchQueue.main.async{answered.signal()}
                    answered.wait()
                    note(ProcessInfo.processInfo.systemUptime-sent)
                    usleep(2000)
                }
            }
        }
        private var running:Bool {lock.withLock{on}}
        private func note(_ wait:Double) {lock.withLock{longest=max(longest,wait)}}
        func stop()->Double {lock.withLock{on=false;return longest}}
    }
    struct Hold {
        let busy,longest:Double
        var ms:Int {Int(busy*1000)}
        func under(_ limit:Double)->Bool {busy<limit && longest<3}
    }
    @MainActor static func spent()->Double {Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID))/1e9}
    @MainActor static func frozen(_ body:() async throws->Void) async rethrows->Hold {
        let watch=Watch()
        try? await Task.sleep(for:.milliseconds(20))
        let start=spent()
        try await body()
        let busy=spent()-start
        try? await Task.sleep(for:.milliseconds(20))
        return Hold(busy:busy,longest:watch.stop())
    }
    @MainActor static func settle(_ seconds:Double=60,_ done:()->Bool) async {
        let deadline=Date().addingTimeInterval(seconds)
        while !done() && Date()<deadline {try? await Task.sleep(for:.milliseconds(20))}
    }
    @MainActor static func make(_ store:SessionStore) throws -> Screening {
        let run=Screening(store:store)
        run.consent=true
        run.source=clip
        run.report=Report(id:UUID(),title:clip.lastPathComponent,camera:"Synthetic")
        run.report.signature=try identity(clip)
        run.duration=24
        run.player.isMuted=true
        return run
    }
    static func samples(_ seconds:Double,hz:Double=30)->[Sample] {
        (0..<Int(seconds*hz)).map{i in
            let t=Double(i)/hz
            return Sample(t:t,point:nil,mouth:Int(t)%50==20 ? 0.7:0.1,brow:0.1,yaw:0,pitch:0)
        }
    }
    static func long(_ store:SessionStore,minutes:Int) throws -> UUID {
        try store.secure()
        let id=UUID(),layout=store.layout(id),encoder=JSONEncoder()
        try FileManager.default.createDirectory(at:layout.chunks,withIntermediateDirectories:true)
        try layout.write(Manifest(id:id,transfer:true,camera:true,study:"S",cut:"C",site:"L",header:Report(id:id,title:"Long",camera:"Synthetic")))
        var seals=Data()
        for second in 0..<minutes*60 {
            var chunk=Data(),count=0
            func add(_ entry:Entry) throws {chunk.append(try encoder.encode(entry));chunk.append(10);count+=1}
            try add(.anchor(Anchor(clock:Double(second),media:Double(second))))
            for i in 0..<30 {
                let t=Double(second)+Double(i)/30
                try add(.reading(Raw(Reading(features:[0.0123,0.0234,0.0345,0.0456,0.0567,0.0678],depth:0.5,closed:false,mouth:0.1,brow:0.1,clock:t,head:HeadFrame(packed:Data(count:HeadFrame.count*4))))))
                try add(.sample(Sample(t:t,point:nil,mouth:0.1,brow:0.1,yaw:0,pitch:0)))
            }
            try chunk.write(to:layout.chunk(second+1))
            seals.append(try encoder.encode(Seal(index:second+1,sha256:digest(chunk),count:count)));seals.append(10)
        }
        try seals.write(to:layout.seals)
        return id
    }

    @MainActor static func main() async throws {
        setvbuf(stdout,nil,_IONBF,0)
        let scratch=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        func store(_ name:String)->SessionStore {SessionStore(root:scratch.appendingPathComponent(name),reserve:0)}
        let groups:[[@MainActor () async throws->Void]]=[
            [{try await quitWhileSaving(store("quit"),frozenAt:scratch.appendingPathComponent("frozen"))}],
            [{try await launchAfterInterruption(store("launch"))}],
            [{try await openAndSave(store("open"))}],
            [{try await realQuit(scratch,store("app"))},{try await killedWithOpenVoice(store("voice"))},{try await eraseLong(store("erase"))},{try await quitWithNotes(store("notes"))},{try await noteDuringDamagedSave(store("damaged-notes"))},{try await brokenFilm(store("broken"))},{try await cancelledCheck(store("cancel"))},
             {try await storageRunsOut(scratch.appendingPathComponent("storage"))},{try await neverSent(store("unsent"))},
             {try await sessionCode(store("code"))},{try await rememberedCodes(store("codes"))},
             {try await lateFrame(scratch.appendingPathComponent("late"))},{try await audioBurst(scratch.appendingPathComponent("burst"))}]
        ]
        if CommandLine.arguments.count>2,CommandLine.arguments[2]=="quit" {try quitApp(store("app"));while true {try await Task.sleep(for:.seconds(1))}}
        guard CommandLine.arguments.count>2 else {
            let children=try groups.indices.map { i in
                let child=Process()
                child.executableURL=Bundle.main.executableURL
                child.arguments=[scratch.path,String(i)]
                try child.run()
                return child
            }
            for child in children {child.waitUntilExit()}
            let passed=children.allSatisfy{$0.terminationStatus==0}
            print(passed ? "SAFETY_OK":"SAFETY_FAILED")
            exit(passed ? 0:1)
        }
        for group in groups[Int(CommandLine.arguments[2])!] {try await group()}
        exit(failures==0 ? 0:1)
    }
    @MainActor static func quitWhileSaving(_ store:SessionStore,frozenAt copy:URL) async throws {
        let run=try make(store)
        run.duration=300
        try run.record()
        let id=run.report.id
        run.phase = .film
        for sample in samples(300) {
            run.readings.append(sample);run.recorder?.append(.sample(sample))
            if run.readings.count%2000==0 {run.flushWrites()}
        }
        run.elapsed=300
        run.endMovie()
        check(run.phase == .done && run.saving && run.farewell.note.contains("Keep the app open"),"the done screen asks to keep the app open while the session is sealed: \(run.farewell.note)")
        var replied=false
        let answer=Screening.depart([run]){replied=true}
        check(answer == .wait && !replied,"quitting during the save waits")
        run.leave()
        // A kill leaves one moment on disk. A copy file by file mixes moments, and fails when the save replaces a file under it.
        check(clonefile(store.root.path,copy.path,0)==0,"the disk is caught at one moment of the save")
        let killed=SessionStore(root:copy,reserve:0)
        killed.prepare()
        let kept=killed.reports().first{$0.id==id}
        check(kept?.complete==true && kept?.invalidated==false,"a finished session killed during the save is still finished: \(kept?.info ?? "missing")")
        check(try killed.layout(id).load().stage == .complete && killed.receipt(id)?.damaged.isEmpty==true && killed.load(id).samples.count==9_000,"the next launch finishes the save and verifies it")
        await settle{!run.saving}
        await settle(2){replied}
        check(replied && run.receipt.hasPrefix("Saved and verified"),"the quit goes ahead once the session is sealed: \(run.receipt)")
        check(!run.farewell.note.contains("Keep the app open"),"the done screen changes after the seal")
        check(Screening.depart([run]){} == .now,"with nothing left to save, quitting is immediate")
        run.home()

        let filming=try make(store)
        try filming.record()
        let partial=filming.report.id
        filming.phase = .film;filming.readings=samples(10);filming.elapsed=10
        check(Screening.depart([filming]){} == .wait && filming.phase == .done,"quitting during a film seals the partial session first")
        await settle{!filming.saving}
        let saved=try? store.load(partial)
        check(saved?.complete==false && saved?.samples.count==300 && saved?.info.contains("quit")==true,"the partial session names the quit: \(saved?.info ?? "missing")")
    }

    @MainActor static func quitApp(_ store:SessionStore) throws {
        let guardian=QuitGuard()
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.delegate=guardian
        let run=try make(store)
        run.duration=300
        try run.record()
        run.phase = .film
        for sample in samples(300) {
            run.readings.append(sample);run.recorder?.append(.sample(sample))
            if run.readings.count%2000==0 {run.flushWrites()}
        }
        run.elapsed=300
        CFRunLoopPerformBlock(CFRunLoopGetMain(),CFRunLoopMode.defaultMode.rawValue) {
            MainActor.assumeIsolated {
                CFRunLoopPerformBlock(CFRunLoopGetMain(),CFRunLoopMode.defaultMode.rawValue) {MainActor.assumeIsolated {run.endMovie();NSApp.terminate(nil)}}
                NSApp.run()
            }
            withExtendedLifetime((guardian,run)){}
        }
    }
    @MainActor static func realQuit(_ scratch:URL,_ store:SessionStore) async throws {
        let child=Process()
        child.executableURL=Bundle.main.executableURL
        child.arguments=[scratch.path,"quit"]
        try child.run()
        await settle(40){!child.isRunning}
        if child.isRunning {child.terminate();check(false,"a real quit ends the app");return}
        let id=store.ids().first
        let stage=try id.map{try store.layout($0).load().stage}
        check(child.terminationStatus==0 && stage == .complete && id.flatMap{store.layout($0).stored()}?.damaged.isEmpty==true,"a real quit during the save leaves a sealed session: \(stage.map{$0.rawValue} ?? "missing")")
    }
    @MainActor static func killedWithOpenVoice(_ store:SessionStore) async throws {
        var report=Report(id:UUID(),title:"Voice",camera:"Synthetic")
        let recorder=try store.open(Manifest(id:report.id,audio:true,camera:true,header:report))
        report.duration=10;report.complete=true;report.samples=samples(10);report.analyze()
        for sample in report.samples {recorder.append(.sample(sample))}
        let media=try MediaRecorder(directory:recorder.folder,video:false,audio:true,space:{1<<40})
        let zero=CMClockGetTime(CMClockGetHostTimeClock())
        for n in 0..<200 {media.append(sound(n,zero),.audio)}
        recorder.keep(report);recorder.waitUntilKept()
        let run=Screening(store:SessionStore(root:store.root,reserve:0))
        await run.recovery?.value
        let layout=store.layout(report.id),saved=try? run.store?.load(report.id)
        check(try layout.load().stage == .complete && saved?.complete==true && saved?.samples.count==300,"a finished session killed while its voice file is open stays finished")
        check(layout.stored()?.damaged.isEmpty==false && saved?.info.contains("partial media")==true && run.unrecovered.isEmpty,"its unfinished voice file is named, never verified: \(saved?.info ?? "missing")")
        withExtendedLifetime(media){}
    }
    @MainActor static func eraseLong(_ store:SessionStore) async throws {
        let id=try long(store,minutes:10)
        try store.recover(id)
        let run=Screening(store:store)
        await run.recovery?.value
        let wait=await frozen{run.erase(id)}
        check(!store.ids().contains(id) && run.history.isEmpty && wait.under(0.05),"deleting a long session holds the main thread \(wait.ms) ms")
        store.finishErasing()
        check((try? FileManager.default.contentsOfDirectory(atPath:store.erased.path))?.isEmpty==true,"the deleted files are gone from the disk")
        let left=store.erased.appendingPathComponent("left");try FileManager.default.createDirectory(at:left,withIntermediateDirectories:true)
        store.purge();store.finishErasing()
        check(!FileManager.default.fileExists(atPath:left.path),"a delete cut short is finished later")
    }

    @MainActor static func launchAfterInterruption(_ store:SessionStore) async throws {
        let id=try long(store,minutes:10)
        var run:Screening!
        let wait=await frozen{run=Screening(store:store)}
        check(wait.under(0.1),"launch after an interruption holds the main thread \(wait.ms) ms")
        check(run.recovering.contains(id) && run.history.contains{$0.id==id && !$0.info.contains("Damaged")},"the interrupted session is listed as recovering")
        let rest=await frozen{await run.recovery?.value}
        check(rest.under(0.1),"recovery holds the main thread \(rest.ms) ms")
        let row=run.history.first{$0.id==id}
        check(run.recovering.isEmpty && row?.info.contains("Interrupted. Recovered 600 chunks.")==true && row.map{abs($0.duration-600)<0.1}==true,"the recovered session replaces its placeholder: \(row?.info ?? "missing")")
        check(try store.load(id).samples.count==18_000,"every reading is recovered")
    }

    @MainActor static func quitWithNotes(_ store:SessionStore) async throws {
        let run=try make(store)
        try run.record()
        let id=run.report.id
        run.phase = .film;run.readings=samples(24);run.elapsed=24
        run.endMovie()
        await settle{!run.saving}
        await run.restore(id)
        run.elapsed=4
        guard let time=run.markHere(),let i=run.report.moments.firstIndex(where:{$0.time==time}) else {check(false,"a marker can be placed");return}
        run.report.moments[i].note="Trim this pause"
        run.edited()
        run.leave()
        check(try store.load(id).moments.contains{$0.note=="Trim this pause"},"notes typed before a quit are saved")
        await run.restore(id)
        run.report.moments[0].note="Second thought";run.edited()
        let notes=store.layout(id).notes
        try? FileManager.default.removeItem(at:notes)
        try FileManager.default.createDirectory(at:notes.appendingPathComponent("blocked"),withIntermediateDirectories:true)
        check(Screening.depart([run]){} == .stay && run.message.contains("Notes not saved"),"a quit stops once when notes cannot be saved: \(run.message)")
        check(Screening.depart([run]){} == .now,"a second quit leaves without them")
    }

    @MainActor static func noteDuringDamagedSave(_ store:SessionStore) async throws {
        let run=try make(store)
        run.diagnosticTest=true
        try run.record()
        let id=run.report.id
        run.phase = .film;run.readings=samples(24);run.elapsed=24
        for sample in run.readings {run.recorder?.append(.sample(sample))}
        run.recorder?.flush()
        let chunk=store.layout(id).chunk(1)
        var bytes=try Data(contentsOf:chunk)
        bytes[20]^=1
        try bytes.write(to:chunk)
        run.report.invalidated=true
        run.endMovie()
        run.elapsed=5
        guard let time=run.markHere(),let i=run.report.moments.firstIndex(where:{$0.time==time}) else {check(false,"a marker can be placed during a save");return}
        run.report.moments[i].note="Look here"
        run.edited()
        run.leave()
        await settle{!run.saving}
        check(run.receipt.hasPrefix("Not verified") || run.receipt.contains("not verified"),"the damaged save is not called verified: \(run.receipt)")
        check(try store.load(id).moments.contains{$0.note=="Look here"},"a note typed during a save that finds damage is kept")
    }

    @MainActor static func brokenFilm(_ store:SessionStore) async throws {
        let run=try make(store)
        try run.record()
        let id=run.report.id
        run.phase = .film;run.readings=samples(10);run.elapsed=10
        run.failure("Movie decoding failed.")
        check(run.phase == .done && run.farewell.detail=="The film stopped early. Please tell the operator.","the guest hears that the film stopped early: \(run.farewell.detail)")
        await settle{!run.saving}
        let row=store.reports().first{$0.id==id}
        check(row?.trouble.contains("Movie decoding failed.")==true,"the operator row names the reason: \(row?.trouble ?? "missing")")
        check(run.farewell.note=="What was recorded is saved.","the goodbye does not also say that nothing is needed: \(run.farewell.note)")
        run.home()
        let calm=try make(store)
        try calm.record()
        calm.phase = .film;calm.readings=samples(24);calm.elapsed=24
        calm.endMovie()
        check(calm.farewell.detail=="You’re free to go.","a film that ends normally keeps its goodbye")
        await settle{!calm.saving}
        let blind=Screening(store:store)
        blind.report=Report(id:UUID(),title:"No capture",camera:"Off")
        try blind.record();blind.phase = .film
        blind.failure("Playback interrupted.")
        check(blind.farewell.detail.contains("stopped early") && blind.stopped=="Playback interrupted.","a guest without capture hears it too, and the operator can read why")
    }

    @MainActor static func openAndSave(_ store:SessionStore) async throws {
        let id=try long(store,minutes:10)
        var manifest=try store.layout(id).load()
        var report=manifest.header
        report.duration=600;report.complete=true;report.samples=samples(600);report.analyze()
        report.moments=[Moment(time:20,signal:"Mouth movement")]
        manifest.stage = .complete
        _=try store.layout(id).finalize(report,manifest)
        let run=Screening(store:store)
        let opening=await frozen{await run.restore(id)}
        check(run.phase == .review && opening.under(0.1),"opening holds the main thread \(opening.ms) ms")
        check(!run.receipt.localizedCaseInsensitiveContains("verified ·"),"an open session is not called verified before the check ends: \(run.receipt)")
        run.report.moments[0].note="Keep this";run.edited()
        let saving=await frozen{run.save()}
        check(!run.notesDirty && saving.under(0.02),"saving notes holds the main thread \(saving.ms) ms: \(run.notesStatus)")
        let rest=await frozen{await settle{run.receipt.hasPrefix("Verified")}}
        check(run.receipt.hasPrefix("Verified · 600 chunks") && rest.under(0.1),"the check ends as verified without holding the main thread (\(rest.ms) ms): \(run.receipt)")
        let bytes=(try? Data(contentsOf:store.layout(id).notes).count) ?? 0
        check(bytes>0 && bytes<10_000,"notes hold the edits, not the measurements (\(bytes) bytes)")
        let reopened=try store.load(id)
        check(reopened.moments[0].note=="Keep this" && reopened.samples.count==18_000,"notes reopen over the sealed report")
        run.home()
        try Data("broken".utf8).write(to:store.layout(id).chunk(7))
        await run.restore(id)
        check(!run.receipt.hasPrefix("Verified"),"a damaged session opens without a verified claim: \(run.receipt)")
        await settle{run.receipt.hasPrefix("Not verified")}
        check(run.receipt.hasPrefix("Not verified") && run.receipt.contains("Chunk 7 damaged"),"the check names the damage: \(run.receipt)")
    }

    @MainActor static func cancelledCheck(_ store:SessionStore) async throws {
        let guest=try make(store)
        try guest.record()
        guest.phase = .opening
        guest.read(Reading(features:[0.1,0.1,0,0,0,0],depth:0.6,closed:false,mouth:0.1,brow:0.1,clock:guest.now))
        guest.home()
        await settle(2){store.ids().isEmpty}
        check(store.ids().isEmpty && guest.history.isEmpty,"a guest who cancels before the film leaves no session")
        let test=try make(store)
        test.diagnosticTest=true
        try test.record()
        test.phase = .opening
        test.home()
        await settle{!test.history.isEmpty && test.recovering.isEmpty}
        check(store.ids().count==1,"a cancelled diagnostic test stays until it is deleted")
    }

    @MainActor static func storageRunsOut(_ root:URL) async throws {
        var free:Int64=1<<40
        let store=SessionStore(root:root,limit:4,space:{free})
        let run=try make(store)
        try run.record()
        let id=run.report.id
        run.phase = .film
        for sample in samples(1).prefix(4) {run.recorder?.append(.sample(sample))}
        run.flushWrites();free=0
        for sample in samples(1).suffix(8) {run.recorder?.append(.sample(sample))}
        run.flushWrites();run.update()
        check(run.message.isEmpty,"no storage warning covers a guest's film: '\(run.message)'")
        run.media.mediaFailed?("Encoder stopped.")
        check(run.message.isEmpty,"no recording warning covers a guest's film: '\(run.message)'")
        run.readings=samples(24);run.elapsed=24
        run.endMovie()
        await settle{!run.saving}
        check(run.receipt.hasPrefix("Not verified") && run.receipt.contains("Not enough storage"),"the receipt names the storage problem: \(run.receipt)")
        check(run.farewell.note.contains("tell the operator"),"the guest is asked to tell the operator: \(run.farewell.note)")
        let row=store.reports().first{$0.id==id}
        check(row?.trouble.contains("Not enough storage")==true && row?.trouble.contains("failed. Journal write failed.")==false,"the operator row names it once: \(row?.trouble ?? "missing")")
    }

    @MainActor static func neverSent(_ store:SessionStore) async throws {
        let crashed=try make(store)
        crashed.studyCode="S1";crashed.cutCode="C1";crashed.siteCode="L1";crashed.transferConsent=true
        try crashed.record()
        let id=crashed.report.id
        for sample in samples(12) {crashed.recorder?.append(.sample(sample))}
        crashed.recorder?.flush()
        let relaunched=SessionStore(root:store.root,reserve:0)
        let run=Screening(store:relaunched)
        await settle{run.recovering.isEmpty && (try? relaunched.layout(id).load().stage) == .interrupted}
        let desk=TransferDesk(pairing:PairingDesk(.sender,load:{throw EnrollmentError.notBound}),courier:DeliveryCourier(store:relaunched))
        let shown=String(describing:desk.state(id))
        check(shown.contains("Not sent: the recording was interrupted."),"the operator reads that it will not be sent: \(shown)")
        let quiet=try make(store)
        try quiet.record()
        let local=quiet.report.id
        quiet.phase = .film;quiet.readings=samples(5);quiet.endMovie()
        await settle{!quiet.saving}
        if case .none=desk.state(local) {check(true,"a session kept on the device says nothing about sending")}
        else {check(false,"a session kept on the device says nothing about sending")}
    }

    @MainActor static func sessionCode(_ store:SessionStore) async throws {
        let run=try make(store)
        try run.record()
        run.phase = .film;run.readings=samples(5);run.endMovie()
        await settle{!run.saving}
        let code=String(run.report.id.uuidString.prefix(8))
        check(run.farewell.code==code,"the guest receipt carries \(code): '\(run.farewell.code)'")
        check(run.history.first?.caption.hasPrefix(code)==true,"the operator row starts with it: \(run.history.first?.caption ?? "missing")")
        run.home()
        run.report=Report(id:UUID(),title:"Declined",camera:"Off")
        try run.record()
        run.phase = .film;run.finish()
        check(run.farewell.code.isEmpty,"no code when nothing was recorded")
    }

    static func lateFrame(_ folder:URL) async throws {
        let recorder=try MediaRecorder(directory:folder,video:true,audio:false,limits:.init(segment:60,pending:64,start:1,keep:1),space:{1<<40})
        let zero=CMClockGetTime(CMClockGetHostTimeClock())
        for i in 0..<60 {
            var made:CVPixelBuffer?
            CVPixelBufferCreate(nil,320,240,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&made)
            recorder.append(pixels:made!,at:zero+CMTime(value:Int64(i==45 ? 30:i),timescale:30))
            try await Task.sleep(for:.milliseconds(12))
        }
        let _:Result<MediaManifest,Error>=await withCheckedContinuation{done in recorder.finish{done.resume(returning:$0)}}
        let gaps=try MediaManifest.read(folder).gaps
        check(gaps.contains{$0.reason=="timestamp out of order" && $0.samples==1},"the late frame itself is logged")
        check(!gaps.contains{$0.reason=="timestamp jump"},"good frames after a late one are not marked missing: \(gaps.map{"\($0.reason) \(String(format:"%.3f",$0.to-$0.from)) s"})")
    }

    @MainActor static func rememberedCodes(_ store:SessionStore) async throws {
        let run=Screening(store:store)
        run.studyCode="DEMO";run.cutCode="Director v3";run.siteCode="Lisbon";run.participantCode="P7"
        run.consent=true;run.recordVideo=true;run.transferConsent=true
        let next=Screening(store:SessionStore(root:store.root,reserve:0))
        check(next.studyCode=="DEMO" && next.cutCode=="Director v3" && next.siteCode=="Lisbon","study, cut and site survive a relaunch: '\(next.studyCode)' '\(next.cutCode)' '\(next.siteCode)'")
        check(next.participantCode.isEmpty && !next.inputs.any && !next.transferConsent,"the participant code and every choice start empty")
        let files=FileManager.default.enumerator(at:store.root,includingPropertiesForKeys:nil)?.compactMap{$0 as? URL} ?? []
        check(!files.contains{(try? Data(contentsOf:$0)).map{String(decoding:$0,as:UTF8.self).contains("P7")}==true},"the participant code is never written down")
    }

    static func sound(_ n:Int,_ start:CMTime)->CMSampleBuffer {
        let frames=1024
        var layout=AudioStreamBasicDescription(mSampleRate:48000,mFormatID:kAudioFormatLinearPCM,mFormatFlags:kLinearPCMFormatFlagIsSignedInteger|kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket:2,mFramesPerPacket:1,mBytesPerFrame:2,mChannelsPerFrame:1,mBitsPerChannel:16,mReserved:0)
        var format:CMAudioFormatDescription?,block:CMBlockBuffer?,sample:CMSampleBuffer?
        CMAudioFormatDescriptionCreate(allocator:nil,asbd:&layout,layoutSize:0,layout:nil,magicCookieSize:0,magicCookie:nil,extensions:nil,formatDescriptionOut:&format)
        CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:frames*2,blockAllocator:nil,customBlockSource:nil,offsetToData:0,dataLength:frames*2,flags:kCMBlockBufferAssureMemoryNowFlag,blockBufferOut:&block)
        CMBlockBufferFillDataBytes(with:0,blockBuffer:block!,offsetIntoDestination:0,dataLength:frames*2)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator:nil,dataBuffer:block!,formatDescription:format!,sampleCount:frames,
            presentationTimeStamp:CMTimeConvertScale(start,timescale:48000,method:.default)+CMTime(value:Int64(n*frames),timescale:48000),packetDescriptions:nil,sampleBufferOut:&sample)
        return sample!
    }
    static func audioBurst(_ folder:URL) async throws {
        for (name,packets) in [("short",40),("flood",3000)] {
            let slow=folder.appendingPathComponent(name)
            var limits=MediaRecorder.Limits.defaults(video:false)
            if name=="flood" {limits.audioPackets=8}
            let recorder=try MediaRecorder(directory:slow,video:false,audio:true,limits:limits,space:{1<<40})
            let zero=CMClockGetTime(CMClockGetHostTimeClock())
            for n in 0..<packets {recorder.append(sound(n,zero),.audio)}
            let _:Result<MediaManifest,Error>=await withCheckedContinuation{done in recorder.finish{done.resume(returning:$0)}}
            let manifest=try MediaManifest.read(slow)
            let lost=manifest.gaps.filter{$0.reason=="queue full"}.reduce(0){$0+$1.samples}
            let other=manifest.gaps.filter{$0.reason != "queue full" && $0.reason != "timestamp jump"}.reduce(0){$0+$1.samples}
            let written=manifest.segments.reduce(0){$0+$1.samples}/1024
            if name=="short" {check(lost==0 && written==packets,"audio waits while its file opens: \(written) of \(packets) packets kept, \(lost) lost")}
            else {check(lost>0 && lost+other>packets/2 && written+lost+other==packets,"a flood of audio is dropped, not queued without end: \(written) kept, \(lost) dropped, \(other) other")}
        }
    }
}
