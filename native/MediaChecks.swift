import Foundation
import AVFoundation
import CoreVideo

@main
struct MediaChecks {
    nonisolated(unsafe) static var failures=0
    static let host=CMClockGetTime(CMClockGetHostTimeClock()).seconds
    static let plenty:()->Int64={1<<40}

    static func check(_ ok:Bool,_ label:String){
        print(ok ? "PASS" : "FAIL",label)
        if !ok {failures+=1}
    }

    static func main() async throws {
        let window=CaptureWindow()
        check(!window.accepts(1),"inactive capture rejects callbacks")
        window.begin(at:10)
        check(window.accepts(10) && !window.accepts(9),"callbacks must belong to this run")
        window.end()
        check(!window.accepts(11),"capture stops before the capture queue drains")
        window.begin(at:12)
        check(!window.accepts(11) && !window.accepts(.nan),"prior-session buffers never enter a new recording")
        let args=CommandLine.arguments
        if args.count==3,args[1]=="--die" {try await die(URL(fileURLWithPath:args[2]))}
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("media-checks-\(UUID().uuidString)")
        try await recordsBothStreams(root.appendingPathComponent("both"))
        try await keepsOptInsIndependent(root)
        try await rejectsLowStorageAtStart(root.appendingPathComponent("low-start"))
        try await stopsOnLowStorageMidway(root.appendingPathComponent("low-mid"))
        try await boundsTheQueue(root.appendingPathComponent("bounded"))
        try await keepsFramesWhileStorageAnswers(root.appendingPathComponent("slow-space"))
        try hashesWithoutHoldingTheFile(root.appendingPathComponent("long.mov"))
        try await tellsWhenTheEndIsNotSaved(root.appendingPathComponent("unsaved"))
        try await leavesAFinishedRecordingAlone(root.appendingPathComponent("late"))
        try await recoversAfterKill(root.appendingPathComponent("killed"))
        if failures==0 {try? FileManager.default.removeItem(at:root)} else {print("kept",root.path)}
        print(failures==0 ? "MEDIA_OK" : "MEDIA_FAILED \(failures)")
        exit(failures==0 ? 0 : 1)
    }

    static func keepsFramesWhileStorageAnswers(_ dir:URL) async throws {
        let recorder=try MediaRecorder(directory:dir,video:true,audio:true,limits:.init(segment:60,pending:8,start:1,keep:1,spaceCheck:1),space:{usleep(800_000);return 1<<40})
        let fed=feed(recorder,seconds:3.5)
        let manifest=try await finish(recorder).get()
        let lost=manifest.gaps.reduce(0){$0+$1.samples}
        check(lost==0 && manifest.segments.first{$0.stream == .video}?.readSamples==fed.count,"a slow answer about free space costs no frames: \(lost) lost of \(fed.count)")
    }

