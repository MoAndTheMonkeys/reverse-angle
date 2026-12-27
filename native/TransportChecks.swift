import Foundation
import AVFoundation
import CoreVideo

@main enum TransportChecks {
    static let rates:[(nominal:Double,ticks:Int64,scale:Int64)]=[(23.976,1001,24_000),(24,1,24),(25,1,25),(29.97,1001,30_000)]
    static func fail(_ ok:Bool,_ message:@autoclosure ()->String,_ failures:inout [String]) {if !ok {failures.append(message())}}

    static func stepping(_ failures:inout [String]) {
        for r in rates {
            for nominal in [r.nominal,Double(Float(Double(r.scale)/Double(r.ticks)))] {
                let frames=FrameRate.measured(nominal),length=7200.0,last=Int((length*Double(r.scale)/Double(r.ticks)).rounded(.up))-1
                let base=Int(r.nominal.rounded())
                for start in [0,100_000] {
                    var t=frames.seconds(start),wrong=0
                    for n in 1...3000 {
                        t=frames.step(t,by:1,length:length)
                        let clock=filmTime(t),frame=Int64(start+n)
                        if CMTimeCompare(clock,CMTime(value:frame*r.ticks,timescale:CMTimeScale(r.scale))) != 0 {wrong+=1}
                        if FilmClock(rate:frames).frame(at:t) != Int(frame) {wrong+=1}
                    }
                    for _ in 1...3000 {t=frames.step(t,by:-1,length:length)}
                    if frames.frame(at:t) != start {wrong+=1}
                    fail(wrong==0,"\(nominal) fps from frame \(start): \(wrong) of 6001 positions miss the exact frame",&failures)
                }
                let second=frames.step(frames.seconds(base*10),by:base,length:length)
                fail(FilmClock(rate:frames).code(at:second)=="00:00:11:00","\(nominal) fps: one second lands on \(FilmClock(rate:frames).code(at:second))",&failures)
                fail(frames.step(0,by:-1,length:length)==0,"\(nominal) fps steps before the first frame",&failures)
                fail(frames.frame(at:frames.step(length,by:1,length:length))==last,"\(nominal) fps steps past the last frame",&failures)
                let mid=frames.seconds(50)+0.4/r.nominal
                fail(frames.frame(at:frames.step(mid,by:-1,length:length))==49 && frames.frame(at:frames.step(mid,by:1,length:length))==51,"\(nominal) fps steps from the middle of a frame",&failures)
            }
        }
        fail(FrameRate.measured(0)==FrameRate(24) && FrameRate.measured(.nan)==FrameRate(24) && FrameRate.measured(59.94).value==60_000.0/1001 && FrameRate.measured(12.5).value==12.5,"unusual rates",&failures)
        fail(filmTime(.nan) == .zero && filmTime(-1) == .zero,"a missing time is the start",&failures)
    }

    static func shuttle(_ failures:inout [String]) {
        let all:ClosedRange<Float> = -8...8
        var rate:Float=0,seen=[Float]()
        for _ in 0..<5 {rate=Shuttle.press(1,from:rate,reach:all);seen.append(rate)}
        fail(seen==[1,2,4,8,8],"L gives \(seen)",&failures)
        fail(Shuttle.press(-1,from:8,reach:all) == -1,"J after L turns round at normal speed",&failures)
        rate=0;seen=[]
        for _ in 0..<5 {rate=Shuttle.press(-1,from:rate,reach:all);seen.append(rate)}
        fail(seen==[-1,-2,-4,-8,-8],"J gives \(seen)",&failures)
        fail(Shuttle.press(1,from:-4,reach:all)==1 && Shuttle.press(0,from:-4,reach:all)==0 && Shuttle.press(0,from:2,reach:all)==0,"L turns round and K stops",&failures)
        fail(Shuttle.press(1,from:2,reach:0...2)==2 && Shuttle.press(-1,from:0,reach:0...2)==0,"a film that cannot reverse stays put",&failures)
    }

    static func stops(_ failures:inout [String]) {
        let times=[40.0,10,25,25]
        fail(Stops.next(after:10,in:times)==25 && Stops.next(after:0,in:times)==10 && Stops.next(after:40,in:times)==nil,"next stop",&failures)
        fail(Stops.previous(before:25,in:times,rolling:false)==10 && Stops.previous(before:10,in:times,rolling:false)==nil,"previous stop",&failures)
        fail(Stops.previous(before:25.4,in:times,rolling:true)==10 && Stops.previous(before:25.4,in:times,rolling:false)==25,"a rolling film can still leave the stop it just passed",&failures)
    }

    static func keys(_ failures:inout [String]) {
        func press(_ key:TransportKey,shift:Bool=false,chord:Bool=false,held:Bool=false,_ focus:KeyFocus = .film)->TransportCommand? {
            TransportCommand(key,shift:shift,chord:chord,held:held,focus:focus)
        }
        let every:[(TransportKey,Bool,TransportCommand)]=[(.space,false,.play),(.left,false,.step(-1)),(.right,false,.step(1)),(.left,true,.jump(-1)),(.right,true,.jump(1)),
            (.letter("j"),false,.shuttle(-1)),(.letter("k"),false,.shuttle(0)),(.letter("l"),false,.shuttle(1)),(.up,false,.previous),(.down,false,.next),
            (.letter("m"),false,.mark),(.letter("M"),false,.mark),(.letter("?"),true,.help)]
        for (key,shift,command) in every {
            fail(press(key,shift:shift)==command,"\(key) gives \(String(describing:press(key,shift:shift)))",&failures)
            fail(press(key,shift:shift,.text)==nil,"\(key) fires while typing",&failures)
            fail(press(key,shift:shift,chord:true)==nil,"Command with \(key) belongs to the system",&failures)
        }
        for key in [TransportKey.space,.left,.right,.up,.down] {fail(press(key,.control)==nil,"\(key) is taken from a focused control",&failures)}
        fail(press(.letter("j"),.control) == .shuttle(-1),"letters still work from a focused control",&failures)
        fail(press(.escape,.text) == .leave && press(.escape)==nil,"Escape leaves a text field",&failures)
        fail(press(.right,held:true) == .step(1) && press(.space,held:true) == .held && press(.letter("l"),held:true) == .held,"holding a key repeats steps only",&failures)
        fail(press(.letter("x"))==nil && press(.letter("m"),shift:true)==nil,"other keys pass through",&failures)
    }

