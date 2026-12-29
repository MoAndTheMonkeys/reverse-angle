import Foundation
import CryptoKit

// The part of the picture a viewer's eyes were on for most of the measured time of one second.
enum StudioSide:String,Codable {
    case left,middle,right,outside,unclear
    init(_ side:Report.Side) {
        switch side {
        case .left:self = .left
        case .middle:self = .middle
        case .right:self = .right
        case .edge,.outside:self = .outside
        case .between,.unseen:self = .unclear
        }
    }
    static func most(_ held:[StudioSide:Double],of span:Double)->StudioSide? {
        let total=held.values.reduce(0,+)
        guard total>=span/2-1e-6,total>0 else {return nil}
        return held.first{$0.key != .unclear && $0.value>total/2+1e-6}?.key ?? .unclear
    }
}
struct StudioBin:Codable {
    var second:Int
    var span:Double
    var on:Double
    var outside:Double
    var unknown:Double
    var face:Double
    var x:Double?
    var y:Double?
    // An older studio refuses a package that carries it.
    var side:StudioSide?
    var headTurn:Bool
    var mouthChange:Bool
    var movementTested:Bool?
    init(second:Int,span:Double,on:Double=0,outside:Double=0,unknown:Double=0,face:Double=0,
         x:Double?=nil,y:Double?=nil,side:StudioSide?=nil,headTurn:Bool=false,mouthChange:Bool=false,movementTested:Bool?=nil) {
        self.second=second;self.span=span;self.on=on;self.outside=outside;self.unknown=unknown
        self.face=face;self.x=x;self.y=y;self.side=side;self.headTurn=headTurn;self.mouthChange=mouthChange;self.movementTested=movementTested
    }
}

enum StudioRetention:Codable,Equatable {
    case indefinite
    case guest(until:Date)
    func admits(_ now:Date)->Bool {
        guard case .guest(let until)=self else{return true}
        return until>now
    }
}

struct StudioPackage:Codable,Identifiable {
    var id:UUID
    var study:String
    var cut:String
    var site:String
    var participant:String?
    var made:Date
    var duration:Double
    var complete:Bool
    var signature:String?
    var fingerprint:FilmFingerprint?
    var bins:[StudioBin]
    var retention:StudioRetention?
    init(id:UUID,study:String,cut:String,site:String,participant:String?=nil,made:Date,duration:Double,
         complete:Bool=false,signature:String?=nil,bins:[StudioBin]=[],retention:StudioRetention?=nil) {
        self.id=id;self.study=study;self.cut=cut;self.site=site;self.participant=participant
        self.made=made;self.duration=duration;self.complete=complete;self.signature=signature;self.bins=bins
        self.retention=retention
    }
}

struct DeliveryReceipt:Codable {
    var format=DeliveryWriter.receiptFormat
    var version=DeliveryWriter.version
    var session:UUID
    var file:String
    var bytes:Int
    var sha256:String
    var received:Date
}

enum DeliveryError:Error,Equatable {
    case notConsented, invalidReport, missingIdentifier(String)
    case malformed, unsupportedVersion, integrity, invalidPackage(String)
    case conflict, unapprovedDestination, unauthenticated, unauthorized, expired
}

struct SealedHeader:Codable,Equatable {
    var format=DeliveryWriter.sealedFormat
    var version=DeliveryWriter.version
    var session:UUID
    var study:String
    var sender:String
    var recipient:String
    var package:String
    var key:Data
}

enum Canonical {
    static func encode<T:Encodable>(_ value:T) throws -> Data {
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        encoder.dataEncodingStrategy = .base64
        return try encoder.encode(value)
    }

    static func decode<T:Codable>(_ type:T.Type,_ data:Data) -> T? {
        let decoder=JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.dataDecodingStrategy = .base64
        guard let value=try? decoder.decode(T.self,from:data),(try? encode(value))==data else{return nil}
        return value
    }
}