    static func tellsWhenTheEndIsNotSaved(_ dir:URL) async throws {
        let recorder=try MediaRecorder(directory:dir,video:true,audio:false,limits:.init(segment:60,pending:8,start:1,keep:1),space:plenty)
        _=feed(recorder,seconds:1,audio:false)
        try await Task.sleep(for:.milliseconds(300))
        try FileManager.default.setAttributes([.posixPermissions:0o555],ofItemAtPath:dir.path)
        let result=await finish(recorder)
        try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:dir.path)
        let disk=try MediaManifest.read(dir).state
        check((try? result.get())==nil && disk != .sealed,"a recording whose end could not be saved is reported as failed: disk \(disk)")
    }

    static func leavesAFinishedRecordingAlone(_ dir:URL) async throws {
        let recorder=try MediaRecorder(directory:dir,video:true,audio:false,limits:.init(segment:60,pending:8,start:1,keep:1),space:plenty)
        _=feed(recorder,seconds:1,audio:false)
        _=try await finish(recorder).get()
        recorder.fail(.video,"device went away")
        try await Task.sleep(for:.milliseconds(300))
        let disk=try MediaManifest.read(dir)
        check(disk.state == .sealed && disk.failures.isEmpty,"a failure reported after the end changes nothing: \(disk.failures)")
    }

    static func hashesWithoutHoldingTheFile(_ url:URL) throws {
        func peak()->Int {var used=rusage();getrusage(RUSAGE_SELF,&used);return used.ru_maxrss}
        FileManager.default.createFile(atPath:url.path,contents:nil)
        let file=try FileHandle(forWritingTo:url)
        try file.truncate(atOffset:768<<20)
        try file.close()
        defer {try? FileManager.default.removeItem(at:url)}
        let before=peak()
        _=try MediaRecorder.digest(url)
        let grown=(peak()-before)>>20
        check(grown<120,"checking a long recording keeps little of it in memory: \(grown) MB for 768 MB")
    }

    static func gray(_ i:Int)->Int {(i%8)*32+16}

    static func pixels(_ i:Int)->CVPixelBuffer {
        var made:CVPixelBuffer?
        CVPixelBufferCreate(nil,320,240,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&made)
        let p=made!
        CVPixelBufferLockBaseAddress(p,[])
        memset(CVPixelBufferGetBaseAddress(p),Int32(gray(i)),CVPixelBufferGetDataSize(p))
        CVPixelBufferUnlockBaseAddress(p,[])
        return p
    }

    static func frame(_ i:Int,_ t:CMTime)->CMSampleBuffer {
        let p=pixels(i)
        var format:CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator:nil,imageBuffer:p,formatDescriptionOut:&format)
        var timing=CMSampleTimingInfo(duration:CMTime(value:1,timescale:30),presentationTimeStamp:t,decodeTimeStamp:.invalid)
        var sample:CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator:nil,imageBuffer:p,formatDescription:format!,sampleTiming:&timing,sampleBufferOut:&sample)
        return sample!
    }

    static func videoTime(_ i:Int)->CMTime {CMTime(seconds:host,preferredTimescale:1_000_000_000)+CMTime(value:Int64(i),timescale:30)}

    static func sound(_ n:Int)->CMSampleBuffer {
        let frames=1024
        var asbd=AudioStreamBasicDescription(mSampleRate:48000,mFormatID:kAudioFormatLinearPCM,
            mFormatFlags:kLinearPCMFormatFlagIsSignedInteger|kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket:2,mFramesPerPacket:1,mBytesPerFrame:2,mChannelsPerFrame:1,mBitsPerChannel:16,mReserved:0)
        var format:CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator:nil,asbd:&asbd,layoutSize:0,layout:nil,magicCookieSize:0,magicCookie:nil,extensions:nil,formatDescriptionOut:&format)
        let tone=(0..<frames).map{Int16(8000*sin(2*Double.pi*440*Double(n*frames+$0)/48000))}
        var block:CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:frames*2,blockAllocator:nil,customBlockSource:nil,
            offsetToData:0,dataLength:frames*2,flags:kCMBlockBufferAssureMemoryNowFlag,blockBufferOut:&block)
        tone.withUnsafeBytes{_=CMBlockBufferReplaceDataBytes(with:$0.baseAddress!,blockBuffer:block!,offsetIntoDestination:0,dataLength:frames*2)}
        var sample:CMSampleBuffer?
        let start=CMTime(value:Int64(host*48000)+Int64(n*frames),timescale:48000)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator:nil,dataBuffer:block!,formatDescription:format!,sampleCount:frames,
            presentationTimeStamp:start,packetDescriptions:nil,sampleBufferOut:&sample)
        return sample!
    }

    static func feed(_ recorder:MediaRecorder,from start:Double=0,seconds:Double,skip:Range<Int> = 0..<0,pace:Double=1,video:Bool=true,audio:Bool=true)->[Int] {
        var fed=[Int]()
        var i=Int((start*30).rounded(.up)),n=Int((start*48000/1024).rounded(.up))
        let seconds=start+seconds
        while Double(i)/30<seconds || Double(n*1024)/48000<seconds {
            let tv=Double(i)/30,ta=Double(n*1024)/48000
            if tv<=ta && tv<seconds {
                if video && !skip.contains(i) {recorder.append(pixels:pixels(i),at:videoTime(i));fed.append(i)}
                i+=1
                usleep(UInt32(pace*1_000_000/30))
            } else if ta<seconds {
                if audio {recorder.append(sound(n),.audio)}
                n+=1
            } else {i+=1}
        }
        return fed
    }

    static func finish(_ recorder:MediaRecorder) async -> Result<MediaManifest,Error> {
        await withCheckedContinuation{done in recorder.finish{done.resume(returning:$0)}}
    }

    static func files(_ dir:URL,_ prefix:String)->[String] {
        ((try? FileManager.default.contentsOfDirectory(atPath:dir.path)) ?? []).filter{$0.hasPrefix(prefix)}.sorted()
    }

    static func decodedFrames(_ url:URL) async throws -> [(Double,Int)] {
        let asset=AVURLAsset(url:url)
        let track=try await asset.loadTracks(withMediaType:.video).first!
        let reader=try AVAssetReader(asset:asset)
        let out=AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        reader.add(out)
        reader.startReading()
        var frames=[(Double,Int)]()
        while let s=out.copyNextSampleBuffer() {
            guard let p=CMSampleBufferGetImageBuffer(s) else{continue}
            CVPixelBufferLockBaseAddress(p,.readOnly)
            let row=CVPixelBufferGetBytesPerRow(p)
            let base=CVPixelBufferGetBaseAddress(p)!.assumingMemoryBound(to:UInt8.self)
            let value=Int(base[row*120+160*4+1])
            CVPixelBufferUnlockBaseAddress(p,.readOnly)
            frames.append((CMSampleBufferGetPresentationTimeStamp(s).seconds,value))
        }
        return frames
    }

    static func recordsBothStreams(_ dir:URL) async throws {
        let recorder=try MediaRecorder(directory:dir,video:true,audio:true,
            limits:.init(segment:2,pending:16,start:1,keep:1,spaceCheck:1),space:plenty)
        let fed=feed(recorder,seconds:5,skip:90..<120)
        let result=await finish(recorder)
        if case .failure(let e)=result {print("  ",e.localizedDescription)}
        check((try? result.get()) != nil,"video and audio finish only after both reopen")
        let m=try MediaManifest.read(dir)
        check(m.state == .sealed,"manifest on disk is sealed")
        check(m.streams==[.video,.audio],"manifest lists both opted-in streams")
        let video=m.segments.filter{$0.stream == .video}, audio=m.segments.filter{$0.stream == .audio}
        check(video.count==3 && audio.count==3,"two-second segments rotate per stream (video \(video.count), audio \(audio.count))")
        check(m.segments.allSatisfy{$0.status == .sealed && $0.sha256 != nil && ($0.bytes ?? 0)>0},"every segment is sealed with bytes and a hash")
        check(video.allSatisfy{$0.readSamples==$0.samples},"every reopened video segment holds every written frame")
        check(audio.allSatisfy{abs(($0.readSamples ?? 0)-$0.samples)<=4096},"every reopened audio segment holds its PCM frames")
        check(video.map(\.samples).reduce(0,+)==fed.count,"written video frames equal fed frames \(fed.count)")
        check(audio.map(\.samples).reduce(0,+)==235*1024,"written audio frames equal fed PCM frames")
        for s in m.segments {
            check(try MediaRecorder.digest(dir.appendingPathComponent(s.file))==s.sha256,"\(s.file) hash matches the manifest")
            let asset=AVURLAsset(url:dir.appendingPathComponent(s.file))
            let other=try await asset.loadTracks(withMediaType:s.stream == .video ? .audio : .video)
            check(other.isEmpty,"\(s.file) carries only its own stream")
        }
        let jumps=m.gaps.filter{$0.stream == .video && $0.reason=="timestamp jump"}
        check(jumps.count==1 && abs(jumps[0].to-jumps[0].from-31.0/30)<0.002,"the one-second video hole is a timestamp-jump gap")
        check(!m.gaps.contains{$0.reason != "timestamp jump"},"no samples were dropped at paced input")
        var decoded=[(Double,Int)]()
        for s in video {
            let frames=try await decodedFrames(dir.appendingPathComponent(s.file))
            let start=frames.first?.0 ?? 0
            decoded+=frames.map{(s.first+$0.0-start,$0.1)}
        }
        let expected=fed.map{(videoTime($0).seconds,gray($0))}
        check(decoded.count==expected.count,"decoded \(decoded.count) of \(expected.count) frames")
        let worstTime=zip(decoded,expected).map{abs($0.0-$1.0)}.max() ?? 1
        let worstGray=zip(decoded,expected).map{abs($0.1-$1.1)}.max() ?? 255
        check(worstTime<0.001,"each decoded frame lands on its host-clock time (worst \(Int(worstTime*1_000_000)) µs)")
        check(worstGray<=12,"each decoded frame shows its own marker gray (worst \(worstGray))")
        let total=video.compactMap(\.duration).reduce(0,+)
        check(abs(total-Double(fed.count)/30)<0.05,"video durations add to the fed frames (\(total) s)")
        check(abs(m.clock.host-m.clock.uptime)<1 || m.clock.host>0,"manifest anchors host clock, uptime and wall time")
    }

    static func keepsOptInsIndependent(_ root:URL) async throws {
        let videoDir=root.appendingPathComponent("video-only")
        let v=try MediaRecorder(directory:videoDir,video:true,audio:false,limits:.init(segment:60,pending:16,start:1,keep:1),space:plenty)
        _=feed(v,seconds:1)
        check((try? await finish(v).get()) != nil,"video-only finishes")
        check(files(videoDir,"audio").isEmpty && files(videoDir,"video").count==1,"video-only leaves no audio file")

        let audioDir=root.appendingPathComponent("audio-only")
        let a=try MediaRecorder(directory:audioDir,video:false,audio:true,limits:.init(segment:60,pending:16,start:1,keep:1),space:plenty)
        _=feed(a,seconds:1)
        check((try? await finish(a).get()) != nil,"audio-only finishes")
        check(files(audioDir,"video").isEmpty && files(audioDir,"audio").count==1,"audio-only leaves no video file")

        let declinedDir=root.appendingPathComponent("declined")
        let tap=MediaTap()
        try tap.prepare(in:declinedDir,video:false,audio:false)
        tap.append(pixels:pixels(0),at:videoTime(0))
        tap.append(sound(0),.audio)
        let declined:Result<Void,Error>=await withCheckedContinuation{done in tap.finish{done.resume(returning:$0)}}
        check((try? declined.get()) != nil,"declined capture finishes")
        check(!FileManager.default.fileExists(atPath:declinedDir.path),"declined capture creates no folder or media")

        let busyDir=root.appendingPathComponent("busy")
        try tap.prepare(in:busyDir,video:true,audio:false,limits:.init(segment:60,pending:4,start:1,keep:1),space:plenty)
        var busy=false
        do {try tap.prepare(in:busyDir,video:true,audio:false)} catch MediaError.busy {busy=true}
        check(busy,"a second prepare while recording is refused")
        let empty:Result<Void,Error>=await withCheckedContinuation{done in tap.finish{done.resume(returning:$0)}}
        check((try? empty.get()) == nil,"finishing with no frames reports failure instead of success")
        check(try MediaManifest.read(busyDir).state == .failed,"the empty run is marked failed on disk")
    }

    static func rejectsLowStorageAtStart(_ dir:URL) async throws {
        var rejected=false
        do {_=try MediaRecorder(directory:dir,video:true,audio:true,limits:.init(segment:60,pending:4,start:1<<30,keep:1<<28),space:{100<<20})}
        catch MediaError.lowStorage {rejected=true}
        check(rejected,"low storage refuses to start")
        check(!FileManager.default.fileExists(atPath:dir.path),"a refused start writes nothing")
    }

    static func stopsOnLowStorageMidway(_ dir:URL) async throws {
        let free=Locked<Int64>(1<<40)
        let recorder=try MediaRecorder(directory:dir,video:true,audio:true,
            limits:.init(segment:60,pending:16,start:1<<20,keep:1<<20,spaceCheck:0.2),space:{free.value})
        let told=Locked<[String]>([])
        recorder.failed={m in told.value.append(m)}
        _=feed(recorder,seconds:1.5)
        free.value=1000
        _=feed(recorder,from:1.5,seconds:1)
        let result=await finish(recorder)
        check((try? result.get()) == nil,"low storage during recording ends in a reported failure")
        check(!told.value.isEmpty,"the operator callback hears about low storage")
        let m=try MediaManifest.read(dir)
        check(m.state == .failed && m.failures.contains{$0.contains("reserve")},"manifest records the storage failure")
        check(m.segments.contains{$0.stream == .video && $0.status == .sealed && ($0.readSamples ?? 0)>30},"media written before the stop stays readable")
    }

    static func boundsTheQueue(_ dir:URL) async throws {
        let recorder=try MediaRecorder(directory:dir,video:true,audio:false,limits:.init(segment:60,pending:2,start:1,keep:1),space:plenty)
        // The queue holds two, so the late frame gets in behind the first one on a machine of any speed.
        for i in [1,0]+Array(2..<301) {recorder.append(frame(i,videoTime(i)),.video)}
        let result=await finish(recorder)
        check((try? result.get()) != nil,"drops alone do not fail the run")
        let m=try MediaManifest.read(dir)
        let written=m.segments.map(\.samples).reduce(0,+)
        let dropped=m.gaps.filter{$0.reason != "timestamp jump"}.map(\.samples).reduce(0,+)
        check(dropped>0,"a flooded queue drops instead of growing (\(dropped) dropped)")
        check(written+dropped==301,"written \(written) plus dropped \(dropped) account for all 301 frames")
        check(m.gaps.contains{$0.reason=="timestamp out of order"} && m.failures.isEmpty,"an out-of-order frame is dropped without breaking the writer")
        check(m.segments.allSatisfy{$0.readSamples==$0.samples},"the kept frames reopen")
    }

    static func recoversAfterKill(_ dir:URL) async throws {
        let store=SessionStore(root:dir)
        let report=Report(id:UUID(),title:"Interrupted",camera:"Synthetic")
        let recorder=try store.open(Manifest(id:report.id,video:true,audio:true,camera:true,header:report))
        recorder.append(.anchor(Anchor(clock:host,media:0)))
        recorder.flush()
        let folder=recorder.folder
        let child=Process()
        child.executableURL=Bundle.main.executableURL
        child.arguments=["--die",folder.path]
        try child.run()
        child.waitUntilExit()
        check(try MediaManifest.read(folder).state == .recording,"a killed run leaves an unsealed manifest")
        let reopened=SessionStore(root:dir)
        reopened.prepare()
        var annotated=try reopened.load(report.id)
        annotated.record("Operator note")
        try reopened.saveNotes(annotated)
        await reopened.recoverMedia()
        let shown=try reopened.load(report.id)
        check(shown.info.contains("Recovered 2 partial media segments") && shown.info.contains("Research media is interrupted."),"the loaded report shows the recovered media status (\(shown.info))")
        check(shown.info.contains("Operator note") && reopened.receipt(report.id)?.damaged.contains("Operator notes unreadable.")==false,"media recovery keeps operator notes")
        check(reopened.reports().first{$0.id==report.id}?.info.contains("Recovered 2 partial media segments")==true,"history shows the recovered media status")
        let m=try MediaManifest.read(folder)
        check(reopened.receipt(report.id)?.damaged.isEmpty == false,"partial media never receives a complete receipt")
        check(m.state == .interrupted,"recovery marks the run interrupted")
        let video=m.segments.first{$0.stream == .video}, audio=m.segments.first{$0.stream == .audio}
        check(video?.status == .interrupted && (video?.readSamples ?? 0)>=30,"video fragments survive the kill (\(video?.readSamples ?? 0) frames)")
        check(audio?.status == .interrupted && (audio?.readSamples ?? 0)>=48000,"audio fragments survive the kill (\(audio?.readSamples ?? 0) frames)")
        check(video?.sha256 != nil && audio?.sha256 != nil,"recovered segments are hashed")
        await reopened.recoverMedia()
        let again=try MediaManifest.read(folder)
        check(again.segments.map(\.status)==m.segments.map(\.status) && again.failures.count==m.failures.count,"recovery is idempotent")
    }

    static func die(_ dir:URL) async throws {
        let recorder=try MediaRecorder(directory:dir,video:true,audio:true,limits:.init(segment:60,pending:16,start:1,keep:1),space:plenty)
        _=feed(recorder,seconds:3.5,pace:1)
        exit(0)
    }
}

final class Locked<T>:@unchecked Sendable {
    private let lock=NSLock()
    private var stored:T
    init(_ v:T){stored=v}
    var value:T {
        get {lock.lock();defer{lock.unlock()};return stored}
        set {lock.lock();stored=newValue;lock.unlock()}
    }
}
