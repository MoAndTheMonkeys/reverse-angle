import Foundation
import Accelerate
import Combine

enum CutSide:Equatable {
    case first,other
    var opposite:CutSide {self == .first ? .other:.first}
}

struct CutFootage:Equatable {
    enum Kind:Equatable {case present,absent,unmatched}
    fileprivate struct Version:Equatable {
        let spans:[CutSpan]
        let duration:Double
        init(filmAsSeenBy m:CutMapping,length:Double?) {
            self.init(spans:m.spans.map{CutSpan(source:$0.master...$0.master+($0.source.upperBound-$0.source.lowerBound)*$0.rate,master:$0.source.lowerBound,rate:1/$0.rate)},duration:length ?? .infinity)
        }
        init(spans:[CutSpan],duration:Double) {self.spans=spans;self.duration=duration}
        private var loose:Double {
            var end=0.0,out=0.0
            for s in spans.sorted(by:{$0.source.lowerBound<$1.source.lowerBound}) {out+=max(0,s.source.lowerBound-end);end=max(end,s.source.upperBound)}
            return out+max(0,duration-end)
        }
        func at(_ t:Double)->Kind {
            func end(_ s:CutSpan)->Double {s.master+(s.source.upperBound-s.source.lowerBound)*s.rate}
            if spans.contains(where:{$0.master<=t && t<end($0)}) {return .present}
            if loose<=1 {return .absent}
            let before=spans.filter{end($0)<=t}.max{end($0)<end($1)}?.source.upperBound ?? 0
            let after=spans.filter{$0.master>t}.min{$0.master<$1.master}?.source.lowerBound ?? duration
            return abs(after-before)<=1 ? .absent:.unmatched
        }
    }
    private var whole=false
    private var versions=[Version]()
    static let full:CutFootage={var f=CutFootage([]);f.whole=true;return f}()
    init(_ rows:[(StudioPackage,AudienceAlignment)]) {
        var longest=[String:(CutMapping,Double)]()
        for (p,a) in rows {
            guard case .mapping(let m)=a else {whole=true;continue}
            longest[m.source]=(m,max(p.duration,longest[m.source]?.1 ?? 0))
        }
        versions=longest.sorted{$0.key<$1.key}.map{Version(spans:$0.value.0.spans,duration:$0.value.1)}
    }
    func at(_ second:Int)->Kind {
        if whole {return .present}
        let kinds=versions.map{$0.at(Double(second)+0.5)}
        return kinds.contains(.present) ? .present:kinds.contains(.absent) && !kinds.contains(.unmatched) ? .absent:.unmatched
    }
    func missing(_ length:Int)->[Range<Int>] {
        if whole {return []}
        var out=[Range<Int>]()
        for s in 0..<max(0,length) where at(s) != .present {
            if let last=out.last,last.upperBound==s {out[out.count-1]=last.lowerBound..<s+1} else {out.append(s..<s+1)}
        }
        return out
    }
}