enum DeliveryWriter {
    static let format="reverse-angle.studio-package"
    static let receiptFormat="reverse-angle.delivery-receipt"
    static let sealedFormat="reverse-angle.sealed-package"
    static let suite=HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly
    static let sealInfo=Data("reverse-angle.sealed-package/v1".utf8)
    static let version=1
    static let name="delivery.reverse"
    static let receiptName="delivery.receipt"
    static let longestFilm=86_400.0
    static let largestFile=64<<20
    static let longestKeep=91*86_400.0+longestFilm

    private struct Sealed:Codable {
        var header:SealedHeader
        var box:Data
        var signature:Data
    }

    private struct Envelope:Codable {
        var format:String
        var version:Int
        var sha256:String
        var package:StudioPackage
    }

    static func enqueue(report:Report,study:String,cut:String,site:String,participant:String,folder:URL,fingerprint:FilmFingerprint?=nil,keepUntil:Date?=nil) throws {
        guard report.camera != "Off" else{throw DeliveryError.notConsented}
        var package=try StudioPackage(report:report,study:study,cut:cut,site:site,participant:participant)
        package.fingerprint=fingerprint
        package.retention=keepUntil.map{.guest(until:Date(timeIntervalSince1970:$0.timeIntervalSince1970.rounded(.down)))} ?? .indefinite
        let data=try seal(package)
        let url=folder.appendingPathComponent(name)
        if let existing=try? Data(contentsOf:url) {
            if existing==data {return}
            if let queued=try? open(existing),queued.id != package.id {throw DeliveryError.conflict}
            if let sent=try receipt(in:folder),sent.sha256 != digest(data) {throw DeliveryError.conflict}
        }
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
        guard try Data(contentsOf:url)==data else{throw DeliveryError.integrity}
        _=try read(url)
    }

    static func read(_ url:URL) throws -> StudioPackage {
        try open(try load(url))
    }

    @discardableResult
    static func publish(folder:URL,through route:DeliveryRoute,admit:(() throws -> Void) throws -> Void = {try $0()}) throws -> DeliveryReceipt {
        let destination=route.folder
        guard destination.isFileURL else{throw DeliveryError.unapprovedDestination}
        let scoped=destination.startAccessingSecurityScopedResource()
        defer {if scoped {destination.stopAccessingSecurityScopedResource()}}
        let target=destination.standardizedFileURL.resolvingSymlinksInPath()
        var directory:ObjCBool=false
        guard FileManager.default.fileExists(atPath:target.path,isDirectory:&directory),directory.boolValue,
              target.path != folder.standardizedFileURL.resolvingSymlinksInPath().path else{throw DeliveryError.unapprovedDestination}
        let queued=try load(folder.appendingPathComponent(name))
        let package=try open(queued)
        guard package.study==route.study else{throw DeliveryError.unapprovedDestination}
        let file=package.id.uuidString.lowercased()+".reverse"
        let delivered=target.appendingPathComponent(file)
        let header=SealedHeader(session:package.id,study:package.study,sender:route.senderID,
                                recipient:route.recipientID,package:digest(queued),key:Data())
        let data:Data
        if let existing=try? Data(contentsOf:delivered),sealed(existing,matching:header,by:route.sender.publicKey) {data=existing}
        else {data=try seal(queued,header,route)}
        var proof:DeliveryReceipt?
        try admit {
            try place(data,at:delivered)
            let hash=digest(data)
            if let sent=try? receipt(in:folder),sent.session==package.id,sent.sha256==hash,sent.file==file,sent.bytes==data.count {proof=sent;return}
            let made=DeliveryReceipt(session:package.id,file:file,bytes:data.count,sha256:hash,
                                     received:Date(timeIntervalSince1970:Date().timeIntervalSince1970.rounded(.down)))
            try Canonical.encode(made).write(to:folder.appendingPathComponent(receiptName),options:.atomic)
            proof=made
        }
        guard let proof else{throw DeliveryError.unauthorized}
        return proof
    }

