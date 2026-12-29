import Foundation
import CryptoKit

struct Raw:Codable {
    let clock:Double
    let features:[Double]
    let depth,mouth,brow:Double
    let closed,tracked:Bool
    let head:Data?       // HeadFrame.packed. Older sessions and Mac cameras have none
    let lost:String?     // Lost
    init(_ r:Reading) {
        clock=r.clock;features=r.features;depth=r.depth;mouth=r.mouth;brow=r.brow;closed=r.closed;tracked=r.tracked
        head=r.head?.packed;lost=r.lost?.rawValue
    }
}
struct Anchor:Codable {let clock,media:Double}
struct Event:Codable {
    let clock:Double
    let name:String
    var value:Double?
}
enum Entry:Codable {
    case reading(Raw)
    case anchor(Anchor)
    case event(Event)
    case sample(Sample)
    case screen(ScreenPlace)
    case light(Light)
}
enum Stage:String,Codable {case recording,sealing,interrupted,complete}
struct Manifest:Codable {
    static let current=1
    var version=Manifest.current
    let id:UUID
    var created=Date()
    var keepUntil:Date?
    var video=false,audio=false,transfer=false,camera=false
    var study="",cut="",site="",participant=""
    var header:Report
    var stage=Stage.recording
    var analyzeVideo=false
    var faults:[String]?
    var unfinished:Bool {stage == .recording || stage == .sealing}
}
extension Manifest {
    init(from decoder:Decoder) throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        let version=try c.decode(Int.self,forKey:.version)
        guard (1...Manifest.current).contains(version) else{throw StoreError.unsupported(version)}
        func flag(_ key:CodingKeys) throws -> Bool {try c.decodeIfPresent(Bool.self,forKey:key) ?? false}
        func text(_ key:CodingKeys) throws -> String {try c.decodeIfPresent(String.self,forKey:key) ?? ""}
        self.init(version:version,id:try c.decode(UUID.self,forKey:.id),created:try c.decode(Date.self,forKey:.created),
                  keepUntil:try c.decodeIfPresent(Date.self,forKey:.keepUntil),
                  video:try flag(.video),audio:try flag(.audio),transfer:try flag(.transfer),camera:try flag(.camera),
                  study:try text(.study),cut:try text(.cut),site:try text(.site),participant:try text(.participant),
                  header:try c.decode(Report.self,forKey:.header),
                  stage:try c.decode(Stage.self,forKey:.stage),analyzeVideo:try flag(.analyzeVideo),
                  faults:try c.decodeIfPresent([String].self,forKey:.faults))
    }
}
struct Seal:Codable {let index:Int;let sha256:String;let count:Int}
struct Receipt:Codable {
    let report:String
    let chunks:Int
    let entries:Int
    let damaged:[String]
    var verified=Date()
    var bytes:Int?
}
struct Edits:Codable {
    let title:String
    let moments:[Moment]
    let recall,feeling,info:String
    let submitted:Bool
    init(_ r:Report) {title=r.title;moments=r.moments;recall=r.recall;feeling=r.feeling;info=r.info;submitted=r.submitted}
    func over(_ base:Report)->Report {
        var r=base
        r.title=title;r.moments=moments;r.recall=recall;r.feeling=feeling;r.info=info;r.submitted=submitted
        return r
    }
}
struct Notes:Codable {
    let base:String
    let sha256:String
    var saved=Date()
    var edits:Data?
    var report:Data?
    init(_ edits:Edits,base:String) throws {
        let bytes=try JSONEncoder().encode(edits)
        self.base=base;sha256=digest(bytes);self.edits=bytes
    }
    func read(over base:String)->Edits? {
        guard self.base==base,let bytes=edits ?? report,digest(bytes)==sha256 else{return nil}
        if edits != nil {return try? JSONDecoder().decode(Edits.self,from:bytes)}
        return (try? JSONDecoder().decode(Report.self,from:bytes)).map(Edits.init)
    }
}
enum Annotation {case none,unreadable,edits(Edits)}
struct Codes:Codable,Equatable {var study="",cut="",site=""}
struct Readback {
    var entries=[Entry]()
    var chunks=0
    var damaged=[String]()
}
enum StoreError:LocalizedError {
    case unsupported(Int),mismatch(String),missing(UUID),busy
    case exists(UUID),damaged([String]),storage(Int64)
    var errorDescription:String? {
        switch self {
        case .unsupported(let v): return "Unsupported session version \(v)."
        case .mismatch(let what): return "\(what) did not match after reopening."
        case .missing(let id): return "Session \(id.uuidString.prefix(8)) is missing."
        case .busy: return "This session is still recording."
        case .exists(let id): return "Session \(id.uuidString.prefix(8)) already exists and is kept as it was."
        case .damaged(let problems): return "Saved with damage. "+brief(problems)
        case .storage(let free): return "Not enough storage to record safely: \(free/1_000_000) MB free."
        }
    }
}

