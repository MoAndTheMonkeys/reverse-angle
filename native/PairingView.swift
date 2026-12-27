import SwiftUI
import UniformTypeIdentifiers

@MainActor final class PairingDesk:ObservableObject {
    let role:DeviceRole
    @Published private(set) var enrollment:Enrollment?
    @Published private(set) var candidate:PeerCandidate?
    @Published var problem:String?
    @Published var notice:String?
    private let load:() throws -> Enrollment

    init(_ role:DeviceRole,load:(() throws -> Enrollment)?=nil) {
        self.role=role
        self.load=load ?? {try Enrollment.standard(role)}
    }

    static func resumed(_ role:DeviceRole)->PairingDesk {
        let desk=PairingDesk(role)
        if FileManager.default.fileExists(atPath:Enrollment.standardBook(role).path) {desk.prepare()}
        return desk
    }

    @discardableResult
    func prepare()->Enrollment? {
        if let enrollment {return enrollment}
        do {enrollment=try load()} catch {problem=Self.reason(error)}
        return enrollment
    }

    var peers:[Peer] {(enrollment?.peers ?? []).sorted{$0.confirmed>$1.confirmed}}
    var partners:[Peer] {peers.filter{$0.role != role}}
    var granted:Bool {(enrollment?.studies ?? []).contains{$0.senders.contains{$0.expires>Date()}}}

    func export(to folder:URL) {
        guard let enrollment=prepare() else{return}
        do {
            let file=try enrollment.export(to:folder)
            problem=nil
            notice="Saved \(file.lastPathComponent) in \(folder.lastPathComponent)."
        } catch {problem=Self.reason(error)}
    }
    func inspect(_ url:URL) {
        guard let enrollment=prepare() else{return}
        do {candidate=try enrollment.inspect(url);problem=nil;notice=nil}
        catch {candidate=nil;problem=Self.reason(error)}
    }

    func confirm(_ typed:String)->Bool {
        guard let candidate else{return false}
        guard edit({try $0.confirm(candidate,code:typed)}) else{return false}
        self.candidate=nil
        notice="Paired with the \(candidate.role.label.lowercased()) \(Self.short(candidate.id))."
        return true
    }

    func cancel() {candidate=nil;problem=nil}

    func revoke(_ peer:String) {
        if edit({try $0.revoke(peer:peer)}) {notice="Pairing removed. Its study assignments and grants were withdrawn."}
    }

    func studio(for study:String)->Peer? {
        guard let enrollment,let peer=enrollment.grant(study:study)?.destination else{return nil}
        return enrollment.peers.first{$0.id==peer}
    }

    func bind(study:String,to peer:String) {
        if edit({try $0.bind(study:study,destination:peer)}) {notice="Study \(study.trimmingCharacters(in:.whitespacesAndNewlines)) now goes only to studio \(Self.short(peer))."}
    }

    func grant(study:String,sender:String)->SenderGrant? {
        enrollment?.grant(study:study)?.senders.first{$0.peer==sender}
    }

    func authorize(study:String,sender:String,until:Date) {
        if edit({try $0.authorize(study:study,sender:sender,until:until)}) {notice="Sender \(Self.short(sender)) may deliver study results until \(until.formatted(date:.abbreviated,time:.shortened))."}
    }

    func withdraw(study:String,sender:String) {
        if edit({try $0.revoke(study:study,sender:sender)}) {notice="Sender \(Self.short(sender)) can no longer deliver this study."}
    }

    func route(study:String,folder:URL) throws -> DeliveryRoute {
        guard let enrollment=prepare() else{throw EnrollmentError.notBound}
        return try enrollment.route(study:study,folder:folder)
    }

    func reader()->((URL) throws -> StudioPackage)? {
        guard let enrollment=prepare(),role == .studio else{return nil}
        return {url in
            do {return try enrollment.open(url,at:Date())} catch {throw ImportRefusal(error,url:url,enrollment:enrollment)}
        }
    }

    private func edit(_ change:(inout Enrollment) throws -> Void)->Bool {
        guard var next=prepare() else{return false}
        do {try change(&next);enrollment=next;problem=nil;return true}
        catch {problem=Self.reason(error);notice=nil;return false}
    }

    static func short(_ id:String)->String {String(id.prefix(8))}

