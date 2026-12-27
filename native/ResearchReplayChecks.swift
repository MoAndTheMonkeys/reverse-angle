import Foundation
import AVFoundation

@main enum ResearchReplayChecks {
    static func writeVideo(_ url:URL,seconds:Int) async throws {
        let writer=try AVAssetWriter(outputURL:url,fileType:.mov)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:64,AVVideoHeightKey:64])
        input.expectsMediaDataInRealTime=false
        let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:nil)
        writer.add(input)
        precondition(writer.startWriting(),"video writer starts")
        writer.startSession(atSourceTime:.zero)
        for i in 0...(seconds*2) {
            try await SampleStudy.ready(writer,input)
            var pixels:CVPixelBuffer?
            CVPixelBufferCreate(nil,64,64,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey as String:[:]] as CFDictionary,&pixels)
            precondition(adaptor.append(pixels!,withPresentationTime:CMTime(value:CMTimeValue(i),timescale:2)),"video frame appended")
        }
        input.markAsFinished()
        await writer.finishWriting()
        precondition(writer.status == .completed,"video written")
    }
    static func writeAudio(_ url:URL,seconds:Int) throws {
        let format=AVAudioFormat(standardFormatWithSampleRate:8000,channels:1)!
        let file=try AVAudioFile(forWriting:url,settings:format.settings)
        let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(8000*seconds))!
        buffer.frameLength=buffer.frameCapacity
        try file.write(from:buffer)
    }
    static func sealed(_ folder:URL,_ stream:MediaStream,_ index:Int,_ file:String,_ first:Double,_ last:Double) throws -> MediaManifest.Segment {
        let data=try Data(contentsOf:folder.appendingPathComponent(file))
        return MediaManifest.Segment(stream:stream,index:index,file:file,first:first,last:last,samples:1,status:.sealed,
                                     duration:last-first,readSamples:1,bytes:Int64(data.count),sha256:digest(data))
    }
    static func near(_ a:Double,_ b:Double)->Bool {abs(a-b)<0.01}
    static func located(_ value:Mapped<ReplayPlan.Located>,_ file:String,_ offset:Double)->Bool {
        guard case .known(let at)=value else{return false}
        return at.file.lastPathComponent==file && near(at.offset,offset)
    }
    static func time(_ value:Mapped<Double>,_ expected:Double)->Bool {
        guard case .known(let t)=value else{return false}
        return near(t,expected)
    }

    @MainActor static func main() async throws {
        let scratch=URL(fileURLWithPath:CommandLine.arguments[1])
        let store=SessionStore(root:scratch.appendingPathComponent("store"),reserve:0)
        var report=Report(id:UUID(),title:"Replay",camera:"Synthetic")
        report.duration=24
        let recorder=try store.open(Manifest(id:report.id,video:true,audio:true,camera:true,header:report))
        func anchor(_ clock:Double,_ media:Double) {recorder.append(.anchor(Anchor(clock:clock,media:media)),at:clock)}
        func event(_ clock:Double,_ name:String) {recorder.append(.event(Event(clock:clock,name:name)),at:clock)}
        event(9.5,"play")
        for k in 0...10 {anchor(10+Double(k),Double(k))}
        event(20.4,"pause")
        event(30.0,"resume")
        for k in 11...21 {anchor(19.6+Double(k),Double(k))}
        for k in 5...7 {anchor(36.6+Double(k),Double(k))}
        recorder.flush()

        let folder=recorder.folder
        try await writeVideo(folder.appendingPathComponent("video-0001.mov"),seconds:10)
        try await writeVideo(folder.appendingPathComponent("video-0002.mov"),seconds:25)
        try writeAudio(folder.appendingPathComponent("audio-0001.caf"),seconds:36)
        var media=MediaManifest(state:.sealed,streams:[.video,.audio],clock:.init(host:1000,uptime:0,wall:Date()))
        media.segments=[try sealed(folder,.video,1,"video-0001.mov",1009,1019),
                        try sealed(folder,.video,2,"video-0002.mov",1020,1045),
                        try sealed(folder,.audio,1,"audio-0001.caf",1009,1045)]
        media.gaps=[.init(stream:.video,from:1013,to:1014,samples:2,reason:"queue full")]
        try media.write(folder)
        let receipt=try recorder.sealNow(report)
        store.ended(report.id)
        precondition(receipt.damaged.isEmpty,"synthetic session sealed cleanly: \(receipt.damaged)")

        let master=scratch.appendingPathComponent("master.mov")
        try await writeVideo(master,seconds:2)
        let other=scratch.appendingPathComponent("other.mov")
        try await writeVideo(other,seconds:3)
        let signature=try identity(master)
        let session=store.layout(report.id).folder

        do {_ = try ReplayPlan.open(folder:session,master:other,signature:signature);preconditionFailure("a different master is refused")}
        catch ReplayRefusal.wrongMaster {}
        do {_ = try ReplayPlan.open(folder:session,master:master,signature:nil);preconditionFailure("an unsigned screening is refused")}
        catch ReplayRefusal.unsigned {}
        let bare=scratch.appendingPathComponent("bare")
        try FileManager.default.createDirectory(at:bare,withIntermediateDirectories:true)
        do {_ = try ReplayPlan.open(folder:bare,master:master,signature:signature);preconditionFailure("a session without viewer media is refused")}
        catch ReplayRefusal.noViewerMedia {}

        let plan=try ReplayPlan.open(folder:session,master:master,signature:signature)
        let map=plan.map
        precondition(time(map.movie(host:1015),5),"steady playback maps the recorder clock to the film")
        precondition(time(map.movie(host:1042.1),5.5),"a second viewing still maps forward")
        precondition(map.movie(host:1025) == .unknown(.paused),"a pause is unknown, not interpolated")
        precondition(map.movie(host:1041) == .unknown(.discontinuity),"a jump between anchors is unknown")
        precondition(map.movie(host:1005) == .unknown(.unanchored),"before the first anchor is unknown")
        precondition(time(map.host(movie:2.5),1012.5),"the film maps back to the recorder clock")
        precondition(map.host(movie:10.5) == .unknown(.paused),"film time inside a pause is refused")
        precondition(map.host(movie:6) == .unknown(.ambiguous),"film time watched twice is ambiguous")
        precondition(map.host(movie:21.5) == .unknown(.unanchored),"film time after the last anchor is unknown")
        precondition(map.host(movie:-1) == .unknown(.unanchored),"negative film time is unknown")

        let segment=ObservationAnalysis.Segment(name:"video-0001.mov",hostStart:1009,duration:10,sampleInterval:0.5,coverage:.init(),unknown:[],events:[],failure:nil)
        let seen=ObservationAnalysis.Event(kind:.faceAbsent,start:6,end:8,evidence:.init(start:6,end:8),samples:4,confidence:nil,rule:"synthetic")
        guard case .known(let span)=map.movie(seen,in:segment) else{preconditionFailure("an observation event inside playback maps to film time")}
        precondition(near(span.lowerBound,5) && near(span.upperBound,7),"an observation event maps both ends to the film")
        let across=ObservationAnalysis.Event(kind:.faceAbsent,start:8,end:25,evidence:.init(start:8,end:25),samples:34,confidence:nil,rule:"synthetic")
        precondition(map.movie(across,in:segment) == .unknown(.paused),"an observation event crossing a pause is refused")

        let early=plan.cue(movie:2.5)
        precondition(located(early.video,"video-0001.mov",3.5) && located(early.audio,"audio-0001.caf",3.5),"both streams located in the first segment")
        let dropped=plan.cue(movie:3.5)
        precondition(dropped.video == .unknown(.mediaGap) && located(dropped.audio,"audio-0001.caf",4.5),"a video gap is labelled while audio stays playable")
        let later=plan.cue(movie:15)
        precondition(located(later.video,"video-0002.mov",14.6) && located(later.audio,"audio-0001.caf",25.6),"the second video segment is selected")
        precondition(plan.cue(movie:10.5).video == .unknown(.paused) && plan.cue(movie:10.5).audio == .unknown(.paused),"a paused interval has no viewer media")
        precondition(plan.cue(movie:6).audio == .unknown(.ambiguous),"an ambiguous interval has no viewer media")
        for value in [later.video,later.audio] {
            guard case .known(let at)=value else{continue}
            let length=try await AVURLAsset(url:at.file).load(.duration).seconds
            precondition(length>=at.offset,"the located offset lies inside the real segment \(at.file.lastPathComponent)")
        }

        var broken=media
        broken.segments[1].last=1038
        broken.segments.append(.init(stream:.video,index:3,file:"video-0003.mov",first:1038,last:1045,status:.failed))
        let partial=ReplayPlan(entries:store.layout(report.id).read().entries,media:broken,folder:session)
        precondition(partial.cue(movie:20.5).video == .unknown(.noMedia) && located(partial.cue(movie:20.5).audio,"audio-0001.caf",31.1),"a failed segment is never played")

        var listening=media
        listening.streams=[.audio]
        listening.segments=listening.segments.filter{$0.stream == .audio}
        let audioOnly=ReplayPlan(entries:store.layout(report.id).read().entries,media:listening,folder:session)
        precondition(audioOnly.cue(movie:2.5).video == .unknown(.notRecorded) && located(audioOnly.cue(movie:2.5).audio,"audio-0001.caf",3.5),"audio-only sessions replay sound")

        let deck=ReplayDeck(plan)
        precondition(deck.audio.isMuted && !deck.viewerSound,"viewer sound starts off")
        deck.viewerSound=true
        precondition(!deck.audio.isMuted,"the operator can turn viewer sound on")
        deck.follow(movie:2.5,playing:false)
        precondition((deck.video.currentItem?.asset as? AVURLAsset)?.url.lastPathComponent=="video-0001.mov","the deck loads the located video segment")
        precondition((deck.audio.currentItem?.asset as? AVURLAsset)?.url.lastPathComponent=="audio-0001.caf","the deck loads the located audio segment")
        deck.follow(movie:15,playing:true)
        precondition((deck.video.currentItem?.asset as? AVURLAsset)?.url.lastPathComponent=="video-0002.mov","the deck switches segments")
        deck.follow(movie:10.5,playing:true)
        precondition(deck.cue?.video == .unknown(.paused) && deck.video.rate==0 && deck.audio.rate==0,"the deck stops viewer media in an unknown interval")
        deck.stop()
        deck.follow(movie:2.5,playing:true)
        precondition(deck.video.currentItem==nil && deck.audio.currentItem==nil && deck.video.rate==0 && deck.audio.rate==0,"no playback after leaving")
        print("RESEARCH_REPLAY_OK")
    }
}
