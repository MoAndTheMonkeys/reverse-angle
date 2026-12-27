import Foundation
import AVFoundation

struct FrameRate:Codable,Hashable {
    let frames,seconds:Int
    init(_ frames:Int,_ seconds:Int=1) {self.frames=frames;self.seconds=seconds}
    static let standard=[FrameRate(24000,1001),FrameRate(24),FrameRate(25),FrameRate(30000,1001),FrameRate(30),FrameRate(50),FrameRate(60000,1001),FrameRate(60)]
    static func nearest(_ nominal:Double)->FrameRate? {
        standard.min{abs($0.value-nominal)<abs($1.value-nominal)}.flatMap{abs($0.value-nominal)<$0.value*0.003 ? $0:nil}
    }
    // A film at a rate outside the standard list still steps one of its own frames at a time.
    static func measured(_ nominal:Double)->FrameRate {
        guard nominal.isFinite,nominal>0 else {return FrameRate(24)}
        return nearest(nominal) ?? FrameRate(max(1,Int((nominal*1000).rounded())),1000)
    }
    // A paused player reports 1/600 s steps and saved review times are rounded to a millisecond. Both can fall just before the frame they name.
    static let slack=0.001
    var value:Double {Double(frames)/Double(seconds)}
    func frame(at t:Double)->Int {t.isFinite ? Int(((max(0,t)+Self.slack)*value).rounded(.down)):0}
    func seconds(_ frame:Int)->Double {Double(frame*seconds)/Double(frames)}
    var base:Int {(frames+seconds-1)/seconds}
    var fractional:Bool {seconds != 1}
    var dropsAllowed:Bool {fractional && base%30==0}
    var name:String {fractional ? String(format:"%.3f",value).replacingOccurrences(of:"0$",with:"",options:.regularExpression):String(frames)}
}

struct FilmClock:Codable,Equatable {
    let rate:FrameRate
    let start:Int
    let drop:Bool
    init(rate:FrameRate=FrameRate(24),start:Int=0,drop:Bool=false) {
        self.rate=rate
        self.drop=drop && rate.dropsAllowed
        let day=FilmClock.day(rate,self.drop)
        self.start=((start%day)+day)%day
    }
    init?(rate:FrameRate,starting label:String,drop:Bool) {
        let zero=FilmClock(rate:rate,drop:drop)
        guard let start=zero.number(label) else {return nil}
        self.init(rate:rate,start:start,drop:drop)
    }
    var valid:Bool {FrameRate.standard.contains(rate) && self==FilmClock(rate:rate,start:start,drop:drop)}

    func frame(at seconds:Double)->Int {rate.frame(at:seconds)}
    func seconds(_ frame:Int)->Double {rate.seconds(frame)}
    func code(at seconds:Double)->String {label(frame(at:seconds))}
    func second(at seconds:Double)->String {String(label(frame(at:seconds),colons:true).prefix(8))}
    func label(_ frame:Int,colons:Bool=false)->String {
        let (h,m,s,f)=digits(start+frame),mark=drop && !colons ? ";":":"
        return String(format:"%02d%@%02d%@%02d%@%02d",h,mark,m,mark,s,mark,f)
    }
    var elapsed:FilmClock {FilmClock(rate:rate)}
    var pace:String {rate.name+" fps"+(rate.dropsAllowed ? drop ? " drop-frame":" non-drop":"")}
    var summary:String {label(0)+" · "+pace}

