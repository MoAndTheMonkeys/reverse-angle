import Foundation
import CryptoKit

@main enum DeliveryChecks {
    static func check(_ ok:Bool,_ message:@autoclosure ()->String="") {precondition(ok,message())}
    static func expectThrow<E:Error & Equatable>(_ expected:E,_ label:String,_ body:() throws -> Void) {
        do {try body();preconditionFailure("\(label) did not throw")}
        catch {precondition(error as? E==expected,"\(label) threw \(error)")}
    }

    static func pair(_ root:URL,_ sender:inout Enrollment,_ studio:inout Enrollment,study:String) throws {
        let exchange=root.appendingPathComponent("exchange-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:exchange,withIntermediateDirectories:true)
        try sender.confirm(try sender.inspect(try studio.export(to:exchange)),code:studio.code)
        try studio.confirm(try studio.inspect(try sender.export(to:exchange)),code:sender.code)
        try sender.bind(study:study,destination:studio.id)
        try studio.authorize(study:study,sender:sender.id,until:Date().addingTimeInterval(3600))
    }

    static func edit(_ url:URL,_ field:String,offset:Int=8) throws -> URL {
        var text=Array(String(decoding:try Data(contentsOf:url),as:UTF8.self))
        let marker=Array("\"\(field)\":\"")
        let start=(0...(text.count-marker.count)).first{Array(text[$0..<$0+marker.count])==marker}!+marker.count+offset
        text[start]=text[start]=="A" ? "B":"A"
        let copy=url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString+".reverse")
        try Data(String(text).utf8).write(to:copy)
        return copy
    }

    static func report(rate:Double=30,gaze:Bool=true,id:UUID=UUID(uuidString:"0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0")!) -> Report {
        var r=Report(id:id,title:"Private Title Cut 3",camera:"TrueDepth")
        r.duration=12;r.complete=true;r.startError=0.03;r.endError=gaze ? 0.04:0.5
        r.signature=String(repeating:"ab",count:32)
        r.streamID="https://example.invalid/share/secret"
        r.made=Date(timeIntervalSince1970:1_800_000_000.75)
        r.moments=[Moment(time:3,signal:"Mouth movement",note:"viewer laughed")]
        r.recall="free text recall";r.feeling="Moved";r.info="Recovery note"
        let steps=Int(12*rate)
        for i in 0..<steps {
            let t=Double(i)/rate
            let point:Point?=t<6 ? Point(x:0.3,y:0.5):t<9 ? Point(x:1.4,y:0.5):nil
            r.samples.append(Sample(t:t,point:point,mouth:t>=6 ? 0.55:0.1,brow:0,yaw:t>=9 ? 0.6:0,pitch:0))
        }
        r.analyze()
        return r
    }

    static func bytes(_ p:StudioPackage) throws -> Data {
        let e=JSONEncoder();e.outputFormatting = .sortedKeys;e.dateEncodingStrategy = .iso8601
        return try e.encode(p)
    }

    final class Tick:@unchecked Sendable {
        var now:Date
        var step:TimeInterval=0
        var hook:(()->Void)?
        init(_ now:Date) {self.now=now}
        func read()->Date {
            let time=now
            now+=step
            if let run=hook {hook=nil;run()}
            return time
        }
    }

