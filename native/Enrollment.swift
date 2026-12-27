import Foundation
import CryptoKit
import Security

enum DeviceRole:String,Codable {
    case sender, studio
}

enum EnrollmentError:Error,Equatable {
    case malformed, unsupportedVersion, ownIdentity, wrongRole, codeMismatch
    case unknownPeer, notBound, invalidStudy, invalidExpiry, damagedBook, keychain(Int32)
}

struct DeviceKeys {
    let signing:Curve25519.Signing.PrivateKey
    let agreement:Curve25519.KeyAgreement.PrivateKey

    static func generate()->DeviceKeys {
        DeviceKeys(signing:.init(),agreement:.init())
    }

    static func keychain(_ role:DeviceRole) throws -> DeviceKeys {
        try provision(in:Keychain(service:"com.moandthemonkeys.reverseangle.enrollment."+role.rawValue))
    }

    static func provision(in vault:KeyVault) throws -> DeviceKeys {
        let fresh=generate()
        var added=[String]()
        do {
            let signing=try slot(vault,"signing",fresh.signing.rawRepresentation,&added)
            let agreement=try slot(vault,"agreement",fresh.agreement.rawRepresentation,&added)
            return DeviceKeys(signing:try .init(rawRepresentation:signing),agreement:try .init(rawRepresentation:agreement))
        } catch {
            for account in added {vault.remove(account)}
            throw error
        }
    }

    private static func slot(_ vault:KeyVault,_ account:String,_ candidate:Data,_ added:inout [String]) throws -> Data {
        if let kept=try vault.read(account) {return kept}
        if try vault.add(candidate,account) {
            added.append(account)
            return candidate
        }
        guard let raced=try vault.read(account) else{throw EnrollmentError.keychain(errSecDuplicateItem)}
        return raced
    }
}

protocol KeyVault {
    func read(_ account:String) throws -> Data?
    func add(_ data:Data,_ account:String) throws -> Bool
    func remove(_ account:String)
}

struct Keychain:KeyVault {
    let service:String

