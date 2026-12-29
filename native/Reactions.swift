import Foundation
import Accelerate

struct ReactionRules:Equatable {
    static let minimum=5,least=3,join=3,rounds=999,shortest=120,lead=5
    static let threshold=0.025
    static let floor:Float=0.25
    static let apart=3600.0
    let skipped,usable,shift,spread:Int
    let prior:Double
    init(length:Int) {
        skipped=min(120,length/10)
        let rest=length-skipped
        usable=min(600,rest/2)
        shift=min(60,rest/4)
        spread=min(300,max(1,length/7))
        prior=min(30,Double(spread)/3)
    }
}

struct SharedMoment:Identifiable,Equatable {
    struct Screening:Equatable {
        let site:String
        let started:Date
        let moved,tested:Int
        let expected:Double
        var above:Bool {tested>=ReactionRules.minimum && Double(moved)>expected}
    }
    let movement:Movement
    let start,end,peak:Int
    let moved,tested:Int
    let expected,chance:Double
    let screenings:[Screening]
    var id:String {movement.rawValue+" \(start)"}
    var cue:Double {Double(max(0,start-ReactionRules.lead))}
    var seconds:ClosedRange<Int> {start...end}
    var stretch:ClosedRange<Double> {cue...Double(end+1)+3}
    var excess:Double {Double(moved)-expected}
    private var usual:String {expected<0.5 ? "fewer than 1":"about \(Int(expected.rounded()))"}
    private var did:String {movement == .head ? "turned their heads":"changed mouth position"}
    var sentence:String {"\(moved) of \(tested) viewers \(did) within 3 seconds; \(usual) expected"}
    var headline:String {"\(moved) of \(tested) viewers \(did), \(usual) expected"}
    var counted:String {"\(moved) of \(tested) \(did)"}
    var against:String {usual.prefix(1).uppercased()+usual.dropFirst()+" expected."+(tally.map{" Above in \($0) screenings."} ?? "")}
    var measurable:[Screening] {screenings.filter{$0.tested>=ReactionRules.minimum}}
    var repeated:Bool {measurable.filter(\.above).count>=2}
    // Counts beside a suppressed screening would give its count away by subtraction.
    var whole:Bool {measurable.count==screenings.count}
    var tally:String? {measurable.count>1 ? "\(measurable.filter(\.above).count) of \(measurable.count)":nil}
    func split(_ name:(String)->String)->String? {
        guard screenings.count>1 else {return nil}
        guard let tally else {return "Too few viewers in each screening to compare screenings"}
        func list(_ group:[Screening])->String {
            group.map{s in (whole ? "\(s.moved) of \(s.tested) at ":"")+"\(name(s.site)) (\(day(s)))"}.joined(separator:", ")
        }
        let above=measurable.filter(\.above),rest=measurable.filter{!$0.above}
        var out=(repeated ? "Repeated: more":"More")+" than expected in \(tally) screenings"
        if !above.isEmpty {out+=": "+list(above)}
        if !rest.isEmpty {out+=". No more than expected: "+list(rest)}
        if !whole {out+=". Screenings with fewer than \(ReactionRules.minimum) tested viewers are not listed"}
        return out
    }
    func day(_ s:Screening)->String {
        let shared=screenings.filter{$0.site==s.site && Calendar.current.isDate($0.started,inSameDayAs:s.started)}.count>1
        return s.started.formatted(date:.abbreviated,time:shared ? .shortened:.omitted)
    }
}

struct SharedStretch:Equatable {
    let moments:[SharedMoment]
    var lead:SharedMoment {moments[0]}
    var also:ArraySlice<SharedMoment> {moments.dropFirst()}
    static func group(_ moments:[SharedMoment])->[SharedStretch] {
        var groups=[[SharedMoment]](),end = -1
        for m in moments.sorted(by:{$0.start<$1.start}) {
            if m.start<=end {groups[groups.count-1].append(m)} else {groups.append([m])}
            end=max(end,m.end)
        }
        return groups.map{SharedStretch(moments:strongest($0))}
    }
    static func strongest(_ moments:[SharedMoment])->[SharedMoment] {moments.sorted{($1.excess,$0.start)<($0.excess,$1.start)}}
    static func strongest(_ all:[SharedStretch])->[SharedStretch] {all.sorted{($1.lead.excess,$0.lead.start)<($0.lead.excess,$1.lead.start)}}
}

