import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

// Scores where a viewer looked in a film whose answers are known. tools/test_film.py makes the film and its key.
enum EyeTest {
    struct Key:Codable {
        struct Part:Codable {let part:Int;let from,to:Double}
        struct Light:Codable {let part:Int;let from,to,x,y:Double}
        struct Shot:Codable {let from,to,x,y:Double}
        struct Faces:Codable {let part:Int;let t:Double;let boxes:[[Double]]}
        struct PoseAt:Codable {let at:Double;let pose:Pose}
        let lights:[Light],shots:[Shot],faces:[Faces],parts:[Part],duration:Double
        var cuts:[Double]?,cards:[Double]?,poses:[PoseAt]?
    }
    struct Look:Codable {let t,x,y:Double}
    struct Hit:Codable {let from,to,target,seen:Double?;let right:Bool;let error,down:Double?}
    struct Result:Codable {
        var camera="",setup:Double?,setupPassed=false,readings=0,lost=0.0
        var lights=[Hit](),lightError:Double?,lightDown:Double?
        var turned=[Hit](),turnedError:Double?,turnedDown:Double?
        var people=[Hit](),peopleError:Double?,peopleDown:Double?
        var scene:Double?,chance:Double?,sceneSeconds=0.0
        var end=[Hit](),endError:Double?,endDown:Double?
        var looks=[Look]()
    }
    static let settle=0.6
    struct Model {
        let numbers:[Double],headless:Bool,depth:Double
        init?(_ rows:[(Reading,Point)],headless:Bool) {
            self.headless=headless
            var flat=[Double]()
            for (r,p) in rows {flat+=Model.features(r,headless)+[p.x,p.y]}
            var out=[Double](repeating:0,count:26)
            guard ra_fit(flat,Int32(rows.count),&out)==1 else{return nil}
            numbers=out;depth=middle(rows.map{$0.0.depth})
        }
        static func features(_ r:Reading,_ headless:Bool)->[Double] {headless ? [r.features[0],r.features[1],0,0,0,0]:r.features}
        func place(_ r:Reading)->Point? {
            guard EyeTest.usable(r) else{return nil}
            var v=[0.0,0.0]
            ra_gaze(numbers,Model.features(r,headless),&v)
            return Point(x:v[0],y:v[1])
        }
    }
    static func usable(_ r:Reading)->Bool {r.tracked && !r.closed && r.features.count==6 && r.features.allSatisfy(\.isFinite)}
    static func typical(_ readings:[Reading])->Reading? {
        let good=readings.filter(usable)
        guard good.count>=4 else{return nil}
        return Reading(features:(0..<6).map{j in middle(good.map{$0.features[j]})},depth:middle(good.map(\.depth)),closed:false,mouth:0,brow:0,clock:good[0].clock)
    }
    static func hits(_ holds:[(from:Double,to:Double,x:Double,y:Double)],_ looks:[Look])->[Hit] {
        holds.map{h in
            let held=looks.filter{$0.t>=h.from+settle && $0.t<h.to}
            guard held.count>=4 else{return Hit(from:h.from,to:h.to,target:h.x,seen:nil,right:false,error:nil,down:nil)}
            let x=middle(held.map(\.x))
            let side={(v:Double) in v<1.0/3 ? 0:v<2.0/3 ? 1:2}
            return Hit(from:h.from,to:h.to,target:h.x,seen:x,right:side(x)==side(h.x),error:abs(x-h.x),down:abs(middle(held.map(\.y))-h.y))
        }
    }
    static func error(_ hits:[Hit])->Double? {let e=hits.compactMap(\.error);return e.isEmpty ? nil:middle(e)}
    static func down(_ hits:[Hit])->Double? {let e=hits.compactMap(\.down);return e.isEmpty ? nil:middle(e)}

