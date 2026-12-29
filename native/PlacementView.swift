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

// A head as points on a surface, with the nose at the front. One unit is the height of the drawn head's half.
enum HeadShape {
    typealias Line=[SIMD3<Double>]
    // Degrees around the head, positive to the viewer's right and up.
    static func skin(_ around:Double,_ up:Double)->SIMD3<Double> {
        let a=around * .pi/180,b=up * .pi/180
        var p=SIMD3(sin(a)*cos(b)*0.74,sin(b),cos(a)*cos(b)*0.8)
        if p.y<0 {p.x*=1-0.3*p.y*p.y}
        p.z+=0.21*exp(-around*around/70-(up+7)*(up+7)/(up < -7 ? 45:330))
        for side in [-23.0,23] {p.z-=0.055*exp(-((around-side)*(around-side)+(up-10)*(up-10))/90)}
        return p
    }
    private static func line(_ n:Int,_ f:(Double)->(Double,Double))->Line {(0...n).map{let p=f(Double($0)/Double(n));return skin(p.0,p.1)}}
    static let mesh:[Line]=stride(from:-75.0,through:80,by:12.5).map{up in line(28){(-84+168*$0,up)}}+stride(from:-84.0,through:84,by:14).map{around in line(26){(around,-78+160*$0)}}
    static let features:[Line]=[-23.0,23].map{side in line(24){(side+9*cos($0*2 * .pi),9+3.6*sin($0*2 * .pi))}} + [
        line(10){(-35+23*$0,19+5*sin($0 * .pi))},line(10){(12+23*$0,19+5*sin($0 * .pi))},line(12){(0,12-24*$0)},
        line(10){(-7+14*$0,-13-3*sin($0 * .pi))},line(14){(-17+34*$0,-31-5*sin($0 * .pi))}]
    static let shell:Line=stride(from:-110.0,through:110,by:10).flatMap{around in stride(from:-88.0,through:90,by:9).map{skin(around,$0)}}
}

// One head drawn in the ring, seen as in a mirror.
struct HeadDrawing {
    let place:HeadPlace,side:Double
    private let spin:(st:Double,ct:Double,sn:Double,cn:Double)
    init(_ place:HeadPlace,side:Double){
        self.place=place;self.side=side
        let t=place.turn * .pi/180,n=place.nod * .pi/180
        spin=(sin(t),cos(t),sin(n),cos(n))
    }
    static func between(_ a:HeadPlace,_ b:HeadPlace,_ u:Double)->HeadPlace {
        func mix(_ p:Double,_ q:Double)->Double {p+(q-p)*u}
        return HeadPlace(x:mix(a.x,b.x),y:mix(a.y,b.y),near:mix(a.near,b.near),turn:mix(a.turn,b.turn),nod:mix(a.nod,b.nod))
    }
    // Where a point of the head lands in the drawing, and how much it faces the viewer.
    func put(_ p:SIMD3<Double>)->(at:CGPoint,front:Double) {
        let x=p.x*spin.ct+p.z*spin.st,z = -p.x*spin.st+p.z*spin.ct
        let y=p.y*spin.cn+z*spin.sn,front = -p.y*spin.sn+z*spin.cn
        let size=0.285*side*min(1.8,max(0.4,place.near)),k=size/(1-0.16*front),width=1.48*size
        return (CGPoint(x:side/2+place.x*width+x*k,y:side/2-place.y*width-y*k),front)
    }
    var nose:CGPoint {put(HeadShape.skin(0,-7)).at}
    func lines(_ g:GraphicsContext,_ set:[HeadShape.Line],_ color:Color,_ strength:Double,_ width:Double){
        var shades=[Path](repeating:Path(),count:4)
        for line in set {
            var last=put(line[0]),drawn = -1
            for p in line.dropFirst() {
                let next=put(p),facing=((last.front+next.front)/2+0.05)*2.2,shade=facing<=0 ? -1:min(3,Int(facing*4))
                if shade>=0 {
                    if shade != drawn {shades[shade].move(to:last.at)}
                    shades[shade].addLine(to:next.at)
                }
                drawn=shade;last=next
            }
        }
        for (i,path) in shades.enumerated() where !path.isEmpty {
            g.stroke(path,with:.color(color.opacity(strength*Double(i+1)/4)),style:StrokeStyle(lineWidth:width,lineCap:.round,lineJoin:.round))
        }
    }
    func edge(_ g:GraphicsContext,_ color:Color,_ width:Double){
        let points=HeadShape.shell.map{put($0).at}.sorted{($0.x,$0.y)<($1.x,$1.y)}
        func half(_ points:[CGPoint])->[CGPoint] {
            var hull=[CGPoint]()
            for p in points {
                while hull.count>1,(hull[hull.count-1].x-hull[hull.count-2].x)*(p.y-hull[hull.count-2].y)-(hull[hull.count-1].y-hull[hull.count-2].y)*(p.x-hull[hull.count-2].x)<=0 {hull.removeLast()}
                hull.append(p)
            }
            return hull.dropLast()
        }
        let hull=half(points)+half(points.reversed())
        guard hull.count>2 else{return}
        func middle(_ i:Int)->CGPoint {let a=hull[i%hull.count],b=hull[(i+1)%hull.count];return CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2)}
        g.stroke(Path{p in
            p.move(to:middle(0))
            for i in 1...hull.count {p.addQuadCurve(to:middle(i),control:hull[i%hull.count])}
        },with:.color(color),style:StrokeStyle(lineWidth:width,lineJoin:.round))
    }
}