struct ReactionViewer {
    let id:UUID
    let site:String
    let made:Date
    let named:Bool
    var tested,head,mouth:[Bool]
    init(id:UUID,site:String,made:Date,named:Bool=true,tested:[Bool],head:[Bool],mouth:[Bool]) {
        self.id=id;self.site=site;self.made=made;self.named=named
        self.tested=tested;self.head=head;self.mouth=mouth
    }
    static func rows(_ chosen:[(StudioPackage,AudienceAlignment)]) throws -> [ReactionViewer] {
        try chosen.map{try Task.checkCancellation();return ReactionViewer($0.0,$0.1)}
    }
    init(_ p:StudioPackage,_ alignment:AudienceAlignment) {
        let bins=p.mapped(alignment),length=(bins.keys.max() ?? -1)+1
        var tested=[Bool](repeating:false,count:length),head=tested,mouth=tested
        for (s,b) in bins {tested[s]=b.movementTested==true;head[s]=b.headTurn;mouth[s]=b.mouthChange}
        self.init(id:p.id,site:p.site,made:p.made,named:p.participant != nil,tested:tested,head:head,mouth:mouth)
    }
    func flags(_ movement:Movement)->[Bool] {movement == .head ? head:mouth}
}

struct SharedReactions:Equatable {
    enum State:Equatable {case tested,tooFew,tooShort,repeats}
    enum Reading:Equatable {case shared(SharedMoment),chance(Int),notEnough,untested}
    let state:State
    let sessions,viewers,anonymous,length:Int
    let rules:ReactionRules
    let seed:UInt64
    let rounds:Int
    let tested:[Int]
    let moments:[SharedMoment]

    func of(_ movement:Movement)->[SharedMoment] {moments.filter{$0.movement==movement}}
    func at(_ second:Int,_ movement:Movement)->Reading {
        if let m=moments.first(where:{$0.movement==movement && $0.seconds.contains(second)}) {return .shared(m)}
        guard state == .tested || state == .tooFew,tested.indices.contains(second),second>=rules.skipped else {return .untested}
        return tested[second]<ReactionRules.minimum ? .notEnough:.chance(tested[second])
    }
    var measured:Int {tested.filter{$0>=ReactionRules.minimum}.count}
    func next(after time:Double)->SharedMoment? {moments.first{$0.cue>time+0.5}}
    func reached(_ time:Double)->Int {max(1,moments.count{$0.cue<=time+0.05})}
    func previous(before time:Double)->SharedMoment? {moments.last{$0.cue<time-0.5}}

    var reach:String? {
        guard state == .tested else {return nil}
        if viewers<10 {return "With \(viewers) viewers, only near-unanimous moments can show."}
        if viewers<30 {return "With \(viewers) viewers, only moments shared by most viewers can show."}
        return "With \(viewers) viewers, moments shared by a small part of the audience can still be missed."
    }

    static let limits="Movement shows that something changed at this time. It does not show why, or how anyone felt."
    var details:[String] {
        var out=["A listed moment means more viewers moved within the same 3 seconds than their own usual movement explains. Each viewer counts once."]
        if state == .tested {
            out.append("The test slid every viewer's movement to random times \(rounds) times. About 1 film in 20 with no shared movement still shows a moment by chance. A whole audience growing restless at once shows as a moment too.")
            out.append("The first \(stamp(Double(rules.skipped))) is left out while people settle. \(viewers) of \(sessions) sessions had the \(stamp(Double(rules.usable))) of measured movement the test needs. The end credits are not left out, so people getting up together can show there.")
        }
        out.append("Seconds without a clear view of the face are left out. They never count as still.")
        out.append("Mouth changes and head turns are sustained changes over about a second. Nods, leaning and small movements are not seen. Mouth position is not a smile or a laugh.")
        out.append("iPad and Mac cameras measure the mouth differently and results do not say which was used. Each viewer is compared only with their own usual rate. Bar heights cannot be compared between devices.")
        out.append("People in one room can copy each other or react to the same noise. A moment that repeats in separate screenings is stronger. Sessions at one site that start within an hour of each other count as one screening.")
        return out
    }

