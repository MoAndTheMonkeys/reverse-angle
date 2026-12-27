import Foundation

struct StoredSession:Codable,Equatable {
    let digest:String
    let print:String?
    let retention:StudioRetention?
}
struct AudienceDamage:Equatable {
    enum Subject:Equatable {case session(UUID),print(String)}
    let subject:Subject
    let reason:String
    var line:String {
        switch subject {
        case .session(let id):return "Session \(id.uuidString) is left out: \(reason)."
        case .print(let code):return "Sound fingerprint \(code.prefix(8)) cannot be used for matching: \(reason)."
        }
    }
}
struct AudienceRefusal {
    let file:String
    let error:Error
    var reason:String {
        if error is EnrollmentError {return "This studio's pairing with its sender could not be used."}
        switch error as? DeliveryError {
        case .malformed?:return "Not a Reverse Angle results file."
        case .unsupportedVersion?:return "Made by a different version of Reverse Angle."
        case .integrity?:return "Damaged."
        case .invalidPackage("retention")?:return "Has no keep policy."
        case .invalidPackage(let part)?:return "Its \(part) could not be accepted."
        case .unauthenticated?:return "Damaged, or not sealed for this studio."
        case .unauthorized?:return "Its sender has no current grant for this study."
        default:return error.localizedDescription
        }
    }
}
enum AudienceWriteError:Error,LocalizedError {
    case unverified,changed,disordered,lingering(Int),orphaned(Int)
    var errorDescription:String? {
        switch self {
        case .unverified:return "The change was written but could not be read back from the catalog. It was not saved."
        case .disordered:return "The scenes do not run in order from the start of the film."
        case .changed:return "The catalog on disk is not the one this window opened. Close the studio and open it again. Nothing was saved."
        case .lingering(let n):return "The change is saved, but \(n) removed files are still on disk. The studio will keep trying to delete them."
        case .orphaned(let n):return "catalog.json is missing beside \(n) saved sessions."
        }
    }
}
enum StorageStep:String,CaseIterable {
    case written,sessions,proven,replaced,removed
}

private func parallel<A,B>(_ items:[A],_ work:(A)->B)->[B] {
    guard !items.isEmpty else {return []}
    return [B](unsafeUninitializedCapacity:items.count){buffer,count in
        let base=buffer.baseAddress!
        let lanes=min(items.count,max(2,ProcessInfo.processInfo.activeProcessorCount*2/3))
        DispatchQueue.concurrentPerform(iterations:lanes){lane in
            for i in stride(from:lane,to:items.count,by:lanes) {autoreleasepool{(base+i).initialize(to:work(items[i]))}}
        }
        count=items.count
    }
}