func brief(_ problems:[String])->String {
    problems.prefix(3).joined(separator:" ")+(problems.count>3 ? " And \(problems.count-3) more.":"")
}
func digest(_ data:Data)->String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}

#if os(iOS)
private let protection:[FileAttributeKey:Any]=[.protectionKey:FileProtectionType.completeUntilFirstUserAuthentication]
private let protectedWrite:Data.WritingOptions=[.atomic,.completeFileProtectionUntilFirstUserAuthentication]
#else
private let protection:[FileAttributeKey:Any]=[:]
private let protectedWrite:Data.WritingOptions=[.atomic]
#endif

private func lines(_ data:Data)->[Data] {
    data.split(separator:UInt8(ascii:"\n"),omittingEmptySubsequences:true).map{Data($0)}
}
private func size(_ url:URL)->Int64? {
    (try? FileManager.default.attributesOfItem(atPath:url.path))?[.size].flatMap{($0 as? NSNumber)?.int64Value}
}
private func unique(_ list:[String])->[String] {
    var seen=Set<String>()
    return list.filter{seen.insert($0).inserted}
}
private func append(_ line:Data,to url:URL) throws {
    let fm=FileManager.default
    if !fm.fileExists(atPath:url.path) {fm.createFile(atPath:url.path,contents:nil,attributes:protection)}
    let h=try FileHandle(forUpdating:url)
    defer {try? h.close()}
    let end=try h.seekToEnd()
    var bytes=Data()
    if end>0 {
        try h.seek(toOffset:end-1)
        if try h.read(upToCount:1) != Data([UInt8(ascii:"\n")]) {bytes.append(UInt8(ascii:"\n"))}
        try h.seekToEnd()
    }
    bytes.append(line);bytes.append(UInt8(ascii:"\n"))
    try h.write(contentsOf:bytes)
    try h.synchronize()
}
private func store(_ data:Data,_ url:URL,_ what:String) throws {
    try data.write(to:url,options:protectedWrite)
    guard (try? Data(contentsOf:url))==data else{throw StoreError.mismatch(what)}
}

struct Layout {
    let folder:URL
    var manifest:URL {folder.appendingPathComponent("manifest.json")}
    var seals:URL {folder.appendingPathComponent("seals.jsonl")}
    var report:URL {folder.appendingPathComponent("report.json")}
    var receipt:URL {folder.appendingPathComponent("receipt.json")}
    var notes:URL {folder.appendingPathComponent("notes.json")}
    var chunks:URL {folder.appendingPathComponent("chunks")}
    func chunk(_ i:Int,open:Bool=false)->URL {chunks.appendingPathComponent(String(format:"%06d.",i)+(open ? "open":"jsonl"))}