    private func query(_ account:String)->[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,
         kSecAttrAccount as String:account,kSecAttrSynchronizable as String:false]
    }

    func read(_ account:String) throws -> Data? {
        var search=query(account)
        search[kSecReturnData as String]=true
        search[kSecMatchLimit as String]=kSecMatchLimitOne
        var item:CFTypeRef?
        let status=SecItemCopyMatching(search as CFDictionary,&item)
        if status==errSecItemNotFound {return nil}
        guard status==errSecSuccess,let data=item as? Data else{throw EnrollmentError.keychain(status)}
        return data
    }

    func add(_ data:Data,_ account:String) throws -> Bool {
        var item=query(account)
        item[kSecValueData as String]=data
        item[kSecAttrAccessible as String]=kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status=SecItemAdd(item as CFDictionary,nil)
        if status==errSecDuplicateItem {return false}
        guard status==errSecSuccess else{throw EnrollmentError.keychain(status)}
        return true
    }

    func remove(_ account:String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

struct PublicIdentity:Codable,Equatable {
    var format=PublicIdentity.format
    var version=PublicIdentity.version
    var role:DeviceRole
    var signing:Data
    var agreement:Data

    static let format="reverse-angle.enrollment"
    static let version=1
    static let fileExtension="reverseid"
    static let largestFile=4096

    init(role:DeviceRole,keys:DeviceKeys) {
        self.role=role
        signing=keys.signing.publicKey.rawRepresentation
        agreement=keys.agreement.publicKey.rawRepresentation
    }

    var id:String {
        DeliveryWriter.digest(Data("\(format)/\(version)/\(role.rawValue)/".utf8)+signing+agreement)
    }

    var code:String {
        let hash=Array(SHA256.hash(data:Data(id.utf8)))
        return (0..<6).map{group in
            let value=hash[group*5..<group*5+5].reduce(UInt64(0)){$0<<8|UInt64($1)}
            return String(format:"%05llu",value%100_000)
        }.joined(separator:" ")
    }

    func signingKey() throws -> Curve25519.Signing.PublicKey {
        try Curve25519.Signing.PublicKey(rawRepresentation:signing)
    }

    func agreementKey() throws -> Curve25519.KeyAgreement.PublicKey {
        try Curve25519.KeyAgreement.PublicKey(rawRepresentation:agreement)
    }

    static func parse(_ data:Data) throws -> PublicIdentity {
        guard data.count<=largestFile,let identity=Canonical.decode(PublicIdentity.self,data)
        else{throw EnrollmentError.malformed}
        guard identity.format==format else{throw EnrollmentError.malformed}
        guard identity.version==version else{throw EnrollmentError.unsupportedVersion}
        guard (try? identity.signingKey()) != nil,(try? identity.agreementKey()) != nil else{throw EnrollmentError.malformed}
        return identity
    }
}

struct PeerCandidate:Equatable {
    let identity:PublicIdentity
    var id:String {identity.id}
    var code:String {identity.code}
    var role:DeviceRole {identity.role}
}

struct Peer:Codable,Equatable,Identifiable {
    var identity:PublicIdentity
    var confirmed:Date
    var id:String {identity.id}
    var code:String {identity.code}
    var role:DeviceRole {identity.role}
}

struct SenderGrant:Codable,Equatable {
    var peer:String
    var expires:Date
}

struct StudyGrant:Codable,Equatable {
    var study:String
    var destination:String?
    var senders:[SenderGrant]
}

struct DeliveryRoute {
    let study:String
    let folder:URL
    let sender:Curve25519.Signing.PrivateKey
    let senderID:String
    let recipient:Curve25519.KeyAgreement.PublicKey
    let recipientID:String

    fileprivate init(study:String,folder:URL,sender:Curve25519.Signing.PrivateKey,senderID:String,
                     recipient:Curve25519.KeyAgreement.PublicKey,recipientID:String) {
        self.study=study;self.folder=folder;self.sender=sender;self.senderID=senderID
        self.recipient=recipient;self.recipientID=recipientID
    }
}

struct Enrollment {
    let role:DeviceRole
    let identity:PublicIdentity
    private let keys:DeviceKeys
    private let book:URL
    private(set) var peers:[Peer]
    private(set) var studies:[StudyGrant]

    private struct Book:Codable {
        var format="reverse-angle.enrollment-book"
        var version=1
        var owner:String
        var peers:[Peer]
        var studies:[StudyGrant]
    }

    private struct SealedBook:Codable {
        var book:Data
        var mac:Data
    }

    static func standardBook(_ role:DeviceRole)->URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Reverse Angle").appendingPathComponent("Enrollment").appendingPathComponent(role.rawValue+".book")
    }
    static func standard(_ role:DeviceRole) throws -> Enrollment {
        try Enrollment(role:role,keys:try .keychain(role),book:standardBook(role))
    }

    init(role:DeviceRole,keys:DeviceKeys,book:URL) throws {
        self.role=role;self.keys=keys;self.book=book
        identity=PublicIdentity(role:role,keys:keys)
        peers=[];studies=[]
        guard FileManager.default.fileExists(atPath:book.path) else{return}
        guard let data=try? Data(contentsOf:book),let sealed=Canonical.decode(SealedBook.self,data),
              HMAC<SHA256>.isValidAuthenticationCode(sealed.mac,authenticating:sealed.book,using:bookKey),
              let saved=Canonical.decode(Book.self,sealed.book),saved.format=="reverse-angle.enrollment-book",
              saved.version==1,saved.owner==identity.id
        else{throw EnrollmentError.damagedBook}
        peers=saved.peers;studies=saved.studies
    }

    var id:String {identity.id}
    var code:String {identity.code}

    @discardableResult
    func export(to folder:URL) throws -> URL {
        let scoped=folder.startAccessingSecurityScopedResource()
        defer {if scoped {folder.stopAccessingSecurityScopedResource()}}
        let url=folder.appendingPathComponent("reverse-angle-\(role.rawValue)-\(id.prefix(8)).\(PublicIdentity.fileExtension)")
        try Canonical.encode(identity).write(to:url,options:.atomic)
        return url
    }

    func inspect(_ url:URL) throws -> PeerCandidate {
        let scoped=url.startAccessingSecurityScopedResource()
        defer {if scoped {url.stopAccessingSecurityScopedResource()}}
        let size=(try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
        guard size>0,size<=PublicIdentity.largestFile else{throw EnrollmentError.malformed}
        let identity=try PublicIdentity.parse(try Data(contentsOf:url))
        guard identity.id != id else{throw EnrollmentError.ownIdentity}
        guard identity.role != role else{throw EnrollmentError.wrongRole}
        return PeerCandidate(identity:identity)
    }

    mutating func confirm(_ candidate:PeerCandidate,code typed:String,at now:Date=Date()) throws {
        guard candidate.identity.id != id else{throw EnrollmentError.ownIdentity}
        guard candidate.role != role else{throw EnrollmentError.wrongRole}
        guard Self.digits(typed)==Self.digits(candidate.code) else{throw EnrollmentError.codeMismatch}
        var next=self
        next.peers.removeAll{$0.id==candidate.id}
        next.peers.append(Peer(identity:candidate.identity,confirmed:Self.second(now)))
        try next.save()
        self=next
    }

    mutating func revoke(peer:String) throws {
        var next=self
        next.peers.removeAll{$0.id==peer}
        next.studies=next.studies.map{grant in
            var grant=grant
            if grant.destination==peer {grant.destination=nil}
            grant.senders.removeAll{$0.peer==peer}
            return grant
        }.filter{$0.destination != nil || !$0.senders.isEmpty}
        try next.save()
        self=next
    }

    mutating func bind(study raw:String,destination peer:String) throws {
        guard role == .sender else{throw EnrollmentError.wrongRole}
        let study=try Self.study(raw)
        guard let studio=peers.first(where:{$0.id==peer}) else{throw EnrollmentError.unknownPeer}
        guard studio.role == .studio else{throw EnrollmentError.wrongRole}
        try update(study){$0.destination=peer}
    }

    mutating func authorize(study raw:String,sender peer:String,until expires:Date,at now:Date=Date()) throws {
        guard role == .studio else{throw EnrollmentError.wrongRole}
        let study=try Self.study(raw)
        guard expires>now else{throw EnrollmentError.invalidExpiry}
        guard let sender=peers.first(where:{$0.id==peer}) else{throw EnrollmentError.unknownPeer}
        guard sender.role == .sender else{throw EnrollmentError.wrongRole}
        try update(study){grant in
            grant.senders.removeAll{$0.peer==peer}
            grant.senders.append(SenderGrant(peer:peer,expires:Self.second(expires)))
        }
    }

    mutating func revoke(study raw:String,sender peer:String) throws {
        let study=try Self.study(raw)
        try update(study){$0.senders.removeAll{$0.peer==peer}}
    }

    func grant(study raw:String) -> StudyGrant? {
        guard let study=try? Self.study(raw) else{return nil}
        return studies.first{$0.study==study}
    }

    func route(study raw:String,folder:URL) throws -> DeliveryRoute {
        guard role == .sender else{throw EnrollmentError.wrongRole}
        let study=try Self.study(raw)
        guard let peer=studies.first(where:{$0.study==study})?.destination,
              let studio=peers.first(where:{$0.id==peer}),studio.role == .studio else{throw EnrollmentError.notBound}
        return DeliveryRoute(study:study,folder:folder,sender:keys.signing,senderID:id,
                             recipient:try studio.identity.agreementKey(),recipientID:studio.id)
    }

    func open(_ url:URL,at now:Date=Date()) throws -> StudioPackage {
        guard role == .studio else{throw DeliveryError.unauthorized}
        return try DeliveryWriter.unseal(url,recipient:keys.agreement,recipientID:id){header in
            guard let sender=peers.first(where:{$0.id==header.sender}),sender.role == .sender,
                  let grant=studies.first(where:{$0.study==header.study}),
                  grant.senders.contains(where:{$0.peer==header.sender && $0.expires>now})
            else{throw DeliveryError.unauthorized}
            return try sender.identity.signingKey()
        }
    }

    private mutating func update(_ study:String,_ change:(inout StudyGrant)->Void) throws {
        var next=self
        var grant=next.studies.first{$0.study==study} ?? StudyGrant(study:study,destination:nil,senders:[])
        change(&grant)
        next.studies.removeAll{$0.study==study}
        if grant.destination != nil || !grant.senders.isEmpty {next.studies.append(grant)}
        try next.save()
        self=next
    }

    private func save() throws {
        let body=try Canonical.encode(Book(owner:id,peers:peers,studies:studies))
        let mac=Data(HMAC<SHA256>.authenticationCode(for:body,using:bookKey))
        try FileManager.default.createDirectory(at:book.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Canonical.encode(SealedBook(book:body,mac:mac)).write(to:book,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }

    private var bookKey:SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial:SymmetricKey(data:keys.signing.rawRepresentation),
                               info:Data("reverse-angle.enrollment-book/v1".utf8),outputByteCount:32)
    }

    private static func study(_ raw:String) throws -> String {
        do {return try StudioPackage.studyCode(raw)} catch {throw EnrollmentError.invalidStudy}
    }

    private static func digits(_ text:String)->String {
        String(text.unicodeScalars.filter{CharacterSet.decimalDigits.contains($0) && $0.isASCII}.map(Character.init))
    }

    private static func second(_ date:Date)->Date {
        Date(timeIntervalSince1970:date.timeIntervalSince1970.rounded(.down))
    }
}