    @discardableResult
    static func recover(in store:SessionStore,now:Date=Date(),faults:[String]) -> [UUID] {
        let fm=FileManager.default
        return store.ids().sorted{$0.uuidString<$1.uuidString}.filter{id in
            let layout=store.layout(id)
            guard !store.active.contains(id),let manifest=try? layout.load(),manifest.stage == .complete,manifest.camera,
                  DeliveryCourier.shareable(manifest,at:now),
                  (try? read(layout.folder.appendingPathComponent(name))) == nil,
                  !fm.fileExists(atPath:layout.folder.appendingPathComponent(receiptName).path),
                  let sealed=store.receipt(id),sealed.damaged.isEmpty,
                  let report=try? store.load(id),!faults.contains(where:{report.info.contains($0)}),
                  fm.fileExists(atPath:layout.folder.path)
            else{return false}
            return (try? enqueue(report:report,study:manifest.study,cut:manifest.cut,site:manifest.site,
                                 participant:manifest.participant,folder:layout.folder,keepUntil:manifest.keepUntil)) != nil
        }
    }

    static func unseal(_ url:URL,recipient:Curve25519.KeyAgreement.PrivateKey,recipientID:String,
                       sender:(SealedHeader) throws -> Curve25519.Signing.PublicKey) throws -> StudioPackage {
        let scoped=url.startAccessingSecurityScopedResource()
        defer {if scoped {url.stopAccessingSecurityScopedResource()}}
        let data=try load(url)
        guard let file=Canonical.decode(Sealed.self,data) else{throw DeliveryError.unauthenticated}
        let header=file.header
        guard header.format==sealedFormat else{throw DeliveryError.unauthenticated}
        guard header.version==version else{throw DeliveryError.unsupportedVersion}
        guard header.recipient==recipientID else{throw DeliveryError.unauthenticated}
        let signer=try sender(header)
        let aad=try Canonical.encode(header)
        guard signer.isValidSignature(file.signature,for:aad+file.box) else{throw DeliveryError.unauthenticated}
        let plain:Data
        do {
            var opener=try HPKE.Recipient(privateKey:recipient,ciphersuite:suite,info:sealInfo,encapsulatedKey:header.key)
            plain=try opener.open(file.box,authenticating:aad)
        } catch {throw DeliveryError.unauthenticated}
        guard digest(plain)==header.package else{throw DeliveryError.unauthenticated}
        let package=try open(plain)
        guard package.id==header.session,package.study==header.study else{throw DeliveryError.unauthenticated}
        return package
    }

    private static func seal(_ queued:Data,_ header:SealedHeader,_ route:DeliveryRoute) throws -> Data {
        var sender=try HPKE.Sender(recipientKey:route.recipient,ciphersuite:suite,info:sealInfo)
        var header=header
        header.key=sender.encapsulatedKey
        let aad=try Canonical.encode(header)
        let box=try sender.seal(queued,authenticating:aad)
        let signature=try route.sender.signature(for:aad+box)
        return try Canonical.encode(Sealed(header:header,box:box,signature:signature))
    }

    private static func sealed(_ data:Data,matching expected:SealedHeader,by signer:Curve25519.Signing.PublicKey)->Bool {
        guard let file=Canonical.decode(Sealed.self,data),let aad=try? Canonical.encode(file.header) else{return false}
        var header=file.header
        header.key=expected.key
        return header==expected && signer.isValidSignature(file.signature,for:aad+file.box)
    }

    static func receipt(in folder:URL) throws -> DeliveryReceipt? {
        let url=folder.appendingPathComponent(receiptName)
        guard FileManager.default.fileExists(atPath:url.path) else{return nil}
        let proof:DeliveryReceipt=try strict(try load(url))
        guard proof.format==receiptFormat else{throw DeliveryError.malformed}
        guard proof.version==version else{throw DeliveryError.unsupportedVersion}
        guard hex(proof.sha256,64),proof.bytes>0,proof.file==proof.session.uuidString.lowercased()+".reverse"
        else{throw DeliveryError.malformed}
        return proof
    }

    static func digest(_ data:Data)->String {
        SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }

    private static func place(_ data:Data,at url:URL) throws {
        if let existing=try? Data(contentsOf:url) {
            guard existing==data else{throw DeliveryError.conflict}
            return
        }
        let partial=url.deletingLastPathComponent().appendingPathComponent("."+UUID().uuidString+".partial")
        defer {try? FileManager.default.removeItem(at:partial)}
        try data.write(to:partial)
        do {try FileManager.default.moveItem(at:partial,to:url)}
        catch {
            guard (try? Data(contentsOf:url))==data else{throw DeliveryError.conflict}
            return
        }
        guard try Data(contentsOf:url)==data else{throw DeliveryError.integrity}
    }

    private static func load(_ url:URL) throws -> Data {
        let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size>0,size<=largestFile else{throw DeliveryError.malformed}
        return try Data(contentsOf:url)
    }

    private static func seal(_ package:StudioPackage) throws -> Data {
        try validate(package)
        return try Canonical.encode(Envelope(format:format,version:version,sha256:digest(try Canonical.encode(package)),package:package))
    }

    private static func open(_ data:Data) throws -> StudioPackage {
        let envelope:Envelope=try strict(data)
        guard envelope.format==format else{throw DeliveryError.malformed}
        guard envelope.version==version else{throw DeliveryError.unsupportedVersion}
        guard envelope.sha256==digest(try Canonical.encode(envelope.package)) else{throw DeliveryError.integrity}
        try validate(envelope.package)
        return envelope.package
    }

    private static func strict<T:Codable>(_ data:Data) throws -> T {
        guard let value=Canonical.decode(T.self,data) else{throw DeliveryError.malformed}
        return value
    }

    static func hex(_ text:String,_ count:Int)->Bool {
        text.utf8.count==count && text.utf8.allSatisfy{(48...57).contains($0) || (97...102).contains($0)}
    }

    static func span(_ second:Int,_ duration:Double)->Double {
        rounded(min(1,duration-Double(second)),4)
    }

    static func rounded(_ value:Double,_ places:Double)->Double {
        let scale=pow(10,places)
        return (value*scale).rounded()/scale
    }

    private static func validate(_ p:StudioPackage) throws {
        switch p.retention {
        case .indefinite?:break
        case .guest(let until)?:
            let end=until.timeIntervalSince1970,start=p.made.timeIntervalSince1970
            guard end.isFinite,end.rounded(.down)==end,end>start,end-start<=longestKeep else{throw DeliveryError.invalidPackage("retention")}
        case nil:throw DeliveryError.invalidPackage("retention")
        }
        if let fingerprint=p.fingerprint {
            guard p.signature != nil, fingerprint.frames > 0 else{throw DeliveryError.invalidPackage("fingerprint")}
            do {try fingerprint.validate()} catch {throw DeliveryError.invalidPackage("fingerprint")}
        }
        let codes:[(String,String?,Int)]=[("study",p.study,32),("cut",p.cut,32),("site",p.site,32),
                                          ("participant",p.participant,32),("signature",p.signature,64)]
        for (field,code,length) in codes {
            if let code,!hex(code,length) {throw DeliveryError.invalidPackage(field)}
        }
        guard p.duration.isFinite,p.duration>0,p.duration<=longestFilm else{throw DeliveryError.invalidPackage("duration")}
        guard p.bins.count==Int(ceil(p.duration)) else{throw DeliveryError.invalidPackage("bins")}
        guard p.plausibleEyeTime else{throw DeliveryError.invalidPackage("eye coverage")}
        let tolerance=0.001
        for (k,b) in p.bins.enumerated() {
            let values=[b.on,b.outside,b.unknown,b.face]
            guard b.second==k,abs(b.span-span(k,p.duration))<=tolerance,
                  values.allSatisfy({$0.isFinite && $0>=0}),
                  abs(b.on+b.outside+b.unknown-b.span)<=tolerance,b.face<=b.span+tolerance,
                  (b.x==nil)==(b.y==nil),
                  [b.x,b.y].compactMap({$0}).allSatisfy({(0...1).contains($0)}),
                  b.x==nil || b.on>0 else{throw DeliveryError.invalidPackage("bin \(k)")}
        }
    }
}

final class DeliveryCourier:@unchecked Sendable {
    struct Approval:Equatable {
        let study:String
        let code:String
        let folder:URL
        let recipient:String
        let generation:Int
    }
    let store:SessionStore
    private let clock:@Sendable ()->Date
    private let lock=NSLock()
    private var live:Approval?
    private var generation=0

