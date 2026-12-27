import Foundation
import AVFoundation
import CoreVideo

@main enum EndToEndChecks {
    static let rate=48000.0
    static let fps=30
    static let length=24.0
    static let cues=[4.0,11.0,19.0]
    static let tolerance=2.0/24.0
    static let packetFrames=1024
    static let start=CMClockGetTime(CMClockGetHostTimeClock()).seconds+1

    static func lit(_ i:Int)->Bool {
        let t=Double(i)/Double(fps)
        return cues.contains{$0<=t && t<$0+0.5}
    }

    static func pixels(_ value:Int)->CVPixelBuffer {
        var made:CVPixelBuffer?
        CVPixelBufferCreate(nil,160,120,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&made)
        CVPixelBufferLockBaseAddress(made!,[])
        memset(CVPixelBufferGetBaseAddress(made!),Int32(value),CVPixelBufferGetDataSize(made!))
        CVPixelBufferUnlockBaseAddress(made!,[])
        return made!
    }

    static func pcm(_ url:URL) async throws -> [Int16] {
        let asset=AVURLAsset(url:url)
        let reader=try AVAssetReader(asset:asset)
        let out=AVAssetReaderAudioMixOutput(audioTracks:try await asset.loadTracks(withMediaType:.audio),audioSettings:[
            AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:rate,AVNumberOfChannelsKey:1,AVLinearPCMBitDepthKey:16,
            AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false])
        reader.add(out)
        precondition(reader.startReading(),"film audio opens")
        var all=[Int16]()
        while let buffer=out.copyNextSampleBuffer(),let block=CMSampleBufferGetDataBuffer(buffer) {
            var chunk=[Int16](repeating:0,count:CMBlockBufferGetDataLength(block)/2)
            _=chunk.withUnsafeMutableBytes{CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:$0.count,destination:$0.baseAddress!)}
            all+=chunk
        }
        return all
    }

    static func sound(_ n:Int,_ film:[Int16])->CMSampleBuffer {
        let frames=packetFrames
        var asbd=AudioStreamBasicDescription(mSampleRate:rate,mFormatID:kAudioFormatLinearPCM,
            mFormatFlags:kLinearPCMFormatFlagIsSignedInteger|kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket:2,mFramesPerPacket:1,mBytesPerFrame:2,mChannelsPerFrame:1,mBitsPerChannel:16,mReserved:0)
        var format:CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator:nil,asbd:&asbd,layoutSize:0,layout:nil,magicCookieSize:0,magicCookie:nil,extensions:nil,formatDescriptionOut:&format)
        let chunk=(0..<frames).map{n*frames+$0<film.count ? film[n*frames+$0]:0}
        var block:CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:frames*2,blockAllocator:nil,customBlockSource:nil,
            offsetToData:0,dataLength:frames*2,flags:kCMBlockBufferAssureMemoryNowFlag,blockBufferOut:&block)
        chunk.withUnsafeBytes{_=CMBlockBufferReplaceDataBytes(with:$0.baseAddress!,blockBuffer:block!,offsetIntoDestination:0,dataLength:frames*2)}
        var sample:CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator:nil,dataBuffer:block!,formatDescription:format!,sampleCount:frames,
            presentationTimeStamp:CMTime(value:Int64(start*rate)+Int64(n*frames),timescale:Int32(rate)),packetDescriptions:nil,sampleBufferOut:&sample)
        return sample!
    }

    struct Frame {
        let pts:Double
        let bright:Bool
    }

    static func decoded(_ url:URL) async throws -> [Frame] {
        let asset=AVURLAsset(url:url)
        let reader=try AVAssetReader(asset:asset)
        let out=AVAssetReaderTrackOutput(track:try await asset.loadTracks(withMediaType:.video).first!,
                                         outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        reader.add(out)
        precondition(reader.startReading(),"viewer video opens")
        var frames=[Frame]()
        while let s=out.copyNextSampleBuffer() {
            guard let p=CMSampleBufferGetImageBuffer(s) else {preconditionFailure("missing decoded frame")}
            CVPixelBufferLockBaseAddress(p,.readOnly)
            let value=Int(CVPixelBufferGetBaseAddress(p)!.assumingMemoryBound(to:UInt8.self)[CVPixelBufferGetBytesPerRow(p)*60+80*4+1])
            CVPixelBufferUnlockBaseAddress(p,.readOnly)
            precondition(value<80 || value>200,"ambiguous cue brightness \(value)")
            frames.append(Frame(pts:CMSampleBufferGetPresentationTimeStamp(s).seconds,bright:value>200))
        }
        precondition(reader.status == .completed,"viewer video decodes to the end")
        return frames
    }

    static func account(_ frames:[Frame],video:MediaManifest.Segment,audio:MediaManifest.Segment,
                        gaps:[MediaManifest.Gap],submitted:Int,packets:Int) {
        precondition(submitted==Int(length)*fps && packets*packetFrames==Int(length*rate),"complete fixture submitted")
        precondition(audio.status == .sealed && audio.samples==packets*packetFrames && audio.dropped==0 &&
                     gaps.allSatisfy{$0.stream == .video},"every PCM frame recorded without gaps")
        guard let read=audio.readSamples else {preconditionFailure("audio did not reopen")}
        precondition(abs(read-audio.samples)<=MediaStream.audio.tolerance,"AAC readback exceeds codec tolerance")
        precondition(video.status == .sealed && video.readSamples==video.samples && frames.count==video.samples,"every written video frame decodes")
        func index(_ host:Double)->Int {
            let position=(host-start)*Double(fps)
            precondition(position.isFinite && abs(position-position.rounded())<0.1,"off-grid video timestamp \(position)")
            return Int(position.rounded())
        }
        let indices=frames.map{index(video.first+$0.pts)}
        precondition(zip(indices,indices.dropFirst()).allSatisfy{$0<$1},"video frames in strict time order")
        var missing=Set(0..<submitted).subtracting(indices)
        precondition(missing.count==video.dropped && frames.count+missing.count==submitted,"all submitted video frames accounted for")
        print("video",frames.count,"of",submitted,"dropped",missing.count,"audio PCM",read,"of",audio.samples)
        for gap in gaps {
            let first=index(gap.from),last=index(gap.to)
            let losses=missing.filter{first<=$0 && $0<=last}
            precondition(losses.count==gap.samples && losses.min()==first && losses.max()==last,"incorrect gap \(gap)")
            print("video gap",first,"through",last,"lost",gap.samples,gap.reason)
            missing.subtract(losses)
        }
        precondition(missing.isEmpty,"unreported frame losses \(missing.sorted())")
    }

    static func risingEdges(_ frames:[Frame])->[Double] {
        precondition(frames.first?.bright==false && frames.last?.bright==false,"flashes start and end in darkness")
        var edges=[Double]()
        for (before,after) in zip(frames,frames.dropFirst()) where !before.bright && after.bright {
            precondition(after.pts-before.pts<1.5/Double(fps),"gap obscures flash onset at \(after.pts)")
            edges.append(after.pts)
        }
        return edges
    }

    static func videoInSync(_ plan:ReplayPlan,_ edges:[Double],report:Bool=false)->Bool {
        guard let segment=plan.media.segments.first(where:{$0.stream == .video}),edges.count==cues.count else{return false}
        for (cue,pts) in zip(cues,edges) {
            guard case .known(let movie)=plan.map.movie(host:segment.first+pts),
                  case .known(let at)=plan.cue(movie:cue).video,
                  at.file==plan.folder.appendingPathComponent(segment.file) else{return false}
            if report {print("video cue",cue,"decoded onset",movie,"replay offset error",at.offset-pts)}
            guard abs(movie-cue)<=tolerance && abs(at.offset-pts)<=tolerance else{return false}
        }
        return true
    }

    static func audioInSync(_ plan:ReplayPlan,_ file:URL,_ cut:CutMap,report:Bool=false)->Bool {
        for cue in cues {
            guard case .known(let at)=plan.cue(movie:cue).audio,at.file==file,
                  let movie=cut.masterTime(forSource:at.offset) else{return false}
            if report {print("audio cue",cue,"fingerprint match",movie)}
            guard abs(movie-cue)<=tolerance else{return false}
        }
        return true
    }

    static func rejectBadTiming(_ plan:ReplayPlan,entries:[Entry],edges:[Double],audio:URL,cut:CutMap) {
        for i in cues.indices {
            var missing=edges,extra=edges
            missing.remove(at:i)
            extra.insert(edges[i],at:i)
            precondition(!videoInSync(plan,missing) && !videoInSync(plan,extra),"missing or duplicate flash accepted at \(cues[i])")
            for shift in [-0.1,0.1] {
                var moved=edges
                moved[i]+=shift
                precondition(!videoInSync(plan,moved),"flash at \(cues[i]) accepted \(shift) s error")
            }
        }
        for shift in [-0.2,0.2] {
            var shifted=plan.media
            shifted.clock.host+=shift
            let moved=ReplayPlan(entries:entries,media:shifted,folder:plan.folder)
            precondition(!videoInSync(moved,edges),"video accepted \(shift) s clock error")
            precondition(!audioInSync(moved,audio,cut),"audio accepted \(shift) s clock error")
        }
        guard case .known(let end)=plan.map.uptime(movie:length) else {preconditionFailure("missing final anchor")}
        let repeatViewing=entries+[.anchor(Anchor(clock:end+1,media:cues[1]-0.5)),.anchor(Anchor(clock:end+2,media:cues[1]+0.5))]
        let repeated=ReplayPlan(entries:repeatViewing,media:plan.media,folder:plan.folder)
        precondition(repeated.cue(movie:cues[1]).video == .unknown(.ambiguous),"the middle cue was seen twice")
        precondition(!videoInSync(repeated,edges) && !audioInSync(repeated,audio,cut),"ambiguous replay accepted")
    }

    static func expectThrow<E:Error & Equatable>(_ expected:E,_ label:String,_ body:() throws -> Void) {
        do {try body();preconditionFailure("\(label) did not throw")}
        catch {precondition(error as? E==expected,"\(label) threw \(error)")}
    }

    static func pair(_ root:URL,_ sender:inout Enrollment,_ studio:inout Enrollment,study:String) throws {
        let exchange=root.appendingPathComponent("exchange")
        try FileManager.default.createDirectory(at:exchange,withIntermediateDirectories:true)
        try sender.confirm(try sender.inspect(try studio.export(to:exchange)),code:studio.code)
        try studio.confirm(try studio.inspect(try sender.export(to:exchange)),code:sender.code)
        try sender.bind(study:study,destination:studio.id)
        try studio.authorize(study:study,sender:sender.id,until:Date().addingTimeInterval(3600))
    }

    static func viewer(_ id:UUID,calibrated:Bool,signature:String)->Report {
        var r=Report(id:id,title:"Synthetic rehearsal",camera:"Synthetic")
        r.duration=length;r.complete=true;r.startError=0.03;r.endError=calibrated ? 0.04:0.5
        r.signature=signature
        r.samples=(0..<Int(length)*fps).map{Sample(t:Double($0)/Double(fps),point:Point(x:0.4,y:0.5),mouth:0.1,brow:0.1,yaw:0,pitch:0)}
        r.analyze()
        return r
    }

    static func capture(_ recorder:Recorder,_ r:Report,offset:Double) {
        recorder.append(.event(Event(clock:offset-0.5,name:"play")),at:offset-0.5)
        for s in r.samples {
            let clock=offset+s.t
            recorder.append(.reading(Raw(Reading(features:[0.1,0.1,0,0,0,0],depth:0.6,closed:false,mouth:0.1,brow:0.1,clock:clock))),at:clock)
            recorder.append(.sample(s),at:clock)
        }
        for k in 0...Int(length*2) {
            let m=Double(k)/2
            recorder.append(.anchor(Anchor(clock:offset+m,media:m)),at:offset+m)
        }
    }

    @MainActor static func main() async throws {
        setvbuf(stdout,nil,_IONBF,0)
        let film=URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("../rehearsal.mp4").standardizedFileURL
        let scratch=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let existing=try FileManager.default.contentsOfDirectory(atPath:scratch.path)
        precondition(existing.isEmpty,"scratch starts empty")
        let fm=FileManager.default
        let signature=try identity(film)
        let root=scratch.appendingPathComponent("sessions")
        let store=SessionStore(root:root,reserve:0)

        let watched=viewer(UUID(),calibrated:true,signature:signature)
        precondition(watched.gaze && abs(watched.unknown)<0.05,"calibrated viewer has measured gaze")
        let soundtrack=try await pcm(film)
        let recorder=try store.open(Manifest(id:watched.id,video:true,audio:true,camera:true,header:watched))
        let mediaFolder=recorder.folder
        let media=try MediaRecorder(directory:mediaFolder,video:true,audio:true,limits:.init(segment:60,pending:256,start:1,keep:1,spaceCheck:1),space:{1<<40})
        var i=0,n=0
        let wallStart=ContinuousClock.now
        while Double(i)/Double(fps)<length || Double(n*packetFrames)/rate<length {
            let deadline=min(Double(i)/Double(fps),Double(n*packetFrames)/rate)
            try await Task.sleep(until:wallStart.advanced(by:.seconds(deadline)),clock:.continuous)
            if Double(i)/Double(fps)<=Double(n*packetFrames)/rate && Double(i)/Double(fps)<length {
                media.append(pixels:pixels(lit(i) ? 240:32),at:CMTime(seconds:start,preferredTimescale:1_000_000_000)+CMTime(value:Int64(i),timescale:Int32(fps)))
                i+=1
            } else {
                media.append(sound(n,soundtrack),.audio)
                n+=1
            }
        }
        let finished:Result<MediaManifest,Error>=await withCheckedContinuation{done in media.finish{done.resume(returning:$0)}}
        let manifest=try finished.get()
        print("Real-time synthetic delivery",wallStart.duration(to:.now),"video frames",i,"audio packets",n)
        precondition(manifest.state == .sealed && manifest.streams==[.video,.audio],"both opted-in streams seal")
        let videoSegments=manifest.segments.filter{$0.stream == .video},audioSegments=manifest.segments.filter{$0.stream == .audio}
        precondition(videoSegments.count==1 && audioSegments.count==1,"one segment per stream")

        let offset=start-(manifest.clock.host-manifest.clock.uptime)
        capture(recorder,watched,offset:offset)
        let receipt=try recorder.sealNow(watched)
        store.ended(watched.id)
        precondition(receipt.damaged.isEmpty,"sealed session verifies: \(receipt.damaged)")

        let reopened=SessionStore(root:root)
        reopened.prepare()
        var loaded=try reopened.load(watched.id)
        precondition(loaded.id==watched.id && loaded.samples.count==watched.samples.count && loaded.signature==signature && loaded.gaze && abs(loaded.on-watched.on)<0.001,"session reopens unchanged")
        precondition(reopened.receipt(watched.id)?.damaged.isEmpty==true && reopened.layout(watched.id).read().damaged.isEmpty,"reopened receipt verifies")
        loaded.recall="synthetic recall";loaded.feeling="Moved"
        try reopened.saveNotes(loaded)
        let again=SessionStore(root:root)
        again.prepare()
        let annotated=try again.load(watched.id)
        precondition(annotated.recall=="synthetic recall" && annotated.feeling=="Moved" && annotated.samples.count==watched.samples.count,"notes reopen beside the sealed record")
        precondition(again.receipt(watched.id)?.damaged.isEmpty==true,"notes leave the seal verified")

        let plan=try ReplayPlan.open(folder:again.layout(watched.id).folder,master:film,signature:annotated.signature)
        let frames=try await decoded(plan.folder.appendingPathComponent(videoSegments[0].file))
        account(frames,video:videoSegments[0],audio:audioSegments[0],gaps:plan.media.gaps,submitted:i,packets:n)
        let edges=risingEdges(frames)
        precondition(videoInSync(plan,edges,report:true),"expected three on-time flashes, decoded \(edges)")
        precondition(plan.cue(movie:length+3).video == .unknown(.unanchored),"film time past the anchors stays unknown")
        precondition(plan.map.movie(uptime:offset-5) == .unknown(.unanchored),"time before playback stays unknown")

        let master=try await FilmFingerprint.extract(film)
        let audioFile=plan.folder.appendingPathComponent(audioSegments[0].file)
        let heard=try await FilmFingerprint.extract(audioFile)
        try heard.validate()
        let cut=heard.match(master:master)
        precondition(audioInSync(plan,audioFile,cut,report:true),"replayed sound matches all three film cues")
        rejectBadTiming(plan,entries:again.layout(watched.id).read().entries,edges:edges,audio:audioFile,cut:cut)
        for t in [3.0,8.0,12.5,17.0,21.0] {
            let found=cut.masterTime(forSource:t)
            precondition(found.map{abs($0-t)<0.08}==true,"recorded room audio relinks \(t) s to the film (\(String(describing:found)))")
        }
        let quiet=FilmFingerprint(features:Data(count:master.features.count))
        precondition(quiet.match(master:master).segments.isEmpty,"silence relinks nowhere")

        let declined=scratch.appendingPathComponent("declined")
        let tap=MediaTap()
        try tap.prepare(in:declined,video:false,audio:false)
        tap.append(pixels:pixels(32),at:CMTime(seconds:start,preferredTimescale:600))
        tap.append(sound(0,soundtrack),.audio)
        let none:Result<Void,Error>=await withCheckedContinuation{done in tap.finish{done.resume(returning:$0)}}
        try none.get()
        precondition(!fm.fileExists(atPath:declined.path),"declined capture writes no media")
        let unmeasured=viewer(UUID(),calibrated:false,signature:signature)
        precondition(!unmeasured.gaze && unmeasured.on==0 && abs(unmeasured.unknown-length)<0.001,"failed calibration leaves gaze unknown")
        let silent=try store.open(Manifest(id:unmeasured.id,camera:true,header:unmeasured))
        capture(silent,unmeasured,offset:offset)
        let sealed=try silent.sealNow(unmeasured)
        precondition(sealed.damaged.isEmpty,"session without media seals")
        store.ended(unmeasured.id)
        let kept=try SessionStore(root:root).load(unmeasured.id)
        precondition(!kept.gaze && kept.samples.allSatisfy{$0.point==nil},"unknown gaze survives reopening")
        var off=kept;off.camera="Off"
        expectThrow(DeliveryError.notConsented,"declined camera") {
            try DeliveryWriter.enqueue(report:off,study:"Study E",cut:"Cut 1",site:"Lab",participant:"",folder:scratch.appendingPathComponent("off"))
        }
        precondition(!fm.fileExists(atPath:scratch.appendingPathComponent("off").path),"declined camera queues nothing")

        var sender=try Enrollment(role:.sender,keys:.generate(),book:scratch.appendingPathComponent("sender.book"))
        var station=try Enrollment(role:.studio,keys:.generate(),book:scratch.appendingPathComponent("studio.book"))
        try pair(scratch,&sender,&station,study:"Study E")
        let inbox=scratch.appendingPathComponent("inbox")
        try fm.createDirectory(at:inbox,withIntermediateDirectories:true)
        var delivered=[URL]()
        for (name,report,participant,print) in [("outbox-a",annotated,"P-1",Optional(heard)),("outbox-b",kept,"P-2",nil)] {
            let outbox=scratch.appendingPathComponent(name)
            try DeliveryWriter.enqueue(report:report,study:"Study E",cut:"Cut 1",site:"Lab",participant:participant,folder:outbox,fingerprint:print)
            let sent=try DeliveryWriter.publish(folder:outbox,through:try sender.route(study:"Study E",folder:inbox))
            let file=inbox.appendingPathComponent(report.id.uuidString.lowercased()+".reverse")
            let landed=try Data(contentsOf:file)
            precondition(sent.sha256==DeliveryWriter.digest(landed),"receipt matches the sealed file")
            delivered.append(file)
        }
        let plain=scratch.appendingPathComponent("outbox-a").appendingPathComponent(DeliveryWriter.name)
        let queued=try DeliveryWriter.read(plain)
        precondition(queued.fingerprint==heard,"the room fingerprint travels with the package")

        let catalog=scratch.appendingPathComponent("studio").appendingPathComponent("catalog.json")
        var library=try AudienceLibrary(file:catalog)
        expectThrow(DeliveryError.unauthenticated,"unsealed package") {_=try library.ingest(plain,read:{try station.open($0)})}
        precondition(!fm.fileExists(atPath:catalog.path),"a refused import saves nothing")
        let intake=try library.ingest(delivered,read:{try station.open($0)})
        precondition(intake.tally[.added]==2 && intake.failed==0,"both signed sessions import")
        let repeated=try library.ingest(delivered[0],read:{try station.open($0)})
        precondition(repeated == .duplicate,"re-import is idempotent")
        let note=AudienceNote(master:cues[1],text:"hold the cut",verdict:.revise,made:Date(timeIntervalSince1970:0))
        try library.note(note,master:signature)

        let studio=try AudienceLibrary(file:catalog)
        precondition(studio.catalog.sessions.count==2 && studio.catalog.notes[signature]==[note],"studio catalog reopens with sessions and note")
        let code=studio.catalog.sessions[0].cut
        precondition(code != "Cut 1" && studio.catalog.sessions.allSatisfy{$0.cut==code},"the studio sees one coded cut")
        let summary=AudienceSummary(studio.catalog.sessions,selection:AudienceSelection(cut:code),minimum:1){studio.catalog.alignment($0,master:signature)}
        precondition(summary.sessions==2 && summary.overlay,"matching film signature aligns both sessions")
        for t in [2.0,cues[1],22.0] {
            let second=summary.at(t)!
            precondition(abs((second.on ?? -1)-0.5)<0.01 && abs((second.unknown ?? -1)-0.5)<0.01,"second \(t): unknown is kept apart from on picture")
        }
        let fresh=AudienceSummary(try AudienceLibrary(file:catalog).catalog.sessions,selection:AudienceSelection(cut:code),minimum:1){studio.catalog.alignment($0,master:signature)}
        precondition(fresh.seconds.map(\.on)==summary.seconds.map(\.on),"aggregate is the same after reopening")
        print("END_TO_END_OK")
    }
}
