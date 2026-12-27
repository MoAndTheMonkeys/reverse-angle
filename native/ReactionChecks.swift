import Foundation

@main enum ReactionChecks {
    static let master=String(repeating:"a",count:64),revised=String(repeating:"b",count:64)
    static let day=86_400.0
    nonisolated(unsafe) static var failures=0
    static func expect(_ ok:Bool,_ message:@autoclosure ()->String) {
        if !ok {failures+=1;print("FAIL",message())}
    }
    static func near(_ a:Double?,_ b:Double,_ slack:Double=1e-9)->Bool {a.map{abs($0-b)<slack} ?? false}
    static func package(_ person:String?,cut:String="A",site:String="L",made:Double=day,signature:String=master,length:Int,_ bin:(Int)->StudioBin)->StudioPackage {
        StudioPackage(id:UUID(),study:"S",cut:cut,site:site,participant:person,made:Date(timeIntervalSince1970:made),duration:Double(length),
            signature:signature,bins:(0..<length).map(bin),retention:.indefinite)
    }
    static func eyes(_ s:Int,_ on:Double,_ outside:Double)->StudioBin {
        StudioBin(second:s,span:1,on:on,outside:outside,unknown:1-on-outside,face:1,x:on>0 ? 0.5:nil,y:on>0 ? 0.5:nil)
    }
    static func summary(_ packages:[StudioPackage],_ viewing:Viewing = .first)->AudienceSummary {
        AudienceSummary(packages,selection:AudienceSelection(cut:"A",viewing:viewing)){_ in .signature}
    }

