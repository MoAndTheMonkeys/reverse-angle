import Foundation
import AVFoundation

// Soft bells, made here from sine waves. tools/test_film.py plays the same notes inside the test films.
enum Bell {
    static let rate=44_100.0
    static let notes=[261.63,293.66,329.63,392.0,440.0,523.25,587.33,659.25,783.99,880.0,1046.5,1174.66,1318.51]
    static func note(_ index:Int,of count:Int)->Double {
        notes[min(notes.count-1,max(0,Int((Double(index)*Double(notes.count-1)/Double(max(1,count-1))).rounded())))]
    }
    static func tone(_ pitches:[(hertz:Double,delay:Double)],length:Double=1.1)->[Float] {
        let total=Int((length+(pitches.map(\.delay).max() ?? 0))*rate),echo=Int(0.19*rate)
        var out=[Double](repeating:0,count:total)
        for p in pitches {
            let start=Int(p.delay*rate)
            for i in 0..<min(Int(length*rate),total-start) {
                let t=Double(i)/rate
                var v=0.0
                for (ratio,gain,fall) in [(1.0,1.0,4.0),(2.0,0.32,6.5),(3.01,0.1,10.0)] {v+=gain*sin(2 * .pi*p.hertz*ratio*t)*exp(-fall*t)}
                out[start+i]+=v*min(1,t/0.008)*0.22
            }
        }
        for i in stride(from:total-1,through:echo,by:-1) {out[i]+=0.28*out[i-echo]}
        let fade=Int(0.03*rate)
        for i in 0..<min(fade,total) {out[total-1-i]*=Double(i)/Double(fade)}
        return out.map{Float(max(-1,min(1,$0)))}
    }
    static func wave(_ samples:[Float])->Data {
        var d=Data()
        func add<T:FixedWidthInteger>(_ v:T){withUnsafeBytes(of:v.littleEndian){d.append(contentsOf:$0)}}
        let bytes=UInt32(samples.count*2)
        d.append(contentsOf:"RIFF".utf8);add(36+bytes);d.append(contentsOf:"WAVEfmt ".utf8);add(UInt32(16));add(UInt16(1));add(UInt16(1))
        add(UInt32(rate));add(UInt32(rate)*2);add(UInt16(2));add(UInt16(16));d.append(contentsOf:"data".utf8);add(bytes)
        for s in samples {add(Int16(s*32_767))}
        return d
    }
}

@MainActor final class Chime {
    enum Sound:Hashable {case light(Int),placed,finished}
    private var ready=[Sound:AVAudioPlayer]()
    private(set) var played=[Sound]()
    // Command-line checks have no bundle and stay quiet.
    var silent=Bundle.main.bundleIdentifier == nil
    private static func pitches(_ sound:Sound)->[(hertz:Double,delay:Double)] {
        switch sound {
        case .light(let n): return [(Bell.notes[n],0)]
        case .placed: return [(523.25,0),(783.99,0.11)]
        case .finished: return [(523.25,0),(659.25,0.09),(783.99,0.18),(1046.5,0.27)]
        }
    }
    func prepare(){
        guard !silent,ready.isEmpty else{return}
        for sound in Bell.notes.indices.map(Sound.light)+[.placed,.finished] {
            guard let player=try? AVAudioPlayer(data:Bell.wave(Bell.tone(Self.pitches(sound)))) else{continue}
            player.volume=0.6
            player.prepareToPlay()
            ready[sound]=player
        }
    }
    func play(_ sound:Sound,from x:Double=0.5){
        played.append(sound)
        guard !silent else{return}
        prepare()
        guard let player=ready[sound] else{return}
        player.pan=Float((x-0.5)*1.4)
        player.currentTime=0
        player.play()
    }
    func light(_ index:Int,of count:Int,x:Double){
        let pitch=Bell.note(index,of:count)
        play(.light(Bell.notes.firstIndex(of:pitch) ?? 0),from:x)
    }
    func forget(){played=[]}
}
