import Foundation

@main enum StorageChecks {
    static let start=Date(timeIntervalSince1970:1_800_000_000)
    static let later=start.addingTimeInterval(7200)
    static let film=FilmFingerprint(timecode:nil,features:Data((0..<200_000).map{UInt8(truncatingIfNeeded:$0*31)}))
    static let master=String(repeating:"a",count:64)
    static let note=AudienceNote(master:1,text:"tighten",verdict:.note,made:start)
    static func check(_ ok:Bool,_ why:@autoclosure ()->String) {precondition(ok,why())}

    static func viewer(_ i:Int,cut:String="A",retention:StudioRetention? = .indefinite)->StudioPackage {
        let bins=(0..<300).map{StudioBin(second:$0,span:1,unknown:1,face:0.9+Double(($0+i)%9)/100)}
        var p=StudioPackage(id:UUID(uuid:(0x5A,0,0,0,0,0,0x40,0,0x80,0,0,0,0,0,0,UInt8(i))),study:"S",cut:cut,site:"North",participant:"viewer-\(i)-code",
            made:start.addingTimeInterval(Double(i)-86_400),duration:300,complete:true,signature:master,bins:bins,retention:retention)
        p.fingerprint=film
        return p
    }
    static let guest=StudioRetention.guest(until:start.addingTimeInterval(3600))
    static func legacy()->AudienceCatalog {
        var c=AudienceCatalog()
        for i in 0..<8 {_=try! c.take(viewer(i),at:start)}
        for i in 8..<10 {_=try! c.take(viewer(i,retention:guest),at:start)}
        let old=viewer(10,retention:nil)
        c.receipts[old.id]=AudienceReceipt(id:old.id,digest:"old",received:start,standing:.active(old))
        _=c.withdraw(viewer(0).id,at:start)
        var altered=viewer(1);altered.bins.removeLast()
        _=try! c.take(altered,at:start)
        c.notes[master]=[note]
        c.names=["A":"Director cut"]
        c.confirm(CutMapping(source:"b",master:master,spans:[],confirmedBy:"Editor",confirmed:start))
        return c
    }
    static func digests(_ c:AudienceCatalog)->[UUID:String] {
        Dictionary(uniqueKeysWithValues:c.receipts.values.compactMap{r in if case .active(let p)=r.standing {return (r.id,try! packageDigest(p))};return nil})
    }
    static func fresh(_ root:URL,_ name:String)->URL {
        let folder=root.appendingPathComponent(name)
        try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        return folder
    }
    static func files(_ folder:URL)->[URL] {
        let all=FileManager.default.enumerator(at:folder,includingPropertiesForKeys:[.isRegularFileKey])!.compactMap{$0 as? URL}
        return all.filter{(try? $0.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile)==true}
    }
    static func holds(_ folder:URL,_ i:Int)->Bool {
        files(folder).contains{(try! Data(contentsOf:$0)).range(of:Data("viewer-\(i)-code".utf8)) != nil}
    }
    static func tidy(_ folder:URL,_ library:AudienceLibrary) {
        let held=library.catalog.receipts.values.filter(\.standing.held).count
        let saved=FileManager.default.fileExists(atPath:library.file.path) ? 1:0
        let left=files(folder).map(\.lastPathComponent).filter{$0 != "catalog.imports.json"}
        check(left.count==saved+held+(held>0 ? 1:0) && (saved==1 || held==0),"only the catalog, \(held) sessions, one fingerprint and the list of imports remain: \(left)")
        check(!library.purgePending && library.damage.isEmpty,"nothing is pending or damaged")
    }
    static func mode(_ folder:URL,_ bits:Int) {try! FileManager.default.setAttributes([.posixPermissions:bits],ofItemAtPath:folder.path)}
    static func thrown(_ work:() throws->Void)->Error? {do {try work();return nil} catch {return error}}