struct CutChange:Identifiable,Equatable {
    enum Verdict:Equatable {case changed,similar,tooFew,absent(CutSide),unmatched(CutSide),elsewhere(CutSide),unplaced(CutSide)}
    struct Count:Equatable {
        let moved,tested:Int
        let expected:Double
    }
    let movement:Movement
    let start,end,peak:Int
    let first,other:Count?
    let verdict:Verdict
    let chance:Double?
    let beside:CutSide?
    var picture:String?
    var id:String {movement.rawValue+" \(start) \(verdict) "+(picture ?? "")}
    var cue:Double? {
        switch verdict {
        case .elsewhere,.unplaced:return nil
        default:return Double(max(0,start-ReactionRules.lead))
        }
    }
    func title(_ first:String,_ other:String)->String {
        let name:(CutSide)->String={$0 == .first ? first:other}
        switch verdict {
        case .changed:return "Changed"
        case .similar:return "No clear change"
        case .tooFew:return "Too few viewers"
        case .absent(let side):return "Cut out of "+name(side)
        case .unmatched(let side):return "Not matched in "+name(side)
        case .elsewhere:return "Not in the open film"
        case .unplaced:return "Not matched to the open film"
        }
    }
    func besideLine(_ first:String,_ other:String)->String? {
        beside.map{"Next to a stretch with no matched footage in "+($0 == .first ? first:other)+"."}
    }
    func sentence(_ first:String,_ other:String)->String {lines(first,other).joined(separator:" ")}
    func lines(_ first:String,_ other:String)->[String] {
        let did=movement == .head ? "turned their heads":"changed mouth position"
        let sides=[(CutSide.first,first,self.first),(.other,other,self.other)]
        func alone(_ why:String)->[String] {
            sides.compactMap{_,name,count in count.map{"\(name)\(picture.map{", picture \($0)…"} ?? ""): \($0.moved) of \($0.tested) viewers \(did)."}}+[why+", so it cannot be compared or played here."]
        }
        if case .elsewhere=verdict {return alone("The open film does not have this footage")}
        if case .unplaced=verdict {return alone("This footage was not matched to the open film")}
        var said=false
        return sides.map{side,name,count in
            if verdict == .absent(side) {return "\(name): no footage here."}
            if verdict == .unmatched(side) {return "\(name): no matched footage here."}
            guard let count else {return "\(name): fewer than \(ReactionRules.minimum) viewers measured."}
            defer {said=true}
            return "\(name): \(count.moved) of \(count.tested)"+(said ? ".":" viewers \(did).")
        }
    }
}

struct CutAudience {
    let viewers:[ReactionViewer]
    let footage:CutFootage
}

struct CutChanges:Equatable {
    enum State:Equatable {case compared,repeats,seenBoth(Int),tooShort,tooFew}
    static let rounds=999
    static let threshold=0.05
    let state:State
    let sessions,viewers:[Int]
    let rounds:Int
    let rows:[CutChange]
    let anonymous:Bool
    init(_ state:State,sessions:[Int],viewers:[Int]=[0,0],rounds:Int=0,rows:[CutChange]=[],anonymous:Bool=false) {
        self.state=state;self.sessions=sessions;self.viewers=viewers;self.rounds=rounds;self.rows=rows;self.anonymous=anonymous
    }

    var line:String? {
        switch state {
        case .compared:
            if rows.isEmpty {return "Neither cut has a moment that stood out from chance, so there is nothing to compare. Tested with \(viewers[0]) and \(viewers[1]) viewers."}
            return rows.contains{$0.verdict == .changed} ? nil:"No moment changed clearly between these two audiences."
        case .tooFew:return "Not enough viewers measured to compare movement. Each cut needs \(ReactionRules.minimum) with enough measured time."
        case .repeats:return "Movement is compared on first viewings only."
        case .seenBoth(let n):return "\(n) \(n==1 ? "person":"people") saw both cuts, so these are not two separate audiences. Movement is compared only when different people watched each cut."
        case .tooShort:return "This film is under \(ReactionRules.shortest/60) minutes, too short to compare movement."
        }
    }

    var reach:String? {
        guard state == .compared else {return nil}
        let groups="With \(viewers[0]) and \(viewers[1]) viewers, "
        switch viewers.min()! {
        case ..<10:return groups+"only a change from nearly everyone to nearly no one can show, and even that is sometimes missed. No clear change does not mean the same."
        case ..<20:return groups+"only a change from most viewers to almost none can show. No clear change does not mean the same."
        case ..<30:return groups+"only large changes show, such as 8 in 10 viewers against 2 in 10. No clear change does not mean the same."
        case ..<60:return groups+"a change of 4 in 10 viewers is missed about half the time. No clear change does not mean the same."
        default:return groups+"a change of 2 in 10 viewers is usually missed. No clear change does not mean the same."
        }
    }
    var limits:String {(anonymous ? "":"These are two different audiences. ")+"A changed count does not show why, that the edit caused it, or how anyone felt."}
    var details:[String] {
        ["Listed moments are those where more viewers of one cut, or of both, moved within the same 3 seconds than their own usual movement explains. Both cuts are then counted in the same 3 seconds of the film. Each viewer counts once.",
         "Changed means the gap between the cuts is larger than chance explains. Every viewer's own usual rate is taken out first. The app then deals the viewers into two random groups \(rounds) times, lists the moments again each time, and keeps the largest gap. A moment is called changed when at most 1 random deal in 20 has a gap that large anywhere.",
         "So about 1 comparison in 20 with no real change still names one.",
         "People in one room can copy each other or react to the same noise. If one cut was shown in a single room, a noise there can look like a changed moment.",
         "A cut scene also changes what comes before and after it. Moments next to missing footage are marked.",
         "Seconds without a clear view of the face are left out. They never count as still. Fewer than \(ReactionRules.minimum) viewers are never shown."]
    }