private struct FileStamp:Equatable {
    let inode:UInt64
    let size,seconds,nanoseconds:Int64
    init(_ s:stat) {inode=UInt64(s.st_ino);size=Int64(s.st_size);seconds=Int64(s.st_mtimespec.tv_sec);nanoseconds=Int64(s.st_mtimespec.tv_nsec)}
    init?(_ url:URL) {
        var s=stat()
        guard stat(url.path,&s)==0 else {return nil}
        self.init(s)
    }
}
private struct AudienceShelf {
    let root:URL
    let passed:(StorageStep)->Void
    var sessions:URL {root.appendingPathComponent("sessions")}
    var prints:URL {root.appendingPathComponent("prints")}
    var incoming:URL {root.appendingPathComponent("incoming")}
    var first:URL {incoming.appendingPathComponent("first")}
    func session(_ id:UUID)->URL {sessions.appendingPathComponent(id.uuidString+".json")}
    func print(_ code:String)->URL {prints.appendingPathComponent(code+".json")}
    static func encode<T:Encodable>(_ value:T) throws -> Data {
        let encoder=JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(value)
    }
    @discardableResult
    func place(_ data:Data,at url:URL) throws -> FileStamp {
        let draft=incoming.appendingPathComponent(UUID().uuidString)
        for folder in [incoming,url.deletingLastPathComponent()] {try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)}
        let descriptor=Darwin.open(draft.path,O_RDWR|O_CREAT|O_EXCL,0o600)
        guard descriptor>=0 else {throw Self.failure()}
        let handle=FileHandle(fileDescriptor:descriptor,closeOnDealloc:true)
        do {
            try handle.write(contentsOf:data)
            try handle.synchronize()
            try handle.seek(toOffset:0)
            var s=stat()
            guard try handle.readToEnd() ?? Data()==data,fstat(descriptor,&s)==0 else {throw AudienceWriteError.unverified}
            try handle.close()
            passed(.written)
            try move(draft,to:url)
            guard FileStamp(url)==FileStamp(s) else {throw AudienceWriteError.unverified}
            return FileStamp(s)
        } catch {
            unlink(draft.path)
            throw error
        }
    }
    static func failure()->Error {POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)}
    func move(_ a:URL,to b:URL) throws {
        try FileManager.default.createDirectory(at:b.deletingLastPathComponent(),withIntermediateDirectories:true)
        guard rename(a.path,b.path)==0 else {throw Self.failure()}
    }
    func put(_ p:StudioPackage,print:String?,at url:URL) throws -> StoredSession {
        var bare=p
        bare.fingerprint=nil
        let data=try Self.encode(bare)
        try place(data,at:url)
        return StoredSession(digest:digest(data),print:print,retention:p.retention)
    }
    func store(_ packages:[StudioPackage]) throws -> [UUID:StoredSession] {
        var known=PrintCodes()
        let codes=try packages.map{p in try p.fingerprint.map{try known.code($0){code,data in try place(data,at:self.print(code))}}}
        let kept=parallel(Array(zip(packages,codes))){p,code in Result{try put(p,print:code,at:session(p.id))}}
        return Dictionary(uniqueKeysWithValues:try zip(packages,kept).map{($0.id,try $1.get())})
    }
    func load(_ catalog:inout AudienceCatalog)->[AudienceDamage] {
        let held=catalog.receipts.values.compactMap{r->(UUID,StoredSession)? in if case .stored(let s)=r.standing {return (r.id,s)};return nil}
        func read<T:Decodable>(_ type:T.Type,_ url:URL,_ expected:String)->Result<T,StorageFault> {
            guard FileManager.default.fileExists(atPath:url.path) else {return .failure(.init(reason:"its file is missing"))}
            guard let data=try? Data(contentsOf:url) else {return .failure(.init(reason:"its file cannot be read"))}
            guard digest(data)==expected,let value=try? JSONDecoder().decode(type,from:data) else {return .failure(.init(reason:"its file is damaged"))}
            return .success(value)
        }
        let codes=Set(held.compactMap(\.1.print)).sorted()
        let prints=Dictionary(uniqueKeysWithValues:zip(codes,parallel(codes){read(FilmFingerprint.self,print($0),$0)}))
        var damage=[AudienceDamage]()
        for (code,result) in prints {if case .failure(let f)=result {damage.append(.init(subject:.print(code),reason:f.reason))}}
        for ((id,ref),result) in zip(held,parallel(held){read(StudioPackage.self,session($0.0),$0.1.digest)}) {
            switch result {
            case .success(var p):
                p.fingerprint=ref.print.flatMap{try? prints[$0]?.get()}
                catalog.receipts[id]?.standing = .active(p)
            case .failure(let f):damage.append(.init(subject:.session(id),reason:f.reason))
            }
        }
        return damage.sorted{$0.line<$1.line}
    }
    func files(_ folder:URL)->[URL] {((try? FileManager.default.contentsOfDirectory(atPath:folder.path)) ?? []).map(folder.appendingPathComponent)}
    func paths(_ refs:[UUID:StoredSession])->Set<String> {
        Set(refs.keys.map{session($0).path}+refs.values.compactMap{$0.print.map{print($0).path}})
    }
    func strays(_ refs:[UUID:StoredSession],beside file:URL)->Set<String> {
        let kept=paths(refs)
        let inside=(files(sessions)+files(prints)+files(incoming)).filter{!kept.contains($0.path)}
        // Foundation's own names for an atomic write that was killed: "<name>.sb-…" and ".dat.nosync…"
        let killed=files(file.deletingLastPathComponent()).filter{$0.lastPathComponent.hasPrefix(file.lastPathComponent+".sb-") || $0.lastPathComponent.hasPrefix(".dat.nosync")}
        return Set((inside+killed).map(\.path))
    }
    func remove(_ paths:Set<String>)->Set<String> {
        paths.filter{path in
            guard (try? FileManager.default.attributesOfItem(atPath:path)) != nil else {return false}
            return (try? FileManager.default.removeItem(atPath:path)) == nil
        }
    }
}
private struct StorageFault:Error {let reason:String}
private struct PrintCodes {
    private var seen=[(print:FilmFingerprint,code:String)]()
    mutating func code(_ print:FilmFingerprint,_ fresh:(String,Data) throws -> Void) throws -> String {
        if let held=seen.first(where:{$0.print==print}) {return held.code}
        let data=try AudienceShelf.encode(print),code=digest(data)
        try fresh(code,data)
        seen.append((print,code))
        return code
    }
    func shared(_ code:String?)->FilmFingerprint? {seen.first{$0.code==code}?.print}
}

