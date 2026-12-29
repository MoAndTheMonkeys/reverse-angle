import Foundation
import CoreImage
import QuartzCore

// Where the head is, as the viewer sees it in a mirror. x and y are head widths right of and above the ideal place.
// near is 1 at the ideal distance and grows when closer. turn and nod are in degrees, positive to the viewer's right and up.
struct HeadPlace:Equatable {
    var x=0.0,y=0.0,near=1.0,turn=0.0,nod=0.0
    static let headWidth=0.15
    static let distance=0.58
    static let rise=0.06

    var sound:Bool {[x,y,near,turn,nod].allSatisfy(\.isFinite)}
    // Metres from the camera, x to the viewer's right and y up. centre is the middle of the screen in the same space.
    static func measured(eye:(x:Double,y:Double),depth:Double,normal:(x:Double,y:Double,z:Double),centre:(x:Double,y:Double))->HeadPlace {
        // How far the face points away from the middle of the screen, along one axis.
        func away(_ normal:Double,_ eye:Double,_ centre:Double,_ z:Double)->Double {(atan2(normal,max(0.05,abs(z)))-atan2(centre-eye,max(0.1,depth)))*180 / .pi}
        return HeadPlace(x:(eye.x-centre.x)/headWidth,y:(eye.y-centre.y-rise)/headWidth,near:distance/max(0.1,depth),
            turn:away(normal.x,eye.x,centre.x,normal.z),nod:away(normal.y,eye.y,centre.y,normal.z))
    }
    // A face box in an unmirrored picture, 0...1 with y up. Vision counts a nod down as positive.
    static func boxed(midX:Double,midY:Double,width:Double,yaw:Double,pitch:Double)->HeadPlace {
        let w=max(0.01,width)
        return HeadPlace(x:(0.5-midX)/w,y:(midY-0.5)/w,near:w/0.17,turn:yaw*180 / .pi,nod:-pitch*180 / .pi)
    }
}

enum Pose:String,Codable {case centre,left,right,back,circle}

struct Placement {
    enum Cue:String {
        case find,left,right,up,down,closer,back,turnLeft,turnRight,lookUp,lookDown,ahead,follow,hold
        var word:String {
            switch self {
            case .find: return "Look at the screen"
            case .left: return "Move left"
            case .right: return "Move right"
            case .up: return "Sit taller"
            case .down: return "Lower"
            case .closer: return "Closer"
            case .back: return "Lean back"
            case .turnLeft: return "Turn left"
            case .turnRight: return "Turn right"
            case .lookUp: return "Look up a little"
            case .lookDown: return "Look down a little"
            case .ahead: return "Face the screen"
            case .follow: return "Follow the gold head"
            case .hold: return "Hold still"
            }
        }
    }
    // Seconds. The first hold is longer, so a viewer has time to see themselves settle.
    var hold:Double {pose == .centre ? 2.5:1.1}
    static let turned=(least:9.0,aim:15.0,most:28.0)
    static let lean=0.88
    // The gold head draws a circle with its nose. It moves on while the viewer is close, slows down as they fall behind, and waits when they are lost.
    static let circle=(turn:16.0,nod:10.0,speed:45.0,close:6.0,lost:11.0,out:1.0)
    let pose:Pose
    let neutral:HeadPlace?
    private(set) var cue=Cue.find
    private(set) var progress=0.0
    private(set) var seat:HeadPlace?
    private(set) var everSeen=false
    // Where the gold head is. The viewer copies it.
    private(set) var guide:HeadPlace
    private var way=0.0,back=0.0,angle=90.0,gaps=(sum:0.0,count:0)
    // Degrees between the viewer's head and the gold one, over the whole circle.
    var typicalGap:Double? {gaps.count==0 ? nil:gaps.sum/Double(gaps.count)}
    private var last:Double?
    private var seen:Double?
    init(_ pose:Pose = .centre,neutral:HeadPlace?=nil){
        self.pose=pose;self.neutral=neutral
        guide=HeadPlace()
        switch pose {
        case .centre,.circle: break
        case .left: guide.turn = -Self.turned.aim
        case .right: guide.turn=Self.turned.aim
        case .back: guide.near=Self.lean-0.06
        }
    }
    // The viewer's head as it is drawn. Everyone sits a little differently, so a movement is measured from their own seat.
    var viewer:HeadPlace? {
        guard var s=seat else{return nil}
        guard pose != .centre,let rest=neutral else {s.nod=0;return s}
        s.x-=rest.x;s.y-=rest.y;s.near/=max(0.1,rest.near);s.turn-=rest.turn;s.nod-=rest.nod
        // Only the turning counts in the circle. A head that turns also shifts a little, and that is not a mistake.
        if pose == .circle && !strayed {s.x=0;s.y=0;s.near=1}
        return s
    }
    private var strayed:Bool {[.left,.right,.up,.down,.closer,.back].contains(cue)}
    var gap:Double? {viewer.map{hypot($0.turn-guide.turn,$0.nod-guide.nod)}}
    private var home=false
    var done:Bool {pose == .circle ? home:progress>=1}