    static func lostFaces() {
        let packages=(0..<10).map{i in package("P\(i)",length:40){s in
            let lost=i<5 && (20..<30).contains(s)
            return StudioBin(second:s,span:1,unknown:1,face:lost ? 0:1,headTurn:!lost && s==25,mouthChange:!lost && s==25)
        }}
        let second=summary(packages).at(25)
        expect(second?.headTurn==1 && second?.mouthChange==1,"five lost faces were counted as still: head turn share \(second?.headTurn ?? -1), expected 1 of the five tested")
        expect(second?.tested==5 && second?.eligible==10,"the tested count is reported beside the playing count")
        expect(summary(packages).at(31)?.tested==5,"movement stays untested until three seconds after the face returns")
        expect(summary(Array(packages.dropFirst())).at(25)?.headTurn==1 && summary(Array(packages.dropLast())).at(25)?.headTurn==nil,"fewer than five tested viewers stay hidden")
    }
    static func longDrops() {
        for length in [5,20,120] {
            let found=summary((0..<8).map{package("P\($0)",length:600){s in (200..<200+length).contains(s) ? eyes(s,0.2,0.8):eyes(s,0.9,0.1)}}).moments()
            expect(found.map{[$0.start,$0.end]}==[[200,199+length]],"a \(length) s drop reads as \(found.map{"\($0.start)-\($0.end)"})")
        }
        let edges=summary((0..<8).map{package("P\($0)",length:600){s in s<15 || s>=580 ? eyes(s,0.1,0.9):eyes(s,0.9,0.1)}}).moments()
        expect(edges.map{[$0.start,$0.end]}==[[0,14],[580,599]],"drops at the ends read as \(edges.map{"\($0.start)-\($0.end)"})")
    }
    static func unmeasured() {
        let guests=summary((0..<10).map{package("P\($0)",length:60){eyes($0,0,0)}})
        expect(guests.moments().isEmpty && guests.eyeLine(guests.moments())=="Not measured. No viewer passed the eye checks, so where they looked is not known.","nobody measured reads as: \(guests.eyeLine(guests.moments()) ?? "nothing")")
        let few=summary((0..<10).map{i in package("P\(i)",length:60){i<3 ? eyes($0,0.9,0.1):eyes($0,0,0)}})
        expect(few.eyeLine(few.moments())=="Too few people. Fewer than 5 viewers had a measured eye position at the same time.","three measured viewers read as: \(few.eyeLine(few.moments()) ?? "nothing")")
        let steady=summary((0..<10).map{package("P\($0)",length:60){eyes($0,0.9,0.1)}})
        expect(steady.eyeLine(steady.moments())=="Tested, nothing found. Eye position: 10 viewers at most, over 00:01:00 of the film’s 00:01:00, and no drop well below the rest of the film.","a steady film reads as: \(steady.eyeLine(steady.moments()) ?? "nothing")")
    }
    static func people() {
        let solo=summary((0..<6).map{i in package("P1",made:day*Double(i+1),length:30){eyes($0,0.4,0.6)}},.repeated)
        expect(solo.sessions==5 && solo.people==1 && solo.seconds.allSatisfy{$0.suppressed && $0.on==nil && $0.outside==nil && $0.cells==nil && $0.eligible<=1},"one person's five repeats pass the five-viewer limit: on \(solo.at(10)?.on ?? -1)")
        let one=summary([package("P0",length:30){eyes($0,0.3,0.7)}]+(1..<5).map{package("P\($0)",length:30){eyes($0,0,0)}}).at(10)
        expect(one?.eligible==5 && one?.measured==1 && one?.on==nil && one?.outside==nil && one?.picture==nil && one?.cells==nil,"one measured viewer of five shows on \(one?.on ?? -1)")
        var mixed=[StudioPackage]()
        for i in 0..<5 {
            mixed.append(package("P\(i)",length:30){eyes($0,1,0)})
            for n in 0...i {mixed.append(package("P\(i)",made:day*Double(n+2),length:30){eyes($0,i==4 ? 0:1,i==4 ? 1:0)})}
        }
        expect(near(summary(mixed,.repeated).at(10)?.on,0.8),"each person counts once however often they return: on \(summary(mixed,.repeated).at(10)?.on ?? -1)")
    }
    static func speeds() {
        for rate in [24/23.976,25/23.976,23.976/25] {
            let map=CutMapping(source:revised,master:master,spans:[CutSpan(source:0...1200,master:0,rate:rate)],confirmedBy:"x",confirmed:Date(timeIntervalSince1970:0))
            let align:(StudioPackage)->AudienceAlignment={$0.signature==master ? .signature:.mapping(map)}
            let viewers=(0..<6).map{package("P\($0)",signature:revised,length:1200){s in s%50==20 ? StudioBin(second:s,span:1,unknown:1,face:1,headTurn:true):eyes(s,0.8,0.2)}}
            let packages=viewers+(0..<6).map{package("Q\($0)",cut:"B",length:Int(ceil(1200*rate))){s in
                let span=min(1,1200*rate-Double(s))
                return StudioBin(second:s,span:span,on:0.8*span,outside:0.2*span,face:span,x:0.5,y:0.5)
            }}
            let mapped=AudienceSummary(packages,selection:AudienceSelection(cut:"A"),align:align)
            let holes=mapped.seconds.filter{$0.eligible==0}.count
            expect(holes==0,"rate \(rate) leaves \(holes) of \(mapped.seconds.count) master seconds empty")
            let played=packages[0].mapped(.mapping(map)).values.reduce(0){$0+$1.span}
            expect(abs(played-1200*rate)<=1,"rate \(rate) keeps the playing time: \(played)")
            expect(mapped.seconds.filter{($0.headTurn ?? 0)>0}.count>=24,"rate \(rate) keeps every flagged second")
            let pair=AudienceComparison(packages,first:AudienceSelection(cut:"A"),other:"B",master:master,align:align)
            expect(pair.refusal==nil && !pair.caveats.contains(.partial),"rate \(rate) warns that only one cut covers part of the master")
        }
    }
    static func familiar() {
        let packages=(0..<6).flatMap{i in [package("P\(i)",length:30){eyes($0,0.9,0.1)},package("P\(i)",cut:"B",made:2*day,length:30){eyes($0,0.9,0.1)}]}
        let align:(StudioPackage)->AudienceAlignment={_ in .signature}
        let first=AudienceComparison(packages,first:AudienceSelection(cut:"A"),other:"B",master:master,align:align)
        expect(first.refusal?.rawValue=="Everyone who watched one of these cuts had already seen the other, so it has no first viewing to compare." && first.seconds.isEmpty,"seen in order A, B: \(first.refusal?.rawValue ?? "compared")")
        let again=AudienceComparison(packages,first:AudienceSelection(cut:"A",viewing:.repeated),other:"B",master:master,align:align)
        expect(again.refusal?.rawValue=="One of these cuts has no session of this viewing type in the view." && again.seconds.isEmpty,"repeat viewings of A: \(again.refusal?.rawValue ?? "compared")")
    }
    static func encoding() throws {
        var report=Report(id:UUID(),title:"T",camera:"Vision")
        report.duration=20
        report.samples=(0..<600).filter{!(240..<330).contains($0)}.map{i in
            Sample(t:Double(i)/30,point:nil,mouth:i<180 ? 0.1:0.2,brow:0,yaw:i<450 ? 0:0.5,pitch:0)}
        let package=try StudioPackage(report:report,study:"S",cut:"C",site:"L",participant:"")
        expect(package.bins.map(\.movementTested)==(0..<20).map{$0>=3 && !(8..<14).contains($0)},"the device marks which seconds it could test: \(package.bins.map{$0.movementTested==true ? 1:0})")
        expect(package.bins.filter(\.mouthChange).map(\.second)==[6,7] && package.bins.filter(\.headTurn).map(\.second)==[15,16],"flags are unchanged")
        let old=#"{"face":1,"headTurn":false,"mouthChange":true,"on":0,"outside":0,"second":4,"span":1,"unknown":1}"#
        let bin=Canonical.decode(StudioBin.self,Data(old.utf8))
        expect(bin?.mouthChange==true && bin?.movementTested==nil,"an old bin passes the canonical check")
        try expect(Canonical.encode(bin)==Data(old.utf8),"an old bin keeps its bytes")
        expect(Canonical.decode(StudioPackage.self,try Canonical.encode(package))?.bins.last?.movementTested==true,"a new package passes the canonical check")
        struct OldBin:Codable {var second:Int;var span,on,outside,unknown,face:Double;var x,y:Double?;var headTurn,mouthChange:Bool}
        expect((try? JSONDecoder().decode(OldBin.self,from:JSONEncoder().encode(package.bins[4])))?.second==4,"an older studio can still open a catalog that holds new bins")
    }

