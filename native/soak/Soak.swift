import Foundation
import AVFoundation
import CoreVideo

@main enum Soak {
    static let fps=30,rate=48_000.0,packet=1024,width=1280,height=720

    struct Mark:Codable {
        let minute:Double
        let residentMB,freeGB:Double
        let thermal:Int
        let lateMs:Double
    }
    struct Outcome:Codable {
        var minutes=0.0
        var framesOffered=0,framesWritten=0,framesDropped=0
        var lossesNearFileChange=0,losses=[String]()
        var audioOffered=0,audioWritten=0,audioDropped=0
        var files=0,mediaGB=0.0,journalMB=0.0
        var worstLateMs=0.0,peakResidentMB=0.0
        var sealSeconds=0.0,reopenSeconds=0.0
        var damaged=[String](),failures=[String]()
        var gapReasons=[String:Int]()
        var clockDriftMs=0.0
        var marks=[Mark]()
        var verified=false
    }

    static func resident()->Double {
        var info=mach_task_basic_info(),count=mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size/MemoryLayout<natural_t>.size)
        let result=withUnsafeMutablePointer(to:&info){$0.withMemoryRebound(to:integer_t.self,capacity:Int(count)){task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&count)}}
        return result==KERN_SUCCESS ? Double(info.resident_size)/1e6:0
    }
    static func picture()->[CVPixelBuffer] {
        var random=SeededGenerator(11)
        return (0..<12).map{n in
            var made:CVPixelBuffer?
            CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&made)
            let buffer=made!
            CVPixelBufferLockBaseAddress(buffer,[])
            let base=CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to:UInt8.self),stride=CVPixelBufferGetBytesPerRow(buffer)
            for y in 0..<height {
                for x in 0..<width {
                    let noise=Int(random.next()&15),value=UInt8(clamping:60+((x+n*9)/8+y/6)%120+noise)
                    let at=y*stride+x*4
                    base[at]=value;base[at+1]=value &+ 20;base[at+2]=value &+ 40;base[at+3]=255
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer,[])
            return buffer
        }
    }
    static func sound(_ n:Int,start:Double)->CMSampleBuffer {
        var asbd=AudioStreamBasicDescription(mSampleRate:rate,mFormatID:kAudioFormatLinearPCM,mFormatFlags:kLinearPCMFormatFlagIsSignedInteger|kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket:2,mFramesPerPacket:1,mBytesPerFrame:2,mChannelsPerFrame:1,mBitsPerChannel:16,mReserved:0)
        var format:CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator:nil,asbd:&asbd,layoutSize:0,layout:nil,magicCookieSize:0,magicCookie:nil,extensions:nil,formatDescriptionOut:&format)
        let chunk=(0..<packet).map{Int16(4000*sin(Double(n*packet+$0)*2 * .pi*330/rate))}
        var block:CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:packet*2,blockAllocator:nil,customBlockSource:nil,offsetToData:0,dataLength:packet*2,flags:kCMBlockBufferAssureMemoryNowFlag,blockBufferOut:&block)
        chunk.withUnsafeBytes{_=CMBlockBufferReplaceDataBytes(with:$0.baseAddress!,blockBuffer:block!,offsetIntoDestination:0,dataLength:packet*2)}
        var sample:CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator:nil,dataBuffer:block!,formatDescription:format!,sampleCount:packet,
            presentationTimeStamp:CMTime(value:Int64(start*rate)+Int64(n*packet),timescale:Int32(rate)),packetDescriptions:nil,sampleBufferOut:&sample)
        return sample!
    }

    static func main() async throws {
        setvbuf(stdout,nil,_IONBF,0)
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let length=Double(CommandLine.arguments[2])!*60
        let existing=try FileManager.default.contentsOfDirectory(atPath:folder.path)
        precondition(existing.isEmpty,"start in an empty folder")
        let store=SessionStore(root:folder.appendingPathComponent("sessions"))
        var report=Report(id:UUID(),title:"Unattended soak",camera:"Synthetic")
        let recorder=try store.open(Manifest(id:report.id,video:true,audio:true,camera:true,header:report))
        var limits=MediaRecorder.Limits.defaults(video:true)
        if CommandLine.arguments.count>3 {limits.segment=Double(CommandLine.arguments[3])!}
        let media=try MediaRecorder(directory:recorder.folder,video:true,audio:true,limits:limits)
        let frames=picture()
        var outcome=Outcome(),i=0,n=0,samples=[Sample](),late=0.0,marked=0.0
        let start=CMClockGetTime(CMClockGetHostTimeClock()).seconds,uptime=ProcessInfo.processInfo.systemUptime
        let wall=ContinuousClock.now
        func now()->Double {CMClockGetTime(CMClockGetHostTimeClock()).seconds-start}
        while true {
            let video=Double(i)/Double(fps),audio=Double(n*packet)/rate,due=min(video,audio)
            if due>=length {break}
            try await Task.sleep(until:wall.advanced(by:.seconds(due)),clock:.continuous)
            late=max(late,now()-due)
            if video<=audio {
                media.append(pixels:frames[i%frames.count],at:CMTime(seconds:start,preferredTimescale:1_000_000_000)+CMTime(value:Int64(i),timescale:Int32(fps)))
                let clock=uptime+video,sample=Sample(t:video,point:nil,mouth:0.1+0.01*sin(video),brow:0,yaw:0.02*cos(video/3),pitch:0)
                recorder.append(.reading(Raw(Reading(features:[0.1,0.1,0,0,0,0],depth:0.6,closed:false,mouth:0.1,brow:0,clock:clock,head:HeadFrame(packed:Data(count:HeadFrame.count*4))))),at:clock)
                recorder.append(.sample(sample),at:clock)
                if i%fps==0 {recorder.append(.anchor(Anchor(clock:clock,media:video)),at:clock)}
                samples.append(sample)
                i+=1
            }else{
                media.append(sound(n,start:start),.audio)
                n+=1
            }
            if due-marked>=60 {
                marked=due
                let mark=Mark(minute:due/60,residentMB:resident(),freeGB:Double(MediaRecorder.freeSpace(near:folder))/1e9,thermal:ProcessInfo.processInfo.thermalState.rawValue,lateMs:late*1000)
                outcome.marks.append(mark)
                outcome.worstLateMs=max(outcome.worstLateMs,mark.lateMs)
                late=0
                print(String(format:"minute %.0f of %.0f  memory %.0f MB  free %.1f GB  thermal %d  latest wake %.0f ms",mark.minute,length/60,mark.residentMB,mark.freeGB,mark.thermal,mark.lateMs))
            }
        }
        outcome.minutes=length/60
        outcome.clockDriftMs=(now()-length)*1000
        var closing=Date()
        let sealedMedia:Result<MediaManifest,Error>=await withCheckedContinuation{done in media.finish{done.resume(returning:$0)}}
        if case .failure(let error)=sealedMedia {outcome.failures.append(error.localizedDescription)}
        report.duration=length;report.complete=true;report.startError=0.05;report.samples=samples
        report.analyze()
        let receipt=try recorder.sealNow(report)
        store.ended(report.id)
        outcome.sealSeconds=Date().timeIntervalSince(closing)
        closing=Date()
        let reopened=SessionStore(root:folder.appendingPathComponent("sessions"))
        let loaded=try reopened.load(report.id),manifest=try MediaManifest.read(recorder.folder)
        outcome.reopenSeconds=Date().timeIntervalSince(closing)
        outcome.damaged=receipt.damaged
        outcome.framesOffered=i;outcome.audioOffered=n*packet
        let video=manifest.segments.filter{$0.stream == .video},audio=manifest.segments.filter{$0.stream == .audio}
        outcome.framesWritten=video.reduce(0){$0+($1.readSamples ?? 0)}
        outcome.framesDropped=manifest.gaps.filter{$0.stream == .video && $0.reason != "timestamp jump"}.reduce(0){$0+$1.samples}
        outcome.audioWritten=audio.reduce(0){$0+($1.readSamples ?? 0)}
        outcome.audioDropped=manifest.gaps.filter{$0.stream == .audio && $0.reason != "timestamp jump"}.reduce(0){$0+$1.samples}
        for gap in manifest.gaps {
            outcome.gapReasons[gap.stream.rawValue+": "+gap.reason,default:0]+=gap.samples
            if manifest.segments.contains(where:{abs(gap.from-$0.first)<1}) {outcome.lossesNearFileChange+=1}
            if outcome.losses.count<40 {outcome.losses.append(String(format:"%@ %.2f s, %d lost, %@",gap.stream.rawValue,gap.from-start,gap.samples,gap.reason))}
        }
        outcome.files=manifest.segments.count
        outcome.mediaGB=Double(manifest.segments.reduce(0){$0+($1.bytes ?? 0)})/1e9
        let total=try FileManager.default.subpathsOfDirectory(atPath:recorder.folder.path).reduce(Int64(0)){sum,file in
            sum+Int64((try? recorder.folder.appendingPathComponent(file).resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)}
        outcome.journalMB=Double(total)/1e6-outcome.mediaGB*1000
        var usage=rusage()
        getrusage(RUSAGE_SELF,&usage)
        outcome.peakResidentMB=Double(usage.ru_maxrss)/1e6
        outcome.verified=receipt.damaged.isEmpty && manifest.state == .sealed && loaded.samples.count==samples.count && outcome.failures.isEmpty
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        try encoder.encode(outcome).write(to:folder.appendingPathComponent("soak.json"))
        outcome.marks=[]
        print(String(decoding:try encoder.encode(outcome),as:UTF8.self))
        print(outcome.verified ? "SOAK_OK":"SOAK_FAILED")
    }
}
