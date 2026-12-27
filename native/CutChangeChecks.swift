import Foundation

@main enum CutChangeChecks {
    static let master=String(repeating:"a",count:64),revised=String(repeating:"5",count:64)
    nonisolated(unsafe) static var failures=0
    static func expect(_ ok:Bool,_ message:@autoclosure ()->String) {
        if !ok {failures+=1;print("FAIL",message())}
    }

    struct Film {
        var viewers=[30,30]
        var length=7200
        var rates=[1.0,1.0]
        var shares=[0.0,0.0]
        var at=[Int]()
        var gaps=false
        var removed:Range<Int>?
        var room=0.0
        func make(_ seed:UInt64)->[CutAudience] {
            var random=SeededGenerator(seed &* 0x9E6C63D0876A9A35)
            func unit()->Double {Double(random.next()>>11)*0x1p-53}
            return (0..<2).map{side in
                let footage=side==1 && removed != nil ? CutFootage([CutChangeChecks.package("X",cut:"B",signature:revised,length:length-removed!.count,flags:[])].map{($0,.mapping(CutChangeChecks.mapping(removed!,length)))}):.full
                return CutAudience(viewers:(0..<viewers[side]).map{i in
                    var tested=[Bool](repeating:true,count:length)
                    if gaps {for _ in 0..<length/200 {let g=Int(unit()*Double(length-60));for s in g..<g+60 {tested[s]=false}}}
                    if side==1,let removed {for s in removed {tested[s]=false}}
                    func flags()->[Bool] {
                        let usual=rates[side]/60*exp(0.6*(-2*log(max(unit(),1e-300))).squareRoot()*cos(2 * .pi*unit()))
                        var out=[Bool](repeating:false,count:length)
                        func mark(_ s:Int) {out[s]=true;if s+1<length {out[s+1]=true}}
                        for s in 0..<length where unit()<usual*(0.5+Double(s)/Double(length)) {mark(s)}
                        for s in at where unit()<shares[side] {mark(s+Int(unit()*3)-1)}
                        if room>0,side==1,i<viewers[1]/3 {for s in at where unit()<room {mark(s)}}
                        return out
                    }
                    let head=flags(),mouth=flags()
                    return ReactionViewer(id:UUID(uuid:(0,0,0,0,0,0,0x40,0,0x80,0,0,0,0,UInt8(side),UInt8(i/256),UInt8(i%256))),site:"L",made:Date(timeIntervalSince1970:0),tested:tested,head:head,mouth:mouth)
                },footage:footage)
            }
        }
    }
    static func package(_ person:String?,cut:String="A",site:String="L",made:Double=0,signature:String=master,length:Int,flags:Set<Int>)->StudioPackage {
        StudioPackage(id:UUID(),study:"S",cut:cut,site:site,participant:person,made:Date(timeIntervalSince1970:made),duration:Double(length),signature:signature,
            bins:(0..<length).map{StudioBin(second:$0,span:1,unknown:1,face:1,mouthChange:flags.contains($0),movementTested:true)},retention:.indefinite)
    }
    static func mapping(_ removed:Range<Int>,_ length:Int)->CutMapping {
        CutMapping(source:revised,master:master,spans:[CutSpan(source:0...Double(removed.lowerBound),master:0,rate:1),
            CutSpan(source:Double(removed.lowerBound)...Double(length-removed.count),master:Double(removed.upperBound),rate:1)],confirmedBy:"x",confirmed:Date(timeIntervalSince1970:0))
    }