    func sealed()->[Seal] {ledger().seals}
    func ledger()->(seals:[Seal],damaged:[String]) {
        guard let data=try? Data(contentsOf:seals) else{return ([],[])}
        var list=[Seal](),damaged=[String](),seen=Set<Int>()
        for (n,line) in lines(data).enumerated() {
            guard let s=try? JSONDecoder().decode(Seal.self,from:line),s.index>0,s.count>=0 else{damaged.append("Seal line \(n+1) is unreadable.");continue}
            guard seen.insert(s.index).inserted else{damaged.append("Chunk \(s.index) is sealed twice.");continue}
            list.append(s)
        }
        return (list,damaged)
    }
    func seal(_ index:Int,_ data:Data,count:Int) throws {
        try append(try JSONEncoder().encode(Seal(index:index,sha256:digest(data),count:count)),to:seals)
    }
    func salvage() throws -> [String] {
        let fm=FileManager.default
        var notes=[String]()
        var next=(sealed().map(\.index).max() ?? 0)+1
        while true {
            let closed=chunk(next),open=chunk(next,open:true)
            if let data=try? Data(contentsOf:closed) {
                try seal(next,data,count:lines(data).count)
                try? fm.removeItem(at:open)
                notes.append("Chunk \(next) was closed but unsealed and was sealed during recovery.")
            }else if let data=try? Data(contentsOf:open) {
                let all=lines(data)
                let kept=all.filter{(try? JSONDecoder().decode(Entry.self,from:$0)) != nil}
                var clean=Data()
                for l in kept {clean.append(l);clean.append(UInt8(ascii:"\n"))}
                try clean.write(to:closed,options:protectedWrite)
                try seal(next,clean,count:kept.count)
                try fm.removeItem(at:open)
                if kept.count<all.count {notes.append("Chunk \(next) dropped \(all.count-kept.count) torn \(all.count-kept.count==1 ? "entry":"entries") during recovery.")}
            }else{return notes}
            next+=1
        }
    }
    func read()->Readback {
        var back=Readback()
        let (list,problems)=ledger()
        back.damaged=problems
        var files=[Int:Bool]()
        for name in (try? FileManager.default.contentsOfDirectory(atPath:chunks.path)) ?? [] {
            let parts=name.split(separator:".")
            guard parts.count==2,let i=Int(parts[0]) else{continue}
            if parts[1]=="open" {back.damaged.append("Chunk \(i) was never closed.")}
            else if parts[1]=="jsonl" {files[i]=true}
        }
        let indices=Set(list.map(\.index))
        let top=max(indices.max() ?? 0,files.keys.max() ?? 0)
        if top>0 {
            for i in 1...top where !indices.contains(i) {
                back.damaged.append(files[i]==true ? "Chunk \(i) has no seal." : "Chunk \(i) missing.")
            }
        }
        let order=list.sorted{$0.index<$1.index}
        var parts=[Readback](repeating:Readback(),count:order.count)
        parts.withUnsafeMutableBufferPointer { slots in
            nonisolated(unsafe) let slots=slots
            DispatchQueue.concurrentPerform(iterations:order.count) { i in autoreleasepool {slots[i]=read(order[i])} }
        }
        back.entries.reserveCapacity(parts.reduce(0){$0+$1.entries.count})
        for part in parts {back.chunks+=part.chunks;back.entries+=part.entries;back.damaged+=part.damaged}
        back.damaged=unique(back.damaged)
        return back
    }
    private func read(_ s:Seal)->Readback {
        func bad(_ problem:String)->Readback {Readback(damaged:["Chunk \(s.index) "+problem])}
        guard let data=try? Data(contentsOf:chunk(s.index)) else{return bad("missing.")}
        guard digest(data)==s.sha256 else{return bad("damaged.")}
        let rows=lines(data),decoder=JSONDecoder()
        guard rows.count==s.count else{return bad("holds \(rows.count) entries, sealed with \(s.count).")}
        var part=Readback(chunks:1)
        part.entries.reserveCapacity(rows.count)
        for l in rows {
            if let e=try? decoder.decode(Entry.self,from:l) {part.entries.append(e)}
            else {part.damaged.append("Chunk \(s.index) has an unreadable entry.")}
        }
        return part
    }
    func load()throws->Manifest {
        let m=try JSONDecoder().decode(Manifest.self,from:Data(contentsOf:manifest))
        guard m.id.uuidString==folder.lastPathComponent,m.header.id==m.id else{throw StoreError.mismatch("Manifest ID")}
        return m
    }
    func write(_ m:Manifest) throws {try store(try JSONEncoder().encode(m),manifest,"Manifest")}
    func stored()->Receipt? {
        (try? Data(contentsOf:receipt)).flatMap{try? JSONDecoder().decode(Receipt.self,from:$0)}
    }
    func media(_ m:Manifest)->[String] {
        guard m.video || m.audio else{return []}
        guard let media=try? MediaManifest.read(folder) else{return ["Research media manifest is missing or unreadable."]}
        var out=[String]()
        if media.state != .sealed {out.append("Research media is \(media.state.rawValue).")}
        for (wanted,stream) in [(m.video,MediaStream.video),(m.audio,MediaStream.audio)] where wanted && !media.segments.contains(where:{$0.stream==stream && $0.status == .sealed}) {
            out.append("Research \(stream.rawValue) has no sealed segment.")
        }
        for s in media.segments {
            guard s.status == .sealed else{out.append("\(s.file) is \(s.status.rawValue).");continue}
            if s.verifiedFile(in:folder)==nil {out.append("\(s.file) does not match the research media manifest.")}
        }
        return out
    }
    func finalize(_ report:Report,_ manifest:Manifest,bytes:Data?=nil,problems:[String]=[],journal:Readback?=nil) throws -> Receipt {
        guard report.id==manifest.id,manifest.id.uuidString==folder.lastPathComponent else{throw StoreError.mismatch("Session ID")}
        let data=try bytes ?? JSONEncoder().encode(report.reviewed())
        try store(data,self.report,"Report")
        let decoded=try JSONDecoder().decode(Report.self,from:data)
        guard decoded.id==report.id,decoded.samples.count==report.samples.count else{throw StoreError.mismatch("Report")}
        let back=journal ?? read()
        let receipt=Receipt(report:digest(data),chunks:back.chunks,entries:back.entries.count,
                            damaged:unique(problems+back.damaged+media(manifest)),bytes:data.count)
        try store(try JSONEncoder().encode(receipt),self.receipt,"Receipt")
        var m=manifest
        m.header=decoded.reviewed()
        m.header.samples=[]
        m.header.series=nil
        try write(m)
        return receipt
    }
}