    // SMPTE ST 12-1: drop-frame skips 2 labels at 30 and 4 at 60 each minute, except every tenth minute.
    private static func day(_ rate:FrameRate,_ drop:Bool)->Int {(rate.base*600-(drop ? 9*(rate.base/15):0))*144}
    func digits(_ number:Int)->(Int,Int,Int,Int) {
        let base=rate.base,day=FilmClock.day(rate,drop)
        var n=((number%day)+day)%day
        if drop {
            let skipped=base/15,minute=base*60-skipped,ten=base*600-9*skipped
            let rest=n%ten
            n+=9*skipped*(n/ten)+(rest>=skipped ? skipped*((rest-skipped)/minute):0)
        }
        return (n/(base*3600)%24,n/(base*60)%60,n/base%60,n%base)
    }
    func number(_ h:Int,_ m:Int,_ s:Int,_ f:Int)->Int? {
        let base=rate.base,skipped=drop ? base/15:0,minutes=h*60+m
        guard (0..<24).contains(h),(0..<60).contains(m),(0..<60).contains(s),(0..<base).contains(f),s>0 || m%10==0 || f>=skipped else {return nil}
        return (minutes*60+s)*base+f-skipped*(minutes-minutes/10)
    }
    func number(_ label:String)->Int? {
        let text=label.trimmingCharacters(in:.whitespaces)
        var parts=text.split(omittingEmptySubsequences:false){":;.,".contains($0)}.map(String.init)
        if parts.count==1,text.count==8 {parts=stride(from:0,to:8,by:2).map{String(text.dropFirst($0).prefix(2))}}
        let values=parts.compactMap{(1...2).contains($0.count) && $0.allSatisfy(\.isNumber) ? Int($0):nil}
        guard parts.count==4,values.count==4 else {return nil}
        return number(values[0],values[1],values[2],values[3])
    }
}

struct FileTimecode {
    let number:Int
    let step:Double
    let quanta:Int
    let drop:Bool
    var seconds:Double {Double(number)*step}

    static func read(_ asset:AVAsset) async throws -> FileTimecode? {
        guard let track=try await asset.loadTracks(withMediaType:.timecode).first,
              let format=try await track.load(.formatDescriptions).first else {return nil}
        let reader=try AVAssetReader(asset:asset)
        let output=AVAssetReaderTrackOutput(track:track,outputSettings:nil)
        reader.add(output)
        defer {reader.cancelReading()}
        guard reader.startReading() else {return nil}
        var next=output.copyNextSampleBuffer()
        while let sample=next,CMSampleBufferGetDataBuffer(sample)==nil {next=output.copyNextSampleBuffer()}
        guard let sample=next,let block=CMSampleBufferGetDataBuffer(sample) else {return nil}
        let number:Int
        if CMFormatDescriptionGetMediaSubType(format)==kCMTimeCodeFormatType_TimeCode64 {
            var raw=Int64(0)
            guard CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:8,destination:&raw)==kCMBlockBufferNoErr else {return nil}
            number=Int(Int64(bigEndian:raw))
        }else{
            var raw=Int32(0)
            guard CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:4,destination:&raw)==kCMBlockBufferNoErr else {return nil}
            number=Int(Int32(bigEndian:raw))
        }
        return FileTimecode(number:number,step:CMTimeCodeFormatDescriptionGetFrameDuration(format).seconds,
            quanta:Int(CMTimeCodeFormatDescriptionGetFrameQuanta(format)),drop:CMTimeCodeFormatDescriptionGetTimeCodeFlags(format)&kCMTimeCodeFlag_DropFrame != 0)
    }
    func clock(_ rate:FrameRate)->FilmClock? {
        guard number>=0,quanta>0,rate.base%quanta==0 else {return nil}
        return FilmClock(rate:rate,start:number*(rate.base/quanta),drop:drop)
    }
}

struct FilmTiming {
    var rate:FrameRate?
    var file:FilmClock?
    var nominal=0.0

    static func read(_ asset:AVAsset) async throws -> FilmTiming {
        guard let track=try await asset.loadTracks(withMediaType:.video).first else {return FilmTiming()}
        let nominal=Double(try await track.load(.nominalFrameRate)),rate=FrameRate.nearest(nominal)
        let timecode=try? await FileTimecode.read(asset)
        return FilmTiming(rate:rate,file:rate.flatMap{r in timecode?.clock(r)},nominal:nominal)
    }
    var clock:FilmClock {file ?? FilmClock(rate:rate ?? FrameRate(24))}
    var steps:FrameRate {rate ?? .measured(nominal)}
    var needs:String? {
        if rate==nil {return nominal>0 ? String(format:"This file runs at %.2f fps, which editing markers do not support. Choose your sequence’s rate.",nominal):"The frame rate is unknown. Choose your sequence’s rate."}
        return file==nil ? "This file carries no timecode. Enter the timecode of the first frame in your sequence.":nil
    }
}
