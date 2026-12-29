import Foundation
import simd

// The whole head in one camera picture, as ARKit measured it. Metres. The camera is the origin, x runs right and y up
// along the screen as it is held, and z comes out of the screen.
struct HeadFrame:Equatable {
    // In the head's own space. ARKit names left and right.
    struct Eye:Equatable {var centre,sight:SIMD3<Float>}
    // ARKit's eyelid and look shapes, 0...1, for each eye in this order.
    static let shapes=["blink","lookDown","lookIn","lookOut","lookUp","squint","wide"]
    var place:SIMD3<Float>
    var turn:simd_quatf
    var left,right:Eye
    var target:SIMD3<Float>          // the point ARKit thinks both eyes meet at, in the head's space
    var leftShapes,rightShapes:[Float]
    var down:SIMD3<Float>            // gravity, which tells how the device is held
    var lens:SIMD4<Float>            // focal length x and y, then the centre x and y, in pixels of the camera's own picture
    var light:Float                  // ARKit's estimate of the room's light. 1000 is a well lit room

    init(head:simd_float4x4,left:simd_float4x4,right:simd_float4x4,target:SIMD3<Float>,leftShapes:[Float],rightShapes:[Float],
         down:SIMD3<Float>,lens:SIMD4<Float>,light:Float) {
        func eye(_ m:simd_float4x4)->Eye {Eye(centre:m.columns.3.xyz,sight:m.columns.2.xyz)}
        place=head.columns.3.xyz;turn=simd_quatf(head)
        self.left=eye(left);self.right=eye(right);self.target=target
        self.leftShapes=leftShapes;self.rightShapes=rightShapes
        self.down=down;self.lens=lens;self.light=light
    }

    // Saved as 32-bit numbers in a fixed order, so two hours stay small. A new number goes at the end, never in between.
    static let count=44
    var packed:Data {
        var n=[Float]()
        n+=place.list+turn.vector.list
        for e in [left,right] {n+=e.centre.list+e.sight.list}
        n+=target.list+leftShapes+rightShapes+down.list+lens.list+[light]
        precondition(n.count==Self.count)
        return n.reduce(into:Data(capacity:Self.count*4)){data,v in withUnsafeBytes(of:v.bitPattern.littleEndian){data.append(contentsOf:$0)}}
    }
    init?(packed:Data) {
        guard packed.count>=Self.count*4 else{return nil}
        let n=packed.withUnsafeBytes{raw in (0..<Self.count).map{Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:$0*4,as:UInt32.self)))}}
        var at=0
        func next()->Float {defer{at+=1};return n[at]}
        func three()->SIMD3<Float> {SIMD3(next(),next(),next())}
        func four()->SIMD4<Float> {SIMD4(next(),next(),next(),next())}
        func shapes()->[Float] {Self.shapes.map{_ in next()}}
        place=three();turn=simd_quatf(vector:four())
        left=Eye(centre:three(),sight:three());right=Eye(centre:three(),sight:three())
        target=three();leftShapes=shapes();rightShapes=shapes()
        down=three();lens=four();light=next()
    }
}
private extension SIMD4 where Scalar==Float {
    var xyz:SIMD3<Float> {SIMD3(x,y,z)}
    var list:[Float] {[x,y,z,w]}
}
private extension SIMD3 where Scalar==Float {
    var list:[Float] {[x,y,z]}
}

// Why a camera picture gave no reading of the eyes.
enum Lost:String {
    case screen      // the app was not in front
    case face        // no face in the picture
    case faces       // more than one
    case tracking    // a face, but its place is not reliable
    case eyes        // the head is known and the eyes are not
}

// Where the film is on the glass, as seen from the camera. Metres, in the same space as HeadFrame, with the glass at z = 0.
struct ScreenPlace:Codable,Equatable {
    let clock:Double
    let device:String
    let width,height:Double                  // the whole screen, as it is held
    let x,y:Double                           // its middle, from the camera
    let left,top,filmWidth,filmHeight:Double // the film, from the screen's top left corner

    // window and film are in points. scale is metres for one point.
    init(clock:Double,device:String,screen:CGSize,window:CGRect,film:CGRect,scale:Double,middle:SIMD2<Double>) {
        self.clock=clock;self.device=device
        width=screen.width*scale;height=screen.height*scale
        x=middle.x;y=middle.y
        left=(window.minX+film.minX)*scale;top=(window.minY+film.minY)*scale
        filmWidth=film.width*scale;filmHeight=film.height*scale
    }
    // A place in the film, 0...1 from its top left, as metres from the camera.
    func spot(_ p:Point)->SIMD2<Double> {
        SIMD2(x-width/2+left+p.x*filmWidth,y+height/2-top-p.y*filmHeight)
    }
    func moved(from old:ScreenPlace?)->Bool {
        guard let old,old.device==device else{return true}
        return zip([width,height,x,y,left,top,filmWidth,filmHeight],[old.width,old.height,old.x,old.y,old.left,old.top,old.filmWidth,old.filmHeight]).contains{abs($0-$1)>0.0005}
    }
}

// A light the viewer was asked to follow, and when it really appeared.
struct Light:Codable,Equatable {
    let clock:Double
    let index:Int
    let x,y:Double
}
