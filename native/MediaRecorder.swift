import Foundation
import AVFoundation
import CryptoKit

enum MediaStream:String,Codable,CaseIterable {
    case video,audio
    var type:AVMediaType {self == .video ? .video : .audio}
    var gapLimit:Double {self == .video ? 0.25 : 0.1}
    var tolerance:Int {self == .video ? 0 : 4096}
}

enum MediaError:LocalizedError {
    case busy
    case exists
    case lowStorage(available:Int64,required:Int64)
    case unreadable(String)
    case failed([String])
    var errorDescription:String? {
        switch self {
        case .busy: "Research media is already recording."
        case .exists: "This session folder already holds research media."
        case let .lowStorage(available,required): "Not enough storage for research media: \(available/1_000_000) MB free, \(required/1_000_000) MB required."
        case .unreadable(let file): "\(file) is unreadable."
        case .failed(let reasons): reasons.joined(separator:" ")
        }
    }
}

struct MediaManifest:Codable {
    enum State:String,Codable {case recording,sealed,failed,interrupted}
    enum Status:String,Codable {case open,sealed,failed,interrupted}
    struct Clock:Codable {
        var host:Double
        var uptime:Double
        var wall:Date
        var basis="Segment and gap times are host clock seconds, the timebase of ARFrame.timestamp and capture presentation times."
        static func now()->Clock {Clock(host:CMClockGetTime(CMClockGetHostTimeClock()).seconds,uptime:ProcessInfo.processInfo.systemUptime,wall:Date())}
    }
    struct Segment:Codable {
        var stream:MediaStream
        var index:Int
        var file:String
        var first:Double
        var last:Double
        var samples=0
        var dropped=0
        var status=Status.open
        var duration:Double?
        var readSamples:Int?
        var bytes:Int64?
        var sha256:String?
        var error:String?
        func verifiedFile(in folder:URL)->URL? {
            guard let sha256,let bytes,bytes>0,!file.hasPrefix("."),
                  (file as NSString).lastPathComponent==file else{return nil}
            let url=folder.appendingPathComponent(file)
            guard let values=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
                  values.isRegularFile==true,values.isSymbolicLink==false,
                  values.fileSize.map(Int64.init)==bytes,
                  (try? MediaRecorder.digest(url))==sha256 else{return nil}
            return url
        }
    }
    struct Gap:Codable {
        var stream:MediaStream
        var from:Double
        var to:Double
        var samples:Int
        var reason:String
    }
    var version=1
    var state=State.recording
    var streams:[MediaStream]
    var clock:Clock
    var units="Video samples are frames. Audio samples are PCM frames."
    var segments=[Segment]()
    var gaps=[Gap]()
    var failures=[String]()

    static let file="media.json"
    static func read(_ directory:URL) throws -> MediaManifest {
        let decoder=JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(MediaManifest.self,from:Data(contentsOf:directory.appendingPathComponent(file)))
    }
    func write(_ directory:URL) throws {
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to:directory.appendingPathComponent(MediaManifest.file),options:.atomic)
    }
}

final class MediaRecorder {
    struct Limits {
        var segment=60.0
        var pending=4
        var start:Int64
        var keep:Int64
        var spaceCheck=5.0
        var audioPackets=512
        var audioBytes=4<<20
        static func defaults(video:Bool)->Limits {video ? Limits(start:1<<30,keep:256<<20) : Limits(start:256<<20,keep:64<<20)}
    }
    struct Inspection {
        var duration:Double?
        var samples:Int?
        var bytes:Int64?
        var sha256:String?
        var error:String?
    }
    private final class Lane {
        let stream:MediaStream
        var writer:AVAssetWriter?
        var input:AVAssetWriterInput?
        var segment:Int?
        var seen:Double?
        var written:Double?
        var end=0.0
        var stopped=false
        var failures=0
        init(_ stream:MediaStream){self.stream=stream}
    }

    let directory:URL
    let streams:Set<MediaStream>
    var failed:((String)->Void)?
    private let limits:Limits
    private let space:()->Int64
    private let queue=DispatchQueue(label:"reverse-angle.media"),disk=DispatchQueue(label:"reverse-angle.media.disk")
    private let lock=NSLock()
    private var pending=[MediaStream:Int]()
    private var audioBytes=0
    private var lanes=[MediaStream:Lane]()
    private var manifest:MediaManifest
    private let group=DispatchGroup()
    private var closing=false
    private var unsaved=false
    private var checked = -Double.infinity
    private var asking=false

