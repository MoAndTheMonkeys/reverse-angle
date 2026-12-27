import Foundation
import AVFoundation
import CoreGraphics

struct SeededGenerator:RandomNumberGenerator {
    private var state:UInt64
    init(_ seed:UInt64) {state=seed}
    mutating func next()->UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z=state
        z=(z^(z>>30)) &* 0xBF58476D1CE4E5B9
        z=(z^(z>>27)) &* 0x94D049BB133111EB
        return z^(z>>31)
    }
}

enum SampleStudy {
    struct Scene {
        let name:String
        let shots:[Double]
        var length:Double {shots.reduce(0,+)}
    }
    struct Reaction {
        let seconds:Range<Int>
        let mouth,head:Double
        var shortCutMouth:Double?=nil
    }
    static let fps=24
    static let size=CGSize(width:640,height:360)
    static let study="Sample study",fullCut="Sample full cut",shortCut="Sample short cut"
    static let sites=["Sample north","Sample harbour","Sample riverside"]
    static let scenes=[
        Scene(name:"Harbour at dawn",shots:[7,5,4]),
        Scene(name:"The letter",shots:[6,3,3,4]),
        Scene(name:"Kitchen argument",shots:[4,2.5,2.5,3,2,4]),
        Scene(name:"The joke",shots:[8,3,5]),
        Scene(name:"Long corridor",shots:[14,12]),
        Scene(name:"Phone call",shots:[5,4,3,6]),
        Scene(name:"Market chase",shots:[1.5,1,1.5,2,1,1.5,1,2.5,1.5,2.5]),
        Scene(name:"Dinner",shots:[9,6,5]),
        Scene(name:"The reveal",shots:[5,3,8]),
        Scene(name:"Drive home",shots:[12,10]),
        Scene(name:"Last light",shots:[10,14]),
    ]
    static var duration:Double {scenes.reduce(0){$0+$1.length}}
    static var starts:[Double] {scenes.indices.map{i in scenes[..<i].reduce(0){$0+$1.length}}}
    static var shotStarts:[Double] {
        var t=0.0,out=[Double]()
        for shot in scenes.flatMap(\.shots) {out.append(t);t+=shot}
        return out
    }
    static let removed=4
    static func within(_ name:String,_ offsets:Range<Int>)->Range<Int> {
        let start=Int(starts[scenes.firstIndex{$0.name==name}!])
        return start+offsets.lowerBound..<start+offsets.upperBound
    }
    static let reactions=[
        Reaction(seconds:within("The joke",9..<13),mouth:0.62,head:0.05,shortCutMouth:0.08),
        Reaction(seconds:within("The reveal",5..<8),mouth:0.44,head:0.30),
        Reaction(seconds:within("Long corridor",12..<25),mouth:0.03,head:0.24),
    ]