    static func layout(_ root:URL) throws {
        let folder=fresh(root,"layout"),file=folder.appendingPathComponent("catalog.json")
        var library=try AudienceLibrary(file:file,now:start)
        try library.seed((0..<12).map{viewer($0)},mapping:CutMapping(source:"b",master:master,spans:[],confirmedBy:"x",confirmed:start),names:["A":"Director cut"],at:start)
        let sessions=folder.appendingPathComponent("catalog.audience/sessions")
        let before=files(sessions).map{try! $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate!}
        try library.note(note,master:master)
        let bytes=try Data(contentsOf:file).count
        check(bytes<20_000,"one note rewrote \(bytes) bytes")
        check(files(sessions).map{try! $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate!}==before,"a note rewrites no session")
        tidy(folder,library)
        library.catalog.conflicts=[AudienceConflict(id:viewer(1).id,kept:"a",rejected:"b",seen:start)]
        try library.name("North","Lisbon")
        let written=try JSONSerialization.jsonObject(with:Data(contentsOf:file)) as! [String:Any]
        for child in Mirror(reflecting:library.catalog).children {
            let value=Mirror(reflecting:child.value)
            if value.displayStyle == .optional,value.children.isEmpty {continue}
            check(written[child.label!] != nil,"the small file holds \(child.label!)")
        }
        let reopened=try AudienceLibrary(file:file,now:start)
        check(digests(reopened.catalog)==digests(library.catalog) && reopened.catalog.sessions.count==12,"every session reopens unchanged")
        check(reopened.catalog.notes[master]==[note] && reopened.catalog.label("North")=="Lisbon","edits reopen")
        try library.withdraw(viewer(3).id)
        check(!holds(folder,3) && holds(folder,4),"withdrawal removes the viewer from disk")
        for i in 0..<12 where i != 3 {try library.withdraw(viewer(i).id)}
        check(files(folder).count==1,"the last withdrawal removes the fingerprint too")
        print("PASS layout",bytes,"byte catalog")
    }
    static func migration(_ root:URL) throws {
        let folder=fresh(root,"migration"),file=folder.appendingPathComponent("catalog.json"),old=legacy()
        let original=try JSONEncoder().encode(old)
        try original.write(to:file)
        for name in ["catalog.json.sb-00000000-aaaaaa",".dat.nosync0000.aaaaaa"] {try original.write(to:folder.appendingPathComponent(name))}
        let library=try AudienceLibrary(file:file,now:later)
        var expected=old
        expected.purge(at:later)
        check(digests(library.catalog)==digests(expected) && library.catalog.expired==2 && library.catalog.withdrawn==1 && library.catalog.unclassified==1,"every held session moves over")
        check(library.catalog.notes==old.notes && library.catalog.names==old.names && library.catalog.mappings==old.mappings && library.catalog.conflicts==old.conflicts,"edits move over")
        for gone in [0,8,9] {check(!holds(folder,gone),"viewer \(gone) stays on disk after the move")}
        tidy(folder,library)
        let bytes=try Data(contentsOf:file)
        _=try AudienceLibrary(file:file,now:later)
        check(try! Data(contentsOf:file)==bytes,"the second opening writes nothing")

        let full=fresh(root,"migration-blocked"),held=full.appendingPathComponent("catalog.json")
        try original.write(to:held)
        mode(full,0o500)
        check(thrown{_=try AudienceLibrary(file:held,now:start)} != nil,"a move that cannot be written is reported")
        mode(full,0o700)
        check(try! Data(contentsOf:held)==original,"the original survives a failed move")
        tidy(full,try AudienceLibrary(file:held,now:start))
        print("PASS migration")
    }
    static func crash(_ folder:URL,_ job:String,_ spec:String) throws {
        let parts=spec.split(separator:":"),step=StorageStep(rawValue:String(parts[0]))!,lock=NSLock()
        var left=Int(parts[1])!
        let file=folder.appendingPathComponent("catalog.json")
        var library=try AudienceLibrary(file:file,now:job=="expire" || job=="move" ? later:start){passed in
            guard passed==step else {return}
            lock.lock()
            left-=1
            if left==0 {_exit(9)}
            lock.unlock()
        }
        switch job {
        case "import","first":_=try library.ingest((20..<24).map{URL(fileURLWithPath:"/\($0)")},read:{viewer(Int($0.lastPathComponent)!)},at:start)
        case "withdraw":try library.withdraw(viewer(1).id)
        default:break
        }
    }
    static func killed(_ folder:URL,_ job:String,_ spec:String) throws->Bool {
        let child=Process()
        child.executableURL=URL(fileURLWithPath:CommandLine.arguments[0])
        child.arguments=[folder.path,job,spec]
        try child.run()
        child.waitUntilExit()
        check([0,9].contains(child.terminationStatus),"\(job) \(spec) ended with \(child.terminationStatus)")
        return child.terminationStatus==9
    }
    static func crashes(_ root:URL) throws {
        let original=try JSONEncoder().encode(legacy())
        var kills=[String:Int]()
        let writes=["import":[1,3,5,6],"first":[1,3,6,7],"withdraw":[1],"expire":[1],"move":[1,4,9,10]]
        for (job,counts) in writes {
            for spec in counts.map({"written:\($0)"})+["sessions:1","proven:1","replaced:1","removed:1"] {
                let folder=fresh(root,"\(job)-\(spec.replacingOccurrences(of:":",with:"-"))"),file=folder.appendingPathComponent("catalog.json")
                if job != "first" {try original.write(to:file)}
                if job != "move" && job != "first" {_=try AudienceLibrary(file:file,now:start)}
                let before=digests(legacy()),small=try? Data(contentsOf:file)
                guard try killed(folder,job,spec) else {check(spec=="proven:1" && job != "move","\(job) never reached \(spec)");continue}
                kills[job,default:0]+=1
                let replaced=spec.hasPrefix("replaced") || spec.hasPrefix("removed")
                check(((try? Data(contentsOf:file))==small) != replaced,"\(job) \(spec): the catalog changes only at the replacement")
                let time=job=="expire" || job=="move" ? later:start
                let library=try AudienceLibrary(file:file,now:time)
                tidy(folder,library)
                check(job=="first" || library.catalog.notes[master]==[note],"\(job) \(spec): the note survives")
                let now=digests(library.catalog)
                switch job {
                case "first":check(now.count==(replaced ? 4:0),"\(job) \(spec): \(now.count) sessions")
                case "import":check(now.count==(replaced ? 14:10) && before.allSatisfy{now[$0.key]==$0.value},"\(job) \(spec): \(now.count) sessions")
                case "withdraw":
                    check(now.count==(replaced ? 9:10) && holds(folder,1) != replaced,"\(job) \(spec): \(now.count) sessions")
                default:
                    check(now.count==8 && !holds(folder,8) && !holds(folder,9) && !holds(folder,0),"\(job) \(spec): \(now.count) sessions")
                }
            }
        }
        check(kills==["import":7,"first":7,"withdraw":4,"expire":4,"move":8],"\(kills)")
        print("PASS process killed at",kills.values.reduce(0,+),"points")
    }
    static func damage(_ root:URL) throws {
        let folder=fresh(root,"damage"),file=folder.appendingPathComponent("catalog.json"),shelf=folder.appendingPathComponent("catalog.audience")
        try JSONEncoder().encode(legacy()).write(to:file)
        _=try AudienceLibrary(file:file,now:start)
        func path(_ i:Int)->URL {shelf.appendingPathComponent("sessions/\(viewer(i).id.uuidString).json")}
        try FileManager.default.removeItem(at:path(1))
        for i in [2,8] {
            var bytes=try Data(contentsOf:path(i));bytes[bytes.count/2]^=1;try bytes.write(to:path(i))
        }
        var library=try AudienceLibrary(file:file,now:start)
        check(library.damage.count==3 && library.catalog.sessions.count==6,"\(library.damage)")
        check(library.damage.contains{$0.subject == .session(viewer(1).id) && $0.line.contains("missing") && $0.line.contains(viewer(1).id.uuidString)},"a missing file is named")
        check(library.damage.contains{$0.subject == .session(viewer(2).id) && $0.line.contains("damaged")},"a damaged file is named")
        try library.note(AudienceNote(master:9,text:"second",verdict:.keep,made:start),master:master)
        library=try AudienceLibrary(file:file,now:start)
        check(library.damage.count==3 && library.catalog.notes[master]?.count==2,"an edit keeps the unreadable sessions on record")
        let back=try library.ingest(URL(fileURLWithPath:"/1"),read:{_ in viewer(1)},at:start)
        check(back == .added && library.damage.count==2,"importing the same results again repairs the session")
        try library.withdraw(viewer(2).id)
        check(library.damage.count==1 && !FileManager.default.fileExists(atPath:path(2).path),"an unreadable session can be withdrawn")
        library=try AudienceLibrary(file:file,now:later)
        check(library.damage.isEmpty && library.catalog.expired==2 && !FileManager.default.fileExists(atPath:path(8).path),"an unreadable guest still expires")
        tidy(folder,library)
        let print=files(shelf.appendingPathComponent("prints"))[0]
        try Data("x".utf8).write(to:print)
        library=try AudienceLibrary(file:file,now:later)
        check(library.damage.count==1 && library.damage[0].line.contains("fingerprint") && library.catalog.sessions.count==6 && library.catalog.sessions[0].fingerprint==nil,"a damaged fingerprint is named and its sessions stay")
        _=try library.ingest(URL(fileURLWithPath:"/30"),read:{_ in viewer(30)},at:later)
        check(library.damage.isEmpty && (try! AudienceLibrary(file:file,now:later)).catalog.sessions.allSatisfy{$0.fingerprint==film},"a new import restores the fingerprint")
        try FileManager.default.removeItem(at:file)
        check(thrown{_=try AudienceLibrary(file:file,now:later)} is AudienceWriteError && files(shelf).count==9,"a missing catalog is reported and its sessions stay")
        Swift.print("PASS damage")
    }
    static func deletion(_ root:URL) throws {
        let folder=fresh(root,"deletion"),file=folder.appendingPathComponent("catalog.json"),sessions=folder.appendingPathComponent("catalog.audience/sessions")
        try JSONEncoder().encode(legacy()).write(to:file)
        var library=try AudienceLibrary(file:file,now:start)
        mode(sessions,0o500)
        check(thrown{try library.withdraw(viewer(1).id)} is AudienceWriteError && library.purgePending && library.catalog.withdrawn==2,"a file that cannot be deleted is reported")
        let blocked=try AudienceLibrary(file:file,now:start)
        check(blocked.purgePending && blocked.catalog.withdrawn==2,"the next opening knows the file remains")
        mode(sessions,0o700)
        try library.expire(at:start)
        check(!library.purgePending && !holds(folder,1),"the next pass deletes it")
        mode(folder,0o500)
        check(thrown{try library.expire(at:later)} != nil && library.purgePending && library.catalog.sessions(at:later).count==6,"a blocked catalog still hides expired guests")
        check(!holds(folder,8) && !holds(folder,9),"expired guests leave the disk even when the catalog cannot be written")
        let count=files(folder).count
        check(thrown{_=try library.ingest([URL(fileURLWithPath:"/20")],read:{_ in viewer(20)},at:later)} != nil && files(folder).count==count && !holds(folder,20),"a failed import leaves no files")
        mode(folder,0o700)
        try library.expire(at:later)
        tidy(folder,library)
        var other=try AudienceLibrary(file:file,now:later)
        try library.withdraw(viewer(2).id)
        check(thrown{try other.note(note,master:master)} is AudienceWriteError && !holds(folder,2),"an outdated copy cannot bring a withdrawn viewer back")
        print("PASS deletion")
    }
    static func imports(_ root:URL) throws {
        let folder=fresh(root,"imports"),file=folder.appendingPathComponent("catalog.json")
        var library=try AudienceLibrary(file:file,now:start)
        let urls=["/20.reverse","/21.reverse","/20.reverse","/bad.reverse","/none.reverse","/stranger.reverse"].map{URL(fileURLWithPath:$0)}
        let read:(URL) throws->StudioPackage={url in
            switch url.lastPathComponent {
            case "bad.reverse":throw DeliveryError.integrity
            case "none.reverse":return viewer(22,retention:nil)
            case "stranger.reverse":throw DeliveryError.unauthorized
            default:return viewer(Int(url.deletingPathExtension().lastPathComponent)!)
            }
        }
        let result=try library.ingest(urls,read:read,at:start)
        check(result.tally==[.added:2,.duplicate:1] && result.failed==3,"\(result.tally)")
        check(result.refusals.map(\.file)==["bad.reverse","none.reverse","stranger.reverse"] && Set(result.refusals.map(\.reason)).count==3,"each refused file has its own reason")
        tidy(folder,library)
        let delivery=library.receive([URL(fileURLWithPath:"/23.reverse"),URL(fileURLWithPath:"/24.reverse")],read:read,at:start)
        try library.note(note,master:master)
        try library.withdraw(viewer(20).id)
        let accepted=try library.accept(delivery,at:start)
        check(accepted.tally==[.added:2] && library.catalog.notes[master]==[note] && library.catalog.withdrawn==1 && library.catalog.sessions.count==3,"edits made during an import are kept")
        let lapsing=library.receive([URL(fileURLWithPath:"/g")],read:{_ in viewer(25,retention:guest)},at:start)
        check(holds(folder,25),"the guest is staged")
        let late=try library.accept(lapsing,at:later)
        check(late.tally==[.expired:1] && !holds(folder,25),"a guest who expires during the import leaves no file")
        tidy(folder,library)
        print("PASS imports")
    }
    @MainActor static func latest() async {
        var shown=[Int](),busy=[Bool]()
        let gate=DispatchSemaphore(value:0),begun=DispatchSemaphore(value:0)
        let latest=Latest<Int,Int>({begun.signal();gate.wait();return $0*10}){state,answer in busy.append(state);if let answer {shown.append(answer)}}
        func underway() async {while begun.wait(timeout:.now()) == .timedOut {try? await Task.sleep(for:.milliseconds(1))}}
        latest.ask(1)
        check(shown.isEmpty && busy==[true],"asking returns at once and shows as busy")
        await underway()
        latest.ask(2);latest.ask(3)
        for _ in 0..<2 {gate.signal()}
        await latest.settled()
        check(shown==[30] && busy.last==false,"an answer to an older question is never shown: \(shown)")
        latest.ask(4)
        await underway()
        await underway()
        latest.forget();gate.signal()
        await latest.settled()
        check(shown==[30],"a forgotten question shows nothing: \(shown)")
        print("PASS latest result only")
    }
    @MainActor static func studio(_ root:URL) async throws {
        let folder=fresh(root,"studio"),file=folder.appendingPathComponent("catalog.json"),clip=root.appendingPathComponent("clip.mov")
        try Data(repeating:7,count:1000).write(to:clip)
        var seeded=try AudienceLibrary(file:file,now:start)
        try seeded.seed((0..<6).map{viewer($0)}+(6..<12).map{viewer($0,cut:"B")},mapping:CutMapping(source:"b",master:master,spans:[],confirmedBy:"x",confirmed:start),names:[:],at:start)
        let studio=Studio(file:file,now:{start})
        check(studio.library==nil && studio.busy != nil,"opening does not wait for the catalog")
        await studio.settled()
        check(studio.busy==nil && studio.review?.selection.cut=="A" && studio.summary?.sessions==6,"the catalog opens")
        studio.selection=AudienceSelection(cut:"B")
        check(studio.busy != nil && studio.review?.selection.cut=="A","the last result stays while the next is calculated")
        studio.selection=AudienceSelection(cut:"A",sites:["North"])
        await studio.settled()
        check(studio.review?.selection.sites==["North"] && studio.busy==nil,"the newest filter is shown")
        studio.open(clip)
        check(studio.review==nil && studio.export(.csv,moments:false).isEmpty,"a result for another film is never shown on this one")
        await studio.settled()
        let gate=DispatchSemaphore(value:0)
        var onMain=false
        studio.ingest([URL(fileURLWithPath:"/20.reverse"),URL(fileURLWithPath:"/bad.reverse")]){url in
            onMain=onMain || Thread.isMainThread
            gate.wait()
            guard url.lastPathComponent=="20.reverse" else {throw DeliveryError.integrity}
            return viewer(20)
        }
        check(studio.busy?.hasPrefix("Importing")==true,"\(studio.busy ?? "")")
        try await Task.sleep(for:.milliseconds(50))
        check(studio.note("during the import",.note) && studio.notes.count==1 && !studio.reviewing,"a note is saved while results arrive, without recalculating")
        studio.withdraw(viewer(6).id)
        gate.signal();gate.signal()
        await studio.settled()
        check(!onMain && studio.sessions.count==12 && studio.notes.count==1,"\(studio.sessions.count) sessions")
        check(studio.message?.contains("1 added")==true && studio.message?.contains("bad.reverse: Damaged.")==true,studio.message ?? "")
        studio.drop(studio.notes[0].id)
        check(studio.notes.isEmpty,"a note is deleted")
        let sessions=folder.appendingPathComponent("catalog.audience/sessions")
        mode(sessions,0o500)
        studio.withdraw(viewer(7).id)
        check(studio.note("while a file waits",.note) && studio.notes.count==1 && studio.message?.contains("still on disk")==true,"a saved note is never reported as lost")
        mode(sessions,0o700)
        studio.refresh()
        check(!holds(folder,7) && studio.library?.purgePending==false,"the studio deletes the file on its next pass")
        studio.ingest([URL(fileURLWithPath:"/21.reverse"),URL(fileURLWithPath:"/22.reverse")]){url in gate.wait();return viewer(Int(url.deletingPathExtension().lastPathComponent)!)}
        try await Task.sleep(for:.milliseconds(50))
        studio.close()
        gate.signal();gate.signal()
        await studio.settled()
        let after=try AudienceLibrary(file:file,now:start)
        check(after.catalog.sessions.count==11 && !holds(folder,21) && !holds(folder,22),"closing during an import leaves nothing behind")
        tidy(folder,after)
        try Data("{".utf8).write(to:file)
        let broken=Studio(file:file,now:{start})
        await broken.settled()
        check(broken.library==nil && broken.message?.contains("left untouched")==true && broken.busy==nil,"a damaged catalog is reported")
        broken.close()
        print("PASS studio")
    }
    @MainActor static func main() async throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        if CommandLine.arguments.count>3 {return try crash(root,CommandLine.arguments[2],CommandLine.arguments[3])}
        setvbuf(stdout,nil,_IONBF,0)
        try layout(root)
        try migration(root)
        try crashes(root)
        try damage(root)
        try deletion(root)
        try imports(root)
        await latest()
        try await studio(root)
        print("STORAGE_OK")
    }
}