// A gold head shows the movement. The viewer's own head is drawn over it, so both see how far off it is.
struct PlacementView:View {
    let placement:Placement
    let mirror:LivePicture
    var again=false
    @Environment(\.accessibilityReduceMotion) private var still
    static let ticks=84
    private var circling:Bool {placement.pose == .circle}
    private var lost:Bool {circling && placement.viewer != nil && placement.cue != .follow}
    private var words:String {
        if again {return "One more time"}
        if lost {return "The gold head waits for you."}
        return circling ? "Keep your eyes on the dot. Only your head moves.":" "
    }
    // 0 while the viewer is off, 1 when both heads are together.
    private var together:Double {
        if circling {return placement.gap.map{min(1,max(0,(Placement.circle.lost-$0)/(Placement.circle.lost-Placement.circle.close+2)))} ?? 0}
        return placement.cue == .hold ? 1:0
    }
    var body:some View {
        GeometryReader {geo in
            let side=max(120,min(geo.size.width*0.6,geo.size.height*0.58))
            ZStack {
                TimelineView(.animation) {time in
                    let t=time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:1.9)/1.3
                    let move=still ? 1:min(1,t),u=move*move*(3-2*move)
                    ZStack {
                        Circle().fill(Color(white:0.1)).frame(width:side,height:side)
                        // Without a face the viewer needs to see where the camera looks.
                        if placement.viewer==nil {LivePictureView(mirror:mirror).frame(width:side,height:side).clipShape(Circle()).opacity(0.7)}
                        Canvas {g,size in heads(g,size.width,u)}.frame(width:side,height:side).clipShape(Circle())
                        Canvas {g,size in ring(g,size.width)}.frame(width:side*1.2,height:side*1.2)
                    }.frame(width:side,height:side)
                }
                VStack(spacing:8) {
                    Text(placement.cue.word).font(.system(size:max(26,side*0.08),weight:.regular,design:.serif)).foregroundStyle(placement.cue == .hold ? mint:.white).contentTransition(.opacity)
                    Text(words).font(.callout).foregroundStyle(.secondary)
                }.offset(y:side*0.6+max(26,side*0.08)+22)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.accessibilityElement().accessibilityLabel("Head position").accessibilityValue(placement.cue.word)
    }
    private func heads(_ g:GraphicsContext,_ side:Double,_ u:Double){
        let mine=placement.viewer,goal=placement.guide,near=together
        // Both heads turn green as they come together.
        func draw(_ color:Color,_ part:(Color,Double)->Void){
            if near<1 {part(color,1-near)}
            if near>0 {part(mint,near)}
        }
        if let mine {
            let you=HeadDrawing(mine,side:side)
            draw(Color(white:0.84)) {color,share in
                you.lines(g,HeadShape.mesh,color,0.3*share,side*0.0028)
                you.lines(g,HeadShape.features,color,0.95*share,side*0.008)
                you.edge(g,color.opacity(0.9*share),side*0.007)
            }
        }
        // The circle leads by itself. A pose shows its movement again and again, from where the viewer is.
        let from=mine ?? goal,shown=circling || placement.cue == .hold ? goal:HeadDrawing.between(from,goal,u)
        let leader=HeadDrawing(shown,side:side)
        draw(gold) {color,share in
            leader.edge(g,color.opacity(share),side*0.0105)
            leader.lines(g,HeadShape.features,color,share,side*0.0105)
        }
        if let mine,near<1 {arrow(g,HeadDrawing(mine,side:side).nose,HeadDrawing(goal,side:side).nose,side)}
        if circling {
            let r=side*0.011,dot=CGRect(x:side/2-r,y:side/2-r,width:2*r,height:2*r)
            g.fill(Path(ellipseIn:dot.insetBy(dx:-r*0.7,dy:-r*0.7)),with:.color(.black.opacity(0.7)));g.fill(Path(ellipseIn:dot),with:.color(.white))
        }
    }
    // From the viewer's nose to the gold one.
    private func arrow(_ g:GraphicsContext,_ a:CGPoint,_ b:CGPoint,_ side:Double){
        let d=hypot(b.x-a.x,b.y-a.y)
        guard d>side*0.035 else{return}
        let u=CGPoint(x:(b.x-a.x)/d,y:(b.y-a.y)/d),reach=max(d,side*0.07),tip=CGPoint(x:a.x+u.x*reach,y:a.y+u.y*reach),h=side*0.024
        g.stroke(Path{p in
            p.move(to:a);p.addLine(to:tip)
            p.move(to:CGPoint(x:tip.x-u.x*h+u.y*h*0.75,y:tip.y-u.y*h-u.x*h*0.75));p.addLine(to:tip)
            p.addLine(to:CGPoint(x:tip.x-u.x*h-u.y*h*0.75,y:tip.y-u.y*h+u.x*h*0.75))
        },with:.color(.white),style:StrokeStyle(lineWidth:side*0.009,lineCap:.round,lineJoin:.round))
    }
    private func ring(_ g:GraphicsContext,_ side:Double){
        let c=side/2,inner=c*0.88,lit=Int((placement.progress*Double(Self.ticks)).rounded())
        for i in 0..<Self.ticks {
            // The circle fills the way the gold nose goes, which is to the viewer's left first.
            let a=Double(i)/Double(Self.ticks)*2 * .pi*(circling ? -1:1) - .pi/2,on=i<lit,outer=inner+c*(on ? 0.085:0.05)
            g.stroke(Path{p in
                p.move(to:CGPoint(x:c+cos(a)*inner,y:c+sin(a)*inner));p.addLine(to:CGPoint(x:c+cos(a)*outer,y:c+sin(a)*outer))
            },with:.color(on ? mint:.white.opacity(0.28)),style:StrokeStyle(lineWidth:side*0.006,lineCap:.round))
        }
    }
}