    static func session(_ store:SessionStore,keepUntil:Date?,transfer:Bool=true) throws -> UUID {
        let id=UUID()
        var r=report(id:id)
        if let keepUntil {r.made=keepUntil.addingTimeInterval(-7200)}
        let manifest=Manifest(id:id,keepUntil:keepUntil,transfer:transfer,camera:true,
                              study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001",header:r)
        _=try store.open(manifest).sealNow(r)
        store.ended(id)
        return id
    }

    static func queue(_ store:SessionStore,_ id:UUID) throws {
        try DeliveryWriter.enqueue(report:try store.load(id),study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001",
                                   folder:store.layout(id).folder,keepUntil:try store.layout(id).load().keepUntil)
    }

    struct Legacy:Codable {
        var format:String
        var version:Int
        var sha256:String
        var package:StudioPackage
    }

    static func legacy(_ package:StudioPackage,retention:String?=nil) throws -> Data {
        var bare=package
        bare.retention=nil
        let body=try Canonical.encode(bare)
        let text=String(decoding:try Canonical.encode(Legacy(format:DeliveryWriter.format,version:DeliveryWriter.version,
                                                              sha256:DeliveryWriter.digest(body),package:bare)),as:UTF8.self)
        guard let retention else{return Data(text.utf8)}
        let ambiguous=String(decoding:body,as:UTF8.self).replacingOccurrences(of:"\"participant\"",with:"\"retention\":"+retention+",\"participant\"")
        let digest=DeliveryWriter.digest(Data(ambiguous.utf8))
        return Data("{\"format\":\"\(DeliveryWriter.format)\",\"package\":\(ambiguous),\"sha256\":\"\(digest)\",\"version\":1}".utf8)
    }

    static func retention(_ root:URL) throws {
        let base=report()
        let made=Date(timeIntervalSince1970:1_800_000_000)
        let guest=root.appendingPathComponent("retention-guest")
        try DeliveryWriter.enqueue(report:base,study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001",folder:guest,
                                   keepUntil:made.addingTimeInterval(7*86400+0.9))
        let kept=try DeliveryWriter.read(guest.appendingPathComponent(DeliveryWriter.name))
        precondition(kept.retention == .guest(until:made.addingTimeInterval(7*86400)),"the guest keep date travels in whole seconds")
        let owner=root.appendingPathComponent("retention-owner")
        try DeliveryWriter.enqueue(report:base,study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001",folder:owner)
        try check(DeliveryWriter.read(owner.appendingPathComponent(DeliveryWriter.name)).retention == .indefinite,"a diagnostic run is explicitly indefinite")
        for (label,until) in [("before the run",made),("synthetic far future",Date.distantFuture),("past the longest keep",made.addingTimeInterval(DeliveryWriter.longestKeep+1))] {
            expectThrow(DeliveryError.invalidPackage("retention"),label) {
                try DeliveryWriter.enqueue(report:base,study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001",
                                           folder:root.appendingPathComponent(UUID().uuidString),keepUntil:until)
            }
        }
        let absent=root.appendingPathComponent("absent.reverse")
        try legacy(kept).write(to:absent)
        expectThrow(DeliveryError.invalidPackage("retention"),"absent policy") {_=try DeliveryWriter.read(absent)}
        let both=root.appendingPathComponent("both.reverse")
        try legacy(kept,retention:"{\"guest\":{\"until\":\"2027-01-22T08:00:00Z\"},\"indefinite\":{}}").write(to:both)
        expectThrow(DeliveryError.malformed,"ambiguous policy") {_=try DeliveryWriter.read(both)}
        let unknown=root.appendingPathComponent("unknown.reverse")
        try legacy(kept,retention:"{\"forever\":{}}").write(to:unknown)
        expectThrow(DeliveryError.malformed,"unknown policy") {_=try DeliveryWriter.read(unknown)}

        var sender=try Enrollment(role:.sender,keys:.generate(),book:root.appendingPathComponent("retention-sender.book"))
        var station=try Enrollment(role:.studio,keys:.generate(),book:root.appendingPathComponent("retention-studio.book"))
        try pair(root,&sender,&station,study:"Study A")
        let inbox=root.appendingPathComponent("retention-inbox")
        try FileManager.default.createDirectory(at:inbox,withIntermediateDirectories:true)
        try DeliveryWriter.publish(folder:guest,through:try sender.route(study:"Study A",folder:inbox))
        let sealed=inbox.appendingPathComponent(kept.id.uuidString.lowercased()+".reverse")
        let wire=String(decoding:try Data(contentsOf:sealed),as:UTF8.self)
        precondition(!wire.contains("retention"),"the policy is sealed, not in the header")
        try check(station.open(sealed).retention == kept.retention,"the studio receives the signed keep date")

        let stale=root.appendingPathComponent("retention-legacy")
        try FileManager.default.createDirectory(at:stale,withIntermediateDirectories:true)
        try legacy(kept).write(to:stale.appendingPathComponent(DeliveryWriter.name))
        expectThrow(DeliveryError.invalidPackage("retention"),"a legacy queue is not sent without a policy") {
            _=try DeliveryWriter.publish(folder:stale,through:try sender.route(study:"Study A",folder:inbox))
        }
        print("PASS retention travels sealed, absent and ambiguous policies rejected")
    }

    static func placed(_ folder:URL,_ id:UUID)->Bool {
        FileManager.default.fileExists(atPath:folder.appendingPathComponent(id.uuidString.lowercased()+".reverse").path)
    }

    static func courier(_ root:URL) throws {
        let store=SessionStore(root:root.appendingPathComponent("store"),reserve:0)
        var sender=try Enrollment(role:.sender,keys:.generate(),book:root.appendingPathComponent("courier-sender.book"))
        var first=try Enrollment(role:.studio,keys:.generate(),book:root.appendingPathComponent("courier-a.book"))
        var second=try Enrollment(role:.studio,keys:.generate(),book:root.appendingPathComponent("courier-b.book"))
        try pair(root,&sender,&first,study:"Study A")
        let folder=root.appendingPathComponent("studio-a")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let start=Date()
        let tick=Tick(start)
        let desk=DeliveryCourier(store:store,clock:{tick.read()})

        let live=try session(store,keepUntil:start.addingTimeInterval(3600))
        let lapsing=try session(store,keepUntil:start.addingTimeInterval(60))
        let closing=try session(store,keepUntil:start.addingTimeInterval(10))
        for id in [live,lapsing,closing] {try queue(store,id)}
        let route=try sender.route(study:"Study A",folder:folder)
        let approved=desk.approve(route,study:"Study A")
        precondition(approved.recipient==first.id && desk.destination(study:"Study A")==folder,"approval names the studio it seals for")

        tick.now=start.addingTimeInterval(120)
        precondition(desk.study(lapsing)==nil && desk.study(live)=="Study A","the guest's keep date ends sharing")
        expectThrow(DeliveryError.expired,"offline retry after the keep date") {try desk.send(lapsing,through:route)}
        let lapsedReceipt=try DeliveryWriter.receipt(in:store.layout(lapsing).folder)
        precondition(!placed(folder,lapsing) && lapsedReceipt==nil,"an expired session is never placed")

        tick.now=start
        tick.step=11
        expectThrow(DeliveryError.expired,"keep date passes during sealing") {try desk.send(closing,through:route)}
        precondition(!placed(folder,closing),"retention is rechecked at final placement")
        tick.step=0
        tick.now=start

        tick.hook={desk.revoke()}
        expectThrow(DeliveryError.unauthorized,"revoked while publication is in flight") {try desk.send(live,through:route)}
        precondition(!placed(folder,live),"an in-flight publication cannot place after revocation")
        desk.approve(route,study:"Study A")
        try desk.send(live,through:route)
        precondition(placed(folder,live),"a current approval delivers")

        precondition(desk.reconcile(sender)==nil,"unchanged pairing keeps the approval")
        try pair(root,&sender,&second,study:"Study A")
        precondition(desk.reconcile(sender)?.recipient==first.id,"rebinding the study withdraws the folder approved for the first studio")
        precondition(desk.approval==nil && desk.destination(study:"Study A")==nil,"the first studio's folder is no longer approved")
        expectThrow(DeliveryError.unauthorized,"a route sealed for the second studio meets the old approval") {
            try desk.send(lapsing,through:try sender.route(study:"Study A",folder:folder))
        }

        let stranded=try session(store,keepUntil:start.addingTimeInterval(3600))
        let declined=try session(store,keepUntil:start.addingTimeInterval(3600),transfer:false)
        let overdue=try session(store,keepUntil:start.addingTimeInterval(-1))
        let deleted=try session(store,keepUntil:start.addingTimeInterval(3600))
        try store.erase(deleted)
        let queuedBefore=try Data(contentsOf:store.layout(live).folder.appendingPathComponent(DeliveryWriter.name))
        let relaunched=SessionStore(root:store.root,reserve:0)
        let faults=MainActor.assumeIsolated{Screening.faults}
        let recovered=DeliveryWriter.recover(in:relaunched,now:start,faults:faults)
        precondition(recovered==[stranded],"restart recovers only the verified, shared, unexpired run without a package: \(recovered)")
        let rebuilt=try DeliveryWriter.read(relaunched.layout(stranded).folder.appendingPathComponent(DeliveryWriter.name))
        precondition(rebuilt.id==stranded && rebuilt.fingerprint==nil,"recovery leaves the master offline and reports no fingerprint")
        let strandedKeep=try relaunched.layout(stranded).load().keepUntil!
        precondition(rebuilt.retention == .guest(until:Date(timeIntervalSince1970:strandedKeep.timeIntervalSince1970.rounded(.down))),"recovery carries the guest keep date")
        for id in [declined,overdue] {
            precondition(!FileManager.default.fileExists(atPath:relaunched.layout(id).folder.appendingPathComponent(DeliveryWriter.name).path),"recovery respects consent and retention")
        }
        precondition(!FileManager.default.fileExists(atPath:relaunched.layout(deleted).folder.path),"recovery does not resurrect a deleted session")
        let queuedAfter=try Data(contentsOf:store.layout(live).folder.appendingPathComponent(DeliveryWriter.name))
        precondition(queuedAfter==queuedBefore,"recovery leaves existing packages alone")
        precondition(DeliveryWriter.recover(in:relaunched,now:start,faults:faults).isEmpty,"recovery is idempotent")
        let legacyRun=try session(store,keepUntil:start.addingTimeInterval(3600))
        let legacyQueue=relaunched.layout(legacyRun).folder.appendingPathComponent(DeliveryWriter.name)
        try legacy(try StudioPackage(report:try relaunched.load(legacyRun),study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001")).write(to:legacyQueue)
        precondition(DeliveryWriter.recover(in:relaunched,now:start,faults:faults)==[legacyRun],"a queue without a policy is rebuilt")
        try check(DeliveryWriter.read(legacyQueue).retention != nil && (try DeliveryWriter.read(legacyQueue).retention?.admits(start.addingTimeInterval(7200)) == false))
    }

    static func eyeOutputs(_ root:URL) throws {
        let store=SessionStore(root:root.appendingPathComponent("eye-store"),reserve:0)
        var sender=try Enrollment(role:.sender,keys:.generate(),book:root.appendingPathComponent("eye-sender.book"))
        var studio=try Enrollment(role:.studio,keys:.generate(),book:root.appendingPathComponent("eye-studio.book"))
        try pair(root,&sender,&studio,study:"S")
        let inbox=root.appendingPathComponent("eye-inbox")
        try FileManager.default.createDirectory(at:inbox,withIntermediateDirectories:true)
        let route=try sender.route(study:"S",folder:inbox)
        let file=root.appendingPathComponent("eye-library.json")
        var library=try AudienceLibrary(file:file)
        let decoder=JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        func withheld(_ r:Report)->Bool {
            !r.gaze && r.on==0 && r.off==0 && r.unknown==4 && r.samples.allSatisfy{$0.point==nil && $0.yaw==0}
        }
        for kind in ["sparse","no closing","diagnostic"] {
            let valid=kind=="diagnostic"
            var cut=""
            for _ in 0..<5 {
                var r=report(id:UUID())
                r.duration=4
                r.samples=Array(r.samples.prefix(120))
                r.analyze()
                precondition(r.gaze && r.on==4)
                if kind=="sparse" {r.samples=stride(from:0,to:120,by:30).map{r.samples[$0]}}
                if kind=="no closing" {r.endError=nil}
                var analyzed=r
                analyzed.analyze()
                let kept=kind=="no closing"
                func judged(_ r:Report)->Bool {valid ? r.gaze:kept ? r.unchecked && !r.gaze && r.on==0 && r.off==0 && r.unknown==4:withheld(r)}
                precondition(judged(analyzed))
                precondition(r.gaze==valid && (r.at(1)?.point != nil)==(valid || kept) && (r.smoothed(1) != nil)==(valid || kept),"stale totals must not authorize replay")
                let exported=try decoder.decode(Report.self,from:Export(r).bytes)
                precondition(judged(exported),"private JSON follows the replay")
                let written=try JSONSerialization.jsonObject(with:Export(r).bytes) as! [String:Any]
                precondition(written["eyes"] as? String==(valid ? "checked":kept ? "unchecked":"unknown"),"the JSON itself says what the positions are worth: \(written["eyes"] ?? "nothing")")
                let rec=try store.open(Manifest(id:r.id,camera:true,header:r))
                rec.append(.sample(r.samples[0]),at:0)
                _=try rec.sealNow(r)
                store.ended(r.id)
                let layout=store.layout(r.id)
                let sealed=try JSONDecoder().decode(Report.self,from:Data(contentsOf:layout.report))
                let loaded=try SessionStore(root:store.root).load(r.id)
                precondition(judged(loaded) && judged(sealed))
                guard case .sample(let raw)?=layout.read().entries.first else {preconditionFailure("private input lost")}
                precondition(raw.point != nil && store.receipt(r.id)?.damaged.isEmpty==true)
                try DeliveryWriter.enqueue(report:r,study:"S",cut:kind,site:"L",participant:"",folder:layout.folder)
                try DeliveryWriter.publish(folder:layout.folder,through:route)
                let url=inbox.appendingPathComponent(r.id.uuidString.lowercased()+".reverse")
                let package=try studio.open(url)
                cut=package.cut
                precondition(package.bins.allSatisfy{b in
                    b.face>0 && (valid ? b.on==1 && b.x==0.3 : b.on==0 && b.outside==0 && b.x==nil && b.y==nil && b.unknown==b.span)
                },"sealed package respects the full quality rule")
                try check(library.ingest(url,read:{try studio.open($0)}) == .added)
            }
            let catalog=try AudienceLibrary(file:file).catalog
            let summary=AudienceSummary(catalog.sessions,selection:AudienceSelection(cut:cut)){catalog.alignment($0,master:report().signature)}
            precondition(summary.overlay && summary.sessions==5 && summary.seconds.count==4)
            precondition(summary.seconds.allSatisfy{s in
                if valid {return s.on==1 && s.picture==1 && s.cells?.max()==5}
                return s.measured==0 && s.on==nil && s.outside==nil && s.picture==nil && s.cells==nil && s.unknown==1 && !s.suppressed
            },"unknown must not become a measured zero or heatmap")
            let note=AudienceNote(master:1,text:"fixture",verdict:.note,made:Date())
            let csv=audienceCSV([note],summary:summary,cut:cut,master:"test",clock:FilmClock())
            let row=csv.components(separatedBy:"\r\n")[1].components(separatedBy:",")
            precondition(Array(row[11...15]) == (valid ? ["100.0","100.0","0.0","0.0",""]:["","","","100.0",""]))
        }
        var side=report(id:UUID())
        side.startError=nil;side.endError=nil;side.startAcross=0.05;side.endAcross=0.06
        for i in side.samples.indices {side.samples[i].point=Point(x:side.samples[i].t<9 ? 0.2:1.3,y:0.5)}
        side.analyze()
        try DeliveryWriter.enqueue(report:side,study:"S",cut:"sides",site:"L",participant:"",folder:root.appendingPathComponent("sides"))
        let crossed=try DeliveryWriter.read(root.appendingPathComponent("sides/delivery.reverse"))
        precondition(crossed.bins.prefix(9).allSatisfy{$0.side == .left && $0.x==nil && $0.unknown==$0.span} && crossed.bins.dropFirst(9).allSatisfy{$0.side == .outside},"left to right crosses as a side, never as a position")
        for i in side.samples.indices {side.samples[i].point=Point(x:side.samples[i].t.truncatingRemainder(dividingBy:1)<0.5 ? 0.1:0.9,y:0.5)}
        side.analyze()
        let split=try StudioPackage(report:side,study:"S",cut:"C",site:"L",participant:"")
        precondition(split.bins.allSatisfy{$0.side == .unclear},"half a second left and half right is no middle: \(split.bins.map{$0.side?.rawValue ?? "nothing"})")
        for (x,y,why) in [(0.1,1.1,"below"),(-0.1,0.5,"beside")] {
            var beyond=report(id:UUID())
            for i in beyond.samples.indices {beyond.samples[i].point=Point(x:x,y:y)}
            beyond.analyze()
            let sent=try StudioPackage(report:beyond,study:"S",cut:"C",site:"L",participant:"")
            precondition(beyond.gaze && sent.bins.allSatisfy{$0.outside==1 && $0.side == .outside},"eyes \(why) the picture vote for no side")
        }
        var torn=report(id:UUID())
        for i in torn.samples.indices {torn.samples[i].point=Point(x:torn.samples[i].t.truncatingRemainder(dividingBy:1)<0.5 ? 0.1:0.9,y:0.5)}
        torn.analyze()
        let sent=try StudioPackage(report:torn,study:"S",cut:"C",site:"L",participant:"")
        precondition(torn.gaze && sent.bins.allSatisfy{$0.on==1 && $0.x==nil && $0.y==nil && $0.side == .unclear},"no average place is sent when nobody looked there")
        let unmeasured=report(gaze:false)
        let bare=String(decoding:try Canonical.encode(StudioPackage(report:unmeasured,study:"S",cut:"C",site:"L",participant:"")),as:UTF8.self)
        precondition(!bare.contains("\"side\""),"a package without sides reads and writes as before")
        var old=try StudioPackage(report:report(),study:"S",cut:"old",site:"L",participant:"")
        old.retention = .indefinite
        old.bins=(0..<12).map{StudioBin(second:$0,span:1,on:0.2,unknown:0.8,face:1,x:0.3,y:0.5)}
        let oldSummary=AudienceSummary([old],selection:AudienceSelection(cut:old.cut),minimum:1){_ in .signature}
        precondition(oldSummary.at(1)?.on==nil && oldSummary.at(1)?.unknown==1 && oldSummary.at(1)?.face==1,"a previously imported sparse package cannot reveal points")
        let oldFile=root.appendingPathComponent("old.reverse")
        try Canonical.encode(Legacy(format:DeliveryWriter.format,version:DeliveryWriter.version,
                                    sha256:DeliveryWriter.digest(Canonical.encode(old)),package:old)).write(to:oldFile)
        expectThrow(DeliveryError.invalidPackage("eye coverage"),"stale queue") {_=try DeliveryWriter.read(oldFile)}
        var edge=report()
        edge.duration=1
        edge.startError=0.12;edge.endError=0.12
        edge.samples=[0,0.2,0.4,0.6,0.7].map{Sample(t:$0,point:$0<0.7 ? Point(x:0.5,y:0.5):nil,mouth:0,brow:0,yaw:0,pitch:0)}
        precondition(edge.gaze && edge.on==0.7 && edge.at(0.7)?.point==nil,"70 percent includes the boundary")
        edge.samples.remove(at:1)
        precondition(!edge.gaze,"the 0.2 second cap cannot bridge missing readings")
        edge=report()
        edge.samples.swapAt(0,1)
        precondition(!edge.gaze,"reversed clocks fail closed")
        edge.samples[0]=edge.samples[1]
        precondition(!edge.gaze,"duplicate clocks fail closed")
        edge=report()
        edge.samples[0].point=Point(x:.infinity,y:0)
        precondition(!edge.gaze)
        edge=report()
        edge.invalidated=true
        precondition(!edge.gaze && edge.smoothed(1)==nil)
        print("PASS sparse, missing closing and diagnostic through replay, JSON, journal, seal, encrypted import, Studio and CSV")
    }

    static func main() throws {
        let root=URL(fileURLWithPath:CommandLine.arguments.count>1 ? CommandLine.arguments[1]:NSTemporaryDirectory())
            .appendingPathComponent("delivery-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}

        let base=report()
        precondition(base.gaze,"synthetic run passes the eye tracking rule")
        let session=root.appendingPathComponent("session")
        try DeliveryWriter.enqueue(report:base,study:" Study A ",cut:"Cut 3",site:"Lisbon",participant:"P-001",folder:session)
        let file=session.appendingPathComponent("delivery.reverse")
        let package=try DeliveryWriter.read(file)
        precondition(package.id==base.id && package.complete && package.duration==12)
        precondition(package.made==Date(timeIntervalSince1970:1_800_000_000),"made is whole seconds")
        precondition(package.signature==base.signature,"local film hash travels")
        precondition(package.bins.count==12 && package.bins.enumerated().allSatisfy{$0.offset==$0.element.second})
        for b in package.bins {precondition(abs(b.on+b.outside+b.unknown-b.span)<0.001,"bin \(b.second) sums to span")}
        precondition(package.bins[0].on>0.99 && package.bins[0].x==0.3 && package.bins[0].y==0.5,"on picture with centroid")
        precondition(package.bins[7].outside>0.99 && package.bins[7].x==nil,"outside has no position")
        precondition(package.bins[10].unknown>0.99 && package.bins[10].face>0.99,"face visible but where unknown")
        precondition(package.bins[6].mouthChange && !package.bins[6].headTurn,"mouth change at 6 s")
        precondition(package.bins[9].headTurn,"head turn at 9 s")
        precondition(package.bins.filter(\.mouthChange).map(\.second)==[6,7],"mouth change stays flagged while the prior window lags")
        precondition(package.bins.filter(\.headTurn).map(\.second)==[9,10])

        let text=String(decoding:try Data(contentsOf:file),as:UTF8.self)
        for secret in ["Private","Title","https","example.invalid","secret","viewer laughed","recall","Moved",
                       "Recovery","TrueDepth","Study A","Cut 3","Lisbon","P-001","samples","moments","mouth\"","yaw"] {
            precondition(!text.contains(secret),"package leaks \(secret)")
        }
        let keys=Set((try JSONSerialization.jsonObject(with:Data(text.utf8)) as! [String:Any]).keys)
        precondition(keys==["format","version","sha256","package"],"envelope keys are allowlisted")

        let slow=report(rate:5),fast=report(rate:60)
        let other=root.appendingPathComponent("other")
        try DeliveryWriter.enqueue(report:slow,study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001",folder:other)
        let slowPackage=try DeliveryWriter.read(other.appendingPathComponent("delivery.reverse"))
        let fastPackage=try StudioPackage(report:fast,study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001")
        for k in 0..<12 {
            precondition(abs(slowPackage.bins[k].on-fastPackage.bins[k].on)<0.001,"sample rate does not change on time at \(k)")
            precondition(abs(slowPackage.bins[k].outside-fastPackage.bins[k].outside)<0.001)
        }
        precondition(slowPackage.participant==package.participant && slowPackage.study==package.study,"codes stable in a study")
        let elsewhere=try StudioPackage(report:base,study:"Study B",cut:"Cut 3",site:"Lisbon",participant:"P-001")
        precondition(elsewhere.participant != package.participant && elsewhere.cut != package.cut,"codes differ across studies")
        let anonymous=try StudioPackage(report:base,study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"  ")
        precondition(anonymous.participant==nil)

        try eyeOutputs(root)

        let blind=report(gaze:false)
        precondition(!blind.gaze)
        var revealed=blind
        for i in revealed.samples.indices {revealed.samples[i].point=Point(x:0.3,y:0.5)}
        let hidden=try StudioPackage(report:revealed,study:"S",cut:"C",site:"L",participant:"")
        precondition(hidden.bins.allSatisfy{$0.x==nil && $0.y==nil && $0.on==0 && $0.outside==0 && $0.unknown==$0.span},
                     "failed eye tracking leaves every second unknown")

        var stream=base;stream.signature="not-a-hash"
        let unsigned=try StudioPackage(report:stream,study:"S",cut:"C",site:"L",participant:"")
        precondition(unsigned.signature==nil,"malformed film hash is dropped")

        var off=base;off.camera="Off"
        expectThrow(DeliveryError.notConsented,"declined capture") {
            try DeliveryWriter.enqueue(report:off,study:"S",cut:"C",site:"L",participant:"",folder:root.appendingPathComponent("off"))
        }
        precondition(!FileManager.default.fileExists(atPath:root.appendingPathComponent("off").path),"declined capture writes nothing")
        for (field,args) in [("study",["","C","L"]),("cut",["S"," ","L"]),("site",["S","C","\n"])] {
            expectThrow(DeliveryError.missingIdentifier(field),"missing \(field)") {
                _=try StudioPackage(report:base,study:args[0],cut:args[1],site:args[2],participant:"")
            }
        }

        let first=try Data(contentsOf:file)
        try DeliveryWriter.enqueue(report:base,study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001",folder:session)
        let retried=try Data(contentsOf:file)
        precondition(retried==first,"retry leaves identical bytes")
        expectThrow(DeliveryError.conflict,"another session in the folder") {
            try DeliveryWriter.enqueue(report:report(id:UUID()),study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001",folder:session)
        }

        func tampered(_ change:(String)->String)->URL {
            let url=root.appendingPathComponent(UUID().uuidString+".reverse")
            try! Data(change(text).utf8).write(to:url)
            return url
        }
        let encoded=try bytes(package)
        expectThrow(DeliveryError.integrity,"edited value") {
            _=try DeliveryWriter.read(tampered{$0.replacingOccurrences(of:"\"duration\":12",with:"\"duration\":11")})
        }
        expectThrow(DeliveryError.malformed,"unexpected field") {
            _=try DeliveryWriter.read(tampered{$0.replacingOccurrences(of:"\"complete\":true",with:"\"complete\":true,\"title\":\"x\"")})
        }
        expectThrow(DeliveryError.malformed,"reformatted bytes") {_=try DeliveryWriter.read(tampered{$0+"\n"})}
        expectThrow(DeliveryError.unsupportedVersion,"future version") {
            _=try DeliveryWriter.read(tampered{$0.replacingOccurrences(of:"\"version\":1",with:"\"version\":2")})
        }

        let senderKeys=DeviceKeys.generate(),studioKeys=DeviceKeys.generate()
        let senderBook=root.appendingPathComponent("sender.book"),studioBook=root.appendingPathComponent("studio.book")
        var sender=try Enrollment(role:.sender,keys:senderKeys,book:senderBook)
        var station=try Enrollment(role:.studio,keys:studioKeys,book:studioBook)
        let studio=root.appendingPathComponent("studio")
        try FileManager.default.createDirectory(at:studio,withIntermediateDirectories:true)
        expectThrow(EnrollmentError.notBound,"unpaired study has no route") {_=try sender.route(study:"Study A",folder:studio)}
        try pair(root,&sender,&station,study:"Study A")
        let route=try sender.route(study:"Study A",folder:studio)
        let receipt=try DeliveryWriter.publish(folder:session,through:route)
        let delivered=studio.appendingPathComponent(package.id.uuidString.lowercased()+".reverse")
        let sent=try Data(contentsOf:delivered)
        precondition(sent != first && receipt.sha256==DeliveryWriter.digest(sent) && receipt.bytes==sent.count,"receipt matches sealed studio bytes")
        let wire=String(decoding:sent,as:UTF8.self)
        for secret in ["bins","duration","participant","signature\":\"abab",package.participant!,package.cut,package.site] {
            precondition(!wire.contains(secret),"sealed file leaks \(secret)")
        }
        expectThrow(DeliveryError.malformed,"local reader refuses studio files") {_=try DeliveryWriter.read(delivered)}
        let studioCopy=try bytes(station.open(delivered))
        precondition(studioCopy==encoded,"studio opens the same package")
        let saved=try DeliveryWriter.receipt(in:session)
        precondition(saved?.sha256==receipt.sha256,"receipt saved in session")
        let again=try DeliveryWriter.publish(folder:session,through:route)
        precondition(again.received==receipt.received && again.sha256==receipt.sha256,"retry keeps one receipt")
        let restarted=try Enrollment(role:.sender,keys:senderKeys,book:senderBook)
        try FileManager.default.removeItem(at:session.appendingPathComponent(DeliveryWriter.receiptName))
        let resumed=try DeliveryWriter.publish(folder:session,through:try restarted.route(study:"Study A",folder:studio))
        let kept=try Data(contentsOf:delivered)
        precondition(resumed.sha256==receipt.sha256 && kept==sent,"restart adopts the delivered file")
        let spoof=DeliveryReceipt(session:package.id,file:package.id.uuidString.lowercased()+".reverse",bytes:9,
                                  sha256:String(repeating:"0",count:64),received:Date(timeIntervalSince1970:0))
        try JSONEncoder().encode(spoof).write(to:session.appendingPathComponent(DeliveryWriter.receiptName))
        let honest=try DeliveryWriter.publish(folder:session,through:route)
        let rewritten=try DeliveryWriter.receipt(in:session)
        precondition(honest.sha256==receipt.sha256 && rewritten?.sha256==receipt.sha256,"spoofed receipt is replaced")
        let landed=try FileManager.default.contentsOfDirectory(atPath:studio.path)
        precondition(landed.count==1,"retry adds no duplicate or partial")
        try DeliveryWriter.enqueue(report:base,study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001",folder:session)

        expectThrow(DeliveryError.unauthenticated,"edited ciphertext") {_=try station.open(try edit(delivered,"box"))}
        expectThrow(DeliveryError.unauthenticated,"edited header") {_=try station.open(try edit(delivered,"package",offset:0))}
        expectThrow(DeliveryError.unauthenticated,"edited signature") {_=try station.open(try edit(delivered,"signature"))}
        expectThrow(DeliveryError.unauthenticated,"plaintext package") {_=try station.open(file)}
        expectThrow(DeliveryError.unauthorized,"after expiry") {_=try station.open(delivered,at:Date().addingTimeInterval(7200))}

        var impostor=try Enrollment(role:.sender,keys:.generate(),book:root.appendingPathComponent("impostor.book"))
        let exchange=root.appendingPathComponent("impostor-exchange")
        try FileManager.default.createDirectory(at:exchange,withIntermediateDirectories:true)
        try impostor.confirm(try impostor.inspect(try station.export(to:exchange)),code:station.code)
        try impostor.bind(study:"Study A",destination:station.id)
        let forged=root.appendingPathComponent("forged")
        try FileManager.default.createDirectory(at:forged,withIntermediateDirectories:true)
        let forgedReceipt=root.appendingPathComponent("forged-session")
        try FileManager.default.createDirectory(at:forgedReceipt,withIntermediateDirectories:true)
        try FileManager.default.copyItem(at:file,to:forgedReceipt.appendingPathComponent(DeliveryWriter.name))
        try DeliveryWriter.publish(folder:forgedReceipt,through:try impostor.route(study:"Study A",folder:forged))
        let fake=forged.appendingPathComponent(package.id.uuidString.lowercased()+".reverse")
        expectThrow(DeliveryError.unauthorized,"sender the studio never confirmed") {_=try station.open(fake)}
        let claimed=forged.appendingPathComponent("claimed.reverse")
        try Data(String(decoding:try Data(contentsOf:fake),as:UTF8.self).replacingOccurrences(of:impostor.id,with:sender.id).utf8).write(to:claimed)
        expectThrow(DeliveryError.unauthenticated,"impostor claims a trusted sender") {_=try station.open(claimed)}

        var secondStudio=try Enrollment(role:.studio,keys:.generate(),book:root.appendingPathComponent("other.book"))
        try pair(root,&sender,&secondStudio,study:"Study A")
        expectThrow(DeliveryError.unauthenticated,"another studio's keys") {_=try secondStudio.open(delivered)}
        let rebound=try sender.route(study:"Study A",folder:studio)
        expectThrow(DeliveryError.conflict,"rebound studio meets the old delivery") {_=try DeliveryWriter.publish(folder:session,through:rebound)}
        try sender.bind(study:"Study A",destination:station.id)
        try sender.bind(study:"Study B",destination:station.id)
        expectThrow(DeliveryError.unapprovedDestination,"session from another study") {
            _=try DeliveryWriter.publish(folder:session,through:try sender.route(study:"Study B",folder:studio))
        }

        try station.revoke(study:"Study A",sender:sender.id)
        expectThrow(DeliveryError.unauthorized,"revoked sender") {_=try station.open(delivered)}
        try station.authorize(study:"Study A",sender:sender.id,until:Date().addingTimeInterval(3600))
        _=try station.open(delivered)

        let rival=root.appendingPathComponent("rival")
        try FileManager.default.createDirectory(at:rival,withIntermediateDirectories:true)
        try Data("{}".utf8).write(to:rival.appendingPathComponent(package.id.uuidString.lowercased()+".reverse"))
        expectThrow(DeliveryError.conflict,"studio copy differs") {
            _=try DeliveryWriter.publish(folder:session,through:try sender.route(study:"Study A",folder:rival))
        }
        expectThrow(DeliveryError.unapprovedDestination,"network destination") {
            _=try DeliveryWriter.publish(folder:session,through:try sender.route(study:"Study A",folder:URL(string:"https://example.invalid/upload")!))
        }
        expectThrow(DeliveryError.unapprovedDestination,"missing destination") {
            _=try DeliveryWriter.publish(folder:session,through:try sender.route(study:"Study A",folder:root.appendingPathComponent("absent")))
        }
        expectThrow(DeliveryError.unapprovedDestination,"session folder as destination") {
            _=try DeliveryWriter.publish(folder:session,through:try sender.route(study:"Study A",folder:session))
        }

        var changed=base;changed.complete=false
        expectThrow(DeliveryError.conflict,"different package after delivery") {
            try DeliveryWriter.enqueue(report:changed,study:"Study A",cut:"Cut 3",site:"Lisbon",participant:"P-001",folder:session)
        }
        let fingerprint=FilmFingerprint(timecode:4,features:Data(repeating:0,count:16*300))
        let linked=root.appendingPathComponent("linked")
        try DeliveryWriter.enqueue(report:base,study:"A",cut:"C",site:"S",participant:"",folder:linked,fingerprint:fingerprint)
        let fromDisk=try DeliveryWriter.read(linked.appendingPathComponent(DeliveryWriter.name))
        precondition(fromDisk.fingerprint==fingerprint)
        let invalid=FilmFingerprint(timecode:4,features:Data("bad".utf8))
        expectThrow(DeliveryError.invalidPackage("fingerprint"),"invalid synchronization data") {
            try DeliveryWriter.enqueue(report:base,study:"A",cut:"C",site:"S",participant:"",folder:linked,fingerprint:invalid)
        }
        try courier(root)
        try retention(root)
        print("DELIVERY_OK")
    }
}
