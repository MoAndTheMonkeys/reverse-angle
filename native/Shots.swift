import Foundation
import AVFoundation
import Accelerate

struct ShotList:Codable,Equatable {
    static let current=1
    var version=ShotList.current
    let duration,fps:Double
    let starts,fades:[Double]
    private(set) var proposal:[Double]
    let ranked:[Double]?
    init(version:Int=ShotList.current,duration:Double,fps:Double,starts:[Double],fades:[Double],proposal:[Double],ranked:[Double]?=nil) {
        self.version=version;self.duration=duration;self.fps=fps;self.starts=starts;self.fades=fades;self.proposal=proposal;self.ranked=ranked
    }
    var scenes:[FilmScene] {proposal.map{FilmScene(start:$0)}}
    var sound:Bool {
        version==ShotList.current && duration.isFinite && duration>0 && fps.isFinite && fps>0 && starts.first==0 && proposal.first==0
            && zip(starts,starts.dropFirst()).allSatisfy{$0<$1} && zip(proposal,proposal.dropFirst()).allSatisfy{$0<$1}
            && Set(proposal).union(fades).union(ranked ?? []).isSubset(of:Set(starts)) && starts.last!<=duration
    }
    func regrouped(_ way:Int)->ShotList? {
        guard let ranked else {return nil}
        let n=proposal.count,wanted=way>0 ? max(n+1,Int((Double(n)*1.25).rounded())):min(n-1,Int((Double(n)/1.25).rounded()))
        let next=min(ranked.count+1,max(2,wanted))
        guard way>0 ? next>n:next<n else {return nil}
        var out=self
        out.proposal=([0]+ranked.prefix(next-1)).sorted()
        return out
    }
    func still(_ start:Double)->Double {start+min(4,(starts.first{$0>start+1/fps} ?? duration)-start)/2}
    func count(_ span:Range<Double>)->Int {max(1,starts.filter(span.contains).count)}
}

enum ShotError:Error,LocalizedError {
    case noPicture,unreadable
    var errorDescription:String? {
        switch self {
        case .noPicture:return "This file has no picture to read."
        case .unreadable:return "The picture could not be read to the end."
        }
    }
}

struct PictureGrid {
    static let width=32,height=18,area=width*height
    let cells:[Float]
    let black:Bool
    init?(_ image:CVPixelBuffer) {
        guard CVPixelBufferLockBaseAddress(image,.readOnly)==kCVReturnSuccess else {return nil}
        defer {CVPixelBufferUnlockBaseAddress(image,.readOnly)}
        guard CVPixelBufferGetPlaneCount(image)==2 else {return nil}
        func plane(_ i:Int)->vImage_Buffer {
            vImage_Buffer(data:CVPixelBufferGetBaseAddressOfPlane(image,i),height:vImagePixelCount(CVPixelBufferGetHeightOfPlane(image,i)),
                width:vImagePixelCount(CVPixelBufferGetWidthOfPlane(image,i)),rowBytes:CVPixelBufferGetBytesPerRowOfPlane(image,i))
        }
        var light=plane(0),color=plane(1)
        var bytes=[UInt8](repeating:0,count:Self.area*3)
        let scaled=bytes.withUnsafeMutableBytes {raw in
            var y=vImage_Buffer(data:raw.baseAddress,height:vImagePixelCount(Self.height),width:vImagePixelCount(Self.width),rowBytes:Self.width)
            var c=vImage_Buffer(data:raw.baseAddress!+Self.area,height:vImagePixelCount(Self.height),width:vImagePixelCount(Self.width),rowBytes:Self.width*2)
            let flags=vImage_Flags(kvImageEdgeExtend|kvImageDoNotTile)
            return vImageScale_Planar8(&light,&y,nil,flags)==kvImageNoError && vImageScale_CbCr8(&color,&c,nil,flags)==kvImageNoError
        }
        guard scaled else {return nil}
        var cells=[Float](repeating:0,count:bytes.count)
        vDSP_vfltu8(bytes,1,&cells,1,vDSP_Length(bytes.count))
        self.cells=cells
        var brightest:Float=0
        vDSP_maxv(cells,1,&brightest,vDSP_Length(Self.area))
        black=brightest<=21
    }
    func difference(_ other:PictureGrid)->Double {
        var gap=[Float](repeating:0,count:cells.count),total:Float=0
        vDSP_vsub(cells,1,other.cells,1,&gap,1,vDSP_Length(cells.count))
        vDSP_svemg(gap,1,&total,vDSP_Length(cells.count))
        return Double(total)/Double(Self.area)/255
    }
    func spread(_ other:PictureGrid)->Double {
        let n=Self.area
        return Double((0..<n).filter{i in
            abs(cells[i]-other.cells[i])+abs(cells[n+2*i]-other.cells[n+2*i])+abs(cells[n+2*i+1]-other.cells[n+2*i+1])>3
        }.count)/Double(n)
    }
    func likeness(_ other:PictureGrid)->Double {
        let n=vDSP_Length(Self.area)
        func centred(_ x:[Float])->[Float] {
            var mean:Float=0,out=[Float](repeating:0,count:Self.area)
            vDSP_meanv(x,1,&mean,n)
            mean = -mean
            vDSP_vsadd(x,1,&mean,&out,1,n)
            return out
        }
        let a=centred(cells),b=centred(other.cells)
        var ab:Float=0,aa:Float=0,bb:Float=0
        vDSP_dotpr(a,1,b,1,&ab,n);vDSP_dotpr(a,1,a,1,&aa,n);vDSP_dotpr(b,1,b,1,&bb,n)
        return aa>0 && bb>0 ? Double(ab)/(Double(aa)*Double(bb)).squareRoot():0
    }
    var tones:[Float] {
        let n=Self.area
        var out=[Float](repeating:0,count:32)
        func drop(_ value:Float,_ low:Float,_ step:Float,_ from:Int,_ count:Int) {
            let x=min(Float(count-1),max(0,(value-low)/step-0.5)),i=min(count-2,Int(x)),part=x-Float(i)
            out[from+i]+=1-part;out[from+i+1]+=part
        }
        for i in 0..<n {
            drop(cells[i],16,14,0,16)
            drop(cells[n+2*i],64,16,16,8)
            drop(cells[n+2*i+1],64,16,24,8)
        }
        return out.map{$0/Float(3*n)}
    }
}

