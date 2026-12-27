import Foundation
import AVFoundation
import Combine

// Ticks per second. The smallest clock on which one frame at 23.976, 24, 25, 29.97, 30, 50, 59.94 and 60 fps is a whole number.
let filmScale:CMTimeScale=120_000
func filmTime(_ t:Double)->CMTime {
    guard t.isFinite,t>0 else {return .zero}
    return CMTime(value:CMTimeValue((t*Double(filmScale)-0.001).rounded(.up)),timescale:filmScale)
}

extension FrameRate {
    func step(_ t:Double,by count:Int,length:Double)->Double {
        seconds(min(last(length),max(0,frame(at:t)+count)))
    }
    func last(_ length:Double)->Int {max(0,Int((max(0,length)*value-0.001).rounded(.up))-1)}
}

enum Shuttle {
    static let speeds:[Float]=[1,2,4,8]
    static func press(_ way:Int,from rate:Float,reach:ClosedRange<Float>)->Float {
        guard way != 0 else {return 0}
        let side:Float=way>0 ? 1 : -1,limit=way>0 ? reach.upperBound : -reach.lowerBound
        return side*min(limit,speeds.first{$0>rate*side} ?? speeds[speeds.count-1])
    }
}

enum Stops {
    static let passed=1.0
    static func next(after t:Double,in times:[Double])->Double? {times.filter{$0>t+0.01}.min()}
    static func previous(before t:Double,in times:[Double],rolling:Bool)->Double? {times.filter{$0<t-(rolling ? passed:0.01)}.max()}
}

enum KeyFocus {case film,control,text}
enum TransportKey:Equatable {case space,left,right,up,down,escape,letter(Character)}
enum TransportCommand:Equatable {
    case play,step(Int),jump(Int),shuttle(Int),previous,next,mark,help,leave,held
    init?(_ key:TransportKey,shift:Bool=false,chord:Bool=false,held:Bool=false,focus:KeyFocus) {
        guard !chord else {return nil}
        if focus == .text {
            guard key == .escape else {return nil}
            self = .leave
            return
        }
        let command:TransportCommand
        switch key {
        case .escape:return nil
        case .letter("?"):command = .help
        case .letter(let c):
            guard !shift else {return nil}
            switch c.lowercased() {
            case "j":command = .shuttle(-1)
            case "k":command = .shuttle(0)
            case "l":command = .shuttle(1)
            case "m":command = .mark
            default:return nil
            }
        case .left,.right:
            guard focus == .film else {return nil}
            let way=key == .left ? -1:1
            command=shift ? .jump(way):.step(way)
        case .space,.up,.down:
            guard focus == .film,!shift else {return nil}
            command=key == .space ? .play : key == .up ? .previous:.next
        }
        switch command {
        case .play,.shuttle,.mark,.help:self=held ? .held:command
        default:self=command
        }
    }
}

@MainActor protocol Reel:AnyObject {
    var player:AVPlayer {get}
    var position:Double {get}
    var length:Double {get}
    func cue(_ t:Double)
    func toggle()
    func release()
}
extension Reel {
    func release() {}
}

@MainActor final class Deck:ObservableObject {
    @Published private(set) var rate:Float=0
    @Published var frames=FrameRate(24)
    private weak var reel:(any Reel)?
    private var watch:AnyCancellable?
    init(_ reel:any Reel) {
        self.reel=reel
        watch=reel.player.publisher(for:\.rate).removeDuplicates().receive(on:DispatchQueue.main).sink{[weak self] rate in
            MainActor.assumeIsolated {self?.rate=rate}
        }
    }
    var playing:Bool {rate != 0}
    var speed:String? {
        guard rate != 0,rate != 1 else {return nil}
        return (rate<0 ? "Reverse ":"Forward ")+String(format:"%g×",abs(rate))
    }
    private var reach:ClosedRange<Float> {
        guard let item=reel?.player.currentItem else {return 0...0}
        // AVPlayer plays any ready item forward up to 2×; the flags cover faster and reverse play (Apple Technical Q&A QA1772).
        return (item.canPlayReverse ? (item.canPlayFastReverse ? -8 : -1) : 0)...(item.canPlayFastForward ? 8 : 2)
    }
    func perform(_ command:TransportCommand)->Bool {
        guard let reel else {return false}
        switch command {
        case .held:return true
        case .play:
            guard reel.player.currentItem != nil else {return false}
            reel.toggle()
        case .shuttle(let way):
            guard reel.player.currentItem != nil else {return false}
            let next=Shuttle.press(way,from:reel.player.rate,reach:reach)
            if next>0 && reel.position>=reel.length-0.05 || next<0 && reel.position<=0 {return true}
            reel.release()
            reel.player.rate=next
        case .step(let count):move(reel,count)
        case .jump(let seconds):move(reel,seconds*Int(frames.value.rounded()))
        case .previous,.next,.mark,.help,.leave:return false
        }
        return true
    }
    private func move(_ reel:any Reel,_ count:Int) {
        reel.player.pause()
        reel.cue(frames.step(reel.position,by:count,length:reel.length))
    }
}