    init(directory:URL,video:Bool,audio:Bool,limits:Limits?=nil,space:(()->Int64)?=nil) throws {
        let chosen=MediaStream.allCases.filter{$0 == .video ? video : audio}
        guard !chosen.isEmpty else {throw MediaError.failed(["No research media stream was chosen."])}
        guard !FileManager.default.fileExists(atPath:directory.appendingPathComponent(MediaManifest.file).path) else {throw MediaError.exists}
        let limits=limits ?? .defaults(video:video)
        let space=space ?? {MediaRecorder.freeSpace(near:directory)}
        let free=space()
        guard free>=limits.start else {throw MediaError.lowStorage(available:free,required:limits.start)}
        self.directory=directory
        self.limits=limits
        self.space=space
        streams=Set(chosen)
        manifest=MediaManifest(streams:chosen,clock:.now())
        for stream in chosen {lanes[stream]=Lane(stream)}
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try manifest.write(directory)
    }

    func append(_ sample:CMSampleBuffer,_ stream:MediaStream){
        guard streams.contains(stream) else{return}
        let t=CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let bytes=stream == .audio ? CMSampleBufferGetDataBuffer(sample).map(CMBlockBufferGetDataLength) ?? 0:0
        let admitted=lock.withLock {
            let room=stream == .video ? pending[stream,default:0]<limits.pending
                :pending[stream,default:0]<limits.audioPackets && audioBytes+bytes<=limits.audioBytes
            if room {pending[stream,default:0]+=1;audioBytes+=bytes}
            return room
        }
        guard admitted else {dropped(stream,at:t,reason:"queue full");return}
        queue.async{ [self] in
            write(sample,stream,t)
            lock.withLock{pending[stream,default:1]-=1;audioBytes-=bytes}
        }
    }