    init(store:SessionStore,clock:@escaping @Sendable ()->Date={Date()}) {
        self.store=store
        self.clock=clock
    }

    var approval:Approval? {lock.withLock{live}}

    @discardableResult
    func approve(_ route:DeliveryRoute,study:String) -> Approval {
        lock.withLock {
            generation+=1
            let next=Approval(study:study,code:route.study,folder:route.folder,recipient:route.recipientID,generation:generation)
            live=next
            return next
        }
    }

    func revoke() {
        lock.withLock {generation+=1;live=nil}
    }

    func reconcile(_ enrollment:Enrollment?) -> Approval? {
        guard let current=approval else{return nil}
        if let route=try? enrollment?.route(study:current.study,folder:current.folder),
           route.study==current.code,route.recipientID==current.recipient {return nil}
        return lock.withLock {
            guard live==current else{return nil}
            generation+=1
            live=nil
            return current
        }
    }

    static func shareable(_ manifest:Manifest,at now:Date) -> Bool {
        manifest.transfer && (manifest.keepUntil.map{$0>now} ?? true)
    }

    func study(_ id:UUID) -> String? {
        guard let manifest=try? store.layout(id).load(),Self.shareable(manifest,at:clock()) else{return nil}
        return manifest.study.trimmingCharacters(in:.whitespacesAndNewlines)
    }

    func destination(study:String) -> URL? {
        guard let current=approval,!study.isEmpty,current.study==study else{return nil}
        return current.folder
    }

    @discardableResult
    func send(_ id:UUID,through route:DeliveryRoute) throws -> DeliveryReceipt {
        guard let pass=approval,route.study==pass.code,route.recipientID==pass.recipient,route.folder==pass.folder
        else{throw DeliveryError.unauthorized}
        let layout=store.layout(id)
        guard let study=study(id) else{throw DeliveryError.expired}
        guard study==pass.study else{throw DeliveryError.unapprovedDestination}
        return try DeliveryWriter.publish(folder:layout.folder,through:route){place in
            try lock.withLock {
                guard live==pass else{throw DeliveryError.unauthorized}
                guard let manifest=try? layout.load(),Self.shareable(manifest,at:clock()) else{throw DeliveryError.expired}
                try place()
            }
        }
    }
}

extension StudioPackage {
    var plausibleEyeTime:Bool {
        let measured=bins.reduce(0){$0+$1.on+$1.outside}
        let span=bins.reduce(0){$0+$1.span}
        // Each transported duration is rounded to four decimals.
        return measured==0 || measured+Double(bins.count)*0.0001>=Report.minimumCoverage*span
    }

    var movementTested:[Bool] {
        bins.indices.map{k in
            if let tested=bins[k].movementTested {return tested}
            return k>=3 && (k-3...k).allSatisfy{bins[$0].second==bins[k].second-k+$0 && bins[$0].span>0 && bins[$0].face>=bins[$0].span/2}
        }
    }

    static let salt="reverse-angle/studio-package/v1"

    init(report:Report,study:String,cut:String,site:String,participant:String) throws {
        let study=try Self.identifier(study,"study")
        let cut=try Self.identifier(cut,"cut")
        let site=try Self.identifier(site,"site")
        let person=participant.trimmingCharacters(in:.whitespacesAndNewlines)
        let duration=DeliveryWriter.rounded(report.duration,3)
        guard duration.isFinite,duration>0,duration<=DeliveryWriter.longestFilm else{throw DeliveryError.invalidReport}
        self.init(id:report.id,
                  study:Self.code(study:study),
                  cut:Self.code(study:study,cut:cut),
                  site:Self.code(study:study,site:site),
                  participant:person.isEmpty ? nil:Self.code(study:study,participant:person),
                  made:Date(timeIntervalSince1970:report.made.timeIntervalSince1970.rounded(.down)),
                  duration:duration,
                  complete:report.complete,
                  signature:report.signature.flatMap{DeliveryWriter.hex($0,64) ? $0:nil},
                  bins:Self.bins(report,duration))
    }