    static func test(_ pair:CutPair,rounds:Int=rounds) async throws->CutChanges {
        let sessions=[pair.first.count,pair.other.count]
        if pair.selection.viewing == .repeated {return CutChanges(.repeats,sessions:sessions)}
        if pair.seenBoth>0 {return CutChanges(.seenBoth(pair.seenBoth),sessions:sessions)}
        let rows=pair.first+pair.other
        let viewers=try await mapped(rows)
        let found=try await test(CutAudience(viewers:Array(viewers.prefix(pair.first.count)),footage:CutFootage(pair.first)),
            CutAudience(viewers:Array(viewers.dropFirst(pair.first.count)),footage:CutFootage(pair.other)),rounds:rounds)
        let film=rows.filter{$0.1 == .signature}.map(\.0.duration).max()
        let outside=try await elsewhere(pair.first,.first,film)+elsewhere(pair.other,.other,film)
        return CutChanges(found.state,sessions:sessions,viewers:found.viewers,rounds:rounds,rows:found.rows+outside,anonymous:rows.contains{$0.0.person==nil})
    }
    private static func mapped(_ rows:[CutPair.Row]) async throws->[ReactionViewer] {
        try await withThrowingTaskGroup(of:(Int,ReactionViewer).self) {group in
            for (i,row) in rows.enumerated() {group.addTask {try Task.checkCancellation();return (i,ReactionViewer(row.0,row.1))}}
            var out=[ReactionViewer?](repeating:nil,count:rows.count)
            for try await (i,viewer) in group {out[i]=viewer}
            return out.map{$0!}
        }
    }
    private static func elsewhere(_ rows:[CutPair.Row],_ side:CutSide,_ film:Double?) async throws->[CutChange] {
        var out=[CutChange]()
        let versions=Dictionary(grouping:rows,by:{$0.0.signature ?? ""}).sorted{$0.key<$1.key}
        for (signature,version) in versions {
            guard case .mapping(let mapping)=version[0].1 else {continue}
            let held=CutFootage.Version(filmAsSeenBy:mapping,length:film)
            let alignment=version[0].1,length=Int(version.map(\.0.duration).max() ?? 0)
            guard version.count>=ReactionRules.minimum,(0..<length).filter({alignment.second($0)==nil}).count>=ReactionRules.join else {continue}
            let own=try await SharedReactions.test(mapped(version.map{($0.0,.own)}))
            out+=own.moments.filter{alignment.second($0.peak)==nil}.map{m in
                let count=CutChange.Count(moved:m.moved,tested:m.tested,expected:m.expected)
                return CutChange(movement:m.movement,start:m.start,end:m.end,peak:m.peak,first:side == .first ? count:nil,other:side == .other ? count:nil,
                    verdict:held.at(Double(m.peak)+0.5) == .absent ? .elsewhere(side):.unplaced(side),chance:nil,beside:nil,picture:versions.count>1 ? String(signature.prefix(12)):nil)
            }
        }
        return out
    }