    static func test(_ audience:[ReactionViewer],seed:UInt64=1,rounds:Int=ReactionRules.rounds,threshold:Double=ReactionRules.threshold) async throws -> SharedReactions {
        let length=audience.map(\.tested.count).max() ?? 0,rules=ReactionRules(length:length)
        let anonymous=audience.filter{!$0.named}.count
        func outcome(_ state:State,_ viewers:Int=0,_ tested:[Int]=[],_ moments:[SharedMoment]=[])->SharedReactions {
            SharedReactions(state:state,sessions:audience.count,viewers:viewers,anonymous:anonymous,length:length,rules:rules,seed:seed,rounds:rounds,tested:tested,moments:moments)
        }
        if audience.count<ReactionRules.minimum {return outcome(.tooFew,audience.count)}
        if length<ReactionRules.shortest {return outcome(.tooShort)}
        let ordered=audience.sorted{$0.id.uuidString<$1.id.uuidString}
        var tested=[Int](),viewers=0,moments=[SharedMoment]()
        for movement in [Movement.mouth,.head] {
            let field=try MovementField(ordered,movement,length:length,rules:rules)
            viewers=field.viewers.count
            tested=[Int](repeating:0,count:rules.skipped)+field.sum(field.viewers.indices,plane:3).map{Int($0)}
            guard viewers>=ReactionRules.minimum else {return outcome(.tooFew,viewers,tested)}
            let peaks=try await field.shuffled(seed:seed,rounds:rounds,shift:rules.shift)
            moments+=field.moments(movement,above:peaks,threshold:threshold,skipped:rules.skipped)
        }
        return outcome(.tested,viewers,tested,moments.sorted{($0.start,$0.movement.rawValue)<($1.start,$1.movement.rawValue)})
    }
    static func repeats(_ sessions:Int)->SharedReactions {
        SharedReactions(state:.repeats,sessions:sessions,viewers:0,anonymous:0,length:0,rules:ReactionRules(length:0),seed:0,rounds:0,tested:[],moments:[])
    }
}

struct ReactionKey:Equatable {
    struct Row:Equatable {let id:UUID;let alignment:AudienceAlignment}
    let rows:[Row]
    init(_ chosen:[(StudioPackage,AudienceAlignment)]) {rows=chosen.map{Row(id:$0.0.id,alignment:$0.1)}}
    func holds(only live:Set<UUID>)->Bool {rows.allSatisfy{live.contains($0.id)}}
}

struct MovementField {
    static let planes=4
    let viewers:[ReactionViewer]
    let length:Int
    let cells:[Float]