    static func sessions(signature:String,made:Date)->[StudioPackage] {
        (0..<48).map{i in
            var random=SeededGenerator(UInt64(1000+i))
            let short=i>=28
            let site=sites[i%sites.count]
            let gap=scenes[removed].length,cutAt=starts[removed]
            let length=short ? duration-gap:duration
            let away=i%7==3 ? Int.random(in:40..<140,using:&random):Int.max
            let bins=(0..<Int(length)).map{s->StudioBin in
                let master=short && Double(s)>=cutAt ? s+Int(gap):s
                let hit=reactions.first{$0.seconds.contains(master)}
                let missing=away != .max && (away..<away+14).contains(s)
                let face=missing ? 0:Double.random(in:0.86...1,using:&random)
                let mouth=Double.random(in:0..<1,using:&random)<((short ? hit?.shortCutMouth:nil) ?? hit?.mouth ?? 0.035)
                let head=Double.random(in:0..<1,using:&random)<(hit?.head ?? 0.03)
                return StudioBin(second:s,span:1,unknown:1,face:DeliveryWriter.rounded(face,4),headTurn:head && !missing,mouthChange:mouth && !missing)
            }
            return StudioPackage(id:UUID(uuid:(0x5A,0,0,UInt8(i),0,0,0x40,0,0x80,0,0,0,0,0,0,0)),
                study:StudioPackage.code(study:study),cut:StudioPackage.code(study:study,cut:short ? shortCut:fullCut),
                site:StudioPackage.code(study:study,site:site),participant:StudioPackage.code(study:study,participant:"viewer \(i)"),
                made:made.addingTimeInterval(Double(i%sites.count)*86_400+Double(i)*60),duration:length,complete:true,
                signature:short ? String(repeating:"5",count:64):signature,bins:bins,retention:.indefinite)
        }
    }
    static func mapping(master:String,at:Date)->CutMapping {
        let edge=starts[removed],gap=scenes[removed].length
        return CutMapping(source:String(repeating:"5",count:64),master:master,
            spans:[CutSpan(source:0...edge,master:0,rate:1),CutSpan(source:edge...(duration-gap),master:edge+gap,rate:1)],
            confirmedBy:"Sample study",confirmed:at,picture:true)
    }
    static var names:[String:String] {
        var out=[StudioPackage.code(study:study):study,StudioPackage.code(study:study,cut:fullCut):fullCut,StudioPackage.code(study:study,cut:shortCut):shortCut]
        for site in sites {out[StudioPackage.code(study:study,site:site)]=site}
        return out
    }
    static func library(in folder:URL,film:URL,arranged:Bool=true,now:Date=Date()) throws -> AudienceLibrary {
        let signature=try identity(film)
        var library=try AudienceLibrary(file:folder.appendingPathComponent("sample-catalog.json"),now:now)
        try library.seed(sessions(signature:signature,made:now.addingTimeInterval(-6*86_400)),mapping:mapping(master:signature,at:now),names:names,at:now)
        if arranged {try library.arrange(zip(starts,scenes).map{FilmScene(start:$0,name:$1.name)},master:signature)}
        return library
    }

    static func report(signature:String?)->Report {
        var random=SeededGenerator(7)
        var report=Report(id:UUID(),title:"Sample screening",camera:"Sample, Vision scale")
        report.signature=signature
        report.duration=duration
        report.complete=true
        report.startError=0.05
        var t=0.0
        while t<duration {
            let s=Int(t)
            let hit=reactions.first{$0.seconds.contains(s)}
            let lost=(118..<126).contains(s)
            let mouth=0.10+(hit.map{$0.mouth>0.4 ? 0.09*abs(sin(t*9)):0} ?? 0)+Double.random(in:-0.004...0.004,using:&random)
            let yaw=(hit.map{$0.head>0.2 && s%6<2 ? 0.35:0} ?? 0)+Double.random(in:-0.01...0.01,using:&random)
            report.samples.append(Sample(t:t,point:nil,mouth:lost ? nil:mouth,brow:lost ? nil:0,yaw:lost ? nil:yaw,pitch:lost ? nil:0))
            t+=1.0/30
        }
        report.record("No closing check. Eye tracking unknown.")
        report.analyze()
        return report
    }

    static let banner="SAMPLE · every viewer is invented"
    // The number changes with the drawing or the sound, so an older cached film is never paired with new sessions.
    static var home:URL {
        FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("Reverse Angle/Sample study 1")
    }
    struct Visit {
        let folder,film,catalog:URL
        func discard() {try? FileManager.default.removeItem(at:folder)}
    }
    static func visit(in home:URL=home,progress:@escaping @Sendable (Double)->Void={_ in}) async throws -> Visit {
        let files=FileManager.default,movie=home.appendingPathComponent("Sample film.mp4")
        try files.createDirectory(at:home,withIntermediateDirectories:true)
        for old in try files.contentsOfDirectory(at:home,includingPropertiesForKeys:nil) where old.lastPathComponent != movie.lastPathComponent {try? files.removeItem(at:old)}
        if await !whole(movie) {
            let making=home.appendingPathComponent("making-"+UUID().uuidString+".mp4")
            do {try await film(to:making,progress:progress)} catch {try? files.removeItem(at:making);throw error}
            try? files.removeItem(at:movie)
            try files.moveItem(at:making,to:movie)
        }
        try Task.checkCancellation()
        let folder=home.appendingPathComponent("visit-"+UUID().uuidString)
        try files.createDirectory(at:folder,withIntermediateDirectories:true)
        do {return Visit(folder:folder,film:movie,catalog:try library(in:folder,film:movie).file)}
        catch {try? files.removeItem(at:folder);throw error}
    }
    private static func whole(_ movie:URL) async -> Bool {
        guard FileManager.default.fileExists(atPath:movie.path),let length=try? await AVURLAsset(url:movie).load(.duration).seconds else {return false}
        return abs(length-duration)<0.1
    }