    static func compare(_ readings:[(t:Double,r:Reading)],setups:[[(Reading,Point)]],key:Key,camera:String)->Result {
        var out=Result()
        out.camera=camera
        let headless = !camera.contains("Vision")
        out.readings=readings.count
        out.lost=readings.isEmpty ? 1:Double(readings.filter{!usable($0.r)}.count)/Double(readings.count)
        func looks(_ m:Model)->[Look] {readings.compactMap{t,r in m.place(r).map{Look(t:t,x:$0.x,y:$0.y)}}}
        func holds(_ parts:ClosedRange<Int>)->[(from:Double,to:Double,x:Double,y:Double)] {key.lights.filter{parts.contains($0.part)}.map{($0.from,$0.to,$0.x,$0.y)}}
        let setup=setups.last ?? []
        let known=key.lights.filter{$0.part==1}.compactMap{l in typical(readings.filter{$0.t>=l.from+settle && $0.t<l.to}.map(\.r)).map{($0,Point(x:l.x,y:l.y))}}
        if let first=Model(setup,headless:headless) {
            let seen=looks(first)
            out.lights=hits(holds(1...1),seen);out.lightError=error(out.lights);out.lightDown=down(out.lights)
        }
        guard let model=Model(setup+known,headless:headless) ?? Model(known,headless:headless) else{return out}
        let seen=looks(model)
        out.looks=seen
        if out.lights.isEmpty {out.lights=holds(1...1).map{Hit(from:$0.from,to:$0.to,target:$0.x,seen:nil,right:false,error:nil,down:nil)}}
        out.turned=hits(holds(5...7),seen);out.turnedError=error(out.turned);out.turnedDown=down(out.turned)
        out.people=hits(key.shots.map{($0.from,$0.to,$0.x,$0.y)},seen);out.peopleError=error(out.people);out.peopleDown=down(out.people)
        out.end=hits(holds(4...4),seen);out.endError=error(out.end);out.endDown=down(out.end)
        let scene=key.faces.filter{$0.part==3 && !$0.boxes.isEmpty}
        if let part=key.parts.first(where:{$0.part==3}) {
            let watched=seen.filter{$0.t>=part.from && $0.t<part.to},length=part.to-part.from
            func share(_ shift:Double)->Double? {
                var on=0,all=0
                for f in scene {
                    let t=part.from+(f.t-part.from+shift).truncatingRemainder(dividingBy:length)
                    let near=watched.filter{abs($0.t-t)<0.12}.map(\.x)
                    guard !near.isEmpty else{continue}
                    let x=middle(near)
                    all+=1
                    if f.boxes.contains(where:{x>$0[0]-0.05 && x<$0[0]+$0[2]+0.05}) {on+=1}
                }
                return all<20 ? nil:Double(on)/Double(all)
            }
            out.scene=share(0)
            let shifted=stride(from:5.0,to:length-5,by:2.5).compactMap(share)
            out.chance=shifted.isEmpty ? nil:shifted.reduce(0,+)/Double(shifted.count)
            out.sceneSeconds=Double(scene.count)*0.125
        }
        return out
    }

    static func session(_ folder:URL,_ key:Key) throws -> (film:[(t:Double,r:Reading)],setups:[[(Reading,Point)]],setup:Double?,camera:String) {
        let layout=Layout(folder:folder),header=try layout.load().header,back=layout.read()
        var raw=[Raw](),anchors=[Anchor](),ends=[Double](),played=0.0,setup:Double?,breaks=[(from:Double,to:Double)]()
        for entry in back.entries {
            switch entry {
            case .reading(let r): raw.append(r)
            case .anchor(let a): anchors.append(a)
            case .event(let e):
                if e.name=="opening" {ends.append(e.clock)}
                if e.name=="opening.across" {setup=e.value}
                if e.name=="play" {played=e.clock}
                if ["pause","pose"].contains(e.name),breaks.last?.to != .infinity {breaks.append((e.clock,.infinity))}
                if (e.name=="resume" || e.name.hasPrefix("pose.")),breaks.last?.to == .infinity {breaks[breaks.count-1].to=e.clock}
            case .sample,.screen,.light: break
            }
        }
        let readings=raw.map{Reading(features:$0.features,depth:$0.depth,closed:$0.closed || !$0.tracked,mouth:$0.mouth,brow:$0.brow,clock:$0.clock)}
        let setups=ends.map{end in
            (0..<13).compactMap{i->(Reading,Point)? in
                let from=end-13*Calibration.step+(Double(i)+0.42)*Calibration.step
                return typical(readings.filter{$0.clock>from && $0.clock<from+0.58*Calibration.step}).map{($0,Calibration.path[i])}
            }
        }
        // The film stands still in a break, and a reading only fits an anchor on its own side of one.
        var film=[(t:Double,r:Reading)](),n=0,next=0
        for r in readings where r.clock>=played {
            while next<breaks.count && r.clock>=breaks[next].to {
                let start=breaks[next].to
                while n<anchors.count && anchors[n].clock<start {n+=1}
                next+=1
            }
            if next<breaks.count && r.clock>=breaks[next].from {continue}
            while n+1<anchors.count && (next>=breaks.count || anchors[n+1].clock<breaks[next].from) && abs(anchors[n+1].clock-r.clock)<=abs(anchors[n].clock-r.clock) {n+=1}
            guard n<anchors.count else{break}
            let t=anchors[n].media+r.clock-anchors[n].clock
            if t>=0 && t<key.duration {film.append((t,r))}
        }
        return (film,setups,setup,header.camera)
    }
    static func read(_ folder:URL,_ key:Key) throws -> Result {
        let run=try session(folder,key)
        var out=compare(run.film,setups:run.setups,key:key,camera:run.camera)
        out.setup=run.setup;out.setupPassed=Report.within(run.setup)
        return out
    }

