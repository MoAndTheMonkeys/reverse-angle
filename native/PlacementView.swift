import SwiftUI

#if os(iOS)
struct LivePictureView:UIViewRepresentable {
    let mirror:LivePicture
    final class Pane:UIView {
        var shown:CALayer?
        override func layoutSubviews(){
            super.layoutSubviews()
            CATransaction.begin();CATransaction.setDisableActions(true);shown?.frame=bounds;CATransaction.commit()
        }
    }
    func makeUIView(context:Context)->Pane {let p=Pane();p.layer.addSublayer(mirror.layer);p.shown=mirror.layer;return p}
    func updateUIView(_ view:Pane,context:Context){}
}
#else
struct LivePictureView:NSViewRepresentable {
    let mirror:LivePicture
    final class Pane:NSView {
        var shown:CALayer?
        override func layout(){
            super.layout()
            CATransaction.begin();CATransaction.setDisableActions(true);shown?.frame=bounds;CATransaction.commit()
        }
    }
    func makeNSView(context:Context)->Pane {
        let p=Pane()
        p.wantsLayer=true;p.layer?.addSublayer(mirror.layer);p.shown=mirror.layer
        return p
    }
    func updateNSView(_ view:Pane,context:Context){}
}
#endif

// The outline a viewer matches. All values are shares of the mirror's width.
struct Outline:Equatable {
    static let head=CGSize(width:0.44,height:0.6)
    var x=0.0,y=0.0,size=1.0,turn=0.0
    // Where the outline moves from and to, so a viewer can copy the movement.
    static func path(_ placement:Placement)->(from:Outline,to:Outline) {
        let goal:Outline
        switch placement.pose {
        case .centre: goal=Outline()
        case .left: goal=Outline(turn:-0.6)
        case .right: goal=Outline(turn:0.6)
        case .back: goal=Outline(size:0.82)
        }
        var from=goal
        switch placement.cue {
        case .find,.hold: break
        case .left: from.x+=0.24
        case .right: from.x-=0.24
        case .up: from.y+=0.18
        case .down: from.y-=0.18
        case .closer: from.size*=0.68
        case .back: from.size=placement.pose == .back ? 1:1.35
        case .turnLeft: from.turn=placement.pose == .left ? 0:goal.turn+0.6
        case .turnRight: from.turn=placement.pose == .right ? 0:goal.turn-0.6
        case .ahead: from.turn=(placement.seat?.turn ?? 0)<0 ? -0.8:0.8
        }
        return (from,goal)
    }
    static func between(_ a:Outline,_ b:Outline,_ u:Double)->Outline {
        func mix(_ p:Double,_ q:Double)->Double {p+(q-p)*u}
        return Outline(x:mix(a.x,b.x),y:mix(a.y,b.y),size:mix(a.size,b.size),turn:mix(a.turn,b.turn))
    }
    func draw(_ g:GraphicsContext,_ side:Double,_ color:Color,_ line:Double){
        let w=Self.head.width*side*size*(1-0.14*abs(turn)),h=Self.head.height*side*size
        let c=CGPoint(x:side*(0.5+x),y:side*(0.52+y))
        let pen=StrokeStyle(lineWidth:line,lineCap:.round,lineJoin:.round)
        g.stroke(Path(ellipseIn:CGRect(x:c.x-w/2,y:c.y-h/2,width:w,height:h)),with:.color(color),style:pen)
        let slide=turn*w*0.34,eyes=c.y-h*0.07
        for s in [-1.0,1.0] {
            let x=c.x+slide+s*w*0.19*(1-0.25*abs(turn))
            g.stroke(Path{p in p.move(to:CGPoint(x:x,y:eyes-h*0.03));p.addLine(to:CGPoint(x:x,y:eyes+h*0.03))},with:.color(color),style:pen)
        }
        g.stroke(Path{p in
            p.move(to:CGPoint(x:c.x+slide*1.25,y:eyes))
            p.addQuadCurve(to:CGPoint(x:c.x+slide*1.1-w*0.03,y:c.y+h*0.11),control:CGPoint(x:c.x+slide*1.7,y:c.y+h*0.09))
        },with:.color(color),style:pen)
        g.stroke(Path{p in
            p.move(to:CGPoint(x:c.x+slide-w*0.15,y:c.y+h*0.22))
            p.addQuadCurve(to:CGPoint(x:c.x+slide+w*0.15,y:c.y+h*0.22),control:CGPoint(x:c.x+slide,y:c.y+h*0.29))
        },with:.color(color),style:pen)
    }
}

// The viewer's own picture in a ring, with an outline that shows the movement to make.
struct PlacementView:View {
    let placement:Placement
    let mirror:LivePicture
    var again=false
    @Environment(\.accessibilityReduceMotion) private var still
    static let ticks=84
    private var holding:Bool {placement.cue == .hold}
    private var arrow:(name:String,x:Double,y:Double)? {
        switch placement.cue {
        case .left,.turnLeft: return ("chevron.compact.left",-1,0)
        case .right,.turnRight: return ("chevron.compact.right",1,0)
        case .up: return ("chevron.compact.up",0,-1)
        case .down: return ("chevron.compact.down",0,1)
        default: return nil
        }
    }
    var body:some View {
        GeometryReader {geo in
            let side=max(120,min(geo.size.width*0.6,geo.size.height*0.58))
            VStack(spacing:side*0.09) {
                TimelineView(.animation) {time in
                    let t=time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:1.7)/1.2
                    let move=still ? 1:min(1,t),u=move*move*(3-2*move)
                    ZStack {
                        Circle().fill(Color(white:0.1)).frame(width:side,height:side)
                        LivePictureView(mirror:mirror).frame(width:side,height:side).clipShape(Circle())
                        Canvas {g,size in
                            let path=Outline.path(placement)
                            Outline.between(path.from,path.to,u).draw(g,size.width,holding ? mint:.white.opacity(0.9),size.width*0.011)
                        }.frame(width:side,height:side).clipShape(Circle())
                        Canvas {g,size in ring(g,size.width)}.frame(width:side*1.2,height:side*1.2)
                        if let arrow {
                            Image(systemName:arrow.name).font(.system(size:side*0.2,weight:.semibold)).foregroundStyle(gold)
                                .offset(x:arrow.x*side*(0.7+0.06*u),y:arrow.y*side*(0.7+0.06*u)).opacity(still ? 1:1-0.5*u)
                        }
                    }.frame(width:side,height:side)
                }
                VStack(spacing:8) {
                    Text(placement.cue.word).font(.system(size:max(28,side*0.095),weight:.regular,design:.serif)).foregroundStyle(holding ? mint:.white).contentTransition(.opacity)
                    Text(again ? "One more time":" ").font(.callout).foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.accessibilityElement().accessibilityLabel("Head position").accessibilityValue(placement.cue.word)
    }
    private func ring(_ g:GraphicsContext,_ side:Double){
        let c=side/2,inner=c*0.88,lit=Int((placement.progress*Double(Self.ticks)).rounded())
        for i in 0..<Self.ticks {
            let a=Double(i)/Double(Self.ticks)*2 * .pi - .pi/2,on=i<lit,outer=inner+c*(on ? 0.085:0.05)
            g.stroke(Path{p in
                p.move(to:CGPoint(x:c+cos(a)*inner,y:c+sin(a)*inner));p.addLine(to:CGPoint(x:c+cos(a)*outer,y:c+sin(a)*outer))
            },with:.color(on ? mint:.white.opacity(0.28)),style:StrokeStyle(lineWidth:side*0.006,lineCap:.round))
        }
    }
}
