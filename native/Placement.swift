import Foundation
import CoreImage
import QuartzCore

// Where the head is, as the viewer sees it in a mirror. x and y are head widths right of and above the ideal place.
// near is 1 at the ideal distance and grows when closer. turn is in degrees, positive to the viewer's right.
struct HeadPlace:Equatable {
    var x=0.0,y=0.0,near=1.0,turn=0.0
    static let headWidth=0.15
    static let distance=0.58
    static let rise=0.06

    // Metres from the camera, x to the viewer's right and y up. centre is the middle of the screen in the same space.
    static func measured(eye:(x:Double,y:Double),depth:Double,normal:(x:Double,z:Double),centre:(x:Double,y:Double))->HeadPlace {
        let toward=atan2(centre.x-eye.x,max(0.1,depth)),faces=atan2(normal.x,max(0.05,abs(normal.z)))
        return HeadPlace(x:(eye.x-centre.x)/headWidth,y:(eye.y-centre.y-rise)/headWidth,near:distance/max(0.1,depth),turn:(faces-toward)*180 / .pi)
    }
    // A face box in an unmirrored picture, 0...1 with y up.
    static func boxed(midX:Double,midY:Double,width:Double,yaw:Double)->HeadPlace {
        let w=max(0.01,width)
        return HeadPlace(x:(0.5-midX)/w,y:(midY-0.5)/w,near:w/0.17,turn:yaw*180 / .pi)
    }
}

enum Pose:String,Codable {case centre,left,right,back}

struct Placement {
    enum Cue:String {
        case find,left,right,up,down,closer,back,turnLeft,turnRight,ahead,hold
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
            case .ahead: return "Face the screen"
            case .hold: return "Hold still"
            }
        }
    }
    // Seconds. The first hold is longer, so a viewer has time to see themselves settle.
    var hold:Double {pose == .centre ? 2.5:1.1}
    static let turned=(least:9.0,aim:15.0,most:28.0)
    static let lean=0.88
    let pose:Pose
    let neutral:HeadPlace?
    private(set) var cue=Cue.find
    private(set) var progress=0.0
    private(set) var seat:HeadPlace?
    private(set) var everSeen=false
    private var last:Double?
    private var seen:Double?
    init(_ pose:Pose = .centre,neutral:HeadPlace?=nil){self.pose=pose;self.neutral=neutral}
    var done:Bool {progress>=1}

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
        }
    }
    mutating func see(_ next:HeadPlace?,at clock:Double){
        let step=min(0.2,max(0,clock-(last ?? clock)))
        last=clock
        guard !done else{return}
        guard let next else{
            if clock-(seen ?? -.infinity)>0.4 {seat=nil;cue = .find;progress=0}
            return
        }
        seen=clock;everSeen=true
        let blend=seat == nil ? 1.0:0.35
        var s=seat ?? next
        s.x+=(next.x-s.x)*blend;s.y+=(next.y-s.y)*blend;s.near+=(next.near-s.near)*blend;s.turn+=(next.turn-s.turn)*blend
        seat=s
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
