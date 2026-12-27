import Foundation

@main enum EnrollmentChecks {
    static func expectThrow<E:Error & Equatable>(_ expected:E,_ label:String,_ body:() throws -> Void) {
        do {try body();preconditionFailure("\(label) did not throw")}
        catch {precondition(error as? E==expected,"\(label) threw \(error)")}
    }

    final class MemoryVault:KeyVault {
        var items=[String:Data]()
        var refuse=Set<String>()
        func read(_ account:String) throws -> Data? {items[account]}
        func add(_ data:Data,_ account:String) throws -> Bool {
            if refuse.contains(account) {throw EnrollmentError.keychain(-25308)}
            if items[account] != nil {return false}
            items[account]=data
            return true
        }
        func remove(_ account:String) {items[account]=nil}
    }

    static func provisioning() throws {
        let vault=MemoryVault()
        let made=try DeviceKeys.provision(in:vault)
        let again=try DeviceKeys.provision(in:vault)
        precondition(again.signing.rawRepresentation==made.signing.rawRepresentation &&
                     again.agreement.rawRepresentation==made.agreement.rawRepresentation,"stored keys are reused")
        let signing=vault.items["signing"]
        vault.items["agreement"]=nil
        let healed=try DeviceKeys.provision(in:vault)
        precondition(vault.items["signing"]==signing && healed.signing.rawRepresentation==signing,"a missing agreement key never replaces the signing key")
        precondition(vault.items["agreement"]==healed.agreement.rawRepresentation)

        let empty=MemoryVault()
        empty.refuse=["agreement"]
        expectThrow(EnrollmentError.keychain(-25308),"second key refused") {_=try DeviceKeys.provision(in:empty)}
        precondition(empty.items.isEmpty,"a failed provision leaves no half identity")

        let kept=MemoryVault()
        kept.items["signing"]=signing
        kept.refuse=["agreement"]
        expectThrow(EnrollmentError.keychain(-25308),"agreement refused beside a stored signing key") {_=try DeviceKeys.provision(in:kept)}
        precondition(kept.items==["signing":signing!],"a failed provision keeps existing credentials")
    }

