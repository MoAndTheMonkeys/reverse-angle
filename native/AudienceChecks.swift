import Foundation

@main enum AudienceChecks {
    static let master=String(repeating:"a",count:64)
    static let revised=String(repeating:"b",count:64)
    static let day=86400.0
    static func check(_ ok:Bool,_ message:@autoclosure ()->String="") {precondition(ok,message())}
    static func viewer(_ site:String,_ made:Double,_ participant:String?,cut:String="Cut A",study:String="Study One",signature:String?=master,
                       share:(Double,Double,Double),point:(Double,Double),rate:Double=1,length:Int=60,gap:Range<Int>=0..<0,
                       retention:StudioRetention? = .indefinite)->StudioPackage {
        let bins=(0..<length).filter{!gap.contains($0)}.map{s->StudioBin in
            let dip=(40...42).contains(s)
            let on=dip ? 0.2:share.0,outside=dip ? 1-0.2-share.2:share.1
            return StudioBin(second:s,span:rate,on:on*rate,outside:outside*rate,unknown:share.2*rate,face:(1-share.2)*rate,
                x:point.0,y:point.1,headTurn:dip,mouthChange:false)
        }
        return StudioPackage(id:UUID(),study:study,cut:cut,site:site,participant:participant,made:Date(timeIntervalSince1970:made),
            duration:Double(length),complete:gap.isEmpty,signature:signature,bins:bins,retention:retention)
    }
    static func retention() throws {
        let start=Date(timeIntervalSince1970:10*day)
        let guests=(0..<5).map{viewer("Lisbon",9*day,"G\($0)",share:(0.9,0.1,0),point:(0.5,0.5),retention:.guest(until:start.addingTimeInterval(Double($0+1)*3600)))}
        let owners=(0..<5).map{viewer("Lisbon",9*day,"M\($0)",share:(0.5,0.5,0),point:(0.5,0.5))}
        var c=AudienceCatalog()
        let bare=viewer("Lisbon",9*day,"N0",share:(1,0,0),point:(0.5,0.5),retention:nil)
        do {_=try c.take(bare,at:start);preconditionFailure("absent policy admitted")}
        catch {precondition(error as? DeliveryError == .invalidPackage("retention"),"\(error)")}
        precondition(c.receipts.isEmpty,"an external package without a policy is not held")
        let late=viewer("Lisbon",9*day,"L0",share:(1,0,0),point:(0.5,0.5),retention:.guest(until:start))
        try check(c.take(late,at:start) == .expired && c.sessions.isEmpty,"a package received after its keep date is tombstoned")
        try check(c.take(late,at:start) == .expired && c.expired==1,"a retried expired package stays out")
        for p in guests+owners {try check(c.take(p,at:start) == .added)}
        let altered=StudioPackage(id:guests[0].id,study:guests[0].study,cut:guests[0].cut,site:guests[0].site,participant:guests[0].participant,
            made:guests[0].made,duration:guests[0].duration,complete:guests[0].complete,signature:guests[0].signature,bins:Array(guests[0].bins.dropLast()),retention:guests[0].retention)
        try check(c.take(altered,at:start) == .conflict && c.conflicts.count==1)
        let cutA=AudienceSelection(cut:"Cut A")
        let later=start.addingTimeInterval(2*3600)
        precondition(c.sessions(at:later).count==8 && c.sessions.count==10,"lapsed guests are withheld before the purge runs")
        precondition(c.purge(at:later) && !c.purge(at:later),"the purge tombstones once")
        precondition(c.sessions.count==8 && c.expired==3 && c.conflicts.isEmpty,"expired copies and their conflicts are removed")
        let summary=AudienceSummary(c.sessions,selection:cutA){c.alignment($0,master:nil)}
        precondition(summary.sessions==8 && near(summary.at(10)?.on,(3*0.9+5*0.5)/8),"expired guests leave the aggregate")
        try check(c.take(guests[0],at:later) == .expired && c.take(guests[1],at:start) == .expired,"an expired session cannot be reimported, even with an earlier clock")
        precondition(c.withdraw(owners[0].id,at:later) && c.purge(at:Date.distantFuture) && Set(c.sessions.compactMap(\.participant))==["M1","M2","M3","M4"],"indefinite runs stay until withdrawn")
        try check(c.take(owners[0],at:later) == .refused)
        let encoded=String(decoding:try JSONEncoder().encode(c),as:UTF8.self)
        for gone in guests.compactMap(\.participant)+[late.participant!,"M0"] {precondition(!encoded.contains("\""+gone+"\""),"tombstones keep no study data: \(gone)")}

        let scratch=FileManager.default.temporaryDirectory.appendingPathComponent("retention-"+UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:scratch)}
        let file=scratch.appendingPathComponent("catalog.json")
        var library=try AudienceLibrary(file:file,now:start)
        let urls=(guests+owners+[bare]).enumerated().map{scratch.appendingPathComponent("p\($0.offset).reverse")}
        try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:true)
        for (u,p) in zip(urls,guests+owners+[bare]) {try JSONEncoder().encode(p).write(to:u)}
        let json:(URL) throws -> StudioPackage={try JSONDecoder().decode(StudioPackage.self,from:Data(contentsOf:$0))}
        let bulk=try library.ingest(urls,read:json,at:start)
        precondition(bulk.tally[.added]==10 && bulk.failed==1,"a batch refuses only the package without a policy")
        let note=AudienceNote(master:5,text:"tighten",verdict:.revise,made:start)
        try library.note(note,master:master)
        let backup=scratch.appendingPathComponent("original.json")
        try FileManager.default.moveItem(at:file,to:backup)
        try FileManager.default.createDirectory(at:file,withIntermediateDirectories:false)
        do {
            try library.expire(at:later)
            preconditionFailure("a blocked write cannot report a completed purge")
        }catch {
            precondition(library.catalog.sessions(at:later).count==8,"expired data must be hidden even when storage is offline")
        }
        try FileManager.default.removeItem(at:file)
        try FileManager.default.moveItem(at:backup,to:file)
        try check(library.expire(at:later) && library.catalog.sessions.count==8,"active review purges lapsed guests")
        let afterRetry=try AudienceLibrary(file:file,now:later).catalog
        precondition(afterRetry.expired==2 && afterRetry.sessions.count==8,"retry must persist both expirations")
        let reopened=try AudienceLibrary(file:file,now:start.addingTimeInterval(6*3600))
        precondition(reopened.catalog.sessions.count==5 && reopened.catalog.expired==5 && reopened.catalog.notes[master]==[note],"reopening purges and keeps notes")
        let saved=String(decoding:try Data(contentsOf:file),as:UTF8.self)
        precondition(guests.compactMap(\.participant).allSatisfy{!saved.contains("\""+$0+"\"")},"the purge is written to the catalog")
        var retry=reopened
        try check(retry.ingest(urls[0],read:json,at:start) == .expired,"a retried transfer after the purge stays out")
        print("PASS retention purge on receive, review and reopen")
    }
    static func study()->[StudioPackage] {
        let lisbon=(0..<10).map{viewer("Lisbon",day,"P\($0)",share:(0.9,0.1,0),point:(0.3,0.4),rate:$0<5 ? 0.5:1)}
        let rome=(10..<20).map{viewer("Rome",2*day,"P\($0)",share:(0.8,0.2,0),point:(0.7,0.4))}
        let porto=(0..<100).map{i in viewer("Porto",3*day,nil,share:(0.5,0.3,0.2),point:i<2 ? (0.9,0.9):(0.3,0.4),gap:i<3 ? 20..<30:0..<0)}
        let repeats=(10..<15).map{viewer("Porto",3*day+60,"P\($0)",share:(0,1,0),point:(0.1,0.1))}
        return lisbon+rome+porto+repeats
    }
    static func near(_ a:Double?,_ b:Double)->Bool {a.map{abs($0-b)<1e-9} ?? false}
    static func compare() throws {
        var c=AudienceCatalog()
        let a=(0..<6).map{viewer("Lisbon",day,"A\($0)",share:(0.9,0.1,0),point:(0.5,0.5))}
        let b=(0..<6).map{viewer("Madrid",2*day,"B\($0)",cut:"Cut B",signature:revised,share:(0.6,0.4,0),point:(0.5,0.5),length:58)}
        let again=viewer("Madrid",3*day,"A0",cut:"Cut B",signature:revised,share:(0,1,0),point:(0.5,0.5),length:58)
        for p in a+b+[again] {_=try c.take(p)}
        let cutA=AudienceSelection(cut:"Cut A")
        let blind=AudienceComparison(c.sessions,first:cutA,other:"Cut B",master:nil){c.alignment($0,master:nil)}
        precondition(blind.refusal == .noMaster && blind.seconds.isEmpty,"no comparison without a master clock")
        let same=AudienceComparison(c.sessions,first:cutA,other:"Cut A",master:master){c.alignment($0,master:master)}
        precondition(same.refusal == .sameCut)
        let unknown=AudienceComparison(c.sessions,first:cutA,other:"Cut B",master:master){c.alignment($0,master:master)}
        precondition(unknown.refusal == .empty && unknown.seconds.isEmpty,"an unmapped cut is not compared")
        c.confirm(CutMapping(source:revised,master:master,spans:[CutSpan(source:0...30,master:0,rate:1),CutSpan(source:30...58,master:32,rate:1)],
            confirmedBy:"Synthetic editor",confirmed:Date(timeIntervalSince1970:4*day)))
        let pair=AudienceComparison(c.sessions,first:cutA,other:"Cut B",master:master){c.alignment($0,master:master)}
        precondition(pair.refusal == nil && pair.study=="Study One" && pair.first?.sessions==6 && pair.other?.sessions==6,"first viewings only, the repeat of A0 is left out")
        precondition(pair.firstSignatures==[master] && pair.otherSignatures==[revised])
        precondition(near(pair.at(10)?.on,-0.3) && near(pair.at(10)?.picture,-0.3) && pair.at(10)?.other?.eligible==6,"difference is second cut minus first")
        precondition(pair.at(30)?.on==nil && pair.at(31)?.on==nil && pair.at(30)?.first?.eligible==6 && pair.at(31)?.other?.eligible==0,"no difference across the recut gap")
        precondition(near(pair.at(33)?.on,-0.3) && pair.seconds.count==60)
        precondition(pair.caveats==[.sites,.partial],"\(pair.caveats)")
        let repeated=AudienceComparison(c.sessions,first:AudienceSelection(cut:"Cut A",viewing:.repeated),other:"Cut B",master:master){c.alignment($0,master:master)}
        precondition(repeated.refusal == .viewing,"no repeat cohort for the first cut")
        let stranger=viewer("Lisbon",5*day,"Z0",cut:"Cut Z",study:"Study Two",share:(1,0,0),point:(0.5,0.5))
        _=try c.take(stranger)
        let crossed=AudienceComparison(c.sessions,first:cutA,other:"Cut Z",master:master){c.alignment($0,master:master)}
        precondition(crossed.refusal == .studies,"cuts from different studies are not compared")
        let stray=viewer("Lisbon",5*day,"Z1",study:"Study Two",share:(1,0,0),point:(0.5,0.5))
        _=try c.take(stray)
        let mixed=AudienceComparison(c.sessions,first:cutA,other:"Cut B",master:master){c.alignment($0,master:master)}
        precondition(mixed.refusal == .studies,"a cut label spanning two studies is not compared")
        precondition(c.withdraw(stray.id) && c.withdraw(b[0].id))
        let five=AudienceComparison(c.sessions,first:cutA,other:"Cut B",master:master){c.alignment($0,master:master)}
        precondition(five.refusal == nil && five.other?.sessions==5 && near(five.at(10)?.on,-0.3),"withdrawal rebuilds the comparison")
        precondition(c.withdraw(b[1].id))
        let four=AudienceComparison(c.sessions,first:cutA,other:"Cut B",master:master){c.alignment($0,master:master)}
        precondition(four.other?.sessions==4 && four.seconds.allSatisfy{$0.on==nil} && four.at(10)?.first?.on != nil,"a group below the minimum gives no difference")
        let anonymous=viewer("Madrid",6*day,nil,cut:"Cut B",signature:revised,share:(0.6,0.4,0),point:(0.5,0.5),length:58)
        _=try c.take(anonymous)
        let open=AudienceComparison(c.sessions,first:cutA,other:"Cut B",master:master){c.alignment($0,master:master)}
        precondition(open.caveats.contains(.unknownPeople) && near(open.at(10)?.on,-0.3))
        print("PASS comparison",pair.first!.sessions,"vs",pair.other!.sessions)
    }
    static func main() throws {
        try retention()
        try compare()
        let fixture=study()
        var catalog=AudienceCatalog()
        let first=try fixture.map{try catalog.take($0)}
        let retry=try catalog.take(fixture[0])
        precondition(first.allSatisfy{$0 == .added} && retry == .duplicate,"retried upload is idempotent")
        precondition(catalog.sessions.count==125)
        let cutA=AudienceSelection(cut:"Cut A")
        let own=AudienceSummary(catalog.sessions,selection:cutA){catalog.alignment($0,master:nil)}
        precondition(own.sessions==120 && own.excluded[.otherViewing]==5,"repeat viewings are separated")
        precondition(own.people==nil,"anonymous sessions cannot be counted as people")
        precondition(!own.overlay,"no overlay without an opened master")
        precondition(near(own.at(10)?.on,67.0/120),"equal viewer weight gives 55.8 percent")
        precondition(near(own.at(10)?.picture,(9+8+62.5)/120),"measured-only share averages per viewer")
        precondition(near(own.at(10)?.unknown,20.0/120))
        let gap=own.at(25)!
        precondition(gap.eligible==117 && gap.missing==3 && near(gap.on,65.5/117),"missing seats leave the denominator")
        let cells=own.at(10)!.cells!
        precondition(cells[1*4+1]==108 && cells[1*4+2]==10 && cells[15]==0 && own.at(10)!.withheldPoints==2,"small cells are withheld")
        let moments=own.moments()
        precondition(moments.count==1 && moments[0].start==40 && moments[0].end==42 && near(moments[0].picture,29.0/120) && near(moments[0].around,79.5/120),"shared dip becomes one moment")
        precondition(near(own.at(41)?.headTurn,1))

        let repeated=AudienceSummary(catalog.sessions,selection:AudienceSelection(cut:"Cut A",viewing:.repeated)){catalog.alignment($0,master:nil)}
        precondition(repeated.sessions==5 && repeated.people==5 && near(repeated.at(10)?.on,0))
        var coded=cutA
        coded.sites=["Lisbon","Rome"]
        let pair=AudienceSummary(catalog.sessions,selection:coded){catalog.alignment($0,master:nil)}
        precondition(pair.people==20 && near(pair.at(10)?.on,0.85))
        var dated=cutA
        dated.from=Date(timeIntervalSince1970:1.5*day)
        dated.through=Date(timeIntervalSince1970:2.5*day)
        let one=AudienceSummary(catalog.sessions,selection:dated){catalog.alignment($0,master:nil)}
        precondition(one.sessions==10 && near(one.at(10)?.on,0.8),"date filter")
        let small=AudienceSummary(catalog.sessions,selection:dated,minimum:11){catalog.alignment($0,master:nil)}
        precondition(small.seconds.allSatisfy{$0.suppressed && $0.cells==nil} && small.at(10)?.eligible==10,"small groups are suppressed")

        func sided(_ x:[StudioSide])->[StudioPackage] {x.enumerated().map{i,x in
            var p=viewer("Lisbon",9*day,"S\(i)",share:(0,0,1),point:(0.5,0.5))
            for k in p.bins.indices {p.bins[k].on=0;p.bins[k].outside=0;p.bins[k].unknown=1;p.bins[k].x=nil;p.bins[k].y=nil;p.bins[k].side=k==20 ? nil:x}
            return p
        }}
        func seen(_ x:[StudioSide])->AudienceSummary {AudienceSummary(sided(x),selection:AudienceSelection(cut:"Cut A")){_ in .signature}}
        let agree=seen([.left,.left,.left,.left,.left,.right,.unclear])
        precondition(agree.sided && !agree.measured && agree.at(10)?.side == .left && agree.at(20)?.side==nil && agree.at(20)?.sided==0,"five of seven on the left are named, an answer near a border counts for no side")
        precondition(agree.at(10)?.on==nil && agree.at(10)?.unknown==1 && agree.at(10)?.cells==nil && agree.gap([])?.line.contains("Left to right only")==true,"left to right never becomes time on the picture")
        precondition(seen([.left,.left,.left,.left,.right]).at(10)?.side==nil && seen([.left,.left,.left,.left]).at(10)?.side==nil,"four people on one side stay hidden")
        precondition(seen([.left,.left,.left,.left,.left,.right,.right,.right,.right,.right]).at(10)?.side==nil,"half and half is no shared side")
        precondition(seen([.left,.left,.left,.left,.left,.outside,.outside,.outside,.outside,.outside,.outside]).at(10)?.side==nil,"viewers who looked outside the picture count against a side")
        let crowd=sided(Array(repeating:.left,count:7))
        for selection in [AudienceSelection(cut:"Cut A",sites:["Lisbon"]),AudienceSelection(cut:"Cut A",from:Date(timeIntervalSince1970:day)),AudienceSelection(cut:"Cut A",through:Date(timeIntervalSince1970:20*day))] {
            let part=AudienceSummary(crowd,selection:selection){_ in .signature}
            precondition(part.sessions==7 && part.sided && !part.whole && part.seconds.allSatisfy{$0.side==nil},"a filtered audience never names a side, so two views cannot be subtracted")
        }
        let around=(0..<8).map{viewer($0<7 ? "Lisbon":"Rome",9*day,"P\($0)",share:(1,0,0),point:(0.1,0.5))}
        let everyone=AudienceSummary(around,selection:AudienceSelection(cut:"Cut A")){_ in .signature},one7=AudienceSummary(around,selection:AudienceSelection(cut:"Cut A",sites:["Lisbon"])){_ in .signature}
        precondition(everyone.at(10)?.cells?.max()==8 && one7.at(10)?.cells==nil && one7.at(10)?.withheldPoints==0 && one7.at(10)?.on==1,"the picture shows places only for the whole audience")
        let lost=AudienceSummary(crowd,selection:AudienceSelection(cut:"Cut A")){$0.id==crowd[0].id ? .unaligned:.signature}
        precondition(lost.sessions==6 && !lost.whole && lost.seconds.allSatisfy{$0.side==nil && $0.cells==nil},"a session that does not match the film cannot be found by subtraction")
        func cut(_ source:ClosedRange<Double>)->AudienceAlignment {.mapping(CutMapping(source:revised,master:master,spans:[CutSpan(source:source,master:source.lowerBound,rate:1)],confirmedBy:"Test",confirmed:Date(timeIntervalSince1970:0),picture:true))}
        let length=crowd[0].bins.reduce(0){$0+$1.span}
        for (part,all,want) in [(0...length,false,true),(0...length/2,false,false),(0...length/2,true,true)] {
            let view=AudienceSummary(crowd,selection:AudienceSelection(cut:"Cut A")){all || $0.id==crowd[0].id ? cut(part):.signature}
            precondition(view.whole==want && (view.at(5)?.side == .left)==want,"a session matched only in part hides the places, unless every session has the same match: \(part) \(all)")
        }
        let elder=(0..<6).map{viewer("Lisbon",9*day,"E\($0)",share:(0,1,0),point:(0.5,0.5))}
        let mixed=AudienceSummary(Array(crowd.prefix(5))+elder,selection:AudienceSelection(cut:"Cut A")){_ in .signature}
        precondition(mixed.at(10)?.sided==11 && mixed.at(10)?.side==nil,"viewers from older packages count against a side: \(mixed.at(10)?.sided ?? 0)")
        var twice=sided(Array(repeating:.left,count:5))
        for i in 0..<5 {
            var later=viewer("Lisbon",9*day+100,"S\(i)",share:(1,0,0),point:(0.9,0.5))
            for k in later.bins.indices {later.bins[k].side = .right}
            twice.append(later)
        }
        for p in twice.indices {twice[p].participant="S\(p%5)"}
        let both=byPerson(twice.map{($0,AudienceAlignment.signature)}).map{seats($0)[10]}
        precondition(both.allSatisfy{$0?.point?.x==0.9 && $0?.side == .right},"one visit supplies both the position and the side")
        let mapping=CutMapping(source:revised,master:master,spans:[CutSpan(source:0...60,master:0,rate:1.0/3)],confirmedBy:"Test",confirmed:Date(timeIntervalSince1970:0),picture:true)
        for (parts,want) in [([.left,nil,.right],.unclear),([.left,.right,nil],.unclear),([.left,.left,.right],.left),([.right,.left,.left],.left),([.left,nil,nil],nil)] as [([StudioSide?],StudioSide?)] {
            var p=sided([.left])[0]
            for k in p.bins.indices {p.bins[k].side=parts[k%3]}
            let got=p.mapped(.mapping(mapping))[4]?.side
            precondition(got==want,"seconds joined by a new cut give the same side in any order: \(parts) gave \(got.map(\.rawValue) ?? "nothing")")
        }
        let gone=fixture[0].id
        precondition(catalog.withdraw(gone) && !catalog.withdraw(gone))
        let returned=try catalog.take(fixture[0])
        precondition(returned == .refused,"a withdrawn session cannot return")
        let rebuilt=AudienceSummary(catalog.sessions,selection:cutA){catalog.alignment($0,master:nil)}
        precondition(rebuilt.sessions==119 && near(rebuilt.at(10)?.on,(8.1+8+50)/119) && catalog.withdrawn==1,"withdrawal rebuilds the aggregate")

        let original=fixture[25]
        let altered=StudioPackage(id:original.id,study:original.study,cut:original.cut,site:original.site,participant:original.participant,
            made:original.made,duration:original.duration,complete:original.complete,signature:original.signature,bins:Array(original.bins.dropLast()),retention:original.retention)
        let clash=try catalog.take(altered)
        precondition(clash == .conflict && catalog.conflicts.count==1)
        let again=try catalog.take(altered)
        precondition(again == .conflict && catalog.conflicts.count==1,"repeated conflict is recorded once")
        precondition(catalog.sessions.first{$0.id==original.id}?.bins.count==60,"the first verified copy is kept")

        let late=viewer("Lisbon",day+30,"P99",share:(0.9,0.1,0),point:(0.3,0.4))
        let joined=try catalog.take(late)
        precondition(joined == .added)
        precondition(AudienceSummary(catalog.sessions,selection:cutA){catalog.alignment($0,master:nil)}.sessions==120,"late upload joins")

        let matched=AudienceSummary(catalog.sessions,selection:cutA){catalog.alignment($0,master:master)}
        precondition(matched.overlay && matched.sessions==120,"matching signature allows the overlay")
        let unsigned=viewer("Lisbon",day+40,"P98",signature:nil,share:(0.9,0.1,0),point:(0.3,0.4))
        precondition(catalog.alignment(unsigned,master:master) == .unaligned && catalog.alignment(unsigned,master:nil) == .own)

        let recut=(0..<10).map{i in viewer("Madrid",4*day,"R\(i)",cut:"Cut B",signature:revised,share:i==0 ? (0.6,0.4,0):(0.9,0.1,0),point:(0.5,0.5),length:58)}
        for p in recut {_=try catalog.take(p)}
        let cutB=AudienceSelection(cut:"Cut B")
        let withheld=AudienceSummary(catalog.sessions,selection:cutB){catalog.alignment($0,master:master)}
        precondition(withheld.sessions==0 && withheld.excluded[.unaligned]==10 && !withheld.overlay,"a different cut needs a confirmed mapping")
        catalog.confirm(CutMapping(source:revised,master:master,spans:[CutSpan(source:0...30,master:0,rate:1),CutSpan(source:30...58,master:32,rate:1)],
            confirmedBy:"Synthetic editor",confirmed:Date(timeIntervalSince1970:5*day)))
        let mapped=AudienceSummary(catalog.sessions,selection:cutB){catalog.alignment($0,master:master)}
        precondition(mapped.overlay && mapped.sessions==10,"confirmed mapping aligns the revised cut")
        precondition(mapped.at(30)?.eligible==0 && mapped.at(31)?.eligible==0 && mapped.at(33)?.eligible==10,"removed footage stays empty")
        precondition(near(mapped.at(29)?.on,0.87) && mapped.seconds.count==60)
        precondition(catalog.mappings[0].time(58.5)==nil,"time beyond the mapped span is withheld")

        let third=String(repeating:"c",count:64)
        let seg={(a:Double,b:Double,offset:Double,score:Double) in CutMap.Segment(sourceStart:a,sourceEnd:b,anchors:[CutMap.Anchor(source:a,master:a+offset),CutMap.Anchor(source:b,master:b+offset)],score:score)}
        let found=CutMap(segments:[seg(0,20,0,0.9),seg(18,30,6,0.6),seg(30,40,-20,0.8)],sourceTimecode:3600,masterTimecode:3600)
        let proposal=CutProposal(found,source:third,master:master,duration:40)
        precondition(proposal.spans.count==3 && proposal.offsets==[0,6,-20],"each recut span keeps its own offset")
        precondition(proposal.spans[0].source==0...18 && proposal.spans[1].source==20...30 && near(proposal.withheld,2),"ambiguous overlap is withheld")
        precondition(near(proposal.coverage,38.0/40) && near(proposal.timecodeGap,20),"coverage and timecode disagreement")
        precondition(abs(proposal.score-(0.9*18+0.6*10+0.8*10)/38)<1e-9)
        precondition(CutProposal(CutMap(segments:[],sourceTimecode:nil,masterTimecode:nil),source:third,master:master,duration:40).mapping(confirmedBy:"x",at:Date(),picture:true)==nil,"no match yields no mapping")
        let echo=(0..<10).map{i in viewer("Faro",6*day,"E\(i)",cut:"Cut C",signature:third,share:(1,0,0),point:(0.5,0.5),length:40)}
        for p in echo {_=try catalog.take(p)}
        let cutC=AudienceSelection(cut:"Cut C")
        catalog.confirm(proposal.mapping(confirmedBy:"Synthetic editor",at:Date(timeIntervalSince1970:6*day),picture:false)!)
        let echoed=AudienceSummary(catalog.sessions,selection:cutC){catalog.alignment($0,master:master)}
        precondition(echoed.sessions==10 && !echoed.overlay,"unconfirmed framing keeps the overlay off")
        precondition(echoed.at(15)?.eligible==10 && near(echoed.at(15)?.on,1),"a repeated scene counts each viewer once")
        precondition(echoed.at(22)?.eligible==0 && echoed.at(36)==nil,"unmapped master seconds stay empty")

        precondition(csvField("=SUM(A1)")=="'=SUM(A1)" && csvField("say \"cut\", here")=="\"say \"\"cut\"\", here\"" && csvField("-1")=="'-1")
        precondition(FilmClock().code(at:10.5)=="00:00:10:12" && FilmClock(rate:FrameRate(24000,1001)).code(at:3600)=="00:59:56:09")
        let note=AudienceNote(master:10.5,text:"@ack, \"tighten\"",verdict:.revise,made:Date(timeIntervalSince1970:0))
        let csv=audienceCSV([note],summary:matched,cut:"Cut A",master:master,clock:FilmClock())
        let lines=csv.components(separatedBy:"\r\n")
        precondition(lines.count==3 && lines[1].hasPrefix("00:00:10:12,252,10.500,Cut A,"+master+",Revise,\"'@ack, \"\"tighten\"\"\",120,120,120,0,55.8,"),lines[1])
        precondition(lines[1].contains(",yes,sessions,120,"),lines[1])
        let reach=audienceCSV([AudienceNote(master:10,end:14,text:"6 of 6 changed mouth position.",verdict:.note,made:Date(timeIntervalSince1970:0))],summary:matched,cut:"Cut A",master:master,clock:FilmClock()).components(separatedBy:"\r\n")[1]
        precondition(reach.hasSuffix("position.,120,,,,,,,,,yes,sessions,,,,,00:00:14:00"),"a range carries no counts for its first second alone: "+reach)
        let six=(0..<6).map{i in StudioPackage(id:UUID(),study:"S",cut:"A",site:"L",participant:"P\(i)",made:Date(timeIntervalSince1970:0),duration:20,complete:true,signature:master,
            bins:(0..<20).map{StudioBin(second:$0,span:1,unknown:1,face:1,movementTested:i>2)},retention:.indefinite)}
        let few=audienceCSV([AudienceNote(master:10,text:"n",verdict:.note,made:Date(timeIntervalSince1970:0))],summary:AudienceSummary(six,selection:AudienceSelection(cut:"A")){_ in .signature},cut:"A",master:master,clock:FilmClock()).components(separatedBy:"\r\n")
        let row=Dictionary(uniqueKeysWithValues:zip(few[0].components(separatedBy:","),few[1].components(separatedBy:",")))
        precondition(row["playing"]=="6" && row["tested"]=="" && row["mouth_changes"]=="","a tested group under five is not sized: "+few[1])

        let scratch=FileManager.default.temporaryDirectory.appendingPathComponent("audience-"+UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:scratch)}
        let file=scratch.appendingPathComponent("catalog.json")
        var library=try AudienceLibrary(file:file)
        let package=scratch.appendingPathComponent("one.reverse")
        try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:true)
        try JSONEncoder().encode(fixture[30]).write(to:package)
        let json:(URL) throws -> StudioPackage={try JSONDecoder().decode(StudioPackage.self,from:Data(contentsOf:$0))}
        let fresh=try library.ingest(package,read:json),resent=try library.ingest(package,read:json)
        precondition(fresh == .added && resent == .duplicate,"file intake is idempotent")
        try library.note(note,master:master)
        try library.withdraw(fixture[30].id)
        let reopened=try AudienceLibrary(file:file)
        precondition(reopened.catalog.sessions.isEmpty && reopened.catalog.withdrawn==1 && reopened.catalog.notes[master]==[note],"catalog survives reopening")
        let blocker=scratch.appendingPathComponent("blocker")
        try Data().write(to:blocker)
        var stuck=try AudienceLibrary(file:blocker.appendingPathComponent("catalog.json"))
        precondition((try? stuck.note(note,master:master)) == nil && stuck.catalog.notes.isEmpty,"a failed write leaves no unsaved note")
        let batch=(0..<3).map{scratch.appendingPathComponent("batch\($0).reverse")}
        for (i,u) in batch.enumerated() {try JSONEncoder().encode(fixture[40+i]).write(to:u)}
        let junk=scratch.appendingPathComponent("junk.reverse")
        try Data("x".utf8).write(to:junk)
        let bulk=try library.ingest(batch+[batch[0],junk],read:json)
        precondition(bulk.tally[.added]==3 && bulk.tally[.duplicate]==1 && bulk.failed==1,"batch intake")
        let saved=try AudienceLibrary(file:file).catalog.sessions.count
        precondition(saved==3,"batch intake is saved")
        try Data("{".utf8).write(to:file)
        precondition((try? AudienceLibrary(file:file)) == nil,"a damaged catalog is reported, not replaced")
        let digests=try [fixture[1],fixture[1],fixture[2]].map(packageDigest)
        precondition(digests[0]==digests[1] && digests[0] != digests[2] && digests[0].count==64)
        print("PASS audience",own.sessions,"viewers",String(format:"%.1f%%",own.at(10)!.on!*100))
    }
}