    // Invented viewers from a seeded generator: make(30, 7200, seed 11) and its 60-second gaps, seed 3.
    static let fixture="""
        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
        """
    struct Film {
        let base,planted,gaps:[[Int]]
        init() throws {
            let packed=Data(base64Encoded:fixture.filter{!$0.isWhitespace})!
            let text=String(decoding:try (packed as NSData).decompressed(using:.zlib) as Data,as:UTF8.self)
            let rows=text.components(separatedBy:"\n").map{row in
                var at=0
                return row.split(separator:" ").map{at+=Int($0)!;return at}
            }
            base=Array(rows[0..<30]);planted=Array(rows[31..<61]);gaps=Array(rows[62..<92])
        }
        func audience(planted:Bool,missing:Bool)->[ReactionViewer] {
            (0..<30).map{i in
                var flags=[Bool](repeating:false,count:7200),tested=[Bool](repeating:true,count:7200)
                for s in base[i]+(planted ? self.planted[i]:[]) {flags[s]=true;if s+1<7200 {flags[s+1]=true}}
                if missing {
                    for g in gaps[i] {for s in g..<g+60 {tested[s]=false}}
                    if i>=4 {for s in 3580..<3620 {tested[s]=false}}
                }
                return viewer(i,tested:tested,head:[Bool](repeating:false,count:7200),mouth:flags)
            }
        }
    }
    static func viewer(_ i:Int,site:String="L",made:Double=0,tested:[Bool],head:[Bool],mouth:[Bool])->ReactionViewer {
        ReactionViewer(id:UUID(uuid:(0,0,0,0,0,0,0x40,0,0x80,0,0,0,0,0,UInt8(i/256),UInt8(i%256))),site:site,made:Date(timeIntervalSince1970:made),tested:tested,head:head,mouth:mouth)
    }
    static func reference() async throws {
        let film=try Film()
        let none=try await SharedReactions.test(film.audience(planted:false,missing:false))
        expect(none.state == .tested && none.moments.isEmpty && none.viewers==30,"test 1, no effect: \(none.moments.map(\.sentence))")
        expect(none.empty(.mouth)=="Tested, nothing found. Mouth changes: 30 viewers over 01:57:58 of the film’s 02:00:00, and no moment stood out from chance.","\(none.empty(.mouth) ?? "nothing")")
        let some=try await SharedReactions.test(film.audience(planted:true,missing:false))
        expect(some.moments.map{[$0.start,$0.end,$0.peak,$0.moved,$0.tested]}==[[1799,1801,1800,17,30],[3598,3601,3600,17,30],[5398,5401,5400,23,30]]
            && some.moments.allSatisfy{$0.chance==0.001 && $0.movement == .mouth},"test 2, planted: \(some.moments)")
        expect(zip(some.moments,[1.24,1.52,1.91]).allSatisfy{near($0.expected,$1,0.05)},"expected counts match NumPy: \(some.moments.map(\.expected))")
        expect(some.moments.first?.sentence=="17 of 30 viewers changed mouth position within 3 seconds; about 1 expected",some.moments.first?.sentence ?? "")
        let gaps=try await SharedReactions.test(film.audience(planted:true,missing:true))
        expect(gaps.moments.map{[$0.peak,$0.moved,$0.tested]}==[[1800,13,25],[5400,20,27]],"test 3, missing data: \(gaps.moments)")
        expect(gaps.at(3600,.mouth) == .notEnough && gaps.tested[3600]==3 && gaps.at(1000,.mouth) == .chance(gaps.tested[1000]) && gaps.at(60,.mouth) == .untested,
            "not enough viewers stays apart from nothing found: \(gaps.at(3600,.mouth))")
        expect(gaps.at(1800,.head) == .chance(25) && gaps.at(1800,.mouth) == .shared(gaps.moments[0]),"a moment belongs to its own movement")
        let again=try await SharedReactions.test(film.audience(planted:true,missing:true).reversed())
        expect(again==gaps,"the same viewers in another order give the same answer")
        print("PASS planted reactions",some.moments.map{"\($0.peak): \($0.moved) of \($0.tested), p \($0.chance)"},gaps.moments.map{"\($0.peak): \($0.moved) of \($0.tested)"})
    }

