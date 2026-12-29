import AppKit

let root=URL(fileURLWithPath:"Art.xcassets",isDirectory:true)
let folder=root.appendingPathComponent("AppIcon.appiconset",isDirectory:true)
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
func write(_ url:URL, _ entries:[[String:String]]) throws {
    let payload:[String:Any]=["info":["author":"xcode","version":1],"images":entries]
    try JSONSerialization.data(withJSONObject:payload).write(to:url.appendingPathComponent("Contents.json"))
}
try write(root,[])
var icons=[[String:String]]()
struct MissingArt:Error {let file:String}
func art(_ file:String) throws -> NSImage {
    guard let image=NSImage(contentsOf:URL(fileURLWithPath:file)) else {throw MissingArt(file:file)}
    return image
}
let full=try art("Icon.svg"),simple=try art("IconSmall.svg")
func icon(_ size:Int,_ scale:Int,_ ios:Bool=false) throws {
    let n=size*scale
    let name="mark-\(size)-\(scale)-\(ios).png"
    let c=CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,
        bitmapInfo:ios ? CGImageAlphaInfo.noneSkipLast.rawValue:CGImageAlphaInfo.premultipliedLast.rawValue)!
    let edge=CGFloat(n),inset=ios ? 0:edge*0.07
    if ios {
        c.setFillColor(CGColor(srgbRed:0x11/255,green:0x13/255,blue:0x1B/255,alpha:1))
        c.fill(CGRect(x:0,y:0,width:edge,height:edge))
    }
    NSGraphicsContext.current=NSGraphicsContext(cgContext:c,flipped:false)
    (n>32 ? full:simple).draw(in:CGRect(x:0,y:0,width:edge,height:edge).insetBy(dx:inset,dy:inset))
    NSGraphicsContext.current=nil
    let rep=NSBitmapImageRep(cgImage:c.makeImage()!)
    try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name))
    var entry=["filename":name,"size":"\(size)x\(size)","idiom":ios ? "universal":"mac"]
    if ios {entry["platform"]="ios"}else{entry["scale"]="\(scale)x"}
    icons.append(entry)
}
try icon(1024,1,true)
for size in [16,32,128,256,512] {for scale in [1,2] {try icon(size,scale)}}
try write(folder,icons)