    init(_ audience:[ReactionViewer],_ movement:Movement,length full:Int,rules:ReactionRules) throws {
        let length=full-rules.skipped
        var viewers=[ReactionViewer](),cells=[Float]()
        for v in audience {
            try Task.checkCancellation()
            guard let row=Self.row(v,movement,length:length,rules:rules) else {continue}
            viewers.append(v);cells+=row
        }
        self.viewers=viewers;self.length=length;self.cells=cells
    }
    init(_ whole:MovementField,_ chosen:some Sequence<Int>) {
        let width=Self.planes*whole.length
        viewers=chosen.map{whole.viewers[$0]};length=whole.length
        cells=chosen.flatMap{whole.cells[$0*width..<($0+1)*width]}
    }
    private static func row(_ v:ReactionViewer,_ movement:Movement,length:Int,rules:ReactionRules)->[Float]? {
        let flags=v.flags(movement),from=rules.skipped,known=max(0,min(length,v.tested.count-from))
        var moved=[Float](repeating:0,count:length),tested=moved
        var movedSums=[Int](repeating:0,count:length+1),testedSums=movedSums
        var starts=[Bool](repeating:false,count:length),before=false
        for t in 0..<known {
            let flagged=flags[from+t] && v.tested[from+t]
            starts[t]=flagged && !before
            before=flagged
        }
        for t in 0..<length {
            var m=0,x=0
            if t>=1,t+1<known,v.tested[from+t-1],v.tested[from+t],v.tested[from+t+1] {
                m=1
                if starts[t-1] || starts[t] || starts[t+1] {x=1}
            }
            moved[t]=Float(x);tested[t]=Float(m)
            movedSums[t+1]=movedSums[t]+x;testedSums[t+1]=testedSums[t]+m
        }
        guard testedSums[length]>=max(1,rules.usable) else {return nil}
        let rate=Double(movedSums[length]+1)/Double(testedSums[length]+2)
        var out=[Float](repeating:0,count:planes*length)
        for t in 0..<length where tested[t]>0 {
            let a=max(0,t-rules.spread),b=min(length,t+rules.spread+1)
            let p=(Double(movedSums[b]-movedSums[a])+rules.prior*rate)/(Double(testedSums[b]-testedSums[a])+rules.prior)
            out[t]=moved[t]-Float(p)
            out[length+t]=Float(p*(1-p))
            out[2*length+t]=moved[t]
            out[3*length+t]=1
        }
        return out
    }
    func sum<S:Sequence>(_ chosen:S,plane:Int)->[Float] where S.Element==Int {
        var out=[Float](repeating:0,count:length)
        for i in chosen {
            let at=(i*Self.planes+plane)*length
            for t in 0..<length {out[t]+=cells[at+t]}
        }
        return out
    }
    private func add(_ shifts:[Int],into total:UnsafeMutablePointer<Float>) {
        cells.withUnsafeBufferPointer {cells in
            vDSP_vclr(total,1,vDSP_Length(Self.planes*length))
            for (i,s) in shifts.enumerated() {
                for plane in 0..<Self.planes {
                    let row=cells.baseAddress!+(i*Self.planes+plane)*length,out=total+plane*length
                    vDSP_vadd(out,1,row+s,1,out,1,vDSP_Length(length-s))
                    if s>0 {vDSP_vadd(out+length-s,1,row,1,out+length-s,1,vDSP_Length(s))}
                }
            }
        }
    }
    private func score(_ total:UnsafePointer<Float>,_ t:Int)->Float? {
        guard total[3*length+t]>=Float(ReactionRules.minimum),total[2*length+t]>=Float(ReactionRules.least) else {return nil}
        return total[t]/(total[length+t]+ReactionRules.floor).squareRoot()
    }
    private func strongest(_ total:UnsafePointer<Float>)->Float {
        var best = -Float.infinity
        for t in 0..<length {if let z=score(total,t),z>best {best=z}}
        return best
    }
    func shuffled(seed:UInt64,rounds:Int,shift:Int) async throws -> [Float] {
        let workers=min(rounds,max(1,ProcessInfo.processInfo.activeProcessorCount-2))
        return try await withThrowingTaskGroup(of:[Float].self) {group in
            for worker in 0..<workers {
                group.addTask {
                    let total=UnsafeMutablePointer<Float>.allocate(capacity:Self.planes*length)
                    defer {total.deallocate()}
                    var out=[Float]()
                    for round in stride(from:worker,to:rounds,by:workers) {
                        try Task.checkCancellation()
                        var random=SeededGenerator(seed &+ UInt64(round+1) &* 0xD1342543DE82EF95)
                        let shifts=viewers.indices.map{_ in shift+Int(random.next().multipliedFullWidth(by:UInt64(length-2*shift)).high)}
                        add(shifts,into:total)
                        out.append(strongest(total))
                    }
                    return out
                }
            }
            return try await group.reduce(into:[]){$0+=$1}.sorted()
        }
    }
    func moments(_ movement:Movement,above peaks:[Float],threshold:Double,skipped:Int)->[SharedMoment] {
        let total=UnsafeMutablePointer<Float>.allocate(capacity:Self.planes*length)
        defer {total.deallocate()}
        add(viewers.map{_ in 0},into:total)
        func chance(_ z:Float)->Double {
            var low=0,high=peaks.count
            while low<high {let mid=(low+high)/2;if peaks[mid]<z {low=mid+1} else {high=mid}}
            return Double(1+peaks.count-low)/Double(peaks.count+1)
        }
        var groups=[(start:Int,end:Int,peak:Int,z:Float)]()
        for t in 0..<length {
            guard let z=score(total,t),chance(z)<=threshold else {continue}
            if let last=groups.last,t-last.end<=ReactionRules.join {
                groups[groups.count-1].end=t
                if z>last.z {groups[groups.count-1].peak=t;groups[groups.count-1].z=z}
            } else {groups.append((t,t,t,z))}
        }
        let rooms=screenings()
        return groups.map{g in
            func value(_ i:Int,_ plane:Int)->Float {cells[(i*Self.planes+plane)*length+g.peak]}
            func expected(_ rows:[Int])->Double {rows.reduce(0){$0+Double(value($1,2)-value($1,0))}}
            func count(_ rows:[Int],_ plane:Int)->Int {rows.reduce(0){$0+Int(value($1,plane))}}
            return SharedMoment(movement:movement,start:g.start+skipped,end:g.end+skipped,peak:g.peak+skipped,
                moved:Int(total[2*length+g.peak]),tested:Int(total[3*length+g.peak]),expected:expected(Array(viewers.indices)),chance:chance(g.z),
                screenings:rooms.map{SharedMoment.Screening(site:viewers[$0[0]].site,started:viewers[$0[0]].made,moved:count($0,2),tested:count($0,3),expected:expected($0))})
        }
    }
    private func screenings()->[[Int]] {
        var out=[[Int]]()
        for i in viewers.indices.sorted(by:{(viewers[$0].site,viewers[$0].made)<(viewers[$1].site,viewers[$1].made)}) {
            if let last=out.last?.last,viewers[last].site==viewers[i].site,viewers[i].made.timeIntervalSince(viewers[last].made)<=ReactionRules.apart {out[out.count-1].append(i)}
            else {out.append([i])}
        }
        return out.sorted{viewers[$0[0]].made<viewers[$1[0]].made}
    }
}