    struct Audience {
        var viewers=30,length=7200,rate=1.0
        var surge=false,gaps=false
        var share=0.0,at=[Int]()
        func make(_ seed:UInt64)->[ReactionViewer] {
            var random=SeededGenerator(seed &* 0x9E6C63D0876A9A35)
            func unit()->Double {Double(random.next()>>11)*0x1p-53}
            let shared=gaps ? (0..<length/360).map{_ in Int(unit()*Double(length-60))}:[]
            return (0..<viewers).map{i in
                var tested=[Bool](repeating:true,count:length)
                func flags()->[Bool] {
                    let usual=rate/60*exp(0.6*(-2*log(max(unit(),1e-300))).squareRoot()*cos(2 * .pi*unit()))
                    var out=[Bool](repeating:false,count:length)
                    func mark(_ s:Int) {out[s]=true;if s+1<length {out[s+1]=true}}
                    for s in 0..<length where unit()<usual*(0.5+Double(s)/Double(length))+(surge && s>=length*11/12 ? 5.0/60:0) {mark(s)}
                    for s in at where unit()<share {mark(min(length-1,s+Int(unit()*3)-1))}
                    return out
                }
                if gaps {
                    for _ in 0..<length/200 {let g=Int(unit()*Double(length-60));for s in g..<g+60 {tested[s]=false}}
                    for g in shared where unit()<0.6 {for s in g..<g+30 {tested[s]=false}}
                }
                let head=flags(),mouth=flags()
                return viewer(i,tested:tested,head:head,mouth:mouth)
            }
        }
    }
    static func alarms(_ audience:Audience,films:Int,rounds:Int,from:UInt64=1) async throws->(alarms:Int,ran:Int) {
        try await withThrowingTaskGroup(of:(tested:Bool,alarm:Bool).self) {group in
            for f in 0..<films {
                group.addTask {
                    let result=try await SharedReactions.test(audience.make(from+UInt64(f)),seed:UInt64(f+1),rounds:rounds)
                    return (result.state == .tested,!result.moments.isEmpty)
                }
            }
            return try await group.reduce(into:(0,0)){$0.0+=$1.alarm ? 1:0;$0.1+=$1.tested ? 1:0}
        }
    }
    static func chance() async throws {
        var lines=[String]()
        for viewers in [5,10,30,120] {
            let (alarms,ran)=try await alarms(Audience(viewers:viewers,length:208),films:40,rounds:199)
            expect(ran==40 && alarms<=7,"\(viewers) viewers, 208 s, nothing planted: \(alarms) of \(ran) films show a moment")
            lines.append("\(viewers) viewers \(alarms) of \(ran)")
        }
        print("PASS no-effect films with a false moment, 208 s:",lines.joined(separator:", "))
    }
    static func limits() async throws {
        let film=try Film()
        let four=try await SharedReactions.test(Array(film.audience(planted:true,missing:false).prefix(4)))
        expect(four.state == .tooFew && four.moments.isEmpty && four.at(1800,.mouth) != .chance(4),"four viewers never give a group result")
        let brief=try await SharedReactions.test(Audience(viewers:30,length:100).make(1))
        expect(brief.state == .tooShort && brief.empty(.mouth)?.contains("too short")==true,"a film under two minutes is refused")
        let away=film.audience(planted:true,missing:false).enumerated().map{i,v->ReactionViewer in
            var v=v
            if i>=4 {v.tested=v.tested.indices.map{$0<300}}
            return v
        }
        let left=try await SharedReactions.test(away)
        expect(left.state == .tooFew && left.viewers==4 && left.empty(.mouth)?.hasPrefix("Too few people.")==true,"viewers with little measured time are left out: \(left.state) \(left.viewers)")
        let rooms=(0..<30).map{i->ReactionViewer in
            let v=film.audience(planted:true,missing:false)[i]
            return viewer(i,site:i%3==0 ? "N":"S",made:Double(i%3)*86_400+Double(i)*60,tested:v.tested,head:v.head,mouth:v.mouth)
        }
        let split=try await SharedReactions.test(rooms).moments
        expect(split.count==3 && split.allSatisfy{$0.screenings.count==3 && $0.screenings.map(\.moved).reduce(0,+)==$0.moved && $0.screenings.map(\.tested).reduce(0,+)==$0.tested && $0.repeated},"three screenings add up")
        let lone=SharedMoment(movement:.head,start:3,end:4,peak:3,moved:6,tested:11,expected:0.2,chance:0.001,screenings:[(4,5),(1,2),(1,4)].map{SharedMoment.Screening(site:"L",started:Date(timeIntervalSince1970:0),moved:$0.0,tested:$0.1,expected:0.1)})
        expect(lone.split{$0}=="Too few viewers in each screening to compare screenings" && !lone.repeated && lone.cue==0,"screenings under five viewers are not split: \(lone.split{$0} ?? "")")
        named()
        expect(lone.sentence=="6 of 11 viewers turned their heads within 3 seconds; fewer than 1 expected",lone.sentence)
        let some=try await SharedReactions.test(film.audience(planted:true,missing:false))
        expect(some.next(after:0)?.peak==1800 && some.next(after:1794)?.peak==3600 && some.next(after:5400)==nil,"next steps past the moment that is playing")
        expect(some.previous(before:7000)?.peak==5400 && some.previous(before:3593)?.peak==1800 && some.previous(before:0)==nil,"previous")
        let job=Task {try await SharedReactions.test(Audience(viewers:120).make(3),rounds:20_000)}
        try await Task.sleep(for:.milliseconds(300))
        let began=Date()
        job.cancel()
        do {_=try await job.value;expect(false,"a cancelled test returned a result")} catch {expect(error is CancellationError && Date().timeIntervalSince(began)<1,"cancelling stops the work: \(error)")}
    }
    static func named() {
        let noon=Calendar.current.date(from:DateComponents(year:2031,month:3,day:3,hour:12))!
        let north="Sample north",label:(String)->String={["n":north,"h":"Sample harbour"][$0] ?? "HIDDEN"}
        func moment(_ rooms:[(site:String,hours:Double,moved:Int,tested:Int)])->SharedMoment {
            SharedMoment(movement:.mouth,start:3,end:4,peak:3,moved:rooms.reduce(0){$0+$1.moved},tested:rooms.reduce(0){$0+$1.tested},expected:3,chance:0.001,
                screenings:rooms.map{.init(site:$0.site,started:noon.addingTimeInterval($0.hours*3600),moved:$0.moved,tested:$0.tested,expected:1)})
        }
        func day(_ hours:Double,_ clock:Bool=false)->String {noon.addingTimeInterval(hours*3600).formatted(date:.abbreviated,time:clock ? .shortened:.omitted)}
        func says(_ m:SharedMoment,_ wanted:String) {expect(m.split(label)==wanted,"“\(m.split(label) ?? "nothing")” should read “\(wanted)”")}
        says(moment([("n",0,3,9),("h",24,7,8),("n",48,3,8)]),"Repeated: more than expected in 3 of 3 screenings: 3 of 9 at Sample north (\(day(0))), 7 of 8 at Sample harbour (\(day(24))), 3 of 8 at Sample north (\(day(48)))")
        says(moment([("n",0,3,9),("n",4,7,8),("h",4,3,8)]),"Repeated: more than expected in 3 of 3 screenings: 3 of 9 at Sample north (\(day(0,true))), 7 of 8 at Sample north (\(day(4,true))), 3 of 8 at Sample harbour (\(day(4)))")
        says(moment([("n",0,6,9),("h",24,1,8)]),"More than expected in 1 of 2 screenings: 6 of 9 at Sample north (\(day(0))). No more than expected: 1 of 8 at Sample harbour (\(day(24)))")
        let small=moment([("n",0,6,9),("h",24,5,8),("x",48,3,4)]),text=small.split(label) ?? ""
        says(small,"Repeated: more than expected in 2 of 2 screenings: Sample north (\(day(0))), Sample harbour (\(day(24))). Screenings with fewer than 5 tested viewers are not listed")
        expect(!text.contains("HIDDEN") && !text.contains(day(48)) && !text.contains(" of 9") && !text.contains(" of 4"),"a group under five is neither named nor left to subtraction: \(text)")
        expect(moment([("n",0,6,9),("x",48,3,4)]).split(label)?.contains("HIDDEN")==false,"one large screening beside a small one names nobody")
        expect(moment([("n",0,6,9)]).split(label)==nil,"one screening has nothing to compare")
    }
    static func sample() async throws {
        let signature=String(repeating:"a",count:64),packages=SampleStudy.sessions(signature:signature,made:Date(timeIntervalSince1970:day))
        let mapping=SampleStudy.mapping(master:signature,at:Date(timeIntervalSince1970:0))
        let align:(StudioPackage)->AudienceAlignment={$0.signature==signature ? .signature:.mapping(mapping)}
        let full=try await SharedReactions.test(packages.prefix(28).map{ReactionViewer($0,align($0))})
        func found(_ r:SharedReactions,_ i:Int,_ m:Movement)->SharedMoment? {
            r.of(m).first{$0.seconds.overlaps(SampleStudy.reactions[i].seconds.lowerBound-1...SampleStudy.reactions[i].seconds.upperBound)}
        }
        for m in full.moments {print("sample",stamp(Double(m.start)),m.sentence,m.chance,m.split{SampleStudy.names[$0] ?? $0} ?? "")}
        expect(found(full,0,.mouth) != nil,"the joke");expect(found(full,1,.mouth) != nil || found(full,1,.head) != nil,"the reveal");expect(found(full,2,.head) != nil,"the corridor")
        expect(full.moments.allSatisfy{m in SampleStudy.reactions.contains{$0.seconds.lowerBound-2<=m.peak && m.peak<=$0.seconds.upperBound+1}},"nothing else stands out")
        let both=try await SharedReactions.test(packages.map{ReactionViewer($0,align($0))})
        let reveal=both.moments.first{(149...156).contains($0.peak)}
        expect(both.sessions==48 && (reveal?.tested ?? 0)>28 && (both.tested[70..<88].max() ?? 99)<=28,"the shorter cut joins on master time after its removed scene: \(reveal?.sentence ?? "none")")
    }
    static func lanes() {
        var values=[Double?](repeating:0.1,count:7200)
        values[4001]=0.9
        for s in 6000..<6100 {values[s]=nil}
        for width in [922.0,642,516.5] {
            let columns=LaneColumn.fold(values,span:7200,width:width){$0.max()!}
            expect(columns.count<=Int(width)+1 && columns.first?.seconds.lowerBound==0 && columns.last?.seconds.upperBound==7200
                && zip(columns,columns.dropFirst()).allSatisfy{$0.seconds.upperBound==$1.seconds.lowerBound},"every second sits in one of \(columns.count) columns at \(width) points")
            expect(columns.filter{$0.value==0.9}.count==1 && columns.contains{$0.value==nil},"a one-second peak and a hidden stretch both survive")
        }
        let short=LaneColumn.fold(Array(values.prefix(208)),span:208,width:922){$0.max()!}
        expect(short.count==208 && short.allSatisfy{$0.seconds.count==1},"a short film keeps one column a second")
    }
    static func speed() async throws {
        let audience=Audience(viewers:120).make(5),clock=ContinuousClock()
        let spent=try await clock.measure {_=try await SharedReactions.test(audience)}
        let packages=(0..<120).map{i in package("P\(i)",length:7200){s in StudioBin(second:s,span:1,unknown:1,face:1,headTurn:(s*7+i*13)%61<2,mouthChange:(s*5+i*11)%59<2)}}
        let mapped=clock.measure {_=packages.map{ReactionViewer($0,.signature)}}
        let summed=clock.measure {_=summary(packages)}
        print("120 viewers x 7200 s: both movements",spent,"rows",mapped,"summary",summed)
        expect(_isDebugAssertConfiguration() || spent+mapped < .seconds(5),"the test takes \(spent+mapped)")
    }
    static func simulate(_ films:Int) async throws {
        let clock=ContinuousClock(),start=clock.now
        var cases=[(String,Audience,Int)]()
        for length in [208,600,1200,7200] {
            for n in [5,10,30,120] {cases.append(("\(n) viewers, \(length) s",Audience(viewers:n,length:length),length==7200 && n==120 ? films/2:films))}
        }
        cases.append(("30 viewers, 7200 s, 4 a minute",Audience(rate:4),films))
        cases.append(("30 viewers, 7200 s, restless end",Audience(surge:true),films))
        cases.append(("30 viewers, 7200 s, gaps",Audience(gaps:true),films))
        cases.append(("28 viewers, 208 s, 2 a minute",Audience(viewers:28,length:208,rate:2),films))
        cases.append(("30 viewers, 208 s, restless end",Audience(length:208,surge:true),films))
        cases.append(("30 viewers, 120 s",Audience(length:120),films))
        for (name,audience,count) in cases {
            let (alarms,ran)=try await alarms(audience,films:count,rounds:199,from:10_000)
            print("null",name,"\(alarms) of \(ran)",String(format:"%.1f%%",100*Double(alarms)/Double(max(1,ran))))
        }
        for length in [208,7200] {
            for (n,shares) in [(5,[0.8,1]),(10,[0.5,0.8]),(30,[0.2,0.4,0.6]),(120,[0.08,0.16])] {
                for share in shares {
                    let at=length==208 ? [60,150]:[1500,3000,4500,6000]
                    var hits=0
                    for f in 0..<max(1,films/8) {
                        let result=try await SharedReactions.test(Audience(viewers:n,length:length,share:share,at:at).make(UInt64(90_000+f)),rounds:199)
                        for movement in [Movement.head,.mouth] {hits+=at.filter{t in result.of(movement).contains{$0.start-2<=t && t<=$0.end+2}}.count}
                    }
                    print("found",n,"viewers,",length,"s, share",share,String(format:"%.0f%%",100*Double(hits)/Double(max(1,films/8)*at.count*2)))
                }
            }
        }
        print("simulated in",clock.now-start)
    }
    static func main() async throws {
        setlinebuf(stdout)
        if let films=ProcessInfo.processInfo.environment["REVERSE_REACTION_FILMS"].flatMap(Int.init) {try await simulate(films);return}
        lostFaces();longDrops();unmeasured();people();speeds();familiar()
        lanes()
        try encoding()
        print("audience summary done",failures)
        try await reference()
        try await limits()
        try await sample()
        try await chance()
        try await speed()
        precondition(failures==0,"\(failures) reaction checks failed")
        print("PASS reactions")
    }
}