struct ShotEdge {
    let time,strength:Double
    let fade:Bool
}

struct CutFinder {
    static let floor=0.015,ratio=3.0,share=0.35,sameLight=0.97
    // A cut into or out of fast motion is quiet on one side only, so the pictures themselves must also be unlike.
    static let bold=0.11,quietSide=2.2,unlike=0.35,wide=0.9
    let reach,window:Int
    private(set) var edges=[ShotEdge]()
    private var frames=[(time:Double,grid:PictureGrid)]()
    private var steps=[Double]()
    private var next=0,blackRun=0
    private var pictured:Bool
    init(fps:Double,pictured:Bool) {
        reach=max(2,Int((fps/6).rounded()))
        window=reach*3/2
        self.pictured=pictured
    }
    mutating func add(_ grid:PictureGrid,at time:Double) {
        steps.append(frames.last.map{$0.grid.difference(grid)} ?? 0)
        frames.append((time,grid))
        if next+window<frames.count {judge()}
        let spare=next-window-1
        if spare>0 {frames.removeFirst(spare);steps.removeFirst(spare);next-=spare}
    }
    mutating func finish() {while next<frames.count {judge()}}
    private mutating func judge() {
        let n=next
        next+=1
        let cut=n>0 ? strength(n):nil
        if let cut {edges.append(ShotEdge(time:frames[n].time,strength:cut,fade:false))}
        if frames[n].grid.black {blackRun+=1;return}
        if blackRun>1,pictured,cut==nil {edges.append(ShotEdge(time:frames[n].time,strength:0,fade:true))}
        blackRun=0
        pictured=true
    }
    private func strength(_ n:Int)->Double? {
        guard steps[n]>=Self.floor else {return nil}
        let earlier=Array(steps[min(n,max(1,n-window))..<n]),later=Array(steps[(n+1)..<min(frames.count,n+1+window)])
        func usual(_ x:[Double])->Double {x.isEmpty ? 0:x.sorted()[x.count*3/4]}
        let both=usual(earlier+later),side=min(usual(earlier),usual(later))
        let peak=steps[n]>=(earlier+later).max() ?? 0 && steps[n]>=max(Self.bold,Self.quietSide*side)
        guard steps[n]>=Self.ratio*both || peak else {return nil}
        let old=frames[n-1].grid,new=frames[n].grid
        let ahead=(n...min(frames.count-1,n+reach)).map{old.difference(frames[$0].grid)}
        let behind=(max(0,n-1-reach)...(n-1)).map{new.difference(frames[$0].grid)}
        let least=min(ahead.min()!,behind.min()!)
        let spread=old.spread(new),likeness=old.likeness(new)
        guard least>=0.4*steps[n],spread>=Self.share,likeness<Self.sameLight else {return nil}
        guard least>=max(Self.floor,Self.ratio*both) || peak && least>=max(Self.bold,Self.quietSide*side) && likeness<Self.unlike && spread>=Self.wide else {return nil}
        return least
    }
}

