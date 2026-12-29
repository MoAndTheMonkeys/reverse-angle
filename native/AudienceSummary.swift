import Foundation

enum AudienceAlignment:Equatable {
    case own,signature,mapping(CutMapping),unaligned
    var overlay:Bool {
        switch self {
        case .signature:return true
        case .mapping(let m):return m.picture != false
        case .own,.unaligned:return false
        }
    }
    func covers(_ p:StudioPackage)->Bool {
        guard case .mapping(let m)=self else {return self != .unaligned}
        let length=p.bins.reduce(0){$0+$1.span},frame=0.05
        return m.spans.filter{$0.master>=0}.reduce(0){$0+max(0,min($1.source.upperBound,length)-max($1.source.lowerBound,0))}>=length-frame
    }
    func second(_ s:Int)->Int? {
        switch self {
        case .own,.signature:return s
        case .mapping(let m):return m.time(Double(s)+0.5).map{Int(floor($0))}
        case .unaligned:return nil
        }
    }
}
enum Viewing:String,CaseIterable {
    case first="First viewings",repeated="Repeat viewings"
}
struct AudienceSelection:Equatable {
    var cut:String
    var sites:Set<String>=[]
    var from:Date?=nil
    var through:Date?=nil
    var viewing:Viewing = .first
    func admits(_ p:StudioPackage)->Bool {refusal(p)==nil}
}
func viewings(_ sessions:[StudioPackage])->[UUID:Viewing] {
    var seen=Set<String>(),out=[UUID:Viewing]()
    for p in sessions.sorted(by:{($0.made,$0.id.uuidString)<($1.made,$1.id.uuidString)}) {
        guard let person=p.person else {out[p.id] = .first;continue}
        out[p.id]=seen.insert(person).inserted ? .first : .repeated
    }
    return out
}

func cohort(_ all:[StudioPackage],_ selection:AudienceSelection,align:(StudioPackage)->AudienceAlignment)->(chosen:[(StudioPackage,AudienceAlignment)],excluded:[AudienceExclusion:Int]) {
    let occurrence=viewings(all)
    var chosen=[(StudioPackage,AudienceAlignment)](),excluded=[AudienceExclusion:Int]()
    for p in all where selection.admits(p) {
        if occurrence[p.id] != selection.viewing {excluded[.otherViewing,default:0]+=1;continue}
        let a=align(p)
        if a == .unaligned {excluded[.unaligned,default:0]+=1;continue}
        chosen.append((p,a))
    }
    return (chosen,excluded)
}
extension StudioPackage {
    var person:String? {participant.map{study+"\u{1f}"+$0}}
    func mapped(_ alignment:AudienceAlignment)->[Int:StudioBin] {
        guard alignment != .unaligned else {return [:]}
        let supported=plausibleEyeTime
        let own=zip(bins,movementTested).map{b,tested->StudioBin in
            var b=b
            if !supported {b.on=0;b.outside=0;b.unknown=b.span;b.x=nil;b.y=nil;b.side=nil}
            b.movementTested=tested;b.headTurn=b.headTurn && tested;b.mouthChange=b.mouthChange && tested
            return b
        }
        guard case .mapping(let mapping)=alignment else {
            return own.reduce(into:Dictionary(minimumCapacity:own.count)){out,b in out[b.second]=out[b.second].map{merge($0,b)} ?? b}
        }
        let spans=mapping.spans.sorted{$0.source.lowerBound<$1.source.lowerBound}
        var out=[Int:StudioBin](minimumCapacity:own.count),moves=out,nearest=[Int:(share:Double,bin:StudioBin)]()
        var first=0,held=[Int:[StudioSide:Double]](),places=nearest
        for b in own where b.span>0 {
            let from=Double(b.second),to=from+b.span
            while first<spans.count,spans[first].source.upperBound<=from {first+=1}
            for span in spans[first...].prefix(while:{$0.source.lowerBound<to}) {
                let a=span.master+(max(from,span.source.lowerBound)-span.source.lowerBound)*span.rate
                let z=span.master+(min(to,span.source.upperBound)-span.source.lowerBound)*span.rate
                guard a>=0,z>a else {continue}
                for s in Int(a)...Int(z) {
                    let share=min(z,Double(s+1))-max(a,Double(s)),k=share/b.span
                    guard share>1e-6 else {continue}
                    let part=StudioBin(second:s,span:share,on:b.on*k,outside:b.outside*k,unknown:b.unknown*k,face:b.face*k,x:b.x,y:b.y)
                    if let side=b.side {held[s,default:[:]][side,default:0]+=share}
                    out[s]=out[s].map{merge($0,part)} ?? part
                    if b.on*k>places[s]?.share ?? 0 {places[s]=(b.on*k,b)}
                    if share>nearest[s]?.share ?? 0 {nearest[s]=(share,b)}
                }
            }
            if let s=alignment.second(b.second) {moves[s]=moves[s].map{merge($0,b)} ?? b}
        }
        for (s,part) in out {
            guard part.span>=0.5-1e-6,let move=moves[s] ?? nearest[s]?.bin else {out[s]=nil;continue}
            out[s]?.movementTested=move.movementTested;out[s]?.headTurn=move.headTurn;out[s]?.mouthChange=move.mouthChange
            out[s]?.side=held[s].flatMap{StudioSide.most($0,of:part.span)}
            if part.on>0,let spot=places[s]?.bin {out[s]?.x=spot.x;out[s]?.y=spot.y}
        }
        return out
    }
}