final class Recorder {
    let manifest:Manifest
    let layout:Layout
    var folder:URL {layout.folder}
    private let queue:DispatchQueue
    private let limit:Int
    private let span:Double
    private let reserve:Int64
    private let space:()->Int64
    private let slots:DispatchSemaphore
    private let lock=NSLock()
    private var handle:FileHandle?
    private var pending=Data()
    private var count=0
    private var index:Int
    private var opened=0.0
    private var finished=false
    private var halted=false
    private var failure:String?
    private var dropped=0
    private let keeping=DispatchGroup()
    private var kept:(info:String,bytes:Data)?
    private var problems=[String]()
    var problem:String? {
        lock.lock();defer{lock.unlock()}
        let lost=dropped>0 ? "\(dropped) journal entries were not written." : nil
        return [failure,lost].compactMap{$0}.joined(separator:" ").nilIfEmpty
    }
    init(_ manifest:Manifest,_ layout:Layout,limit:Int,span:Double,backlog:Int=4096,reserve:Int64=0,space:@escaping ()->Int64={Int64.max}) {
        self.manifest=manifest;self.layout=layout;self.limit=limit;self.span=span;self.reserve=reserve;self.space=space
        slots=DispatchSemaphore(value:max(1,backlog))
        index=(layout.sealed().map(\.index).max() ?? 0)+1
        queue=DispatchQueue(label:"reverse-angle.session.\(manifest.id.uuidString)")
    }
    private func fail(_ message:String) {
        lock.lock();defer{lock.unlock()}
        if failure==nil {failure=message}
    }
    private func drop() {lock.lock();dropped+=1;lock.unlock()}
    func append(_ entry:Entry,at clock:Double=ProcessInfo.processInfo.systemUptime) {
        guard slots.wait(timeout:.now()) == .success else{drop();return}
        queue.async { [self] in
            defer{slots.signal()}
            guard !halted,!finished,kept==nil else{drop();return}
            do {
                var line=try JSONEncoder().encode(entry)
                line.append(UInt8(ascii:"\n"))
                if handle==nil {
                    let free=space()
                    guard free>=reserve else{throw StoreError.storage(free)}
                    let url=layout.chunk(index,open:true)
                    guard FileManager.default.createFile(atPath:url.path,contents:nil,attributes:protection) else{throw StoreError.mismatch("Journal chunk")}
                    handle=try FileHandle(forWritingTo:url)
                    opened=clock
                }
                try handle?.write(contentsOf:line)
                pending.append(line);count+=1
                if count>=limit || clock-opened>=span {try close()}
            }catch{
                halted=true
                drop()
                fail("Journal write failed. \(error.localizedDescription)")
            }
        }
    }
    private func close() throws {
        guard let h=handle else{return}
        handle=nil
        try h.synchronize();try h.close()
        try FileManager.default.moveItem(at:layout.chunk(index,open:true),to:layout.chunk(index))
        try layout.seal(index,pending,count:count)
        index+=1;pending=Data();count=0
    }
    func flush(){queue.sync {}}
    private func hold(_ report:Report) throws -> Data {
        if let kept,kept.info==report.info {return kept.bytes}
        if kept==nil {
            problems=[]
            do{try close()}catch{problems.append("Journal close failed. \(error.localizedDescription)")}
            if let problem {problems.append(problem)}
        }
        let bytes=try JSONEncoder().encode(report.reviewed())
        try store(bytes,layout.report,"Report")
        var m=manifest
        m.stage = .sealing
        m.faults=problems
        try layout.write(m)
        kept=(report.info,bytes)
        return bytes
    }
    func keep(_ report:Report) {
        keeping.enter()
        queue.async { [self] in
            if !finished {_ = try? hold(report)}
            keeping.leave()
        }
    }
    func waitUntilKept(){keeping.wait()}
    private func finish(_ report:Report) throws -> Receipt {
        guard !finished else{throw StoreError.exists(manifest.id)}
        finished=true
        let bytes=try hold(report)
        var m=manifest
        m.stage = .complete
        let receipt=try layout.finalize(report,m,bytes:bytes,problems:problems)
        guard receipt.damaged.isEmpty else{throw StoreError.damaged(receipt.damaged)}
        return receipt
    }
    func seal(_ report:Report,_ done:@escaping (Result<Receipt,Error>)->Void) {
        queue.async { [self] in
            let result=Result<Receipt,Error>{try finish(report)}
            DispatchQueue.main.async {done(result)}
        }
    }
    func sealNow(_ report:Report) throws -> Receipt {
        try queue.sync {try finish(report)}
    }
}