    static func code(study:String)->String {code("study",study)}
    static func code(study:String,cut:String)->String {code("cut",study,cut)}
    static func code(study:String,site:String)->String {code("site",study,site)}
    static func code(study:String,participant:String)->String {code("participant",study,participant)}

    static func studyCode(_ raw:String) throws -> String {
        code(study:try identifier(raw,"study"))
    }

    private static func identifier(_ raw:String,_ field:String) throws -> String {
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty else{throw DeliveryError.missingIdentifier(field)}
        return value
    }

    private static func code(_ parts:String...)->String {
        let text=([salt]+parts).joined(separator:"\u{1F}")
        return SHA256.hash(data:Data(text.utf8)).prefix(16).map{String(format:"%02x",$0)}.joined()
    }

    private static func bins(_ report:Report,_ duration:Double)->[StudioBin] {
        let count=Int(ceil(duration))
        let gaze=report.gaze
        let samples=report.samples.filter{$0.t.isFinite && $0.t>=0 && $0.t<duration}.sorted{$0.t<$1.t}
        var on=[Double](repeating:0,count:count),outside=on,face=on,sumX=on,sumY=on
        var held=[[StudioSide:Double]](repeating:[:],count:count),spots=[[(Point,Double)]](repeating:[],count:count)
        var tracked=[[Sample]](repeating:[],count:count)
        for (i,s) in samples.enumerated() {
            let end=s.t+ra_sample_duration(s.t,i+1<samples.count ? samples[i+1].t:duration)
            let point=gaze ? s.point.flatMap{$0.x.isFinite && $0.y.isFinite ? $0:nil}:nil
            let side:StudioSide?=point.map{$0.inside ? StudioSide(Report.Side($0.x)):.outside} ?? (report.sides ? s.side.map{StudioSide(Report.Side($0))}:nil)
            if s.yaw != nil {tracked[min(count-1,Int(s.t))].append(s)}
            var a=s.t
            while a<end {
                let k=min(count-1,Int(a))
                let b=min(end,Double(k+1))
                if s.yaw != nil {face[k]+=b-a}
                if let side {held[k][side,default:0]+=b-a}
                if let p=point {
                    if p.inside {on[k]+=b-a;sumX[k]+=p.x*(b-a);sumY[k]+=p.y*(b-a);spots[k].append((p,b-a))}
                    else {outside[k]+=b-a}
                }
                a=b
            }
        }
        return (0..<count).map{(k:Int)->StudioBin in
            let span=DeliveryWriter.span(k,duration)
            let seen=DeliveryWriter.rounded(min(on[k],span),4)
            let away=DeliveryWriter.rounded(min(outside[k],span-seen),4)
            var bin=StudioBin(second:k,span:span,on:seen,outside:away,unknown:DeliveryWriter.rounded(max(0,span-seen-away),4),
                              face:DeliveryWriter.rounded(min(face[k],span),4))
            if seen>0 {
                let x=sumX[k]/on[k],y=sumY[k]/on[k]
                // An average between two places is a place nobody looked at.
                let near=spots[k].filter{abs($0.0.x-x)<=Report.reach.x && abs($0.0.y-y)<=Report.reach.y}.reduce(0){$0+$1.1}
                if near>on[k]/2 {
                    bin.x=DeliveryWriter.rounded(min(1,max(0,x)),3)
                    bin.y=DeliveryWriter.rounded(min(1,max(0,y)),3)
                }
            }
            bin.side=StudioSide.most(held[k],of:span)
            let prior=(max(0,k-3)..<k).map{tracked[$0]}
            let tested=k>=3 && (prior+[tracked[k]]).allSatisfy{$0.count>=5 && $0.filter{$0.mouth != nil}.count>=5}
            bin.movementTested=tested
            if tested {
                let before=prior.flatMap{$0}
                bin.headTurn=Movement.head.change(tracked[k],from:before,camera:report.camera)>=1
                bin.mouthChange=Movement.mouth.change(tracked[k],from:before,camera:report.camera)>=1
            }
            return bin
        }
    }
}