    func append(pixels:CVPixelBuffer,at time:CMTime){
        guard streams.contains(.video) else{return}
        var format:CMVideoFormatDescription?
        var timing=CMSampleTimingInfo(duration:.invalid,presentationTimeStamp:time,decodeTimeStamp:.invalid)
        var sample:CMSampleBuffer?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator:nil,imageBuffer:pixels,formatDescriptionOut:&format)==noErr,let format,
              CMSampleBufferCreateReadyWithImageBuffer(allocator:nil,imageBuffer:pixels,formatDescription:format,sampleTiming:&timing,sampleBufferOut:&sample)==noErr,
              let sample
        else {dropped(.video,at:time.seconds,reason:"frame not wrappable");return}
        append(sample,.video)
    }

    func dropped(_ stream:MediaStream,at t:Double,reason:String){
        guard streams.contains(stream) else{return}
        queue.async{ [self] in drop(stream,t,reason)}
    }

    func fail(_ stream:MediaStream,_ reason:String){
        guard streams.contains(stream) else{return}
        queue.async{ [self] in if !closing,let lane=lanes[stream] {stop(lane,reason)}}
    }

    func finish(_ completion:@escaping (Result<MediaManifest,Error>)->Void){
        queue.async{ [self] in
            if !closing {closing=true;lanes.values.forEach{seal($0)}}
            group.notify(queue:queue){ [self] in
                if manifest.state == .recording {
                    for stream in manifest.streams where !manifest.segments.contains(where:{$0.stream==stream && $0.status == .sealed}) {
                        manifest.failures.append("No readable \(stream.rawValue) was recorded.")
                    }
                    manifest.state=manifest.failures.isEmpty ? .sealed : .failed
                    save()
                }
                disk.async{ [self] in queue.async{ [self] in
                    if unsaved {manifest.state = .failed}
                    let result=manifest
                    DispatchQueue.main.async{completion(result.state == .sealed ? .success(result) : .failure(MediaError.failed(result.failures)))}
                }}
            }
        }
    }

    static func recover(_ directory:URL) async throws -> MediaManifest {
        var manifest=try MediaManifest.read(directory)
        guard manifest.state == .recording else {return manifest}
        for i in manifest.segments.indices where manifest.segments[i].status == .open {
            let segment=manifest.segments[i]
            let file=directory.appendingPathComponent(segment.file)
            guard !segment.file.hasPrefix("."),(segment.file as NSString).lastPathComponent==segment.file,
                  (try? file.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink)==false else {
                manifest.segments[i].status = .failed
                manifest.segments[i].error="Invalid or missing media segment."
                continue
            }
            let found=await inspect(file,segment.stream)
            manifest.segments[i].duration=found.duration
            manifest.segments[i].readSamples=found.samples
            manifest.segments[i].bytes=found.bytes
            manifest.segments[i].sha256=found.sha256
            if let read=found.samples,read>0 {
                manifest.segments[i].status = .interrupted
                manifest.segments[i].samples=read
                manifest.segments[i].last=segment.first+(found.duration ?? 0)
            } else {
                manifest.segments[i].status = .failed
                manifest.segments[i].error=found.error ?? "No samples survived."
            }
        }
        manifest.state = .interrupted
        manifest.failures.append("Recording was interrupted before it was sealed.")
        try manifest.write(directory)
        return manifest
    }

    static func inspect(_ url:URL,_ stream:MediaStream) async -> Inspection {
        var found=Inspection()
        guard FileManager.default.fileExists(atPath:url.path) else {found.error="File missing.";return found}
        found.bytes=(try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize).map{Int64($0)}
        do {
            found.sha256=try digest(url)
            let asset=AVURLAsset(url:url)
            guard let track=try await asset.loadTracks(withMediaType:stream.type).first else {throw MediaError.unreadable(url.lastPathComponent)}
            found.duration=try await asset.load(.duration).seconds
            let reader=try AVAssetReader(asset:asset)
            let output=AVAssetReaderTrackOutput(track:track,outputSettings:stream == .audio ? [AVFormatIDKey:kAudioFormatLinearPCM] : nil)
            reader.add(output)
            guard reader.startReading() else {throw reader.error ?? MediaError.unreadable(url.lastPathComponent)}
            var count=0
            while let sample=output.copyNextSampleBuffer() {count+=CMSampleBufferGetNumSamples(sample)}
            if reader.status == .failed {throw reader.error ?? MediaError.unreadable(url.lastPathComponent)}
            found.samples=count
        } catch {found.error=error.localizedDescription}
        return found
    }

    static func digest(_ url:URL) throws -> String {
        let handle=try FileHandle(forReadingFrom:url)
        defer {try? handle.close()}
        var hash=SHA256()
        while try autoreleasepool(invoking:{
            guard let chunk=try handle.read(upToCount:1<<20),!chunk.isEmpty else {return false}
            hash.update(data:chunk)
            return true
        }) {}
        return hash.finalize().map{String(format:"%02x",$0)}.joined()
    }

    static func freeSpace(near url:URL)->Int64 {
        var probe=url
        while !FileManager.default.fileExists(atPath:probe.path),probe.pathComponents.count>1 {probe.deleteLastPathComponent()}
        let values=try? probe.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey,.volumeAvailableCapacityKey])
        if let important=values?.volumeAvailableCapacityForImportantUsage,important>0 {return important}
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }

    private func write(_ sample:CMSampleBuffer,_ stream:MediaStream,_ t:Double){
        guard !closing,let lane=lanes[stream],!lane.stopped else{return}
        if let written=lane.written,t<=written {drop(stream,t,"timestamp out of order");return}
        if t-checked>=limits.spaceCheck {
            checked=t
            askForSpace()
            save()
        }
        if let s=lane.segment,t-manifest.segments[s].first>=limits.segment {seal(lane)}
        if lane.writer==nil {
            do {try open(lane,sample,t)} catch {broke(lane,t,error);return}
        }
        guard let writer=lane.writer,let input=lane.input,let s=lane.segment else{return}
        if let seen=lane.seen,t-seen>stream.gapLimit {gap(stream,seen,t,0,"timestamp jump")}
        guard input.isReadyForMoreMediaData else {drop(stream,t,"encoder busy");return}
        guard input.append(sample) else {broke(lane,t,writer.error ?? MediaError.unreadable(manifest.segments[s].file));return}
        let duration=CMSampleBufferGetDuration(sample).seconds
        let step=duration.isFinite && duration>0 ? duration : max(t-(lane.seen ?? t),0)
        manifest.segments[s].samples+=stream == .audio ? CMSampleBufferGetNumSamples(sample) : 1
        manifest.segments[s].last=t
        lane.end=t+step
        lane.seen=t
        lane.written=t
        lane.failures=0
    }

    // macOS can take seconds to answer, and frames wait here for a tenth of one.
    private func askForSpace(){
        guard !asking else{return}
        asking=true
        DispatchQueue.global(qos:.utility).async{ [self] in
            let free=space()
            queue.async{ [self] in
                asking=false
                guard !closing,free<limits.keep else{return}
                let reason="Research media stopped with \(free/1_000_000) MB free, below the \(limits.keep/1_000_000) MB reserve."
                lanes.values.forEach{stop($0,reason)}
            }
        }
    }

    private func open(_ lane:Lane,_ sample:CMSampleBuffer,_ t:Double) throws {
        let index=manifest.segments.filter{$0.stream==lane.stream}.count
        let file=String(format:"%@-%04d.mov",lane.stream.rawValue,index)
        manifest.segments.append(.init(stream:lane.stream,index:index,file:file,first:t,last:t))
        lane.segment=manifest.segments.count-1
        lane.end=t
        let writer=try AVAssetWriter(outputURL:directory.appendingPathComponent(file),fileType:.mov)
        writer.movieFragmentInterval=CMTime(seconds:1,preferredTimescale:600)
        let format=CMSampleBufferGetFormatDescription(sample)
        let input=AVAssetWriterInput(mediaType:lane.stream.type,outputSettings:settings(lane.stream,format),sourceFormatHint:format)
        input.expectsMediaDataInRealTime=true
        guard writer.canAdd(input) else {throw MediaError.unreadable(file)}
        writer.add(input)
        guard writer.startWriting() else {throw writer.error ?? MediaError.unreadable(file)}
        writer.startSession(atSourceTime:CMSampleBufferGetPresentationTimeStamp(sample))
        lane.writer=writer
        lane.input=input
        save()
    }

    private func settings(_ stream:MediaStream,_ format:CMFormatDescription?)->[String:Any] {
        if stream == .video {
            let size=format.map{CMVideoFormatDescriptionGetDimensions($0)} ?? CMVideoDimensions(width:1280,height:720)
            return [AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:Int(size.width),AVVideoHeightKey:Int(size.height),
                    AVVideoCompressionPropertiesKey:[AVVideoAverageBitRateKey:4_000_000,AVVideoMaxKeyFrameIntervalDurationKey:1,
                                                     AVVideoAllowFrameReorderingKey:false,AVVideoExpectedSourceFrameRateKey:30]]
        }
        let source=format.flatMap{CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee}
        let channels=min(max(Int(source?.mChannelsPerFrame ?? 1),1),2)
        let rate=min(source?.mSampleRate ?? 48000,48000)
        return [AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:rate,AVNumberOfChannelsKey:channels,AVEncoderBitRateKey:channels*96000]
    }

    private func seal(_ lane:Lane){
        guard let s=lane.segment else{return}
        let writer=lane.writer,input=lane.input,end=lane.end
        lane.writer=nil;lane.input=nil;lane.segment=nil
        let url=directory.appendingPathComponent(manifest.segments[s].file),stream=lane.stream
        group.enter()
        let inspectAndSettle={ [self] in
            let writerProblem=writer.flatMap{$0.status == .completed ? nil : ($0.error?.localizedDescription ?? "Writer did not complete.")}
            Task {
                let found=await MediaRecorder.inspect(url,stream)
                let completion=DispatchWorkItem { [self] in
                    settle(s,found,writerProblem)
                    group.leave()
                }
                queue.async(execute:completion)
            }
        }
        guard let writer,writer.status == .writing else {inspectAndSettle();return}
        input?.markAsFinished()
        if end>manifest.segments[s].first {writer.endSession(atSourceTime:CMTime(seconds:end,preferredTimescale:1_000_000_000))}
        writer.finishWriting(completionHandler:inspectAndSettle)
    }

    private func settle(_ s:Int,_ found:Inspection,_ writerProblem:String?){
        var segment=manifest.segments[s]
        segment.duration=found.duration
        segment.readSamples=found.samples
        segment.bytes=found.bytes
        segment.sha256=found.sha256
        var problem=segment.error ?? writerProblem ?? found.error
        if problem==nil,let read=found.samples,abs(read-segment.samples)>segment.stream.tolerance {problem="Reopened \(read) of \(segment.samples) samples."}
        if problem==nil,segment.samples==0 {problem="No samples written."}
        let fresh=segment.error==nil
        segment.status=problem==nil ? .sealed : .failed
        segment.error=problem
        manifest.segments[s]=segment
        if let problem,fresh {report("\(segment.file): \(problem)")} else {save()}
    }

    private func broke(_ lane:Lane,_ t:Double,_ error:Error){
        let reason="\(lane.stream.rawValue) writer failed: \(error.localizedDescription)"
        lane.failures+=1
        if let s=lane.segment {manifest.segments[s].error=reason}
        seal(lane)
        gap(lane.stream,t,t,1,"writer failed")
        lane.seen=t
        report(reason)
        if lane.failures>=3 {stop(lane,"\(lane.stream.rawValue) recording stopped after repeated writer failures.")}
    }

    private func stop(_ lane:Lane,_ reason:String){
        guard !lane.stopped else{return}
        lane.stopped=true
        seal(lane)
        report("\(lane.stream.rawValue): \(reason)")
    }

    private func drop(_ stream:MediaStream,_ t:Double,_ reason:String){
        guard !closing,let lane=lanes[stream] else{return}
        if let s=lane.segment {manifest.segments[s].dropped+=1}
        gap(stream,t,t,1,reason)
        lane.seen=max(lane.seen ?? t,t)
    }

    private func gap(_ stream:MediaStream,_ from:Double,_ to:Double,_ samples:Int,_ reason:String){
        if let i=manifest.gaps.lastIndex(where:{$0.stream==stream}),manifest.gaps[i].reason==reason,from-manifest.gaps[i].to<=1 {
            manifest.gaps[i].to=max(manifest.gaps[i].to,to)
            manifest.gaps[i].samples+=samples
        } else {
            manifest.gaps.append(.init(stream:stream,from:from,to:to,samples:samples,reason:reason))
        }
    }

    private func report(_ reason:String){
        manifest.failures.append(reason)
        notify(reason)
        save()
    }

    private func notify(_ reason:String){
        let failed=failed
        DispatchQueue.main.async{failed?(reason)}
    }

    private func save(){
        let current=manifest
        disk.async{ [self] in
            do {try current.write(directory)} catch {
                queue.async{ [self] in
                    guard !unsaved else{return}
                    unsaved=true
                    let reason="Media manifest could not be saved: \(error.localizedDescription)"
                    manifest.failures.append(reason)
                    notify(reason)
                }
            }
        }
    }
}

