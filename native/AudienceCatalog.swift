import Foundation
import CryptoKit

enum AudienceStanding:Codable {
    case active(StudioPackage)
    case stored(StoredSession)
    case withdrawn(Date)
    case expired(Date)
    var held:Bool {
        switch self {
        case .active,.stored:return true
        case .withdrawn,.expired:return false
        }
    }
    var retention:StudioRetention? {
        switch self {
        case .active(let p):return p.retention
        case .stored(let s):return s.retention
        case .withdrawn,.expired:return nil
        }
    }
}
struct AudienceReceipt:Codable {
    let id:UUID
    let digest:String
    let received:Date
    var standing:AudienceStanding
}
struct AudienceConflict:Codable,Equatable {
    let id:UUID
    let kept,rejected:String
    let seen:Date
}
enum AudienceIntake:String,Equatable {
    case added="Added"
    case duplicate="Already received"
    case conflict="Conflicts with the received copy"
    case refused="Withdrawn session"
    case expired="Keep period ended"
}
struct CutSpan:Codable,Equatable {
    let source:ClosedRange<Double>
    let master:Double
    let rate:Double
}
struct CutMapping:Codable,Equatable {
    let source,master:String
    let spans:[CutSpan]
    let confirmedBy:String
    let confirmed:Date
    var picture:Bool?=nil
    func time(_ t:Double)->Double? {
        spans.first{$0.source.contains(t)}.map{$0.master+(t-$0.source.lowerBound)*$0.rate}
    }
}
enum Verdict:String,Codable,CaseIterable {
    case note="Note",keep="Keep",revise="Revise",retest="Retest"
}
struct FilmScene:Codable,Equatable,Identifiable {
    var start:Double
    var name:String?=nil
    var id:Double {start}
}
struct AudienceNote:Codable,Identifiable,Equatable {
    var id=UUID()
    var master:Double
    var end:Double?
    var text:String
    var verdict:Verdict
    let made:Date
    mutating func start(at t:Double) {master=t;if let end,end<=t {self.end=nil}}
    mutating func finish(at t:Double) {end=t>master ? t:nil}
}

enum NameOutcome {case matched,own,cleared,taken}
enum CodeKind:String {case study="Study",cut="Cut",site="Site"}
func packageDigest(_ p:StudioPackage) throws -> String {
    let encoder=JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return SHA256.hash(data:try encoder.encode(p)).map{String(format:"%02x",$0)}.joined()
}

struct AudienceCatalog:Codable {
    var receipts:[UUID:AudienceReceipt]=[:]
    var conflicts:[AudienceConflict]=[]
    var mappings:[CutMapping]=[]
    var notes:[String:[AudienceNote]]=[:]
    var names:[String:String]?
    var scenes:[String:[FilmScene]]?
    var clocks:[String:FilmClock]?
    var matched:Set<String>?
    var momentsOff:Set<String>?
    var sessions:[StudioPackage] {
        receipts.values.compactMap{if case .active(let p)=$0.standing,p.retention != nil {return p};return nil}.sorted{($0.made,$0.id.uuidString)<($1.made,$1.id.uuidString)}
    }
    func sessions(at now:Date)->[StudioPackage] {
        sessions.filter{$0.retention?.admits(now) == true}
    }
    var withdrawn:Int {receipts.values.filter{if case .withdrawn=$0.standing {return true};return false}.count}
    var expired:Int {receipts.values.filter{if case .expired=$0.standing {return true};return false}.count}
    var unclassified:Int {receipts.values.filter{if case .active(let p)=$0.standing {return p.retention == nil};return false}.count}
    @discardableResult
    mutating func purge(at now:Date)->Bool {
        let lapsed=Set(receipts.values.compactMap{r->UUID? in
            r.standing.retention?.admits(now) == false ? r.id : nil
        })
        for id in lapsed {receipts[id]?.standing = .expired(now)}
        conflicts.removeAll{lapsed.contains($0.id)}
        return !lapsed.isEmpty
    }
    mutating func take(_ p:StudioPackage,digest known:String?=nil,at now:Date=Date()) throws -> AudienceIntake {
        guard let retention=p.retention else {throw DeliveryError.invalidPackage("retention")}
        purge(at:now)
        let digest=try known ?? packageDigest(p)
        guard let held=receipts[p.id] else {
            receipts[p.id]=AudienceReceipt(id:p.id,digest:digest,received:now,standing:retention.admits(now) ? .active(p) : .expired(now))
            return retention.admits(now) ? .added : .expired
        }
        if case .withdrawn=held.standing {return .refused}
        if case .expired=held.standing {return .expired}
        if held.digest==digest {
            guard case .stored=held.standing else {return .duplicate}
            receipts[p.id]?.standing = .active(p)
            return .added
        }
        if !conflicts.contains(where:{$0.id==p.id && $0.rejected==digest}) {
            conflicts.append(AudienceConflict(id:p.id,kept:held.digest,rejected:digest,seen:now))
        }
        return .conflict
    }
    mutating func withdraw(_ id:UUID,at now:Date=Date()) -> Bool {
        guard receipts[id]?.standing.held == true else {return false}
        receipts[id]?.standing = .withdrawn(now)
        conflicts.removeAll{$0.id==id}
        return true
    }
    mutating func confirm(_ m:CutMapping) {
        mappings.removeAll{$0.source==m.source && $0.master==m.master}
        mappings.append(m)
    }
    func alignment(_ p:StudioPackage,master:String?) -> AudienceAlignment {
        guard let master else {return .own}
        guard let signature=p.signature else {return .unaligned}
        if signature==master {return .signature}
        return mappings.last{$0.source==signature && $0.master==master}.map{.mapping($0)} ?? .unaligned
    }
}