struct Seat {
    var on=0.0,outside=0.0,unknown=0.0,face=0.0,head=0.0,mouth=0.0
    var tested=false
    var point:(x:Double,y:Double)?
    var side:StudioSide?
    init(_ b:StudioBin) {
        on=b.on/b.span;outside=b.outside/b.span;unknown=b.unknown/b.span;face=min(1,b.face/b.span)
        tested=b.movementTested==true;head=b.headTurn ? 1:0;mouth=b.mouthChange ? 1:0
        if b.on>0,let x=b.x,let y=b.y,(0...1).contains(x),(0...1).contains(y) {point=(x,y)}
        // Packages from before sides existed still count among the measured viewers.
        side=b.side ?? (on+outside<0.5 ? nil:outside>on ? .outside:.unclear)
    }
    init(_ visits:[Seat]) {
        func mean(_ of:[Seat],_ value:KeyPath<Seat,Double>)->Double {of.isEmpty ? 0:of.reduce(0){$0+$1[keyPath:value]}/Double(of.count)}
        let moving=visits.filter(\.tested)
        on=mean(visits,\.on);outside=mean(visits,\.outside);unknown=mean(visits,\.unknown);face=mean(visits,\.face)
        tested = !moving.isEmpty;head=mean(moving,\.head);mouth=mean(moving,\.mouth)
        let seen=visits.first{$0.point != nil} ?? visits.first{$0.side != nil}
        point=seen?.point;side=seen?.side
    }
}
func seats(_ visits:[(StudioPackage,AudienceAlignment)])->[Int:Seat] {
    if visits.count==1 {return visits[0].0.mapped(visits[0].1).filter{$0.value.span>0}.mapValues(Seat.init)}
    var all=[Int:[Seat]]()
    for (p,a) in visits.sorted(by:{($0.0.made,$0.0.id.uuidString)<($1.0.made,$1.0.id.uuidString)}) {
        for (s,b) in p.mapped(a) where b.span>0 {all[s,default:[]].append(Seat(b))}
    }
    return all.mapValues{Seat($0)}
}
func byPerson(_ chosen:[(StudioPackage,AudienceAlignment)])->[[(StudioPackage,AudienceAlignment)]] {
    Dictionary(grouping:chosen){$0.0.person ?? $0.0.id.uuidString}.sorted{$0.key<$1.key}.map(\.value)
}
private struct Tally {
    var eligible=0,measured=0,tested=0,sided=0
    var sides=[StudioSide:Int]()
    var on=0.0,outside=0.0,unknown=0.0,picture=0.0,face=0.0,head=0.0,mouth=0.0
    mutating func add(_ s:Seat) {
        eligible+=1;on+=s.on;outside+=s.outside;unknown+=s.unknown;face+=s.face
        if s.on+s.outside>0 {measured+=1;picture+=s.on/(s.on+s.outside)}
        if let side=s.side {sided+=1;sides[side,default:0]+=1}
        if s.tested {tested+=1;head+=s.head;mouth+=s.mouth}
    }
}