enum ShotFinder {
    static let width=128,height=72,look=0.25
    private struct Piece {
        var edges=[ShotEdge]()
        var looks=[(time:Double,tones:[Float])]()
    }
    static func find(_ url:URL,chunk:Double=120,lanes:Int=2,progress:@escaping @Sendable (Double)->Void={_ in}) async throws -> ShotList {
        let asset=AVURLAsset(url:url)
        guard let track=try await asset.loadTracks(withMediaType:.video).first else {throw ShotError.noPicture}
        let length=try await asset.load(.duration).seconds,rate=Double(try await track.load(.nominalFrameRate)),fps=rate>0 ? rate:24
        guard length.isFinite,length>0 else {throw ShotError.unreadable}
        let count=max(1,Int((length/chunk).rounded())),part=length/Double(count)
        let meter=Meter(length,progress)
        let pieces=try await withThrowingTaskGroup(of:(Int,Piece).self) {group in
            var found=[Int:Piece]()
            for i in 0..<count {
                if i>=max(1,lanes),let (k,piece)=try await group.next() {found[k]=piece}
                group.addTask {
                    let stop=Stop()
                    return try await withTaskCancellationHandler {
                        try await withCheckedThrowingContinuation {done in
                            queue.async {done.resume(with:Result {(i,try read(asset,track,Double(i)*part..<(i==count-1 ? .infinity:Double(i+1)*part),length,fps,meter,stop))})}
                        }
                    } onCancel: {stop.ask()}
                }
            }
            for try await (k,piece) in group {found[k]=piece}
            return (0..<count).compactMap{found[$0]}
        }
        try Task.checkCancellation()
        let edges=settle(pieces.flatMap(\.edges),apart:Double(CutFinder(fps:fps,pictured:true).reach+1)/fps)
        let starts=[0]+edges.map(\.time),fades=edges.filter(\.fade).map(\.time)
        let (ranked,enough)=rank(starts,fades,pieces.flatMap(\.looks),length)
        let shots=ShotList(duration:length,fps:fps,starts:starts,fades:fades,proposal:([0]+ranked.prefix(enough)).sorted(),ranked:ranked)
        progress(1)
        return shots
    }
    private static func read(_ asset:AVAsset,_ track:AVAssetTrack,_ own:Range<Double>,_ length:Double,_ fps:Double,_ meter:Meter,_ stop:Stop) throws -> Piece {
        var finder=CutFinder(fps:fps,pictured:own.lowerBound>0),piece=Piece()
        let margin=Double(2*finder.window+3)/fps,from=max(0,own.lowerBound-margin),to=min(length,own.upperBound+margin)
        let reader=try AVAssetReader(asset:asset)
        let output=AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String:width,kCVPixelBufferHeightKey as String:height])
        output.alwaysCopiesSampleData=false
        reader.add(output)
        reader.timeRange=CMTimeRange(start:CMTime(seconds:from,preferredTimescale:90_000),end:to<length ? CMTime(seconds:to,preferredTimescale:90_000):.positiveInfinity)
        if stop.asked {throw CancellationError()}
        guard reader.startReading() else {throw reader.error ?? ShotError.unreadable}
        defer {if reader.status == .reading {reader.cancelReading()}}
        var slot = -1,counted=own.lowerBound,reading=true
        while reading {
            if stop.asked {throw CancellationError()}
            autoreleasepool {
                guard let sample=output.copyNextSampleBuffer() else {reading=false;return}
                let time=CMSampleBufferGetPresentationTimeStamp(sample).seconds
                guard time.isFinite,let image=CMSampleBufferGetImageBuffer(sample),let grid=PictureGrid(image) else {return}
                finder.add(grid,at:time)
                guard own.contains(time) else {return}
                if Int(time/look) != slot {slot=Int(time/look);piece.looks.append((time,grid.tones))}
                if time-counted>=1 {meter.add(time-counted);counted=time}
            }
        }
        guard reader.status == .completed else {throw reader.error ?? ShotError.unreadable}
        finder.finish()
        piece.edges=finder.edges.filter{own.contains($0.time)}
        return piece
    }
    private static func settle(_ edges:[ShotEdge],apart:Double)->[ShotEdge] {
        var kept=[ShotEdge]()
        for edge in edges.sorted(by:{$0.time<$1.time}) {
            if let last=kept.last,edge.time-last.time<apart-1e-6 {
                if edge.strength>last.strength {kept[kept.count-1]=edge}
            } else {kept.append(edge)}
        }
        return kept.filter{$0.time>0}
    }
    private static func rank(_ starts:[Double],_ fades:[Double],_ looks:[(time:Double,tones:[Float])],_ length:Double)->(edges:[Double],enough:Int) {
        guard starts.count>1,!looks.isEmpty else {return ([],0)}
        var at=0
        let shots=starts.indices.map{i->[Float] in
            let end=i+1<starts.count ? starts[i+1]:Double.infinity
            var sum=[Float](repeating:0,count:32),n:Float=0
            while at<looks.count,looks[at].time<end {vDSP_vadd(sum,1,looks[at].tones,1,&sum,1,32);n+=1;at+=1}
            return n>0 ? sum.map{$0/n}:looks[min(at,looks.count-1)].tones
        }
        func alike(_ a:[Float],_ b:[Float])->Double {
            var gap=[Float](repeating:0,count:32),total:Float=0
            vDSP_vsub(a,1,b,1,&gap,1,32)
            vDSP_svemg(gap,1,&total,32)
            return 1-Double(total)/2
        }
        let faded=Set(fades),memory=30.0,reach=6
        var bond=[Double](repeating:0,count:starts.count)
        for i in shots.indices {
            for j in (i+1)..<min(shots.count,i+reach+1) where j<shots.count && starts[j]-starts[i+1]<=memory {
                let near=alike(shots[i],shots[j])
                for b in (i+1)...j {bond[b]=max(bond[b],near)}
            }
        }
        let breaks=(1..<starts.count).map{(time:starts[$0],strength:faded.contains(starts[$0]) ? 2:1-bond[$0])}
            .sorted{($1.strength,$0.time)<($0.strength,$1.time)}
        let least=min(40,max(8,length/48))
        var chosen=[0.0],enough:Int?
        for strong in [0.2,0] {
            for apart in [least,least/2,least/4] {
                for b in breaks where b.strength>=strong && length-b.time>=apart && chosen.allSatisfy({abs($0-b.time)>=apart}) {chosen.append(b.time)}
                enough=enough ?? chosen.count-1
            }
        }
        return (Array(chosen.dropFirst()),enough ?? 0)
    }
    // Reading a film blocks its thread. Swift has one shared thread per core for tasks, so blocked readers could stop everything else.
    private static let queue=DispatchQueue(label:"reverse-angle.shots",qos:.userInitiated,attributes:.concurrent)
    private final class Stop:@unchecked Sendable {
        private let lock=NSLock()
        private var held=false
        var asked:Bool {lock.withLock{held}}
        func ask() {lock.withLock{held=true}}
    }
    private final class Meter:@unchecked Sendable {
        private let lock=NSLock(),length:Double,report:@Sendable (Double)->Void
        private var done=0.0,shown=0.0
        init(_ length:Double,_ report:@escaping @Sendable (Double)->Void) {self.length=length;self.report=report}
        func add(_ seconds:Double) {
            lock.withLock {
                done+=seconds
                let share=min(0.99,done/length)
                if share-shown>=0.01 {shown=share;report(share)}
            }
        }
    }
}