    static func test(_ first:CutAudience,_ other:CutAudience,seed:UInt64=1,rounds:Int=rounds) async throws->CutChanges {
        let sides=[first,other],sessions=sides.map(\.viewers.count)
        let lengths=sides.map{$0.viewers.map(\.tested.count).max() ?? 0}
        if lengths.contains(where:{$0<ReactionRules.shortest}) {return CutChanges(.tooShort,sessions:sessions)}
        var tracks=[[CutTrack]]()
        for (i,side) in sides.enumerated() {
            let ordered=side.viewers.sorted{$0.id.uuidString<$1.id.uuidString},rules=ReactionRules(length:lengths[i])
            var own=[CutTrack]()
            for movement in [Movement.mouth,.head] {own.append(try await CutTrack(ordered,movement,length:lengths[i],rules:rules,seed:seed,rounds:rounds))}
            tracks.append(own)
        }
        let viewers=tracks.map{$0[0].viewers},enough=viewers.allSatisfy{$0>=ReactionRules.minimum}
        let contrast=enough ? try await CutContrast(tracks[0],tracks[1],length:lengths.max()!,seed:seed,rounds:rounds):nil
        let gaps=contrast?.observed() ?? []
        let peaks=try await contrast?.shuffled(seed:seed,rounds:rounds) ?? []
        var rows=[CutChange]()
        for m in 0..<2 {
            let a=tracks[0][m],b=tracks[1][m]
            for range in CutTrack.joined(a.moments+b.moments) {
                let hit=gaps.filter{$0.movement==m && range.contains($0.second)}.max{$0.gap<$1.gap},peak=hit?.second ?? CutTrack.leading(a,b,range)
                let kinds=sides.map{$0.footage.at(peak)}
                let near=(max(0,range.lowerBound-ReactionRules.lead)...range.upperBound+ReactionRules.lead).filter{$0<lengths.max()!}
                let beside:CutSide?=near.contains{first.footage.at($0) != .present} ? .first:near.contains{other.footage.at($0) != .present} ? .other:nil
                var chance:Double?
                let verdict:CutChange.Verdict
                if let hit {
                    let p=Double(1+peaks.filter{$0>=hit.gap-1e-3}.count)/Double(rounds+1)
                    chance=p
                    verdict=p<=threshold ? .changed:.similar
                } else if let lost=kinds.firstIndex(where:{$0 != .present}) {
                    let side:CutSide=lost==0 ? .first:.other
                    verdict=kinds[lost] == .absent ? .absent(side):.unmatched(side)
                } else {verdict=a.enough(peak) && b.enough(peak) ? .similar:.tooFew}
                rows.append(CutChange(movement:a.movement,start:range.lowerBound,end:range.upperBound,peak:peak,first:a.count(peak),other:b.count(peak),
                    verdict:verdict,chance:chance,beside:hit==nil ? nil:beside))
            }
        }
        return CutChanges(enough ? .compared:.tooFew,sessions:sessions,viewers:viewers,rounds:rounds,rows:rows.sorted{($0.start,$0.movement.rawValue)<($1.start,$1.movement.rawValue)})
    }
}

private extension ReactionViewer {
    func stirring(_ second:Int,_ movement:Movement)->Bool {tested.indices.contains(second) && tested[second] && flags(movement)[second]}
}

struct CutTrack {
    let movement:Movement
    let field:MovementField
    let skipped:Int
    let cutoff:Float
    let moments:[SharedMoment]
    private let moved,tested,excess,spread:[Float]
    var viewers:Int {field.viewers.count}
    init(_ ordered:[ReactionViewer],_ movement:Movement,length:Int,rules:ReactionRules,seed:UInt64,rounds:Int) async throws {
        self.movement=movement;skipped=rules.skipped
        field=try MovementField(ordered,movement,length:length,rules:rules)
        let all=field.viewers.indices
        excess=field.sum(all,plane:0);spread=field.sum(all,plane:1);moved=field.sum(all,plane:2);tested=field.sum(all,plane:3)
        guard field.viewers.count>=ReactionRules.minimum else {cutoff = .infinity;moments=[];return}
        let peaks=try await field.shuffled(seed:seed,rounds:rounds,shift:rules.shift)
        cutoff=Self.cutoff(peaks)
        moments=field.moments(movement,above:peaks,threshold:ReactionRules.threshold,skipped:rules.skipped)
    }
    static func cutoff(_ peaks:[Float])->Float {
        let allowed=Int(ReactionRules.threshold*Double(peaks.count+1)+1e-9)-1
        return allowed<0 ? .infinity:peaks[peaks.count-1-allowed]
    }
    func slot(_ second:Int)->Int? {
        let t=second-skipped
        return t>=0 && t<field.length ? t:nil
    }
    func enough(_ second:Int)->Bool {slot(second).map{tested[$0]>=Float(ReactionRules.minimum)} ?? false}
    func count(_ second:Int)->CutChange.Count? {
        guard enough(second),let t=slot(second) else {return nil}
        return CutChange.Count(moved:Int(moved[t]),tested:Int(tested[t]),expected:Double(moved[t]-excess[t]))
    }
    func score(_ second:Int)->Float {
        guard let t=slot(second),tested[t]>0 else {return -.infinity}
        return excess[t]/(spread[t]+ReactionRules.floor).squareRoot()
    }
    static func joined(_ moments:[SharedMoment])->[ClosedRange<Int>] {
        var out=[ClosedRange<Int>]()
        for m in moments.sorted(by:{$0.start<$1.start}) {
            if let last=out.last,m.start-last.upperBound<=ReactionRules.join {out[out.count-1]=last.lowerBound...max(last.upperBound,m.end)} else {out.append(m.seconds)}
        }
        return out
    }
    static func leading(_ a:CutTrack,_ b:CutTrack,_ range:ClosedRange<Int>)->Int {
        (a.moments+b.moments).filter{range.contains($0.peak)}.map(\.peak).max{max(a.score($0),b.score($0))<max(a.score($1),b.score($1))} ?? range.lowerBound
    }
}