    static func key(beside film:URL)->Key? {
        (try? Data(contentsOf:film.deletingPathExtension().appendingPathExtension("key.json"))).flatMap{try? JSONDecoder().decode(Key.self,from:$0)}
    }
}

// Writes one session as a page that plays the film with the eyes on it. Everything stays in the folder given.
enum Reveal {
    static let still=0.5
    struct Row {var x=[Double](),y=[Double](),turn=[Double](),nod=[Double](),distance=[Double](),mouth=[Double](),brow=[Double]()}
    struct Page:Encodable {
        struct Check:Encodable {let name:String;let from,to:Double;let points:[[Double]]}
        var title,made,camera:String
        var duration:Double
        var setup,end:Double?
        var closed:Bool
        var rows:[[Double?]]
        var cuts,cards:[Double]
        var checks:[Check]
        var marks:[[Double]]
        var faces:[Face]
        var frames:Int
        var reach=[Report.reach.x,Report.reach.y]
        struct Face:Encodable {let t:Double;let boxes:[[Double]]}
    }
    static func rows(_ film:[(t:Double,r:Reading)],setups:[[(Reading,Point)]],looks:[EyeTest.Look],duration:Double)->[[Double?]] {
        let rest=setups.last?.map{$0.0.features} ?? []
        func angle(_ v:Double)->Double {asin(max(-1,min(1,v)))*180 / .pi}
        let ahead=(2...3).map{k in rest.isEmpty ? 0:angle(middle(rest.map{$0[k]}))}
        var slots=[Row](repeating:Row(),count:max(1,Int((duration*10).rounded(.up))))
        for (t,r) in film where EyeTest.usable(r) {
            let k=Int(t*10)
            guard slots.indices.contains(k) else{continue}
            slots[k].turn.append(angle(r.features[2])-ahead[0]);slots[k].nod.append(angle(r.features[3])-ahead[1])
            slots[k].distance.append(r.depth);slots[k].mouth.append(r.mouth);slots[k].brow.append(r.brow)
        }
        for l in looks {let k=Int(l.t*10);if slots.indices.contains(k) {slots[k].x.append(l.x);slots[k].y.append(l.y)}}
        func half(_ v:[Double])->Double? {v.isEmpty ? nil:(middle(v)*10_000).rounded()/10_000}
        return slots.enumerated().map{k,s in [Double(k)/10,half(s.x),half(s.y),half(s.turn),half(s.nod),half(s.distance),half(s.mouth),half(s.brow)]}
    }
    enum Gap:LocalizedError {
        case eyes,film
        var errorDescription:String? {
            switch self {
            case .eyes: return "No eye tracking was recorded in this run."
            case .film: return "The film for this run is no longer on this device."
            }
        }
    }
    static func plays(_ url:URL)->Bool {["mp4","mov","m4v"].contains(url.pathExtension.lowercased())}
    // Finds the exact film a session was made with, then writes its page.
    static func make(_ session:URL,films:URL,into out:URL) async throws {
        guard let saved=try? Layout(folder:session).load(),saved.header.camera != "Off" else{throw Gap.eyes}
        let near=FileManager.default.enumerator(at:films,includingPropertiesForKeys:nil)?.compactMap{$0 as? URL}.filter(plays) ?? []
        let bundled=Bundle.main.url(forResource:"rehearsal",withExtension:"mp4").map{[$0]} ?? []
        guard let film=(near+bundled).first(where:{(try? identity($0))==saved.header.signature}) else{throw Gap.film}
        guard let page=Bundle.main.url(forResource:"reveal",withExtension:"html") else{throw CocoaError(.fileNoSuchFile)}
        try await build(session:session,film:film,key:EyeTest.key(beside:film),page:page,into:out)
    }
    static func build(session:URL,film:URL,key:EyeTest.Key?,page:URL,into out:URL) async throws {
        let fm=FileManager.default,frames=out.appendingPathComponent("frames")
        try fm.createDirectory(at:frames,withIntermediateDirectories:true)
        let asset=AVURLAsset(url:film),length=try await asset.load(.duration).seconds
        let saved=try Layout(folder:session).load(),known=key ?? EyeTest.Key(lights:[],shots:[],faces:[],parts:[],duration:length)
        let run=try EyeTest.session(session,known),result=EyeTest.compare(run.film,setups:run.setups,key:known,camera:saved.header.camera)
        let cuts:[Double]
        if let given=known.cuts {cuts=given} else {cuts=(try? await ShotFinder.find(film))?.starts ?? [0]}
        var checks=[Page.Check]()
        func add(_ name:String,_ points:[[Double]]){if let a=points.first?[0],let b=points.last?[1] {checks.append(.init(name:name,from:a,to:b,points:points))}}
        for (part,name) in [(1,"Lights"),(5,"Head left"),(6,"Head right"),(7,"Leaning back"),(4,"End check")] {add(name,known.lights.filter{$0.part==part}.map{[$0.from,$0.to,$0.x,$0.y]})}
        let shots=known.shots.map{[$0.from,$0.to,$0.x,$0.y]}
        add("Faces",Array(shots.prefix(shots.count/2)));add("Faces",Array(shots.suffix(shots.count-shots.count/2)))
        let count=try await stills(asset,length,frames)
        let header=saved.header
        let data=Page(title:header.title,made:header.made.formatted(date:.abbreviated,time:.shortened),camera:header.camera,duration:known.duration,
            setup:run.setup,end:header.endAcross,closed:header.endAcross != nil,
            rows:rows(run.film,setups:run.setups,looks:result.looks,duration:known.duration),
            cuts:cuts.sorted(),cards:known.cards ?? [],checks:checks.sorted{$0.from<$1.from},
            marks:known.lights.map{[$0.from,$0.to,$0.x,$0.y]}+shots,faces:known.faces.map{.init(t:$0.t,boxes:$0.boxes)},frames:count)
        try Data("const DATA=\(String(decoding:try JSONEncoder().encode(data),as:UTF8.self));\n".utf8).write(to:out.appendingPathComponent("reveal.js"))
        let copy=out.appendingPathComponent("film."+(film.pathExtension.isEmpty ? "mp4":film.pathExtension.lowercased()))
        try? fm.removeItem(at:copy)
        do {try fm.linkItem(at:film,to:copy)} catch {try fm.copyItem(at:film,to:copy)}
        let html=try String(contentsOf:page,encoding:.utf8).replacingOccurrences(of:"film.mp4",with:copy.lastPathComponent)
        try Data(html.utf8).write(to:out.appendingPathComponent("index.html"))
    }
    // One small still every half second, named 0001.jpg from the start.
    private static func stills(_ asset:AVURLAsset,_ length:Double,_ folder:URL) async throws -> Int {
        let maker=AVAssetImageGenerator(asset:asset),count=min(1200,max(1,Int(length/still)))
        maker.appliesPreferredTrackTransform=true
        maker.maximumSize=CGSize(width:640,height:640)
        maker.requestedTimeToleranceBefore=CMTime(seconds:0.05,preferredTimescale:600);maker.requestedTimeToleranceAfter=CMTime(seconds:0.05,preferredTimescale:600)
        let gap=length/Double(count)
        for await made in maker.images(for:(0..<count).map{CMTime(seconds:(Double($0)+0.5)*gap,preferredTimescale:600)}) {
            guard case .success(let asked,let image,_)=made else{continue}
            let n=Int(asked.seconds/gap)+1,url=folder.appendingPathComponent(String(format:"%04d.jpg",n))
            guard let file=CGImageDestinationCreateWithURL(url as CFURL,UTType.jpeg.identifier as CFString,1,nil) else{continue}
            CGImageDestinationAddImage(file,image,[kCGImageDestinationLossyCompressionQuality:0.7] as CFDictionary)
            CGImageDestinationFinalize(file)
        }
        return count
    }
}
