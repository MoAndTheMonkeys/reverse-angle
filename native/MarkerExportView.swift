import SwiftUI
import UniformTypeIdentifiers

struct MarkerDocument:FileDocument {
    static let edl=UTType(filenameExtension:"edl") ?? .plainText,fcpxml=UTType(filenameExtension:"fcpxml") ?? .xml
    static var readableContentTypes:[UTType] {[.commaSeparatedText,.plainText,.xml,.folder,edl,fcpxml]}
    let files:[ExportFile]
    init(_ files:[ExportFile]) {self.files=files}
    init(configuration:ReadConfiguration) throws {throw CocoaError(.fileReadUnsupportedScheme)}
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper {wrapper}
    var wrapper:FileWrapper {
        let each=files.map{FileWrapper(regularFileWithContents:Data($0.text.utf8))}
        return each.count==1 ? each[0]:FileWrapper(directoryWithFileWrappers:Dictionary(uniqueKeysWithValues:zip(files.map(\.name),each)))
    }
    func type(_ target:EditTarget)->UTType {
        guard files.count==1 else {return .folder}
        switch target {
        case .resolve:return Self.edl
        case .avid,.premiere:return .xml
        case .finalCut:return Self.fcpxml
        case .csv:return .commaSeparatedText
        case .list:return .plainText
        }
    }
    var name:String {files.count==1 ? files[0].name:"Resolve markers"}
}

struct EditExport:View {
    let clock:FilmClock
    let timing:FilmTiming?
    let chosen:Bool
    let hold:String?
    let use:(FilmClock?)->Void
    let files:(EditTarget)->[ExportFile]
    let failed:(String)->Void
    @State private var target=EditTarget.resolve
    @State private var document:MarkerDocument?
    @State private var exporting=false
    @State var steps=""
    @State var setting=false
    @State var label=""
    @State var drop=false
    @State var rate=FrameRate(24)
    @State private var refused=false
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:14) {menu;first}
                VStack(alignment:.leading,spacing:10) {menu;first}
            }
            if let hold {Text(hold).font(.callout).foregroundStyle(gold).fixedSize(horizontal:false,vertical:true)}
            if !chosen,let needs=timing?.needs {Label(needs,systemImage:"exclamationmark.triangle").font(.callout).foregroundStyle(gold)}
            if setting {editor}
            if !steps.isEmpty {Label(steps,systemImage:"arrow.turn.down.right").font(.callout).foregroundStyle(mint).textSelection(.enabled)}
        }
        .fileExporter(isPresented:$exporting,document:document,contentType:document?.type(target) ?? .plainText,defaultFilename:document?.name ?? "") {result in
            switch result {
            case .success:steps=target.steps(clock)
            case .failure(let error):failed("The file was not saved. "+error.localizedDescription)
            }
        }
        .onChange(of:clock) {steps=""}
    }
    private var menu:some View {
        Menu("Export for the edit…") {
            ForEach(EditTarget.editors) {t in Button(t.rawValue){export(t)}}
            Divider()
            ForEach(EditTarget.documents) {t in Button(t.rawValue){export(t)}}
        }.fixedSize().disabled(hold != nil || timing==nil)
    }
    private var first:some View {
        HStack(spacing:10) {
            Text(timing==nil ? "Reading the film’s timecode…":"First frame "+clock.summary).monospacedDigit().foregroundStyle(.secondary)
            Button(setting ? "Cancel":"Change…") {
                label=clock.label(0);drop=clock.drop;rate=clock.rate;refused=false
                setting.toggle()
            }.disabled(timing==nil)
        }.font(.callout)
    }
    private var editor:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("FIRST FRAME OF YOUR SEQUENCE").labelStyle()
            ViewThatFits(in:.horizontal) {
                HStack(spacing:12) {inputs}
                VStack(alignment:.leading,spacing:10) {inputs}
            }
            if refused {Text("Enter a timecode that exists at \(rate.name) fps"+(drop ? " drop-frame":"")+", such as 01:00:00:00.").font(.callout).foregroundStyle(gold)}
        }.padding(14).background(.black.opacity(0.2),in:RoundedRectangle(cornerRadius:10))
    }
    @ViewBuilder private var inputs:some View {
        TextField("01:00:00:00",text:$label).textFieldStyle(.roundedBorder).monospacedDigit().frame(width:130).onSubmit(apply)
        if timing?.rate==nil {
            Picker("Rate",selection:$rate){ForEach(FrameRate.standard,id:\.self){Text($0.name+" fps").tag($0)}}.fixedSize()
        }
        if rate.dropsAllowed {Toggle("Drop-frame",isOn:$drop).fixedSize()}
        Button("Use this",action:apply)
        if chosen,let file=timing?.file {Button("Use the file’s "+file.label(0)) {use(nil);setting=false}}
    }
    private func apply() {
        guard let next=FilmClock(rate:rate,starting:label,drop:drop && rate.dropsAllowed) else {refused=true;return}
        refused=false
        setting=false
        use(next)
    }
    private func export(_ next:EditTarget) {
        let made=files(next)
        guard !made.isEmpty else {return}
        target=next
        steps=""
        document=MarkerDocument(made)
        exporting=true
    }
}