    static func alarms(_ film:Film,films:Int,rounds:Int,from:UInt64=1) async throws->(alarms:Int,rows:Int) {
        try await withThrowingTaskGroup(of:(Bool,Int).self) {group in
            for f in 0..<films {
                group.addTask {
                    let pair=film.make(from+UInt64(f)),found=try await CutChanges.test(pair[0],pair[1],seed:UInt64(f+1),rounds:rounds)
                    return (found.rows.contains{$0.verdict == .changed},found.rows.count)
                }
            }
            return try await group.reduce(into:(0,0)){$0.0+=$1.0 ? 1:0;$0.1+=$1.1}
        }
    }
    static func chance() async throws {
        for (name,film) in [("5 and 5",Film(viewers:[5,5],length:208,shares:[0.8,0.8],at:[60,110,160])),("30 and 30",Film(viewers:[30,30],length:208,shares:[0.35,0.35],at:[60,110,160])),
            ("60 and 10",Film(viewers:[60,10],length:208,shares:[0.5,0.5],at:[60,110,160])),("28 and 20, cameras differ",Film(viewers:[28,20],length:208,rates:[1,4],shares:[0.5,0.5],at:[60,110,160]))] {
            let (n,rows)=try await Task.detached(priority:.utility){try await alarms(film,films:60,rounds:199)}.value
            print("no change planted,",name,"viewers:",n,"of 60 comparisons say changed,",rows,"rows")
            expect(n<=8,"\(name) viewers, the same shared moments in both cuts: \(n) of 60 say changed")
        }
    }
    static func planted() async throws {
        let film=Film(viewers:[30,30],length:1200,shares:[0.8,0.8],at:[300,900])
        var pair=film.make(4)
        pair[1]=Film(viewers:[30,30],length:1200,shares:[0.1,0.1],at:[300,900]).make(5)[1]
        let found=try await CutChanges.test(pair[0],pair[1])
        for m in [Movement.mouth,.head] {
            expect(found.rows.filter{$0.movement==m}.map(\.verdict)==[.changed,.changed],"80% against 10% reads as changed: \(found.rows.map{$0.sentence("A","B")+" \($0.verdict) \($0.chance ?? -1)"})")
        }
        let own=try await SharedReactions.test(pair[0].viewers)
        expect(own.moments.allSatisfy{m in found.rows.contains{$0.movement==m.movement && $0.start<=m.start && m.end<=$0.end}},"every moment on the main timeline has a row")
        let swapped=try await CutChanges.test(pair[1],pair[0])
        expect(swapped.rows.map(\.verdict)==found.rows.map(\.verdict),"the order of the cuts does not matter")
        let again=try await CutChanges.test(CutAudience(viewers:pair[0].viewers.reversed(),footage:.full),pair[1])
        expect(again==found,"the order of the viewers does not matter")
    }
    static func missing() async throws {
        let removed=500..<560
        let film=Film(viewers:[20,20],length:1200,shares:[0.9,0.9],at:[300,530,564],removed:removed)
        let pair=film.make(9),found=try await CutChanges.test(pair[0],pair[1])
        let mouth=found.rows.filter{$0.movement == .mouth}
        expect(mouth.map(\.verdict)==[.similar,.absent(.other),.similar],"\(mouth.map{($0.start,$0.verdict)})")
        expect(mouth.count==3 && mouth[1].other==nil && mouth[1].sentence("Long","Short").hasSuffix("Short: no footage here."),"a removed scene has no count: \(mouth.map{$0.sentence("Long","Short")})")
        expect(mouth.map(\.beside)==[nil,nil,.other],"a moment next to the join says so: \(mouth.map(\.beside))")
        let footage=pair[1].footage
        expect(footage.missing(1200)==[removed] && CutFootage.full.missing(1200).isEmpty,"missing stretches: \(footage.missing(1200))")
        let replaced=CutMapping(source:revised,master:master,spans:[CutSpan(source:0...500,master:0,rate:1),CutSpan(source:520...1160,master:560,rate:1)],confirmedBy:"x",confirmed:Date(timeIntervalSince1970:0))
        let swap=CutFootage([(package("P",cut:"B",signature:revised,length:1160,flags:[]),.mapping(replaced))])
        expect(swap.at(530) == .unmatched && swap.at(400) == .present && swap.at(1199) == .present,"a stretch replaced by other footage is not called cut out: \(swap.at(530))")
        var thin=pair[1].viewers
        for i in 4..<20 {for s in 250..<350 {thin[i].tested[s]=false}}
        let few=try await CutChanges.test(pair[0],CutAudience(viewers:thin,footage:footage)).rows.filter{$0.movement == .mouth}
        expect(few.first?.verdict == .tooFew && few.first?.other==nil && few.first?.sentence("Long","Short").hasSuffix("Short: fewer than 5 viewers measured.")==true,"four measured viewers stay withheld: \(few.first?.sentence("Long","Short") ?? "none")")
        let four=try await CutChanges.test(pair[0],CutAudience(viewers:Array(pair[1].viewers.prefix(4)),footage:footage))
        expect(four.state == .tooFew && !four.rows.isEmpty && !four.rows.contains{$0.verdict == .changed || $0.verdict == .similar || $0.other != nil},"four viewers of a cut are never compared: \(four.rows.map(\.verdict))")
    }
    static func people() async throws {
        let align:(StudioPackage)->AudienceAlignment={_ in .signature}
        func cut(_ name:String,_ people:Range<Int>,_ made:Double)->[StudioPackage] {people.map{package("P\($0)",cut:name,made:made,length:150,flags:[60,90+$0])}}
        func ask(_ all:[StudioPackage],_ viewing:Viewing = .first)->CutPair {CutPair(all,first:AudienceSelection(cut:"A",viewing:viewing),other:"B",master:master,align:align)}
        let apart=ask(cut("A",0..<6,0)+cut("B",10..<16,0)),one=ask(cut("A",0..<6,0)+cut("B",5..<11,9))
        expect(apart.refusal==nil && apart.seenBoth==0,"different people are compared")
        try await expect(CutChanges.test(apart).state == .compared,"different people are compared")
        let shared=try await CutChanges.test(one)
        expect(one.seenBoth==1 && shared.state == .seenBoth(1) && shared.rows.isEmpty,"one person in both audiences is refused: \(shared.state)")
        expect(shared.line=="1 person saw both cuts, so these are not two separate audiences. Movement is compared only when different people watched each cut.",shared.line ?? "nothing")
        expect(ask(cut("A",0..<6,0)+cut("B",0..<6,9)).refusal == .seen,"the same people in both cuts are refused")
        let crossed=ask(cut("A",0..<6,0)+cut("B",0..<6,9)+cut("B",6..<12,0)+cut("A",6..<12,9))
        try await expect(CutChanges.test(crossed).state == .seenBoth(12),"half in each order is still the same people")
    }
    static func outside() async throws {
        let length=600,removed=300..<360
        let long=(0..<12).map{i in package("L\(i)",cut:"A",signature:master,length:length,flags:Set([200,330,331,500].filter{$0==330 || i>1}))}
        let short=(0..<12).map{i in package("S\(i)",cut:"B",signature:revised,length:length-60,flags:Set([200,440]))}
        let back=CutMapping(source:master,master:revised,spans:[CutSpan(source:0...300,master:0,rate:1),CutSpan(source:360...600,master:300,rate:1)],confirmedBy:"x",confirmed:Date(timeIntervalSince1970:0))
        let pair=CutPair(long+short,first:AudienceSelection(cut:"A"),other:"B",master:revised){$0.signature==revised ? .signature:.mapping(back)}
        let found=try await CutChanges.test(pair),off=found.rows.filter{$0.cue==nil}
        expect(off.count==1 && off.first?.verdict == .elsewhere(.first) && removed.contains(off.first?.peak ?? 0),"\(off)")
        expect(off.first?.sentence("Long","Short")=="Long: 12 of 12 viewers changed mouth position. The open film does not have this footage, so it cannot be compared or played here.",off.first?.sentence("Long","Short") ?? "none")
        expect(found.rows.filter{$0.cue != nil}.map(\.verdict)==[.similar,.similar] && found.rows.first?.cue==Double((found.rows.first?.start ?? 0)-5),"the rest plays with its lead-in: \(found.rows.map{($0.start,$0.verdict)})")
        expect(!found.anonymous && found.limits.hasPrefix("These are two different audiences."),"named viewers make two audiences: \(found.limits)")

        let loose=CutMapping(source:master,master:revised,spans:[CutSpan(source:0...300,master:0,rate:1),CutSpan(source:360...600,master:360,rate:1)],confirmedBy:"x",confirmed:Date(timeIntervalSince1970:0))
        let kept=(0..<12).map{i in package("K\(i)",cut:"B",signature:revised,length:length,flags:[200,500])}
        let unsure=try await CutChanges.test(CutPair(long+kept,first:AudienceSelection(cut:"A"),other:"B",master:revised){$0.signature==revised ? .signature:.mapping(loose)}).rows.filter{$0.cue==nil}
        expect(unsure.map(\.verdict)==[.unplaced(.first)] && unsure[0].sentence("Long","Kept").contains("was not matched to the open film"),"footage the matcher could not place is not called missing: \(unsure.map{$0.sentence("Long","Kept")})")

        let third=String(repeating:"7",count:64)
        let mixed=(0..<12).map{i in package(nil,cut:"A",signature:i<6 ? master:third,length:length,flags:[200,330,331,500])}
        let twice=try await CutChanges.test(CutPair(mixed+short,first:AudienceSelection(cut:"A"),other:"B",master:revised){p in
            p.signature==revised ? .signature:.mapping(CutMapping(source:p.signature!,master:revised,spans:back.spans,confirmedBy:"x",confirmed:back.confirmed))})
        let pictures=twice.rows.filter{$0.cue==nil}
        expect(pictures.count==2 && Set(twice.rows.map(\.id)).count==twice.rows.count && Set(pictures.map{$0.sentence("Long","Short")}).count==2,"two files of one cut keep two rows that can be told apart: \(pictures.map{$0.sentence("Long","Short")})")
        expect(twice.anonymous && !twice.limits.contains("different audiences"),"anonymous sessions are never called two different audiences: \(twice.limits)")
    }
    static func sample() async throws {
        let packages=SampleStudy.sessions(signature:master,made:Date(timeIntervalSince1970:86_400)),map=SampleStudy.mapping(master:master,at:Date(timeIntervalSince1970:0))
        let pair=CutPair(packages,first:AudienceSelection(cut:packages[0].cut),other:packages[47].cut,master:master){$0.signature==master ? .signature:.mapping(map)}
        let found=try await CutChanges.test(pair)
        for r in found.rows {print("sample",stamp(Double(r.start)),r.title("Full","Short")+".",r.sentence("Full","Short"),r.chance ?? "")}
        func row(_ i:Int,_ m:Movement)->CutChange? {found.rows.first{$0.movement==m && SampleStudy.reactions[i].seconds.contains($0.peak)}}
        expect(row(0,.mouth)?.verdict == .changed,"the joke's planted change is found")
        expect(row(1,.mouth)?.verdict == .similar && row(1,.head)?.verdict == .similar,"the reveal did not change")
        expect(row(2,.head)?.verdict == .absent(.other),"the corridor is cut out of the short cut")
    }
    @MainActor static func late() async throws {
        let align:(StudioPackage)->AudienceAlignment={_ in .signature}
        let all=["A","B","C"].flatMap{cut in (0..<6).map{package("\(cut)\($0)",cut:cut,length:150,flags:[60])}}
        func pair(_ cut:String)->CutPair {CutPair(all,first:AudienceSelection(cut:"A"),other:cut,master:master,align:align)}
        let desk=CutChangeDesk {p in
            if p.cut=="B" {await withCheckedContinuation{done in DispatchQueue.global().asyncAfter(deadline:.now()+0.3){done.resume()}}}
            return CutChanges(.compared,sessions:p.cut=="B" ? [1,1]:[2,2])
        }
        desk.ask(pair("B"))
        expect(desk.testing && desk.found==nil,"nothing is shown while the pair is compared")
        desk.ask(pair("C"))
        await desk.settled()
        try await Task.sleep(for:.milliseconds(500))
        expect(desk.found?.sessions==[2,2] && !desk.testing,"a late answer for another pair is never shown: \(desk.found?.sessions ?? [])")
        desk.ask(nil)
        expect(desk.found==nil && !desk.testing,"no second cut, no answer")
    }
    static func speed() async throws {
        guard !_isDebugAssertConfiguration() else {return}
        let packages=(0..<120).map{i in package("P\(i)",cut:i<60 ? "A":"B",length:7200,flags:Set((0..<7200).filter{($0*5+i*11)%59<2 || $0%1500==i%3}))}
        let pair=CutPair(packages,first:AudienceSelection(cut:"A"),other:"B",master:master){_ in .signature}
        var best=Duration.seconds(99)
        for _ in 0..<3 {best=min(best,try await ContinuousClock().measure{_=try await CutChanges.test(pair)})}
        print("60 and 60 viewers x 7200 s:",best)
        if ProcessInfo.processInfo.environment["REVERSE_CUT_STAGES"] != nil {
            let clock=ContinuousClock()
            var rows=[ReactionViewer](),tracks=[CutTrack]()
            print("found change stage rows, one thread",clock.measure{rows=packages.map{ReactionViewer($0,.signature)}})
            for part in [rows.prefix(60),rows.suffix(60)] {for m in [Movement.mouth,.head] {
                print("found change stage track",try await clock.measure{tracks.append(try await CutTrack(Array(part),m,length:7200,rules:ReactionRules(length:7200),seed:1,rounds:999))})
            }}
            var contrast:CutContrast?
            print("found change stage contrast",try await clock.measure{contrast=try await CutContrast(Array(tracks[0...1]),Array(tracks[2...3]),length:7200,seed:1,rounds:999)},contrast!.size)
            print("found change stage shuffles",try await clock.measure{_=try await contrast!.shuffled(seed:1,rounds:999)})
        }
        expect(best < .seconds(4),"the comparison takes \(best)")
    }
    static func found(_ film:Film,films:Int,rounds:Int,from:UInt64) async throws->Double {
        try await withThrowingTaskGroup(of:Int.self) {group in
            for f in 0..<films {
                group.addTask {
                    let pair=film.make(from+UInt64(f)),found=try await CutChanges.test(pair[0],pair[1],seed:UInt64(f+1),rounds:rounds)
                    return [Movement.mouth,.head].map{m in film.at.filter{t in found.rows.contains{$0.movement==m && $0.verdict == .changed && $0.start-2<=t && t<=$0.end+2}}.count}.reduce(0,+)
                }
            }
            return try await Double(group.reduce(0,+))/Double(films*film.at.count*2)
        }
    }
    // REVERSE_CUT_CASES picks every nth case from an offset, "0/4". REVERSE_CUT_SEED starts at another film, so parts of one case add up.
    static func simulate(_ films:Int) async throws {
        let environment=ProcessInfo.processInfo.environment
        let part=(environment["REVERSE_CUT_CASES"] ?? "0/1").split(separator:"/").compactMap{Int($0)}
        let seed=environment["REVERSE_CUT_SEED"].flatMap(UInt64.init) ?? 0
        let lengths=(environment["REVERSE_CUT_LENGTHS"] ?? "208 1200 7200").split(separator:" ").compactMap{Int($0)}
        var cases=[(String,Film,Bool)]()
        for length in lengths {
            let at=length==208 ? [60,110,160]:[length/4,length/2,length*3/4]
            for (viewers,share) in [([5,5],0.8),([10,10],0.6),([30,30],0.4),([60,60],0.25),([5,30],0.8),([10,60],0.5),([20,28],0.5)] {
                cases.append(("\(viewers) viewers, \(length) s, \(Int(share*100))% in both",Film(viewers:viewers,length:length,shares:[share,share],at:at),true))
            }
            for viewers in [[5,5],[30,30],[60,60]] {cases.append(("\(viewers) viewers, \(length) s, no shared moments",Film(viewers:viewers,length:length),true))}
            for (viewers,rates) in [([30,30],[1.0,4]),([10,60],[4.0,1]),([60,10],[4.0,1])] {
                cases.append(("\(viewers) viewers, \(length) s, \(rates) a minute, 50% in both",Film(viewers:viewers,length:length,rates:rates,shares:[0.5,0.5],at:at),true))
            }
            if length>=1200 {cases.append(("[30, 30] viewers, \(length) s, gaps, 50% in both",Film(viewers:[30,30],length:length,shares:[0.5,0.5],at:at,gaps:true),true))}
            cases.append(("[30, 30] viewers, \(length) s, a noise in one room of one cut",Film(viewers:[30,30],length:length,shares:[0.4,0.4],at:at,room:0.8),true))
            for (viewers,shares) in [([5,5],[[1.0,0]]),([10,10],[[0.8,0],[1,0.2]]),([20,28],[[0.8,0.2],[0.6,0.2],[0.8,0.5]]),([30,30],[[0.8,0.2],[0.6,0.2],[0.8,0.5],[0.4,0]]),
                ([60,60],[[0.6,0.2],[0.4,0.2],[0.8,0.5],[0.3,0]]),([60,10],[[0.8,0.2],[0.8,0]]),([10,60],[[0.8,0.2],[0.8,0]])] {
                for share in shares {cases.append(("\(viewers) viewers, \(length) s, \(Int(share[0]*100))% against \(Int(share[1]*100))%",Film(viewers:viewers,length:length,shares:share,at:at),false))}
            }
        }
        for (i,(name,film,null)) in cases.enumerated() where i%part[1]==part[0] {
            if null {
                let (n,rows)=try await alarms(film,films:films,rounds:199,from:10_000+seed)
                print("null",name+":",String(format:"%.1f%%",100*Double(n)/Double(films)),"(\(n) of \(films), \(rows) rows)")
            } else {
                try await print("found",name+":",String(format:"%.0f%%",100*found(film,films:max(1,films/10),rounds:199,from:90_000+seed)))
            }
        }
    }
    static func main() async throws {
        setlinebuf(stdout)
        if let films=ProcessInfo.processInfo.environment["REVERSE_CUT_FILMS"].flatMap(Int.init) {try await simulate(films);return}
        let clock=ContinuousClock(),start=clock.now
        try await planted()
        try await missing()
        try await people()
        try await outside()
        try await sample()
        try await late()
        try await chance()
        try await speed()
        print("cut change checks took",clock.now-start)
        precondition(failures==0,"\(failures) cut change checks failed")
        print("PASS cut changes")
    }
}