final class MediaTap {
    var failed:((String)->Void)?
    private let lock=NSLock()
    private var recorder:MediaRecorder?
    private var current:MediaRecorder? {lock.lock();defer{lock.unlock()};return recorder}
    var audio:Bool {current?.streams.contains(.audio) ?? false}

    func prepare(in directory:URL,video:Bool,audio:Bool,limits:MediaRecorder.Limits?=nil,space:(()->Int64)?=nil) throws {
        guard current==nil else {throw MediaError.busy}
        guard video || audio else{return}
        let made=try MediaRecorder(directory:directory,video:video,audio:audio,limits:limits,space:space)
        made.failed={ [weak self] in self?.failed?($0)}
        lock.lock();recorder=made;lock.unlock()
    }

    func finish(_ completion:@escaping (Result<Void,Error>)->Void){
        guard let made=current else {DispatchQueue.main.async{completion(.success(()))};return}
        made.finish{ [weak self] result in
            if let self {self.lock.lock();if self.recorder===made {self.recorder=nil};self.lock.unlock()}
            completion(result.map{_ in ()})
        }
    }

    func append(_ sample:CMSampleBuffer,_ stream:MediaStream){current?.append(sample,stream)}
    func append(pixels:CVPixelBuffer,at time:CMTime){current?.append(pixels:pixels,at:time)}
    func dropped(_ stream:MediaStream,at t:Double,reason:String){current?.dropped(stream,at:t,reason:reason)}
    func fail(_ stream:MediaStream,_ reason:String){current?.fail(stream,reason)}
}

protocol MediaCapturing:AnyObject {
    var tap:MediaTap {get}
}

extension MediaCapturing {
    var mediaFailed:((String)->Void)? {
        get {tap.failed}
        set {tap.failed=newValue}
    }
    func prepareMedia(in directory:URL,video:Bool,audio:Bool) throws {try tap.prepare(in:directory,video:video,audio:audio)}
    func finishMedia(_ completion:@escaping (Result<Void,Error>)->Void){tap.finish(completion)}
}