extension AudienceCatalog {
    private func holders(_ code:String)->[StudioPackage] {
        receipts.values.compactMap{if case .active(let p)=$0.standing,p.study==code || p.cut==code || p.site==code {return p};return nil}
    }
    func kind(_ code:String)->CodeKind? {
        holders(code).first.map{$0.study==code ? .study : $0.cut==code ? .cut:.site}
    }
    func label(_ code:String)->String {
        if let name=names?[code] {return name}
        guard DeliveryWriter.hex(code,32) else {return code}
        return (kind(code).map{$0.rawValue+" "} ?? "")+code.prefix(8)
    }
    func turnedAway(_ p:StudioPackage,digest:String)->String? {
        guard let held=receipts[p.id] else {return nil}
        switch held.standing {
        case .withdrawn:return "This session was withdrawn and cannot return."
        case .expired:return "Its keep period has ended."
        case .active,.stored:
            guard digest != held.digest else {return nil}
            return "Differs from the copy already received. The first copy was kept."
        }
    }
    func confirmed(_ code:String)->Bool {names?[code] != nil && matched?.contains(code)==true}
    func cite(_ code:String)->String {names?[code]==nil || confirmed(code) ? label(code):label(code)+" (studio's own name)"}
    func knownStudies(_ code:String)->[String] {Set(holders(code).map(\.study)).filter(confirmed).compactMap{names?[$0]}.sorted()}
    private static func spellings(_ text:String)->[String] {
        let word=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !word.isEmpty else {return []}
        var out=[String]()
        for w in [word,word.uppercased(),word.lowercased(),word.capitalized] where !out.contains(w) {out.append(w)}
        return out
    }
    private func match(_ code:String,_ text:String,study:String?)->(word:String,study:String?)? {
        let words=Self.spellings(text)
        if let word=words.first(where:{StudioPackage.code(study:$0)==code}) {return (word,nil)}
        for s in knownStudies(code)+Self.spellings(study ?? "") {
            if let word=words.first(where:{StudioPackage.code(study:s,cut:$0)==code || StudioPackage.code(study:s,site:$0)==code}) {return (word,s)}
        }
        return nil
    }
    func recognise(_ code:String,_ text:String,study:String?)->String? {match(code,text,study:study)?.word}
    mutating func name(_ code:String,_ text:String,study:String?)->NameOutcome {
        let label=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !label.isEmpty else {
            names?[code]=nil;matched?.remove(code)
            return .cleared
        }
        guard let found=match(code,label,study:study) else {
            let peers=(names ?? [:]).filter{$0.key != code && $0.value.caseInsensitiveCompare(label) == .orderedSame}.keys
            let mine=kind(code)
            if peers.contains(where:{kind($0)==mine}) {return .taken}
            names=(names ?? [:]).merging([code:label]){$1};matched?.remove(code)
            return .own
        }
        confirm(code,found.word)
        if let s=found.study {confirm(StudioPackage.code(study:s),s)}
        for (other,own) in names ?? [:] where !confirmed(other) {
            if let hit=match(other,own,study:nil) {confirm(other,hit.word)}
        }
        return .matched
    }
    private mutating func confirm(_ code:String,_ word:String) {
        names=(names ?? [:]).merging([code:word]){$1}
        matched=(matched ?? []).union([code])
    }
}

struct CutProposal:Equatable {
    let source,master:String
    let spans:[CutSpan]
    let coverage,score,withheld:Double
    let timecodeGap:Double?
    var offsets:[Double] {spans.map{$0.master-$0.source.lowerBound}}
    init(_ map:CutMap,source:String,master:String,duration:Double) {
        self.source=source;self.master=master
        let edges=Set(map.segments.flatMap{[$0.sourceStart,$0.sourceEnd]}).sorted()
        var spans=[CutSpan](),owners=[Int](),withheld=0.0,weighted=0.0
        for (a,b) in zip(edges,edges.dropFirst()) where b>a {
            let mid=(a+b)/2,hits=map.segments.indices.filter{map.segments[$0].sourceStart<=mid && mid<map.segments[$0].sourceEnd}
            if hits.count>1 {withheld+=b-a}
            guard hits.count==1,let i=hits.first else {continue}
            let seg=map.segments[i],from=a+seg.offset(at:a),to=b+seg.offset(at:b)
            weighted+=seg.score*(b-a)
            if owners.last==i,let last=spans.last,last.source.upperBound==a {
                let start=last.source.lowerBound
                spans[spans.count-1]=CutSpan(source:start...b,master:last.master,rate:(to-last.master)/(b-start))
            } else {
                spans.append(CutSpan(source:a...b,master:from,rate:(to-from)/(b-a)));owners.append(i)
            }
        }
        self.spans=spans
        let mapped=spans.map{$0.source.upperBound-$0.source.lowerBound}.reduce(0,+)
        coverage=duration>0 ? min(1,mapped/duration) : 0
        score=mapped>0 ? weighted/mapped : 0
        self.withheld=withheld
        timecodeGap=map.sourceTimecode.flatMap{s in map.masterTimecode.map{m in
            map.segments.map{abs($0.offset(at:$0.sourceStart)-(m-s))}.max() ?? abs(m-s)}}
    }
    func mapping(confirmedBy:String,at:Date,picture:Bool)->CutMapping? {
        spans.isEmpty ? nil : CutMapping(source:source,master:master,spans:spans,confirmedBy:confirmedBy,confirmed:at,picture:picture)
    }
}