    static func main() throws {
        let root=URL(fileURLWithPath:CommandLine.arguments.count>1 ? CommandLine.arguments[1]:NSTemporaryDirectory())
            .appendingPathComponent("enrollment-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let exchange=root.appendingPathComponent("exchange")
        try FileManager.default.createDirectory(at:exchange,withIntermediateDirectories:true)

        let senderKeys=DeviceKeys.generate(),studioKeys=DeviceKeys.generate()
        let senderBook=root.appendingPathComponent("sender.book"),studioBook=root.appendingPathComponent("studio.book")
        var sender=try Enrollment(role:.sender,keys:senderKeys,book:senderBook)
        var studio=try Enrollment(role:.studio,keys:studioKeys,book:studioBook)
        precondition(sender.peers.isEmpty && studio.studies.isEmpty,"a new device trusts nobody")
        precondition(sender.id.count==64 && sender.id != studio.id,"identities differ")
        precondition(sender.code.split(separator:" ").count==6 && sender.code.allSatisfy{$0.isNumber || $0==" "},"code reads as six digit groups")
        let same=try Enrollment(role:.sender,keys:senderKeys,book:root.appendingPathComponent("x.book"))
        precondition(same.code==sender.code,"code is stable for a key")

        let studioCard=try studio.export(to:exchange)
        let senderCard=try sender.export(to:exchange)
        precondition(studioCard.pathExtension==PublicIdentity.fileExtension)
        let published=String(decoding:try Data(contentsOf:studioCard),as:UTF8.self)
        let privateKeys=[studioKeys.signing.rawRepresentation,studioKeys.agreement.rawRepresentation].map{$0.base64EncodedString()}
        for secret in privateKeys {precondition(!published.contains(secret),"public file carries no private key")}
        let fields=Set((try JSONSerialization.jsonObject(with:Data(published.utf8)) as! [String:Any]).keys)
        precondition(fields==["format","version","role","signing","agreement"],"public file fields are allowlisted")

        let candidate=try sender.inspect(studioCard)
        precondition(candidate.code==studio.code && candidate.role == .studio)
        precondition(sender.peers.isEmpty,"inspecting a file trusts nothing")
        expectThrow(EnrollmentError.unknownPeer,"bind before confirmation") {try sender.bind(study:"Study A",destination:studio.id)}
        expectThrow(EnrollmentError.codeMismatch,"wrong code") {try sender.confirm(candidate,code:"00000 00000 00000 00000 00000 00000")}
        expectThrow(EnrollmentError.codeMismatch,"empty code") {try sender.confirm(candidate,code:"")}
        precondition(sender.peers.isEmpty,"a failed confirmation trusts nothing")
        expectThrow(EnrollmentError.ownIdentity,"own file") {_=try sender.inspect(senderCard)}
        let twin=try Enrollment(role:.sender,keys:.generate(),book:root.appendingPathComponent("twin.book"))
        expectThrow(EnrollmentError.wrongRole,"two senders") {_=try twin.inspect(senderCard)}

        let named=exchange.appendingPathComponent("named.reverseid")
        try Data(published.replacingOccurrences(of:"\"role\"",with:"\"name\":\"Mallory\",\"role\"").utf8).write(to:named)
        expectThrow(EnrollmentError.malformed,"extra name field") {_=try sender.inspect(named)}
        let weak=exchange.appendingPathComponent("weak.reverseid")
        try Data(published.replacingOccurrences(of:"\"version\":1",with:"\"version\":2").utf8).write(to:weak)
        expectThrow(EnrollmentError.unsupportedVersion,"future version") {_=try sender.inspect(weak)}
        let huge=exchange.appendingPathComponent("huge.reverseid")
        try Data(repeating:32,count:PublicIdentity.largestFile+1).write(to:huge)
        expectThrow(EnrollmentError.malformed,"oversized file") {_=try sender.inspect(huge)}

        try sender.confirm(candidate,code:studio.code.replacingOccurrences(of:" ",with:"-"))
        try studio.confirm(try studio.inspect(senderCard),code:sender.code)
        expectThrow(EnrollmentError.wrongRole,"studio has no destination") {try studio.bind(study:"Study A",destination:sender.id)}
        expectThrow(EnrollmentError.wrongRole,"studio cannot be an authorized sender") {
            try sender.authorize(study:"Study A",sender:studio.id,until:Date().addingTimeInterval(60))
        }
        expectThrow(EnrollmentError.invalidExpiry,"expiry in the past") {
            try studio.authorize(study:"Study A",sender:sender.id,until:Date().addingTimeInterval(-1))
        }
        expectThrow(EnrollmentError.invalidStudy,"blank study") {try sender.bind(study:"  ",destination:studio.id)}

        try sender.bind(study:" Study A ",destination:studio.id)
        let until=Date().addingTimeInterval(3600)
        try studio.authorize(study:"Study A",sender:sender.id,until:until)
        let second=try Enrollment(role:.sender,keys:.generate(),book:root.appendingPathComponent("second.book"))
        try studio.confirm(try studio.inspect(try second.export(to:exchange)),code:second.code)
        try studio.authorize(study:"Study A",sender:second.id,until:until)
        precondition(studio.grant(study:"Study A")?.senders.map(\.peer)==[sender.id,second.id],"a study admits several senders")
        precondition(sender.grant(study:"Study A")?.destination==studio.id,"a study has one destination")

        let otherStudio=try Enrollment(role:.studio,keys:.generate(),book:root.appendingPathComponent("other.book"))
        try sender.confirm(try sender.inspect(try otherStudio.export(to:exchange)),code:otherStudio.code)
        try sender.bind(study:"Study A",destination:otherStudio.id)
        precondition(sender.grant(study:"Study A")?.destination==otherStudio.id && sender.studies.count==1,"rebinding replaces the destination")
        try sender.bind(study:"Study A",destination:studio.id)

        let reopened=try Enrollment(role:.studio,keys:studioKeys,book:studioBook)
        precondition(reopened.peers==studio.peers && reopened.studies==studio.studies,"trust survives restart")
        let senderAgain=try Enrollment(role:.sender,keys:senderKeys,book:senderBook)
        precondition(senderAgain.studies==sender.studies)
        expectThrow(EnrollmentError.damagedBook,"book opened with other keys") {
            _=try Enrollment(role:.studio,keys:.generate(),book:studioBook)
        }
        let forged=root.appendingPathComponent("forged.book")
        let text=String(decoding:try Data(contentsOf:studioBook),as:UTF8.self)
        let body=text.range(of:"\"book\":\"")!.upperBound
        var edited=text;edited.replaceSubrange(body..<text.index(body,offsetBy:1),with:text[body]=="e" ? "f":"e")
        try Data(edited.utf8).write(to:forged)
        expectThrow(EnrollmentError.damagedBook,"edited book") {_=try Enrollment(role:.studio,keys:studioKeys,book:forged)}

        try studio.revoke(study:"Study A",sender:second.id)
        precondition(studio.grant(study:"Study A")?.senders.map(\.peer)==[sender.id],"revoke removes one sender")
        try studio.revoke(peer:sender.id)
        precondition(studio.grant(study:"Study A")==nil && !studio.peers.contains{$0.id==sender.id},"revoking a peer drops its grants")
        expectThrow(EnrollmentError.unknownPeer,"revoked peer cannot be authorized") {
            try studio.authorize(study:"Study A",sender:sender.id,until:until)
        }
        try sender.revoke(peer:studio.id)
        expectThrow(EnrollmentError.notBound,"revoked studio has no route") {_=try sender.route(study:"Study A",folder:exchange)}
        let afterRestart=try Enrollment(role:.studio,keys:studioKeys,book:studioBook)
        precondition(!afterRestart.peers.contains{$0.id==sender.id},"revocation survives restart")
        try provisioning()
        print("ENROLLMENT_OK")
    }
}