    enum FilmError:Error,LocalizedError {
        case encoder(String)
        var errorDescription:String? {
            if case .encoder(let step)=self {return "The sample film could not be made (\(step))."}
            return nil
        }
    }
    static func film(to url:URL,progress:@escaping @Sendable (Double)->Void={_ in}) async throws {
        try? FileManager.default.removeItem(at:url)
        let writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
        let picture=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,
            AVVideoWidthKey:Int(size.width),AVVideoHeightKey:Int(size.height),
            AVVideoCompressionPropertiesKey:[AVVideoAverageBitRateKey:500_000,AVVideoMaxKeyFrameIntervalKey:48]])
        let pixels=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:picture,sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:Int(size.width),kCVPixelBufferHeightKey as String:Int(size.height)])
        let sound=AVAssetWriterInput(mediaType:.audio,outputSettings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:rate,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:64_000])
        picture.expectsMediaDataInRealTime=false;sound.expectsMediaDataInRealTime=false
        writer.add(picture);writer.add(sound)
        guard writer.startWriting() else {throw writer.error ?? FilmError.encoder("start")}
        writer.startSession(atSourceTime:.zero)
        do {
            async let drawn:Void=drawPicture(writer,picture,pixels,progress)
            async let heard:Void=writeSound(writer,sound)
            _=try await (drawn,heard)
        } catch {writer.cancelWriting();throw error}
        await writer.finishWriting()
        guard writer.status == .completed else {throw writer.error ?? FilmError.encoder("finish")}
    }

    private static let rate=24_000
    static func ready(_ writer:AVAssetWriter,_ input:AVAssetWriterInput) async throws {
        try Task.checkCancellation()
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else {throw writer.error ?? FilmError.encoder("stopped")}
            try await Task.sleep(nanoseconds:2_000_000)
        }
    }
    private static func drawPicture(_ writer:AVAssetWriter,_ input:AVAssetWriterInput,_ pixels:AVAssetWriterInputPixelBufferAdaptor,_ progress:@Sendable (Double)->Void) async throws {
        let starts=shotStarts
        var shot=0
        let frames=Int(duration*Double(fps))
        for n in 0..<frames {
            if n%fps==0 {progress(Double(n)/Double(frames))}
            let t=Double(n)/Double(fps)
            while shot+1<starts.count && starts[shot+1]<=t+1e-9 {shot+=1}
            try await ready(writer,input)
            guard let pool=pixels.pixelBufferPool else {throw FilmError.encoder("pool")}
            var buffer:CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil,pool,&buffer)
            guard let buffer else {throw FilmError.encoder("buffer")}
            CVPixelBufferLockBaseAddress(buffer,[])
            if let context=CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:Int(size.width),height:Int(size.height),bitsPerComponent:8,
                bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),space:CGColorSpace(name:CGColorSpace.sRGB)!,
                bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue) {
                draw(context,shot:shot,at:t-starts[shot])
            }
            CVPixelBufferUnlockBaseAddress(buffer,[])
            guard pixels.append(buffer,withPresentationTime:CMTime(value:CMTimeValue(n),timescale:CMTimeScale(fps))) else {throw FilmError.encoder("frame \(n)")}
        }
        input.markAsFinished()
    }
    private static func draw(_ c:CGContext,shot:Int,at t:Double) {
        var random=SeededGenerator(UInt64(90+shot))
        func unit()->Double {Double.random(in:0..<1,using:&random)}
        func tone(_ hue:Double,_ s:Double,_ b:Double)->CGColor {
            let k:(Double)->Double={n in let x=(n+hue*6).truncatingRemainder(dividingBy:6);return b-b*s*max(0,min(min(x,4-x),1))}
            return CGColor(red:k(5),green:k(3),blue:k(1),alpha:1)
        }
        let hue=unit(),dark=shot%3==1,w=size.width,h=size.height
        c.setFillColor(tone(hue,0.55,dark ? 0.16:0.42));c.fill(CGRect(origin:.zero,size:size))
        let horizon=h*(0.25+0.3*unit())
        c.setFillColor(tone(hue+0.08,0.6,dark ? 0.08:0.24));c.fill(CGRect(x:0,y:0,width:w,height:horizon))
        for _ in 0..<Int(3+unit()*5) {
            let bw=w*(0.05+0.13*unit()),bh=h*(0.1+0.35*unit())
            c.setFillColor(tone(hue+0.5*unit(),0.45,dark ? 0.25:0.6))
            c.fill(CGRect(x:w*unit()-bw/2,y:horizon-4,width:bw,height:bh))
        }
        let drift=(unit()-0.5)*w*0.05*t
        for side in 0..<(1+shot%2) {
            let x=w*(side==0 ? 0.3+0.25*unit():0.7)+drift,s=h*(0.16+0.2*unit())
            c.setFillColor(tone(hue+0.45,0.35,0.9))
            c.fillEllipse(in:CGRect(x:x-s*0.28,y:horizon+s*0.75,width:s*0.56,height:s*0.62))
            c.setFillColor(tone(hue+0.45,0.7,0.62))
            c.fillEllipse(in:CGRect(x:x-s*0.55,y:horizon-s*0.45,width:s*1.1,height:s*1.25))
        }
    }
    private static func writeSound(_ writer:AVAssetWriter,_ input:AVAssetWriterInput) async throws {
        var random=SeededGenerator(235)
        let total=Int(duration*Double(rate)),pitches=[220.0,247,294,330,370,440,494,587,659,740,880]
        var wave=[Float](repeating:0,count:total)
        for i in 0..<Int(duration*8) {
            try Task.checkCancellation()
            let start=i*rate/8,f=pitches.randomElement(using:&random)!*(i%4==0 ? 0.5:1)
            let gains=(1...3).map{Double.random(in:0.1...0.6,using:&random)/Double($0)}
            for k in 0..<min(rate/3,total-start) {
                let t=Double(k)/Double(rate),attack=1-exp(-400*t)
                var v=0.0
                for (j,g) in gains.enumerated() {v+=sin(2 * .pi*f*Double(j+1)*t)*g*exp(-t*(8+2*Double(j)))}
                wave[start+k]+=Float(v*attack*0.3)
            }
        }
        var layout=AudioStreamBasicDescription(mSampleRate:Double(rate),mFormatID:kAudioFormatLinearPCM,mFormatFlags:kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked,
            mBytesPerPacket:4,mFramesPerPacket:1,mBytesPerFrame:4,mChannelsPerFrame:1,mBitsPerChannel:32,mReserved:0)
        var format:CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator:nil,asbd:&layout,layoutSize:0,layout:nil,magicCookieSize:0,magicCookie:nil,extensions:nil,formatDescriptionOut:&format)
        guard let format else {throw FilmError.encoder("sound format")}
        var at=0
        while at<total {
            try await ready(writer,input)
            let count=min(rate,total-at),bytes=count*4
            var block:CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:bytes,blockAllocator:nil,customBlockSource:nil,offsetToData:0,dataLength:bytes,flags:kCMBlockBufferAssureMemoryNowFlag,blockBufferOut:&block)
            guard let block else {throw FilmError.encoder("sound block")}
            _=wave.withUnsafeBufferPointer{CMBlockBufferReplaceDataBytes(with:$0.baseAddress!+at,blockBuffer:block,offsetIntoDestination:0,dataLength:bytes)}
            var sample:CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator:nil,dataBuffer:block,formatDescription:format,sampleCount:count,
                presentationTimeStamp:CMTime(value:CMTimeValue(at),timescale:CMTimeScale(rate)),packetDescriptions:nil,sampleBufferOut:&sample)
            guard let sample,input.append(sample) else {throw FilmError.encoder("sound at \(at)")}
            at+=count
        }
        input.markAsFinished()
    }
}
