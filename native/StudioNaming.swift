#if os(macOS)
import SwiftUI

struct NameCard:View {
    @ObservedObject var studio:Studio
    let code:String
    let close:()->Void
    @State var study:String
    @State var words:String
    @State private var problem=""
    @FocusState private var first:Bool
    init(studio:Studio,code:String,hint:String,words:String?=nil,close:@escaping ()->Void) {
        self.studio=studio;self.code=code;self.close=close
        _study=State(initialValue:hint)
        _words=State(initialValue:words ?? studio.library?.catalog.names?[code] ?? "")
    }
    private var catalog:AudienceCatalog {studio.library?.catalog ?? AudienceCatalog()}
    var body:some View {
        let kind=catalog.kind(code) ?? .cut,known=catalog.knownStudies(code),blank=words.trimmingCharacters(in:.whitespaces).isEmpty
        let found=blank ? nil:catalog.recognise(code,words,study:study)
        VStack(alignment:.leading,spacing:14) {
            Text("Name this \(kind.rawValue.lowercased())").font(.system(size:22,weight:.medium,design:.serif))
            Text("Results travel with codes in place of names. This one is \(code.prefix(8)).").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if kind != .study {
                if let one=known.first {Text("Study: \(one)").foregroundStyle(mint)}
                else {field("Study code",text:$study)}
            }
            field("\(kind.rawValue) code",text:$words).focused($first)
            Group {
                if blank {Text("Type the words used on the screening device to confirm the match. Any other name works too, and is marked as your own.").foregroundStyle(.secondary)}
                else if let found {Label("Confirmed. The screening device used “\(found)”.",systemImage:"checkmark.seal.fill").foregroundStyle(mint)}
                else if kind != .study && known.isEmpty && study.trimmingCharacters(in:.whitespaces).isEmpty {
                    Label("Add the study code to confirm this name. Without it, it is saved as your studio's own.",systemImage:"pencil").foregroundStyle(gold)
                }
                else {Label("Not the device's own words, so it is saved as your studio's name for this \(kind.rawValue.lowercased()).",systemImage:"pencil").foregroundStyle(gold)}
            }.font(.callout).fixedSize(horizontal:false,vertical:true)
            if !problem.isEmpty {Text(problem).font(.callout).foregroundStyle(gold)}
            HStack {
                if catalog.names?[code] != nil {Button("Remove name"){save("")}}
                Spacer()
                Button("Cancel",action:close).keyboardShortcut(.cancelAction)
                Button("Save"){save(words)}.buttonStyle(LeadButton()).keyboardShortcut(.defaultAction).disabled(blank)
            }
        }.padding(22).frame(width:380).background(paper).onAppear{first=true}
    }
    private func field(_ title:String,text:Binding<String>)->some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.callout)
            TextField("As typed on the screening device",text:text).textFieldStyle(.roundedBorder).autocorrectionDisabled().accessibilityLabel(title)
        }
    }
    private func save(_ text:String) {
        switch studio.name(code,text,study:study) {
        case .taken?:problem="Another one already has this name."
        case nil:problem="The name was not saved."
        default:close()
        }
    }
}

extension StudioView {
    func nameButton(_ code:String,_ title:String?=nil)->some View {
        Button {naming=code} label:{
            if let title {Label(title,systemImage:"pencil")} else {Image(systemName:"pencil")}
        }.buttonStyle(.borderless).foregroundStyle(coral).accessibilityLabel("Name \(studio.label(code))").help("Name \(studio.label(code))")
            .popover(isPresented:Binding(get:{naming==code},set:{if !$0,naming==code {naming=nil}})) {
                NameCard(studio:studio,code:code,hint:grantStudy){naming=nil}
            }
    }
    @ViewBuilder func nameLine(_ code:String,_ kind:String)->some View {
        let catalog=studio.library?.catalog
        if catalog?.names?[code]==nil {
            if DeliveryWriter.hex(code,32) {nameButton(code,"Name this \(kind)…")}
        } else {
            HStack(spacing:6) {
                if catalog?.confirmed(code)==true {Label("Matches the screening device",systemImage:"checkmark.seal.fill").foregroundStyle(mint)}
                else {Text("Your studio's own name").foregroundStyle(.secondary)}
                Spacer(minLength:0)
                nameButton(code)
            }.font(.caption)
        }
    }
}

extension Studio {
    func line(_ receipt:AudienceReceipt)->String {
        func day(_ d:Date)->String {d.formatted(date:.abbreviated,time:.shortened)}
        switch receipt.standing {
        case .active(let p):return [label(p.cut),label(p.site),day(p.made)].joined(separator:" · ")
        case .stored:return "imported "+day(receipt.received)+" · its file is damaged"
        case .withdrawn(let d):return "withdrawn "+day(d)+". It cannot be imported again."
        case .expired(let d):return "removed "+day(d)+", when its keep period ended."
        }
    }
}

struct SessionFinder:View {
    @ObservedObject var studio:Studio
    @State var typed=""
    let withdraw:(UUID)->Void
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("WITHDRAW A SESSION").labelStyle()
            Text("Type the 8-character code from the guest’s receipt.")
            TextField("Code, for example 1234ABCD",text:$typed).textFieldStyle(.roundedBorder).autocorrectionDisabled().frame(maxWidth:300)
            if Studio.sessionKey(typed).count>=8 {
                let found=studio.find(typed)
                if found.isEmpty {Text("No imported session has this code. Check it against the operator’s list. If its results are not here yet, import them first.").foregroundStyle(gold).fixedSize(horizontal:false,vertical:true)}
                ForEach(found,id:\.id) {receipt in
                    HStack {
                        Text(receipt.id.code+" · "+studio.line(receipt)).monospacedDigit().fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        if receipt.standing.held {Button("Withdraw…",role:.destructive){withdraw(receipt.id)}}
                    }
                }
            }
        }.panel()
    }
}
#endif