struct CutContrast {
    private struct Spot {
        let movement,second:Int
        let seen,dealt:[Float]
    }
    private struct Group {
        let excess,spread,moved,tested,fresh,room,square:Float
        func stands(_ cutoff:Float)->Bool {
            tested>=Float(ReactionRules.minimum) && moved>=Float(ReactionRules.least) && excess/(spread+ReactionRules.floor).squareRoot()>cutoff
        }
        static func -(a:Group,b:Group)->Group {
            Group(excess:a.excess-b.excess,spread:a.spread-b.spread,moved:a.moved-b.moved,tested:a.tested-b.tested,fresh:a.fresh-b.fresh,room:a.room-b.room,square:a.square-b.square)
        }
    }
    private static let planes=7
    private let spots:[Spot]
    private let sizes:[Int]
    private let cells,total,pooled:[Float]
    private var whole=[Group]()
    var size:Int {spots.count}

    init(_ first:[CutTrack],_ other:[CutTrack],length:Int,seed:UInt64,rounds:Int) async throws {
        let sizes=[first[0].viewers,other[0].viewers],everyone=sizes[0]+sizes[1],step=300
        let parts=first.indices.flatMap{m->[(Int,Range<Int>)] in
            let sides=[first[m],other[m]],from=sides.map(\.skipped).max()!,to=sides.map{$0.skipped+$0.field.length}.min()!
            return stride(from:from,to:max(from,to),by:step).map{(m,$0..<min(to,$0+step))}
        }
        var dealt=[[Float]]()
        for m in first.indices {dealt.append(try await Self.dealt(first[m],other[m],length:length,seed:seed,rounds:rounds))}
        let made=try await withThrowingTaskGroup(of:(Int,[Spot],[Float]).self) {group in
            for (n,(m,seconds)) in parts.enumerated() {
                group.addTask {[dealt] in
                    try Task.checkCancellation()
                    let (spots,cells)=Self.scan(m,seconds,[first[m],other[m]],sizes,dealt[m])
                    return (n,spots,cells)
                }
            }
            return try await group.reduce(into:[]){$0.append($1)}.sorted{$0.0<$1.0}
        }
        spots=made.flatMap(\.1)
        self.sizes=sizes
        let width=Self.planes*spots.count
        var cells=[Float](repeating:0,count:everyone*width),at=0
        for (_,found,columns) in made {
            for n in found.indices {
                for i in 0..<everyone {for k in 0..<Self.planes {cells[i*width+at+k]=columns[(n*everyone+i)*Self.planes+k]}}
                at+=Self.planes
            }
        }
        self.cells=cells
        total=(0..<everyone).reduce(into:[Float](repeating:0,count:width)){sum,i in for k in 0..<width {sum[k]+=cells[i*width+k]}}
        pooled=spots.indices.map{[total] i in total[i*Self.planes]/(total[i*Self.planes+1]+ReactionRules.floor).squareRoot()}
        whole=total.withUnsafeBufferPointer{all in spots.indices.map{group(all.baseAddress!,$0)}}
    }
    private static func dealt(_ first:CutTrack,_ other:CutTrack,length:Int,seed:UInt64,rounds:Int) async throws->[Float] {
        let deals=8,rules=ReactionRules(length:length)
        let everyone=try MovementField(first.field.viewers+other.field.viewers,first.movement,length:length,rules:rules)
        var random=SeededGenerator(seed ^ 0xE7037ED1A0B428DB),peaks=[[Float](),[Float]()]
        for deal in 0..<deals {
            let order=everyone.viewers.indices.shuffled(using:&random),share=(rounds+deal)/deals
            for (side,group) in [order.prefix(first.viewers),order.dropFirst(first.viewers)].enumerated() {
                peaks[side]+=try await MovementField(everyone,group).shuffled(seed:random.next(),rounds:share,shift:rules.shift)
            }
        }
        return zip(peaks,[first,other]).map{let limit=CutTrack.cutoff($0.sorted());return limit.isFinite ? limit:$1.cutoff}
    }
    private static func scan(_ m:Int,_ seconds:Range<Int>,_ sides:[CutTrack],_ sizes:[Int],_ dealt:[Float])->([Spot],[Float]) {
        let everyone=sizes[0]+sizes[1]
        var spots=[Spot](),cells=[Float](),column=[Float](repeating:0,count:everyone*planes),still=[Float](),spread=[Float]()
        for s in seconds where sides.allSatisfy({$0.enough(s)}) {
            still.removeAll(keepingCapacity:true);spread.removeAll(keepingCapacity:true)
            var gain:Float=0,movers=0,i=0
            for track in sides {
                let length=track.field.length,t=track.slot(s)!
                for v in 0..<track.viewers {
                    let at=v*MovementField.planes*length+t,excess=track.field.cells[at],moved=track.field.cells[at+2*length],tested=track.field.cells[at+3*length]
                    let usual=moved-excess
                    let free=tested>0 && !track.field.viewers[v].stirring(s-2,track.movement),room=free ? 1-usual:0
                    if tested>0 {
                        spread.append(usual*(1-usual))
                        if moved>0 {movers+=1;gain+=excess} else {still.append(usual)}
                    }
                    column[i]=excess;column[i+1]=tested>0 ? usual*(1-usual):0;column[i+2]=moved;column[i+3]=tested
                    column[i+4]=free ? excess:0;column[i+5]=room;column[i+6]=room*room
                    i+=planes
                }
            }
            guard movers>=ReactionRules.least else {continue}
            still.sort();spread.sort()
            let away=everyone-spread.count
            let within=(0..<2).contains{side in
                let loss=still.prefix(max(0,sizes[side]-away-movers)).reduce(0,+),held=spread.prefix(max(0,sizes[side]-away)).reduce(0,+)
                return (gain-loss)/(held+ReactionRules.floor).squareRoot()>min(sides[side].cutoff,dealt[side])
            }
            guard within else {continue}
            spots.append(Spot(movement:m,second:s,seen:sides.map(\.cutoff),dealt:dealt))
            cells+=column
        }
        return (spots,cells)
    }
    private func group(_ sum:UnsafePointer<Float>,_ spot:Int)->Group {
        let at=spot*Self.planes
        return Group(excess:sum[at],spread:sum[at+1],moved:sum[at+2],tested:sum[at+3],fresh:sum[at+4],room:sum[at+5],square:sum[at+6])
    }
    private func gap(_ a:Group,_ b:Group,_ cutoffs:[Float])->Float? {
        let least=Float(ReactionRules.minimum)-0.5
        guard a.tested>=least,b.tested>=least,a.room>=1,b.room>=1,a.stands(cutoffs[0]) || b.stands(cutoffs[1]) else {return nil}
        let shared=max(0,min(1,(a.fresh+b.fresh)/(a.room+b.room)))
        func spread(_ g:Group)->Float {((1-shared)*(g.room-g.square+shared*g.square)+ReactionRules.floor)/(g.room*g.room)}
        return abs(a.fresh/a.room-b.fresh/b.room)/(spread(a)+spread(b)).squareRoot()
    }
    private func add(_ viewers:some Sequence<Int>,into sum:UnsafeMutablePointer<Float>) {
        let width=vDSP_Length(total.count)
        vDSP_vclr(sum,1,width)
        cells.withUnsafeBufferPointer{cells in for v in viewers {vDSP_vadd(sum,1,cells.baseAddress!+v*total.count,1,sum,1,width)}}
    }
    private func rows(_ sum:UnsafePointer<Float>,_ cutoffs:KeyPath<Spot,[Float]>,swapped:Bool,_ found:(_ movement:Int,_ second:Int,_ gap:Float)->Void) {
        var last:Spot?,best:(second:Int,gap:Float,score:Float)?
        func close() {if let last,let best {found(last.movement,best.second,best.gap)};best=nil}
        for (i,spot) in spots.enumerated() {
            let chosen=group(sum,i),left=whole[i]-chosen
            guard let gap=swapped ? gap(left,chosen,spot[keyPath:cutoffs]):gap(chosen,left,spot[keyPath:cutoffs]) else {continue}
            if last?.movement != spot.movement || spot.second-(last?.second ?? 0)>ReactionRules.join {close()}
            last=spot
            let score=pooled[i]
            if score>best?.score ?? -.infinity {best=(spot.second,gap,score)}
        }
        close()
    }
    func observed()->[(movement:Int,second:Int,gap:Float)] {
        guard !spots.isEmpty else {return []}
        var sum=[Float](repeating:0,count:total.count),out=[(movement:Int,second:Int,gap:Float)]()
        add(0..<sizes[0],into:&sum)
        rows(sum,\.seen,swapped:false){out.append(($0,$1,$2))}
        return out
    }
    func shuffled(seed:UInt64,rounds:Int) async throws->[Float] {
        guard !spots.isEmpty else {return []}
        let workers=min(rounds,max(1,ProcessInfo.processInfo.activeProcessorCount-2)),flip=sizes[1]<sizes[0],small=min(sizes[0],sizes[1]),everyone=sizes[0]+sizes[1]
        return try await withThrowingTaskGroup(of:[Float].self) {tasks in
            for worker in 0..<workers {
                tasks.addTask {
                    let sum=UnsafeMutablePointer<Float>.allocate(capacity:total.count)
                    defer {sum.deallocate()}
                    var out=[Float](),order=Array(0..<everyone)
                    for round in stride(from:worker,to:rounds,by:workers) {
                        try Task.checkCancellation()
                        var random=SeededGenerator(seed &+ UInt64(round+1) &* 0xA0761D6478BD642F)
                        for i in 0..<everyone {order[i]=i}
                        for i in 0..<small {order.swapAt(i,i+Int(random.next().multipliedFullWidth(by:UInt64(everyone-i)).high))}
                        add(order.prefix(small),into:sum)
                        var best = -Float.infinity
                        rows(sum,\.dealt,swapped:flip){best=max(best,$2)}
                        out.append(best)
                    }
                    return out
                }
            }
            return try await tasks.reduce(into:[]){$0+=$1}
        }
    }
}