struct ShotCache {
    let folder:URL
    private func file(_ signature:String)->URL? {
        signature.count==64 && signature.allSatisfy(\.isHexDigit) ? folder.appendingPathComponent(signature+".json"):nil
    }
    func load(_ signature:String)->ShotList? {
        guard let file=file(signature),let data=try? Data(contentsOf:file),let shots=try? JSONDecoder().decode(ShotList.self,from:data),shots.sound else {return nil}
        return shots
    }
    func save(_ shots:ShotList,_ signature:String) throws {
        guard let file=file(signature) else {throw AudienceWriteError.unverified}
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try JSONEncoder().encode(shots).write(to:file,options:.atomic)
    }
}

extension Array where Element==FilmScene {
    func index(at t:Double)->Int? {lastIndex{$0.start<=t}}
    func title(at t:Double)->String? {index(at:t).map{self[$0].name ?? "Scene \($0+1)"}}
    func end(_ i:Int,_ duration:Double)->Double {i+1<count ? self[i+1].start:Swift.max(duration,self[i].start)}
    func renamed(_ start:Double,_ text:String)->[FilmScene] {
        let name=text.trimmingCharacters(in:.whitespacesAndNewlines)
        return map{$0.start==start ? FilmScene(start:start,name:name.isEmpty ? nil:name):$0}
    }
    func merged(_ start:Double)->[FilmScene] {
        guard let i=firstIndex(where:{$0.start==start}),i+1<count else {return self}
        return merged(start,through:self[i+1].start)
    }
    func span(_ a:Double,_ b:Double)->ClosedRange<Int>? {
        guard let i=firstIndex(where:{$0.start==a}),let j=firstIndex(where:{$0.start==b}),i != j else {return nil}
        return Swift.min(i,j)...Swift.max(i,j)
    }
    func merged(_ from:Double,through:Double)->[FilmScene] {
        guard let span=span(from,through) else {return self}
        var out=self
        out[span.lowerBound].name=self[span].lazy.compactMap(\.name).first
        out.removeSubrange(span.lowerBound+1...span.upperBound)
        return out
    }
    func stop(_ way:Int,from t:Double,frame:Double,rolling:Bool)->Double? {
        let starts=map(\.start)
        return way>0 ? Stops.next(after:t,in:starts):Stops.previous(before:t-frame/2,in:starts,rolling:rolling)
    }
    func split(at t:Double,shots:ShotList)->[FilmScene]? {
        let near=shots.starts.min{abs($0-t)<abs($1-t)}
        let at=near.flatMap{abs($0-t)<=0.25 ? $0:nil} ?? t
        guard at>0,at<shots.duration,!contains(where:{abs($0.start-at)<1/shots.fps}) else {return nil}
        return (self+[FilmScene(start:at)]).sorted{$0.start<$1.start}
    }
}