enum AudienceExclusion:String,CaseIterable {
    case otherViewing="Other viewing occurrence"
    case unaligned="Not aligned to this master"
}
struct AudienceSecond {
    static let grid=4
    let second:Int
    let viewers,eligible,measured,tested:Int
    let on,outside,unknown,picture,face,headTurn,mouthChange:Double?
    let cells:[Int]?
    let withheldPoints:Int
    let sided:Int
    // Only the name: a count that moves by one when a session arrives would tell where that viewer looked.
    let side:StudioSide?
    var missing:Int {viewers-eligible}
    var suppressed:Bool {unknown==nil}
    func count(_ share:Double?)->Int? {share.map{Int(($0*Double(tested)).rounded())}}
}
struct AudienceSummary {
    let seconds:[AudienceSecond]
    let sessions,viewers,measurable:Int
    let measured,sided:Bool
    // Two views that differ by one site, day, unmatched session or partly matched session would give a single viewer's place away by subtraction.
    let whole:Bool
    let people:Int?
    let excluded:[AudienceExclusion:Int]
    let overlay:Bool
    let minimum:Int
    func at(_ t:Double)->AudienceSecond? {
        let s=Int(floor(t))
        return seconds.indices.contains(s) ? seconds[s] : nil
    }
    // Only a side that more than half of the viewers share is named, and only when enough people are on it.
    private static func shared(_ t:Tally,_ minimum:Int)->StudioSide? {
        for side in [StudioSide.left,.middle,.right] {
            if let n=t.sides[side],n>=minimum,2*n>t.sided {return side}
        }
        return nil
    }
    init(_ all:[StudioPackage],selection:AudienceSelection,minimum:Int=5,align:(StudioPackage)->AudienceAlignment) {
        self.minimum=minimum
        let (chosen,excluded)=cohort(all,selection,align:align)
        self.excluded=excluded
        let whole=selection.sites.isEmpty && selection.from==nil && selection.through==nil && excluded[.unaligned]==nil
            && (chosen.allSatisfy{$0.1==chosen.first?.1} || chosen.allSatisfy{$0.1.covers($0.0)})
        self.whole=whole
        sessions=chosen.count
        overlay = !chosen.isEmpty && chosen.allSatisfy{$0.1.overlay}
        let rows=byPerson(chosen)
        viewers=rows.count
        people=chosen.allSatisfy{$0.0.person != nil} ? rows.count : nil
        let grid=AudienceSecond.grid,squares=grid*grid
        var tallies=[Tally](),cells=[Int]()
        func add(_ s:Int,_ seat:Seat) {
            if s>=tallies.count {
                tallies+=Array(repeating:Tally(),count:s+1-tallies.count)
                cells+=Array(repeating:0,count:tallies.count*squares-cells.count)
            }
            tallies[s].add(seat)
            if let p=seat.point {cells[s*squares+min(grid-1,Int(p.y*Double(grid)))*grid+min(grid-1,Int(p.x*Double(grid)))]+=1}
        }
        for visits in rows {for (s,seat) in seats(visits) {add(s,seat)}}
        let count=rows.count
        seconds=tallies.enumerated().map{s,t in
            func mean(_ sum:Double,_ of:Int)->Double? {of>=minimum ? sum/Double(of) : nil}
            let measured=t.measured>=minimum,here=Array(cells[s*squares..<(s+1)*squares]),points=here.reduce(0,+)
            return AudienceSecond(second:s,viewers:count,eligible:t.eligible,measured:t.measured,tested:t.tested,
                on:measured ? mean(t.on,t.eligible) : nil,outside:measured ? mean(t.outside,t.eligible) : nil,
                unknown:mean(t.unknown,t.eligible),picture:mean(t.picture,t.measured),face:mean(t.face,t.eligible),
                headTurn:mean(t.head,t.tested),mouthChange:mean(t.mouth,t.tested),
                cells:whole && points>=minimum ? here.map{$0<minimum ? 0:$0} : nil,
                withheldPoints:!whole ? 0:points>=minimum ? here.filter{$0<minimum}.reduce(0,+) : points,
                sided:t.sided,side:whole ? Self.shared(t,minimum):nil)
        }
        measured=seconds.contains{$0.measured>0}
        sided=seconds.contains{$0.sided>0}
        measurable=seconds.filter{$0.picture != nil}.count
    }
}
enum ComparisonRefusal:String,Equatable {
    case noMaster="Open a master first. Two cuts are compared only on one master's clock."
    case sameCut="Choose a second cut that differs from the first."
    case studies="The two cuts do not come from one shared study, so they are not compared."
    case seen="Everyone who watched one of these cuts had already seen the other, so it has no first viewing to compare."
    case viewing="One of these cuts has no session of this viewing type in the view."
    case empty="One of the cuts has no session in this view aligned to this master by matching signature or a confirmed mapping."
}
enum ComparisonCaveat:String,CaseIterable {
    case repeatViewings="Repeat viewings: viewers may have seen the other cut first, so a difference can come from familiarity rather than the cut."
    case sharedPeople="Some people are in both groups, so the groups are not independent."
    case unknownPeople="Some sessions are anonymous, so it cannot be shown that the two groups are different people."
    case sites="The groups were screened at different sites, so a difference can come from the audience rather than the cut."
    case partial="Parts of the master are covered by only one cut. No difference is shown there."
}
struct ComparisonSecond {
    let second:Int
    let first,other:AudienceSecond?
    private func change(_ value:KeyPath<AudienceSecond,Double?>)->Double? {
        guard let a=first?[keyPath:value],let b=other?[keyPath:value] else {return nil}
        return b-a
    }
    var on:Double? {change(\.on)}
    var picture:Double? {change(\.picture)}
    var outside:Double? {change(\.outside)}
    var unknown:Double? {change(\.unknown)}
}
struct CutPair {
    typealias Row=(StudioPackage,AudienceAlignment)
    let selection:AudienceSelection
    let cut:String
    let first,other:[Row]
    let studies:Set<String>
    let refusal:ComparisonRefusal?
    let seenBoth:Int
    init(_ all:[StudioPackage],first selection:AudienceSelection,other cut:String,master:String?,align:(StudioPackage)->AudienceAlignment) {
        var otherSelection=selection
        otherSelection.cut=cut
        self.selection=selection;self.cut=cut
        let occurrence=viewings(all)
        func held(_ s:AudienceSelection)->[Row] {all.filter(s.admits).map{($0,align($0))}.filter{$0.1 != .unaligned && $0.1 != .own}}
        func group(_ s:AudienceSelection)->[Row] {held(s).filter{occurrence[$0.0.id]==s.viewing}}
        let a=group(selection),b=group(otherSelection)
        first=a;other=b
        studies=Set(all.filter(selection.admits).map(\.study))
        let otherStudies=Set(all.filter(otherSelection.admits).map(\.study))
        func absent(_ s:AudienceSelection,_ g:[Row],after cut:String)->ComparisonRefusal? {
            guard g.isEmpty else {return nil}
            let held=held(s)
            guard !held.isEmpty else {return .empty}
            let familiar=held.allSatisfy{p,_ in all.contains{$0.cut==cut && $0.study==p.study && $0.participant==p.participant && ($0.made,$0.id.uuidString)<(p.made,p.id.uuidString)}}
            return s.viewing == .first && familiar ? .seen : .viewing
        }
        refusal=master == nil ? .noMaster : cut==selection.cut ? .sameCut
            : studies.count != 1 || studies != otherStudies ? .studies : absent(selection,a,after:cut) ?? absent(otherSelection,b,after:selection.cut)
        func people(_ cut:String)->Set<String> {Set(all.filter{$0.cut==cut}.compactMap(\.person))}
        seenBoth=Set((a+b).compactMap(\.0.person)).intersection(people(selection.cut)).intersection(people(cut)).count
    }
}
struct AudienceComparison {
    let refusal:ComparisonRefusal?
    let study:String?
    let first,other:AudienceSummary?
    let firstCut,otherCut:String
    let firstSignatures,otherSignatures:[String]
    let firstMissing,otherMissing:[Range<Int>]
    let caveats:[ComparisonCaveat]
    let seconds:[ComparisonSecond]
    func at(_ t:Double)->ComparisonSecond? {
        let s=Int(floor(t))
        return seconds.indices.contains(s) ? seconds[s] : nil
    }
    init(_ all:[StudioPackage],first selection:AudienceSelection,other cut:String,master:String?,minimum:Int=5,align:(StudioPackage)->AudienceAlignment) {
        let pair=CutPair(all,first:selection,other:cut,master:master,align:align),refusal=pair.refusal
        let a=pair.first.map(\.0),b=pair.other.map(\.0)
        var otherSelection=selection
        otherSelection.cut=cut
        firstCut=selection.cut;otherCut=cut
        firstSignatures=Set(a.compactMap(\.signature)).sorted()
        otherSignatures=Set(b.compactMap(\.signature)).sorted()
        self.refusal=refusal
        guard refusal == nil else {study=nil;first=nil;other=nil;caveats=[];seconds=[];firstMissing=[];otherMissing=[];return}
        study=pair.studies.first
        let x=AudienceSummary(all,selection:selection,minimum:minimum,align:align),y=AudienceSummary(all,selection:otherSelection,minimum:minimum,align:align)
        first=x;other=y
        let end=max(x.seconds.count,y.seconds.count)
        seconds=(0..<end).map{s in ComparisonSecond(second:s,first:x.seconds.indices.contains(s) ? x.seconds[s] : nil,other:y.seconds.indices.contains(s) ? y.seconds[s] : nil)}
        firstMissing=CutFootage(pair.first).missing(end);otherMissing=CutFootage(pair.other).missing(end)
        let people={(g:[StudioPackage]) in Set(g.compactMap(\.person))}
        var caveats=[ComparisonCaveat]()
        if selection.viewing == .repeated {caveats.append(.repeatViewings)}
        if !people(a).isDisjoint(with:people(b)) {caveats.append(.sharedPeople)}
        if (a+b).contains(where:{$0.participant == nil}) {caveats.append(.unknownPeople)}
        if Set(a.map(\.site)) != Set(b.map(\.site)) {caveats.append(.sites)}
        if seconds.filter({(($0.first?.eligible ?? 0)>0) != (($0.other?.eligible ?? 0)>0)}).count>1 {caveats.append(.partial)}
        self.caveats=caveats
    }
}
private func merge(_ a:StudioBin,_ b:StudioBin)->StudioBin {
    func blend(_ u:Double?,_ v:Double?)->Double? {
        let parts=[(u,a.on),(v,b.on)].compactMap{p in p.0.map{($0,p.1)}}.filter{$0.1>0}
        let weight=parts.map(\.1).reduce(0,+)
        return weight>0 ? parts.map{$0.0*$0.1}.reduce(0,+)/weight : nil
    }
    var held=[StudioSide:Double]()
    for bin in [a,b] {if let side=bin.side {held[side,default:0]+=bin.span}}
    return StudioBin(second:a.second,span:a.span+b.span,on:a.on+b.on,outside:a.outside+b.outside,unknown:a.unknown+b.unknown,face:a.face+b.face,
        x:blend(a.x,b.x),y:blend(a.y,b.y),side:StudioSide.most(held,of:a.span+b.span),headTurn:a.headTurn||b.headTurn,mouthChange:a.mouthChange||b.mouthChange,movementTested:a.movementTested==true||b.movementTested==true)
}