    static func reason(_ error:Error)->String {
        switch error as? EnrollmentError {
        case .malformed?: return "This is not a Reverse Angle identity file."
        case .unsupportedVersion?: return "This identity file comes from a newer version of Reverse Angle. Update this device first."
        case .ownIdentity?: return "This is this device's own identity. Import the file made on the other device."
        case .wrongRole?: return "Both devices have the same role. Pair a sender with the studio."
        case .codeMismatch?: return "The code does not match. Ask the other operator to read the code on their pairing screen again. Nothing was saved."
        case .unknownPeer?: return "That device is not paired with this one."
        case .notBound?: return "This study is not assigned to a paired studio."
        case .invalidStudy?: return "Enter a study code first."
        case .invalidExpiry?: return "Choose an end time in the future."
        case .damagedBook?: return "The saved pairings on this device failed their integrity check and were not used. Pair again."
        case .keychain(let status)?: return "This device's pairing key is unavailable (Keychain \(status)). Unlock the device and try again."
        case nil: return error.localizedDescription
        }
    }
}

struct ImportRefusal:LocalizedError {
    private struct Cover:Decodable {
        struct Header:Decodable {let study,sender,recipient:String}
        let header:Header
    }
    let reason:String
    var errorDescription:String? {reason}
    init(_ error:Error,url:URL,enrollment:Enrollment) {
        let scoped=url.startAccessingSecurityScopedResource()
        defer {if scoped {url.stopAccessingSecurityScopedResource()}}
        let size=(try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
        let cover=size>DeliveryWriter.largestFile ? nil:(try? Data(contentsOf:url)).flatMap{try? JSONDecoder().decode(Cover.self,from:$0).header}
        switch error as? DeliveryError {
        case .unsupportedVersion?:reason="Made by a newer version of Reverse Angle. Update this Mac first."
        case .unauthorized?:
            let sender=cover.flatMap{c in enrollment.peers.first{$0.id==c.sender}}
            let grant=cover.flatMap{c in enrollment.studies.first{$0.study==c.study}?.senders.first{$0.peer==c.sender}}
            if sender==nil {reason="Comes from a device that is not paired with this studio."}
            else if let grant {reason="The permission for this study ended \(grant.expires.formatted(date:.abbreviated,time:.shortened)). Extend it in Sender pairing."}
            else {reason="The device is paired but not allowed to deliver this study. Allow it in Sender pairing."}
        case nil:reason=error.localizedDescription
        default:
            if cover==nil {reason="Damaged, or not a results file."}
            else if cover?.recipient != enrollment.id {reason="Sealed for another studio."}
            else {reason="Damaged or changed after it was sealed. Ask for a new copy."}
        }
    }
}

extension DeviceRole {
    var label:String {self == .sender ? "Screening device":"Studio"}
}

struct PairingView:View {
    @ObservedObject var desk:PairingDesk
    @Binding var study:String
    @State private var exporting=false
    @State private var importing=false
    @State private var typed=""
    @State private var doomed:Peer?
    @State private var until=Date().addingTimeInterval(14*86_400)
    var studyCode:String {study.trimmingCharacters(in:.whitespacesAndNewlines)}
    var other:String {desk.role == .sender ? "studio":"screening device"}
    var body:some View {
        Form {
            if let notice=desk.notice {Section {Label(notice,systemImage:"checkmark.seal").foregroundStyle(mint)}}
            if let problem=desk.problem {Section {Label(problem,systemImage:"exclamationmark.triangle").foregroundStyle(gold)}}
            if let enrollment=desk.enrollment {
                identity(enrollment)
                add
                assignments
                paired
            } else {
                Section {
                    Text("This device has no pairing key yet, or it could not be read.").foregroundStyle(.secondary)
                    Button("Try again"){desk.prepare()}
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(desk.role == .sender ? "Studio pairing":"Sender pairing")
        .onAppear{desk.prepare()}
        .onDisappear{desk.cancel();typed=""}
        .fileImporter(isPresented:$exporting,allowedContentTypes:[.folder]) {result in
            if case .success(let folder)=result {desk.export(to:folder)}
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.item]) {result in
            typed=""
            if case .success(let url)=result {desk.inspect(url)}
        }
        .alert("Remove this pairing?",isPresented:Binding(get:{doomed != nil},set:{if !$0{doomed=nil}}),presenting:doomed) {peer in
            Button("Remove",role:.destructive){desk.revoke(peer.id);doomed=nil}
            Button("Cancel",role:.cancel){doomed=nil}
        } message:{peer in
            Text(desk.role == .sender ? "Results stop going to studio \(PairingDesk.short(peer.id)). Files already delivered stay in its folder."
                 : "Sender \(PairingDesk.short(peer.id)) loses every study grant. Its files will no longer import here.")
        }
    }
    func identity(_ enrollment:Enrollment)->some View {
        Section {
            LabeledContent("Role",value:enrollment.role.label)
            LabeledContent("Device",value:PairingDesk.short(enrollment.id))
            VStack(alignment:.leading,spacing:4) {
                Text("Pairing code").font(.caption).foregroundStyle(.secondary)
                Text(enrollment.code).font(.system(.title3,design:.monospaced)).textSelection(.enabled)
                    .lineLimit(2).minimumScaleFactor(0.6)
            }
            Button("Save identity file…"){exporting=true}
        } header:{Text("This device")} footer:{
            Text("Give the .reverseid file to the \(other) operator. Read this code to them in person or by phone, never in the same message as the file.")
        }
    }
    var add:some View {
        Section {
            if let candidate=desk.candidate {
                LabeledContent("Imported",value:candidate.role.label+" "+PairingDesk.short(candidate.id))
                TextField("Code read by the \(other) operator",text:$typed)
                    .font(.system(.body,design:.monospaced))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                ViewThatFits {
                    HStack {confirm;cancel}
                    VStack(alignment:.leading) {confirm;cancel}
                }
            } else {
                Button("Import \(other) identity…"){desk.cancel();importing=true}
            }
        } header:{Text("Pair a \(other)")} footer:{
            Text(desk.candidate == nil ? "Import the .reverseid file saved on the \(other)."
                 : "Ask the \(other) operator to read the 30-digit code on their pairing screen and type it here. Pairing saves only if it matches.")
        }
    }
    var confirm:some View {
        Button("Confirm pairing"){if desk.confirm(typed) {typed=""}}
            .disabled(typed.filter(\.isNumber).count<30)
    }
    var cancel:some View {
        Button("Cancel",role:.cancel){desk.cancel();typed=""}
    }
    @ViewBuilder var assignments:some View {
        if desk.role == .sender {studioAssignment} else {senderGrants}
    }
    var studioAssignment:some View {
        Section {
            if studyCode.isEmpty {
                Text("Enter a study code in the Study section first.").foregroundStyle(.secondary)
            } else if desk.partners.isEmpty {
                Text("Pair a studio first.").foregroundStyle(.secondary)
            } else {
                if let current=desk.studio(for:studyCode) {LabeledContent("Assigned studio",value:PairingDesk.short(current.id))}
                ForEach(desk.partners) {peer in
                    if desk.studio(for:studyCode)?.id != peer.id {
                        Button("Send study results to studio \(PairingDesk.short(peer.id))"){desk.bind(study:studyCode,to:peer.id)}
                    }
                }
            }
        } header:{Text("Study \(studyCode.isEmpty ? "":studyCode)")} footer:{
            Text("Results of this study are sealed for the assigned studio only. Then choose its delivery folder in Studio delivery.")
        }
    }
    var senderGrants:some View {
        Section {
            TextField("Study code",text:$study).autocorrectionDisabled()
            if !studyCode.isEmpty {
                DatePicker("Allow until",selection:$until,in:Date()...)
                ForEach(desk.partners) {peer in grantRow(peer)}
                if desk.partners.isEmpty {Text("Pair a screening device first.").foregroundStyle(.secondary)}
            }
        } header:{Text("Who may deliver results")} footer:{
            Text("Results import only from a paired device with an unexpired grant for their study. Withdrawing a grant stops later imports. Files already imported stay in the catalog.")
        }
    }
    func grantRow(_ peer:Peer)->some View {
        let grant=desk.grant(study:studyCode,sender:peer.id)
        let live=grant.map{$0.expires>Date()} ?? false
        return VStack(alignment:.leading,spacing:6) {
            Text("Device \(PairingDesk.short(peer.id))").font(.headline)
            Text(grant.map{(live ? "Allowed until ":"Expired ")+$0.expires.formatted(date:.abbreviated,time:.shortened)} ?? "Not allowed for this study")
                .font(.caption).foregroundStyle(live ? mint:.secondary)
            ViewThatFits {
                HStack {grantButtons(peer,grant)}
                VStack(alignment:.leading) {grantButtons(peer,grant)}
            }
        }.buttonStyle(.bordered)
    }
    @ViewBuilder func grantButtons(_ peer:Peer,_ grant:SenderGrant?)->some View {
        Button(grant == nil ? "Allow":"Extend"){desk.authorize(study:studyCode,sender:peer.id,until:until)}
        if grant != nil {Button("Withdraw",role:.destructive){desk.withdraw(study:studyCode,sender:peer.id)}}
    }
    var paired:some View {
        Section("Paired devices") {
            if desk.partners.isEmpty {Text("None yet.").foregroundStyle(.secondary)}
            ForEach(desk.partners) {peer in
                HStack {
                    VStack(alignment:.leading,spacing:2) {
                        Text(peer.role.label+" "+PairingDesk.short(peer.id))
                        Text("Confirmed "+peer.confirmed.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove",role:.destructive){doomed=peer}.buttonStyle(.bordered)
                }
            }
        }
    }
}