    private func wanted(_ s:HeadPlace)->Cue {
        let loose=progress>0 ? 1.3:1.0,rest=neutral ?? HeadPlace()
        let turn=s.turn-(pose == .centre ? 0:rest.turn)
        switch pose {
        case .centre:
            if s.near<0.8/loose {return .closer}
            if s.near>1.3*loose {return .back}
            if abs(s.x)>0.55*loose {return s.x>0 ? .left:.right}
            if abs(s.y)>0.75*loose {return s.y>0 ? .down:.up}
            return abs(turn)>16*loose ? .ahead:.hold
        case .left:
            if -turn>Self.turned.most*loose {return .turnRight}
            return -turn<Self.turned.least/loose ? .turnLeft:.hold
        case .right:
            if turn>Self.turned.most*loose {return .turnLeft}
            return turn<Self.turned.least/loose ? .turnRight:.hold
        case .back:
            if s.near>rest.near*(progress>0 ? 0.93:Self.lean) {return .back}
            return abs(turn)>16*loose ? .ahead:.hold
        case .circle: return .follow
        }
    }
    // The lights need the viewer back in their seat, not only facing the right way.
    private func stray()->Cue? {
        guard let s=seat,let rest=neutral else{return nil}
        let near=s.near/max(0.1,rest.near),x=s.x-rest.x,y=s.y-rest.y
        if near<0.8 {return .closer}
        if near>1.3 {return .back}
        if abs(x)>0.55 {return x>0 ? .left:.right}
        return abs(y)>0.75 ? (y>0 ? .down:.up):nil
    }
    private mutating func lead(_ step:Double){
        guard let viewer else{return}
        let c=Self.circle,off=hypot(viewer.turn-guide.turn,viewer.nod-guide.nod),x=guide.turn-viewer.turn,y=guide.nod-viewer.nod
        cue=off<c.lost ? .follow:abs(x)>=abs(y) ? (x<0 ? .turnLeft:.turnRight):(y>0 ? .lookUp:.lookDown)
        gaps.sum+=off;gaps.count+=1
        let pace=min(1,max(0,(c.lost-off)/(c.lost-c.close)))
        if way<1 {
            way=min(1,way+step*pace/c.out)
            guide.nod=c.nod*way*way*(3-2*way)
            return
        }
        guard progress<1 else{
            // Back to the middle, so the lights start with a head at rest.
            back=min(1,back+step*pace/c.out)
            guide.nod=c.nod*(1-back*back*(3-2*back));guide.turn=0
            if back==1 && off<c.close {
                if let way=stray() {cue=way} else {home=true}
            }
            return
        }
        angle+=c.speed*step*pace
        progress=min(1,(angle-90)/360)
        // Counterclockwise from the top, as the viewer sees it.
        guide.turn=c.turn*cos(angle * .pi/180);guide.nod=c.nod*sin(angle * .pi/180)
    }
    mutating func see(_ next:HeadPlace?,at clock:Double){
        guard clock.isFinite,clock>=(last ?? clock) else{return}
        let step=min(0.2,clock-(last ?? clock)),next=next.flatMap{$0.sound ? $0:nil}
        last=clock
        guard !done else{return}
        guard let next else{
            // A lost face empties a hold. The circle waits where it was.
            if clock-(seen ?? -.infinity)>0.4 {seat=nil;cue = .find;if pose != .circle {progress=0}}
            return
        }
        seen=clock;everSeen=true
        let blend=seat == nil ? 1.0:0.35
        var s=seat ?? next
        s.x+=(next.x-s.x)*blend;s.y+=(next.y-s.y)*blend;s.near+=(next.near-s.near)*blend;s.turn+=(next.turn-s.turn)*blend;s.nod+=(next.nod-s.nod)*blend
        seat=s
        guard pose != .circle else {lead(step);return}
        cue=wanted(s)
        progress=cue == .hold ? min(1,progress+step/hold):max(0,progress-step*2)
    }
}

// One camera picture for the viewer's own eyes. It is drawn and dropped, never kept.
struct Glimpse {
    static let side=520.0
    private static let context=CIContext(options:[.cacheIntermediates:false])
    // centre is 0...1 from the top left, span is a share of the picture width, turn is counterclockwise radians.
    static func draw(_ buffer:CVPixelBuffer,centre:CGPoint,span:Double,turn:Double,mirrored:Bool)->CGImage? {
        let image=CIImage(cvPixelBuffer:buffer),w=image.extent.width,h=image.extent.height,scale=side/(span*w)
        let place=CGAffineTransform(translationX:-centre.x*w,y:-(1-centre.y)*h)
            .concatenating(CGAffineTransform(scaleX:mirrored ? -scale:scale,y:scale))
            .concatenating(CGAffineTransform(rotationAngle:turn))
            .concatenating(CGAffineTransform(translationX:side/2,y:side/2))
        let frame=CGRect(x:0,y:0,width:side,height:side)
        return context.createCGImage(image.transformed(by:place).composited(over:CIImage(color:.black).cropped(to:frame)),from:frame)
    }
}

@MainActor final class LivePicture {
    let layer=CALayer()
    init(){layer.contentsGravity = .resizeAspectFill;layer.masksToBounds=true}
    func show(_ image:CGImage?){
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer.contents=image
        CATransaction.commit()
    }
}