struct AudienceMoment:Identifiable,Equatable {
    let start,end:Int
    let picture,around:Double
    var id:Int {start}
}
extension AudienceSummary {
    static let shortest=30
    func moments(drop:Double=0.15)->[AudienceMoment] {
        let known=seconds.compactMap(\.picture).sorted()
        guard known.count>=Self.shortest else {return []}
        let usual=known[known.count/2]
        var found=[AudienceMoment]()
        for s in seconds {
            guard let v=s.picture,usual-v>=drop else {continue}
            if let last=found.last,last.end==s.second-1 {
                found[found.count-1]=AudienceMoment(start:last.start,end:s.second,picture:min(last.picture,v),around:usual)
            } else {found.append(AudienceMoment(start:s.second,end:s.second,picture:v,around:usual))}
        }
        return found
    }
}

struct LaneColumn:Equatable {
    let seconds:Range<Int>
    let value:Double?
    static func fold(_ values:[Double?],span:Double,width:Double,_ pick:([Double])->Double)->[LaneColumn] {
        let step=max(1,span/max(1,width.rounded(.down)))
        var out=[LaneColumn](),from=0,n=1.0
        while from<values.count {
            let to=min(values.count,max(from+1,Int((n*step).rounded(.down)))),known=values[from..<to].compactMap{$0}
            out.append(LaneColumn(seconds:from..<to,value:known.isEmpty ? nil:pick(known)))
            from=to;n+=1
        }
        return out
    }
}