    static func clip(_ url:URL,_ ticks:Int64,_ scale:Int64,_ count:Int) async throws {
        let writer=try AVAssetWriter(outputURL:url,fileType:.mov)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:64,AVVideoHeightKey:64])
        input.mediaTimeScale=CMTimeScale(scale)
        let pixels=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:64,kCVPixelBufferHeightKey as String:64])
        writer.add(input)
        precondition(writer.startWriting())
        writer.startSession(atSourceTime:.zero)
        for n in 0..<count {
            try await SampleStudy.ready(writer,input)
            var buffer:CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil,pixels.pixelBufferPool!,&buffer)
            CVPixelBufferLockBaseAddress(buffer!,[])
            memset(CVPixelBufferGetBaseAddress(buffer!)!,Int32(n*4),CVPixelBufferGetDataSize(buffer!))
            CVPixelBufferUnlockBaseAddress(buffer!,[])
            precondition(pixels.append(buffer!,withPresentationTime:CMTime(value:Int64(n)*ticks,timescale:CMTimeScale(scale))))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime:CMTime(value:Int64(count)*ticks,timescale:CMTimeScale(scale)))
        await writer.finishWriting()
        precondition(writer.status == .completed)
    }
    @MainActor static func film(_ folder:URL,_ failures:inout [String]) async throws {
        for r in rates {
            let url=folder.appendingPathComponent("\(r.nominal).mov")
            try await clip(url,r.ticks,r.scale,60)
            let asset=AVURLAsset(url:url),track=try await asset.loadTracks(withMediaType:.video)[0]
            let frames=FrameRate.measured(Double(try await track.load(.nominalFrameRate))),length=try await asset.load(.duration).seconds
            let images=AVAssetImageGenerator(asset:asset)
            images.requestedTimeToleranceBefore = .zero;images.requestedTimeToleranceAfter = .zero
            var t=0.0,wrong=[Int]()
            for n in 1..<60 {
                t=frames.step(t,by:1,length:length)
                let shown=try await images.image(at:filmTime(t)).actualTime
                if CMTimeCompare(shown,CMTime(value:Int64(n)*r.ticks,timescale:CMTimeScale(r.scale))) != 0 {wrong.append(n)}
            }
            fail(wrong.isEmpty,"\(r.nominal) fps clip shows the wrong picture at steps \(wrong)",&failures)
            fail(frames.step(t,by:1,length:length)==t,"\(r.nominal) fps clip steps past its last picture",&failures)
        }
    }
    final class Spool:Reel {
        let player=AVPlayer()
        var position=0.0,length=0.0
        func cue(_ t:Double) {position=t;player.seek(to:filmTime(t),toleranceBefore:.zero,toleranceAfter:.zero)}
        func toggle() {player.rate != 0 ? player.pause():player.play()}
    }
    @MainActor static func deck(_ folder:URL,_ failures:inout [String]) async throws {
        let reel=Spool(),deck=Deck(reel)
        fail(!deck.perform(.play) && !deck.perform(.shuttle(1)),"nothing plays without a film",&failures)
        reel.length=10
        fail(deck.perform(.step(1)) && deck.perform(.jump(2)) && reel.position==49.0/24,"steps work on the session clock without a film: \(reel.position)",&failures)
        reel.player.isMuted=true
        reel.player.replaceCurrentItem(with:AVPlayerItem(url:folder.appendingPathComponent("25.0.mov")))
        reel.length=60.0/25;reel.position=0
        let deadline=Date().addingTimeInterval(60)
        while !(reel.player.currentItem?.status == .readyToPlay && reel.player.currentItem?.canPlayReverse==true) && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
        fail(deck.perform(.shuttle(1)) && reel.player.rate==1,"L plays",&failures)
        fail(deck.perform(.shuttle(1)) && reel.player.rate==2,"L again doubles the speed",&failures)
        fail(deck.perform(.play) && reel.player.rate==0,"space stops a shuttle",&failures)
        reel.position=1
        fail(deck.perform(.shuttle(-1)) && reel.player.rate == -1,"J plays backward: \(reel.player.rate)",&failures)
        fail(deck.perform(.step(1)) && reel.player.rate==0,"a step stops the film",&failures)
        fail(!deck.perform(.mark) && !deck.perform(.help),"screens answer their own keys",&failures)
        reel.player.replaceCurrentItem(with:nil)
    }

    @MainActor static func main() async throws {
        setvbuf(stdout,nil,_IONBF,0)
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        var failures=[String]()
        stepping(&failures);shuttle(&failures);stops(&failures);keys(&failures)
        try await film(folder,&failures)
        try await deck(folder,&failures)
        for f in failures {print("FAIL",f)}
        precondition(failures.isEmpty,"\(failures.count) transport checks failed")
        print("PASS frame steps at 23.976, 24, 25 and 29.97, shuttle, stops and keys")
    }
}