struct AudienceDelivery {
    fileprivate struct Item {
        let file:String
        let package:StudioPackage
        let digest:String
        let stored:StoredSession?
    }
    fileprivate var items=[Item]()
    fileprivate(set) var refusals=[AudienceRefusal]()
    fileprivate var failure:Error?
    fileprivate let folder:URL
}
struct AudienceImport {
    var tally=[AudienceIntake:Int]()
    var refusals=[AudienceRefusal]()
    var turnedAway=[(file:String,reason:String,session:UUID)]()
    var read=[(file:String,session:UUID)]()
    var lingering=0
    var failed:Int {refusals.count}
    var refused:[(file:String,reason:String,session:UUID?)] {
        (refusals.map{($0.file,$0.reason,nil)}+turnedAway.map{($0.file,$0.reason,$0.session)}).sorted{($0.0,$0.1)<($1.0,$1.1)}
    }
    var reasons:[String] {refused.map{"\($0.file): \($0.reason)"}}
}

struct AudienceLibrary {
    let file:URL
    var catalog:AudienceCatalog
    private(set) var purgePending=false
    private var stored:[UUID:StoredSession]=[:]
    private var found:[AudienceDamage]=[]
    private var doomed:Set<String>=[]
    private var seen:FileStamp?
    private let shelf:AudienceShelf
    static var standard:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Reverse Angle/Studio/catalog.json")
    }
    var damage:[AudienceDamage] {
        found.filter{d in
            switch d.subject {
            case .session(let id):if case .stored=catalog.receipts[id]?.standing {return true};return false
            case .print(let code):return stored.values.contains{$0.print==code}
            }
        }
    }
    init(file:URL=AudienceLibrary.standard,now:Date=Date(),passed:@escaping (StorageStep)->Void={_ in}) throws {
        self.file=file
        shelf=AudienceShelf(root:file.deletingPathExtension().appendingPathExtension("audience"),passed:passed)
        catalog=AudienceCatalog()
        if FileManager.default.fileExists(atPath:file.path) {
            seen=FileStamp(file)
            let data=try Data(contentsOf:file)
            var held=try JSONDecoder().decode(AudienceCatalog.self,from:data)
            for r in held.receipts.values {if case .stored(let s)=r.standing {stored[r.id]=s}}
            if held.receipts.values.contains(where:{if case .active=$0.standing {return true};return false}) {
                held.purge(at:now)
                do {try save(held,proving:true)} catch AudienceWriteError.lingering {}
            } else {
                catalog=held
                do {_=try expire(at:now)} catch {purgePending=true}
                found=shelf.load(&catalog)
            }
        } else {
            let left=shelf.files(shelf.sessions).count
            guard left==0 || FileStamp(shelf.first) != nil else {throw AudienceWriteError.orphaned(left)}
        }
        doomed=shelf.remove(doomed.union(shelf.strays(stored,beside:file)))
        purgePending=purgePending || !doomed.isEmpty
    }
    @discardableResult
    mutating func expire(at now:Date) throws -> Bool {
        var next=catalog
        guard next.purge(at:now) || purgePending else {return false}
        catalog=next
        purgePending=true
        do {try save(next)} catch {
            _=shelf.remove(Set(stored.keys.filter{next.receipts[$0]?.standing.held != true}.map{shelf.session($0).path}))
            throw error
        }
        return true
    }
    private func small(_ c:AudienceCatalog,_ refs:[UUID:StoredSession]) throws -> Data {
        var c=c
        for r in c.receipts.values {
            guard case .active=r.standing else {continue}
            guard let ref=refs[r.id] else {throw AudienceWriteError.unverified}
            c.receipts[r.id]?.standing = .stored(ref)
        }
        return try AudienceShelf.encode(c)
    }
    private func prove(_ data:Data,holds next:AudienceCatalog) throws -> AudienceCatalog {
        var copy=try JSONDecoder().decode(AudienceCatalog.self,from:data)
        let damage=shelf.load(&copy)
        let same=parallel(Array(next.receipts.values)){r->Bool in
            guard case .active(let p)=r.standing else {return true}
            guard case .active(let q)=copy.receipts[r.id]?.standing,let a=try? packageDigest(p),let b=try? packageDigest(q) else {return false}
            return a==b
        }
        guard damage.isEmpty,copy.receipts.count==next.receipts.count,same.allSatisfy({$0}) else {throw AudienceWriteError.unverified}
        return copy
    }
    @discardableResult
    private mutating func save(_ next:AudienceCatalog,adopting delivery:AudienceDelivery?=nil,proving:Bool=false) throws -> Data {
        var written=Data()
        guard FileStamp(file)==seen else {throw AudienceWriteError.changed}
        var refs=stored.filter{next.receipts[$0.key]?.standing.held == true}
        let fresh=next.receipts.values.compactMap{r->StudioPackage? in
            guard case .active(let p)=r.standing else {return nil}
            if refs[r.id] != nil,case .active=catalog.receipts[r.id]?.standing {return nil}
            return p
        }
        if seen==nil,!fresh.isEmpty {try shelf.place(Data(),at:shelf.first)}
        let before=shelf.paths(stored)
        var kept=next
        do {
            var unwritten=[StudioPackage]()
            for p in fresh {
                guard let delivery,let ref=delivery.items.first(where:{$0.package.id==p.id && $0.digest==next.receipts[p.id]?.digest && $0.stored != nil})?.stored,FileStamp(shelf.session(p.id)) != nil else {unwritten.append(p);continue}
                if let code=ref.print,FileManager.default.fileExists(atPath:delivery.folder.appendingPathComponent(code).path) {
                    try shelf.move(delivery.folder.appendingPathComponent(code),to:shelf.print(code))
                    found.removeAll{$0.subject == .print(code)}
                }
                refs[p.id]=ref
            }
            refs.merge(try shelf.store(unwritten)){$1}
            shelf.passed(.sessions)
            let data=try small(next,refs)
            if proving {
                kept=try prove(data,holds:next)
                shelf.passed(.proven)
            }
            seen=try shelf.place(data,at:file)
            written=data
        } catch {
            let attempted=shelf.paths(refs).union(fresh.map{shelf.session($0.id).path}).union(shelf.files(shelf.prints).map(\.path))
            doomed.formUnion(shelf.remove(attempted.subtracting(before)))
            purgePending=purgePending || !doomed.isEmpty
            throw error
        }
        shelf.passed(.replaced)
        catalog=kept
        stored=refs
        doomed=shelf.remove(doomed.union(before).union([shelf.first.path]).subtracting(shelf.paths(refs)))
        purgePending = !doomed.isEmpty
        shelf.passed(.removed)
        guard doomed.isEmpty else {throw AudienceWriteError.lingering(doomed.count)}
        return written
    }
    @discardableResult
    private mutating func commit(_ edit:(inout AudienceCatalog) throws -> Bool) throws -> Data? {
        var next=catalog
        guard try edit(&next) || purgePending else {return nil}
        return try save(next)
    }
    func receive(_ urls:[URL],read:(URL) throws -> StudioPackage,at now:Date=Date(),progress:(Int)->Void={_ in}) -> AudienceDelivery {
        var delivery=AudienceDelivery(folder:shelf.incoming.appendingPathComponent(UUID().uuidString)),known=PrintCodes(),staged=Set<UUID>()
        do {
            for (i,url) in urls.enumerated() {
                try Task.checkCancellation()
                progress(i)
                try autoreleasepool {
                    var package:StudioPackage
                    do {
                        package=try read(url)
                        guard package.retention != nil else {throw DeliveryError.invalidPackage("retention")}
                    } catch {
                        delivery.refusals.append(AudienceRefusal(file:url.lastPathComponent,error:error))
                        return
                    }
                    let code=try packageDigest(package)
                    var wanted=package.retention?.admits(now) == true && !staged.contains(package.id)
                    if let held=catalog.receipts[package.id] {if case .stored=held.standing {wanted=wanted && held.digest==code} else {wanted=false}}
                    var stored:StoredSession?
                    if wanted {
                        let print=try package.fingerprint.map{try known.code($0){code,data in try shelf.place(data,at:delivery.folder.appendingPathComponent(code))}}
                        package.fingerprint=known.shared(print)
                        if seen==nil,staged.isEmpty {try shelf.place(Data(),at:shelf.first)}
                        stored=try shelf.put(package,print:print,at:shelf.session(package.id))
                        staged.insert(package.id)
                    }
                    delivery.items.append(.init(file:url.lastPathComponent,package:package,digest:code,stored:stored))
                }
            }
            progress(urls.count)
        } catch {delivery.failure=error}
        return delivery
    }
    mutating func abandon(_ delivery:AudienceDelivery) {
        let staged=Set(delivery.items.filter{$0.stored != nil}.map{shelf.session($0.package.id).path}).subtracting(shelf.paths(stored))
        doomed.formUnion(shelf.remove(staged.union([delivery.folder.path]).union(seen==nil ? [shelf.first.path]:[])))
        purgePending=purgePending || !doomed.isEmpty
    }
    mutating func accept(_ delivery:AudienceDelivery,at now:Date=Date()) throws -> AudienceImport {
        defer {abandon(delivery)}
        if let failure=delivery.failure {throw failure}
        var next=catalog,result=AudienceImport(refusals:delivery.refusals)
        let lapsed=next.purge(at:now)
        for item in delivery.items {
            result.read.append((item.file,item.package.id))
            result.tally[try next.take(item.package,digest:item.digest,at:now),default:0]+=1
            if let reason=next.turnedAway(item.package,digest:item.digest) {result.turnedAway.append((item.file,reason,item.package.id))}
        }
        if lapsed || purgePending || result.tally[.added] != nil || result.tally[.conflict] != nil || result.tally[.expired] != nil {
            do {try save(next,adopting:delivery)} catch AudienceWriteError.lingering(let n) {result.lingering=n}
        }
        return result
    }
    mutating func ingest(_ url:URL,read:(URL) throws -> StudioPackage,at now:Date=Date()) throws -> AudienceIntake {
        let result=try ingest([url],read:read,at:now)
        if let refusal=result.refusals.first {throw refusal.error}
        return result.tally.keys.first!
    }
    mutating func ingest(_ urls:[URL],read:(URL) throws -> StudioPackage,at now:Date=Date()) throws -> AudienceImport {
        try accept(receive(urls,read:read,at:now),at:now)
    }
    mutating func seed(_ packages:[StudioPackage],mapping:CutMapping,names:[String:String],at now:Date) throws {
        try commit{c in
            for p in packages {_=try c.take(p,at:now)}
            c.confirm(mapping)
            c.names=names
            c.matched=Set(names.keys)
            return true
        }
    }
    @discardableResult mutating func name(_ code:String,_ text:String,study:String?=nil) throws -> NameOutcome {
        var outcome=NameOutcome.taken
        try commit{c in
            outcome=c.name(code,text,study:study)
            return outcome != .taken
        }
        return outcome
    }
    mutating func withdraw(_ id:UUID) throws {
        try commit{$0.withdraw(id)}
    }
    mutating func confirm(_ m:CutMapping) throws {
        try commit{$0.confirm(m);return true}
    }
    mutating func note(_ n:AudienceNote,master:String) throws {
        let saved=try commit{c in
            c.notes[master,default:[]].removeAll{$0.id==n.id}
            c.notes[master,default:[]].append(n)
            c.notes[master]?.sort{$0.master<$1.master}
            return true
        }
        guard let saved,try JSONDecoder().decode(AudienceCatalog.self,from:saved).notes[master]?.contains(n) == true else {throw AudienceWriteError.unverified}
    }
    mutating func drop(_ id:UUID,master:String) throws {
        try commit{$0.notes[master]?.removeAll{$0.id==id};return true}
    }
    mutating func keep(_ clock:FilmClock?,master:String) throws {
        try commit{c in
            var clocks=c.clocks ?? [:]
            clocks[master]=clock
            c.clocks=clocks
            return true
        }
    }
    mutating func mark(_ moments:Bool,master:String) throws {
        try commit{c in
            var off=c.momentsOff ?? []
            if moments {off.remove(master)} else {off.insert(master)}
            c.momentsOff=off.isEmpty ? nil:off
            return true
        }
    }
    mutating func arrange(_ scenes:[FilmScene]?,master:String) throws {
        if let scenes {
            guard scenes.first?.start==0,scenes.allSatisfy({$0.start.isFinite}),zip(scenes,scenes.dropFirst()).allSatisfy({$0.start<$1.start}) else {throw AudienceWriteError.disordered}
        }
        let saved=try commit{c in
            var held=c.scenes ?? [:]
            held[master]=scenes
            c.scenes=held.isEmpty ? nil:held
            return true
        }
        guard let saved,try JSONDecoder().decode(AudienceCatalog.self,from:saved).scenes?[master]==scenes else {throw AudienceWriteError.unverified}
    }
}