struct SceneEdit:Equatable {
    let name:String
    let before,after:[FilmScene]?
}
struct SceneHistory:Equatable {
    static let depth=100
    private(set) var past=[SceneEdit](),future=[SceneEdit]()
    mutating func add(_ edit:SceneEdit) {
        past=past.suffix(Self.depth-1)+[edit]
        future=[]
    }
    @discardableResult mutating func undo()->SceneEdit? {
        guard let edit=past.popLast() else {return nil}
        future.append(edit)
        return edit
    }
    mutating func forgetUndone() {future=[]}
    @discardableResult mutating func redo()->SceneEdit? {
        guard let edit=future.popLast() else {return nil}
        past.append(edit)
        return edit
    }
}

enum SceneMeasure:String,CaseIterable {
    case face="Face visible",head="Head turns",mouth="Mouth changes"
}
struct SceneFigure:Equatable {
    struct Compared:Equatable {
        let share,usual:Double
        let viewers:Int
        var points:Int {Int((share*100).rounded()-(usual*100).rounded())}
    }
    let share:Double?
    let viewers:Int
    var compared:Compared?
    var apart:Compared? {compared.flatMap{$0.viewers==viewers ? nil:$0}}
}
extension SceneFigure {
    var reading:String {
        guard let share else {return viewers==0 ? "not measured":"too few people"}
        return share==0 ? "none seen":"\(Int((share*100).rounded()))%"
    }
}
enum SceneOrder:String,CaseIterable {
    case film="Film order",length="Length",shots="Shots",face="Face visible",head="Head turns",mouth="Mouth changes"
}
struct SceneRow:Identifiable,Equatable {
    let number:Int
    let scene:FilmScene
    let end:Double
    let shots,moments:Int
    let figures:[SceneMeasure:SceneFigure]
    var id:Double {scene.start}
    var length:Double {end-scene.start}
    var title:String {scene.name ?? "Scene \(number)"}
    func tested(of people:Int)->String {
        let least=ReactionRules.minimum,most=figures[.mouth]?.viewers ?? 0
        guard people>=least else {return "Fewer than \(least) people"}
        func size(_ n:Int)->String {n<least ? "fewer than \(least)":"\(n)"}
        return ([size(most)+" of \(people) tested"]+SceneMeasure.allCases.compactMap{m in figures[m].flatMap{size($0.viewers)==size(most) ? nil:m.rawValue.lowercased()+" "+size($0.viewers)}}).joined(separator:" · ")
    }
    func value(_ order:SceneOrder)->Double? {
        switch order {
        case .film:return Double(number)
        case .length:return length
        case .shots:return Double(shots)
        case .face:return figures[.face]?.share
        case .head:return figures[.head]?.share
        case .mouth:return figures[.mouth]?.share
        }
    }
}
struct SceneTable {
    static let basis="A viewer counts with readings for at least half the scene and half the rest of the film. When \(ReactionRules.minimum) or more others have the scene but too little of the rest, for example because they left early, the scene's figure counts them too, and the comparison says how many viewers it covers."
    private struct Tally {
        var played=0,tested=0
        var face=0.0,head=0.0,mouth=0.0
        static func -(a:Tally,b:Tally)->Tally {
            Tally(played:a.played-b.played,tested:a.tested-b.tested,face:a.face-b.face,head:a.head-b.head,mouth:a.mouth-b.mouth)
        }
        static func +(a:Tally,b:Tally)->Tally {
            Tally(played:a.played+b.played,tested:a.tested+b.tested,face:a.face+b.face,head:a.head+b.head,mouth:a.mouth+b.mouth)
        }
        func share(_ m:SceneMeasure,of seconds:Int)->Double? {
            guard seconds>0,2*(m == .face ? played:tested)>=seconds else {return nil}
            switch m {
            case .face:return face/Double(played)
            case .head:return head/Double(tested)
            case .mouth:return mouth/Double(tested)
            }
        }
    }
    let rows:[SceneRow]
    let viewers:Int
    let minimum:Int
    init(_ scenes:[FilmScene],shots:ShotList,sessions:[StudioPackage],selection:AudienceSelection?,minimum:Int=5,moments:[ClosedRange<Double>]=[],align:(StudioPackage)->AudienceAlignment) {
        self.minimum=minimum
        let duration=shots.duration,seconds=Int((duration-0.5).rounded(.up))
        var owner=[Int](repeating:0,count:max(0,seconds)),lengths=[Int](repeating:0,count:scenes.count),k=0
        for s in owner.indices where !scenes.isEmpty {
            while k+1<scenes.count,scenes[k+1].start<=Double(s)+0.5 {k+=1}
            owner[s]=k;lengths[k]+=1
        }
        let watched=byPerson(selection.map{cohort(sessions,$0,align:align).chosen} ?? [])
        viewers=watched.count
        let tallies=scenes.isEmpty ? []:watched.map{Self.tally($0,owner,scenes.count)}
        let totals=tallies.map{$0.reduce(Tally(),+)}
        rows=scenes.indices.map{i in
            var figures=[SceneMeasure:SceneFigure]()
            for m in SceneMeasure.allCases {
                let own=tallies.map{$0[i].share(m,of:lengths[i])}
                let both=tallies.indices.compactMap{v in own[v].flatMap{here in (totals[v]-tallies[v][i]).share(m,of:owner.count-lengths[i]).map{(here:here,usual:$0)}}}
                let mean:([Double])->Double={$0.reduce(0,+)/Double($0.count)}
                let compared=both.count<minimum ? nil:SceneFigure.Compared(share:mean(both.map(\.here)),usual:mean(both.map(\.usual)),viewers:both.count)
                let held=own.compactMap{$0},few=held.count-both.count<minimum
                figures[m]=few && compared != nil ? SceneFigure(share:compared!.share,viewers:both.count,compared:compared):SceneFigure(share:held.count>=minimum ? mean(held):nil,viewers:held.count,compared:compared)
            }
            let end=scenes.end(i,duration)
            return SceneRow(number:i+1,scene:scenes[i],end:end,shots:shots.count(scenes[i].start..<max(end,scenes[i].start)),
                moments:moments.filter{$0.lowerBound>=scenes[i].start && $0.lowerBound<end}.count,figures:figures)
        }
    }
    private static func tally(_ visits:[(StudioPackage,AudienceAlignment)],_ owner:[Int],_ count:Int)->[Tally] {
        var out=[Tally](repeating:Tally(),count:count)
        for (s,seat) in seats(visits) where owner.indices.contains(s) {
            let i=owner[s]
            out[i].played+=1
            out[i].face+=seat.face
            guard seat.tested else {continue}
            out[i].tested+=1
            out[i].head+=seat.head
            out[i].mouth+=seat.mouth
        }
        return out
    }
    func ordered(_ order:SceneOrder,falling:Bool)->[SceneRow] {
        rows.sorted{a,b in
            switch (a.value(order),b.value(order)) {
            case (let x?,let y?):return x==y ? a.number<b.number:falling ? x>y:x<y
            case (_?,nil):return true
            case (nil,_?):return false
            case (nil,nil):return a.number<b.number
            }
        }
    }
}