@MainActor final class CutChangeDesk:ObservableObject {
    private struct Key:Equatable {
        let first,other:ReactionKey
        let selection:AudienceSelection
        let cut:String
        let seenBoth:Int
        init(_ p:CutPair) {first=ReactionKey(p.first);other=ReactionKey(p.other);selection=p.selection;cut=p.cut;seenBoth=p.seenBoth}
    }
    @Published private(set) var found:CutChanges?
    @Published private(set) var testing=false
    private var asked:Key?
    private var task:Task<Void,Never>?
    private let work:(CutPair) async throws->CutChanges
    init(_ work:@escaping (CutPair) async throws->CutChanges={try await CutChanges.test($0)}) {self.work=work}
    func ask(_ pair:CutPair?) {
        let pair=pair.flatMap{$0.refusal==nil ? $0:nil},key=pair.map(Key.init)
        guard key != asked else {return}
        task?.cancel()
        task=nil
        asked=key
        found=nil
        testing=pair != nil
        guard let pair,let key else {return}
        let work=work
        task=Task.detached(priority:.userInitiated){[weak self] in
            guard let answer=try? await work(pair) else {return}
            await self?.show(answer,key)
        }
    }
    private func show(_ answer:CutChanges,_ key:Key) {
        guard key==asked else {return}
        found=answer
        testing=false
    }
    func settled() async {await task?.value}
}