private extension String {
    var nilIfEmpty:String? {isEmpty ? nil : self}
}

final class SessionStore {
    let root:URL
    let limit:Int
    let span:Double
    let backlog:Int
    let reserve:Int64
    let space:()->Int64
    private let lock=NSLock()
    private var live=Set<UUID>(),repairing=Set<UUID>()
    private let erasing=DispatchGroup()
    var active:Set<UUID> {lock.withLock{live.union(repairing)}}
    static let standard=SessionStore(root:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Reverse Angle"))
    init(root:URL,limit:Int=256,span:Double=1,backlog:Int=4096,reserve:Int64=64<<20,space:(()->Int64)?=nil) {
        self.root=root;self.limit=limit;self.span=span;self.backlog=backlog;self.reserve=reserve
        self.space=space ?? {MediaRecorder.freeSpace(near:root)}
    }
    var sessions:URL {root.appendingPathComponent("Sessions")}
    var erased:URL {root.appendingPathComponent("Erased")}
    var codesFile:URL {root.appendingPathComponent("codes.json")}
    func layout(_ id:UUID)->Layout {Layout(folder:sessions.appendingPathComponent(id.uuidString))}
    func codes()->Codes {(try? Data(contentsOf:codesFile)).flatMap{try? JSONDecoder().decode(Codes.self,from:$0)} ?? Codes()}
    func remember(_ codes:Codes) throws {
        try secure()
        try store(try JSONEncoder().encode(codes),codesFile,"Codes")
    }

    func secure() throws {
        try FileManager.default.createDirectory(at:sessions,withIntermediateDirectories:true,attributes:protection)
        var values=URLResourceValues()
        values.isExcludedFromBackup=true
        var url=root
        try url.setResourceValues(values)
    }
    func open(_ manifest:Manifest) throws -> Recorder {
        let fm=FileManager.default
        let l=layout(manifest.id)
        guard !active.contains(manifest.id),!fm.fileExists(atPath:l.folder.path) else{throw StoreError.exists(manifest.id)}
        guard manifest.header.id==manifest.id else{throw StoreError.mismatch("Session ID")}
        try secure()
        let free=space()
        guard free>=reserve else{throw StoreError.storage(free)}
        try fm.createDirectory(at:l.folder,withIntermediateDirectories:false,attributes:protection)
        try fm.createDirectory(at:l.chunks,withIntermediateDirectories:false,attributes:protection)
        var header=manifest
        header.stage = .recording
        header.header.samples=[]
        try l.write(header)
        _ = lock.withLock{live.insert(manifest.id)}
        return Recorder(header,l,limit:limit,span:span,backlog:backlog,reserve:reserve,space:space)
    }
    func ended(_ id:UUID){_ = lock.withLock{live.remove(id)}}
    private func claim(_ id:UUID) throws {
        try lock.withLock {
            guard !live.contains(id),repairing.insert(id).inserted else{throw StoreError.busy}
        }
    }
    private func release(_ id:UUID){_ = lock.withLock{repairing.remove(id)}}

    func prepare(now:Date=Date()) {
        try? secure()
        for id in unfinished(now:.distantPast) {
            guard (try? claim(id)) != nil else{continue}
            _ = try? rebuild(id)
            release(id)
        }
        purge(now:now)
    }
    func unfinished(now:Date=Date())->[UUID] {
        let busy=active
        return ids().filter { id in
            guard !busy.contains(id),let m=try? layout(id).load(),m.keepUntil.map({$0>=now}) ?? true else{return false}
            return m.unfinished || openMedia(id,m)
        }
    }
    private func openMedia(_ id:UUID,_ m:Manifest)->Bool {
        (m.audio || m.video) && (try? MediaManifest.read(layout(id).folder))?.state == .recording
    }
    func repair(_ id:UUID) async throws {
        try claim(id)
        defer {release(id)}
        try rebuild(id)
        await settleMedia(id)
    }
    func recoverMedia() async {
        for id in unfinished(now:.distantPast) where (try? layout(id).load())?.unfinished == false {
            guard (try? claim(id)) != nil else{continue}
            await settleMedia(id)
            release(id)
        }
    }
    private func settleMedia(_ id:UUID) async {
        guard let m=try? layout(id).load(),openMedia(id,m) else{return}
        do {
            let recovered=try await MediaRecorder.recover(layout(id).folder)
            let count=recovered.segments.filter{$0.status == .interrupted}.count
            try refresh(id,["Recovered \(count) partial media segments. Inspect gaps before review."])
        }catch{
            try? refresh(id,["Media recovery failed. \(error.localizedDescription)"])
        }
    }
    private func refresh(_ id:UUID,_ lines:[String]) throws {
        let l=layout(id)
        let m=try l.load()
        let (base,sealed)=try original(id)
        let notes=annotation(id,sealed)
        let status=lines+l.media(m)
        var r=base
        for line in status {r.record(line)}
        let receipt=try l.finalize(r,m,problems:sealed.damaged.filter{base.info.contains($0)})
        guard case .edits(let edits)=notes else{return}
        var kept=edits.over(r)
        for line in status {kept.record(line)}
        try store(try JSONEncoder().encode(Notes(Edits(kept),base:receipt.report)),l.notes,"Notes")
    }
    func ids()->[UUID] {
        ((try? FileManager.default.contentsOfDirectory(atPath:sessions.path)) ?? []).compactMap(UUID.init(uuidString:))
    }
    @discardableResult func recover(_ id:UUID) throws -> Receipt {
        try claim(id)
        defer {release(id)}
        guard let receipt=try rebuild(id) else{throw StoreError.exists(id)}
        return receipt
    }
    @discardableResult private func rebuild(_ id:UUID) throws -> Receipt? {
        let l=layout(id)
        let m=try l.load()
        switch m.stage {
        case .recording: return try recovered(l,m)
        case .sealing: return try resumed(l,m) ?? recovered(l,m)
        case .interrupted,.complete: return nil
        }
    }
    private func resumed(_ l:Layout,_ stored:Manifest) throws -> Receipt? {
        guard let bytes=try? Data(contentsOf:l.report),let r=try? JSONDecoder().decode(Report.self,from:bytes),r.id==stored.id else{return nil}
        var m=stored
        m.stage = .complete
        m.faults=nil
        return try l.finalize(r,m,bytes:bytes,problems:(stored.faults ?? [])+l.salvage())
    }
    private func recovered(_ l:Layout,_ stored:Manifest) throws -> Receipt {
        var m=stored
        m.faults=nil
        let salvaged=try l.salvage()
        let back=l.read()
        var r=m.header
        r.samples=[]
        var end=0.0
        for e in back.entries {
            switch e {
            case .sample(let s): r.samples.append(s);end=max(end,s.t)
            case .anchor(let a): end=max(end,a.media)
            case .event(let v):
                if v.name=="opening" {r.startError=v.value}
                if v.name=="closing" {r.endError=v.value}
            case .reading,.screen,.light: break
            }
        }
        r.duration=max(r.duration,end)
        r.invalidated=true
        r.record("Interrupted. Recovered \(back.chunks) chunks.")
        for d in salvaged+back.damaged {r.record(d)}
        r.analyze()
        m.stage = .interrupted
        return try l.finalize(r,m,problems:salvaged,journal:back)
    }
    func purge(now:Date=Date()) {
        for id in ids() where !active.contains(id) {
            if let until=(try? layout(id).load())?.keepUntil,until<now {try? erase(id)}
        }
        sweep()
    }
    private func sweep() {
        DispatchQueue.global(qos:.utility).async(group:erasing) { [erased] in
            for name in (try? FileManager.default.contentsOfDirectory(atPath:erased.path)) ?? [] {
                try? FileManager.default.removeItem(at:erased.appendingPathComponent(name))
            }
        }
    }
    func finishErasing(){erasing.wait()}
    func erase(_ id:UUID) throws {
        guard !active.contains(id) else{throw StoreError.busy}
        try FileManager.default.createDirectory(at:erased,withIntermediateDirectories:true,attributes:protection)
        try FileManager.default.moveItem(at:layout(id).folder,to:erased.appendingPathComponent(UUID().uuidString))
        sweep()
    }
    private func original(_ id:UUID) throws -> (Report,Receipt) {
        let l=layout(id)
        guard let data=try? Data(contentsOf:l.report) else{throw StoreError.missing(id)}
        guard let sealed=l.stored(),digest(data)==sealed.report else{throw StoreError.mismatch("Report")}
        let r=try JSONDecoder().decode(Report.self,from:data)
        guard r.id==id else{throw StoreError.mismatch("Report ID")}
        return (r.reviewed(),sealed)
    }
    private func annotation(_ id:UUID,_ sealed:Receipt) -> Annotation {
        guard let data=try? Data(contentsOf:layout(id).notes) else{return .none}
        guard let edits=(try? JSONDecoder().decode(Notes.self,from:data))?.read(over:sealed.report) else{return .unreadable}
        return .edits(edits)
    }
    // The sealed report stays as it is. Only the copy handed to the review gets its positions back.
    // A journal that is not whole, or that measured anything after the film, may hide a missed closing check.
    private func reread(_ report:Report,_ l:Layout,_ sealed:Receipt)->Report {
        guard report.lostUnchecked,sealed.damaged.isEmpty else{return report}
        let back=l.read()
        guard back.damaged.isEmpty,back.chunks==sealed.chunks,back.entries.count==sealed.entries else{return report}
        var places=[Double:Sample](),over=false
        for entry in back.entries {
            switch entry {
            case .sample where over: return report
            case .sample(let s) where s.side != nil: places[s.t]=s
            case .event(let e) where e.name=="end": over=true
            case .event(let e) where over && !["offer","finish"].contains(e.name): return report
            case .reading,.light: if over {return report}
            default: break
            }
        }
        guard over else{return report}
        var r=report
        r.samples=report.samples.map{s in
            var s=s
            s.point=places[s.t]?.point
            s.across=places[s.t]?.across
            return s
        }
        return r.reviewed()
    }
    func load(_ id:UUID) throws -> Report {
        let (sealedReport,sealed)=try original(id)
        let base=reread(sealedReport,layout(id),sealed)
        switch annotation(id,sealed) {
        case .none: return base
        case .edits(let edits): return edits.over(base)
        case .unreadable:
            var r=base
            r.record("Operator notes unreadable. Original report shown.")
            return r
        }
    }
    func saveNotes(_ report:Report) throws {
        let id=report.id
        guard !active.contains(id) else{throw StoreError.busy}
        let l=layout(id)
        guard let sealed=l.stored(),let found=size(l.report) else{throw StoreError.missing(id)}
        guard sealed.bytes.map({Int64($0)==found}) ?? true else{throw StoreError.mismatch("Report")}
        try store(try JSONEncoder().encode(Notes(Edits(report),base:sealed.report)),l.notes,"Notes")
    }
    func receipt(_ id:UUID) -> Receipt? {
        let l=layout(id)
        guard let sealed=l.stored() else{return nil}
        var damaged=sealed.damaged
        let m=try? l.load()
        if m==nil {damaged.append("Session manifest is missing or unreadable.")}
        if let data=try? Data(contentsOf:l.report) {
            if digest(data) != sealed.report {damaged.append("Report changed after sealing.")}
        }else{damaged.append("Report missing.")}
        let back=l.read()
        damaged+=back.damaged
        if back.chunks != sealed.chunks || back.entries.count != sealed.entries {
            damaged.append("Journal holds \(back.entries.count) of \(sealed.entries) sealed entries.")
        }
        if let m {damaged+=l.media(m)}
        if case .unreadable=annotation(id,sealed) {damaged.append("Operator notes unreadable.")}
        return Receipt(report:sealed.report,chunks:back.chunks,entries:back.entries.count,damaged:unique(damaged),bytes:sealed.bytes)
    }
    func reports() -> [Report] {
        let (live,repairing)=lock.withLock{(self.live,self.repairing)}
        return ids().filter{!live.contains($0)}.map { id in
            let l=layout(id)
            let m=try? l.load()
            if let m,m.unfinished || repairing.contains(id) {
                var r=m.header
                r.invalidated=true
                r.record("Interrupted. Recovery is not finished.")
                return r
            }
            if var r=m?.header,let sealed=l.stored(),let found=size(l.report),sealed.bytes.map({Int64($0)})==found {
                if !sealed.damaged.isEmpty {r.record("Saved with \(sealed.damaged.count) problems.")}
                return r
            }
            var r=m?.header ?? Report(id:id,title:"Damaged session",camera:"Unknown")
            r.invalidated=true
            r.record("Damaged session. Saved report unreadable.")
            return r
        }.sorted{$0.made>$1.made}
    }
}
