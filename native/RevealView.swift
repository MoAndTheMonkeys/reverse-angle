import SwiftUI
import WebKit

enum Side:String,CaseIterable,Identifiable {
    case viewer="Viewer",developer="Developer"
    var id:Self {self}
}

// Builds one session's page in a temporary folder and removes it when the page closes.
@MainActor final class RevealDesk:ObservableObject {
    @Published private(set) var page:URL?
    @Published private(set) var problem=""
    @Published private(set) var shown:UUID?
    private var job:Task<Void,Never>?
    private let root:URL
    init(root:URL=FileManager.default.temporaryDirectory.appendingPathComponent("Reveal",isDirectory:true)) {
        self.root=root
        try? FileManager.default.removeItem(at:root)
    }
    func open(_ id:UUID,from run:Screening){
        close()
        shown=id
        guard let store=run.store else{return}
        let films=run.library,folder=root.appendingPathComponent(UUID().uuidString,isDirectory:true)
        job=Task { @MainActor [weak self] in
            await run.settled()
            let made=await Task.detached(priority:.userInitiated){ () -> Result<Void,Error> in
                do {try await Reveal.make(store.layout(id).folder,films:films,into:folder);return .success(())} catch {return .failure(error)}
            }.value
            guard let self,!Task.isCancelled else{try? FileManager.default.removeItem(at:folder);return}
            switch made {
            case .success: page=folder.appendingPathComponent("index.html")
            case .failure(let error): problem=error.localizedDescription;try? FileManager.default.removeItem(at:folder)
            }
        }
    }
    func close(){
        job?.cancel();job=nil
        if let page {try? FileManager.default.removeItem(at:page.deletingLastPathComponent())}
        page=nil;problem="";shown=nil
    }
}

#if os(iOS)
struct PageView:UIViewRepresentable {
    let page:URL
    func makeUIView(context:Context)->WKWebView {
        let setup=WKWebViewConfiguration()
        setup.allowsInlineMediaPlayback=true
        setup.mediaTypesRequiringUserActionForPlayback=[]
        let view=WKWebView(frame:.zero,configuration:setup)
        view.isOpaque=false;view.backgroundColor=UIColor(paper);view.scrollView.isScrollEnabled=false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.loadFileURL(page,allowingReadAccessTo:page.deletingLastPathComponent())
        return view
    }
    func updateUIView(_ view:WKWebView,context:Context){}
}
#else
struct PageView:NSViewRepresentable {
    let page:URL
    func makeNSView(context:Context)->WKWebView {
        let view=WKWebView()
        view.loadFileURL(page,allowingReadAccessTo:page.deletingLastPathComponent())
        return view
    }
    func updateNSView(_ view:WKWebView,context:Context){}
}
#endif

struct SideBar:View {
    @Binding var side:Side
    var home:(()->Void)?=nil
    let action:(title:String,run:()->Void)?
    var body:some View {
        HStack {
            HStack {
                if let home {ViewThatFits(in:.horizontal) {Brand(home:home);Button(action:home) {Mark(size:40)}.buttonStyle(.plain).accessibilityLabel("Reverse Angle, back to the start")}}
            }.frame(maxWidth:.infinity,alignment:.leading)
            Picker("Point of view",selection:$side){ForEach(Side.allCases){Text($0.rawValue).tag($0)}}.pickerStyle(.segmented).labelsHidden().frame(width:280)
            HStack {
                if let action {Button(action.title,action:action.run).buttonStyle(.bordered)}
            }.frame(maxWidth:.infinity,alignment:.trailing)
        }.padding(.horizontal,24).padding(.vertical,10)
    }
}

struct DeveloperView:View {
    @ObservedObject var run:Screening
    @ObservedObject var gate:OperatorGate
    @ObservedObject var desk:RevealDesk
    let begin:()->Void
    let watch:()->Void
    @State private var films=[Screening.Film]()
    var body:some View {
        if desk.shown != nil {reveal} else {start}
    }
    @ViewBuilder private var reveal:some View {
        if let page=desk.page {PageView(page:page).id(page).ignoresSafeArea(edges:.bottom)}
        else {
            VStack(spacing:18) {
                if desk.problem.isEmpty {Waiting(words:"Reading where the eyes went")}
                else {Text(desk.problem).font(.title3).foregroundStyle(gold).multilineTextAlignment(.center)}
            }.frame(maxWidth:520,maxHeight:.infinity).frame(maxWidth:.infinity).padding(34)
        }
    }
    private var start:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                HStack(spacing:20) {
                    Mark(size:112,life:.opening)
                    Text("Reverse Angle").font(.system(size:46,weight:.medium,design:.serif)).accessibilityAddTraits(.isHeader)
                }
                VStack(alignment:.leading,spacing:4) {
                    Text("FILM").labelStyle().padding(.bottom,8)
                    ForEach(films) {film in
                        Button {run.pick(film.url)} label:{
                            HStack(spacing:14) {
                                Image(systemName:run.chosen(film) ? "checkmark.circle.fill":"circle").foregroundStyle(run.chosen(film) ? coral:.secondary)
                                Text(film.name).font(.headline)
                                Spacer()
                                Text(film.scored ? "Answers known":"").font(.callout).foregroundStyle(.secondary)
                            }.padding(.vertical,11).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(run.chosen(film) ? .isSelected:[])
                    }
                }.panel()
                if !run.status.isEmpty {Text(run.status).foregroundStyle(gold).fixedSize(horizontal:false,vertical:true)}
                HStack(spacing:16) {
                    Button(action:begin){Label("Begin",systemImage:"play.fill").font(.headline).padding(.horizontal,12).padding(.vertical,5)}.primary()
                    Button("Open the guest's page",action:watch).buttonStyle(.bordered).controlSize(.large)
                }
                VStack(alignment:.leading,spacing:12) {
                    Text("RECORD ME").labelStyle()
                    ForEach(Screening.OwnChoice.allCases) {choice in
                        Toggle(isOn:Binding(get:{run.own.contains(choice)},set:{run.own(choice,$0)})) {Text(choice.rawValue).frame(maxWidth:.infinity,alignment:.leading)}.toggleStyle(.switch)
                    }
                    Text("Kept for your next test. Only for you: a guest gets their own page and chooses there.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.panel()
                VStack(alignment:.leading,spacing:4) {
                    Text("PAST RUNS").labelStyle().padding(.bottom,8)
                    if !gate.open {
                        Button("Unlock past runs"){Task{_=await gate.unlock("See past runs.")}}.buttonStyle(.bordered).controlSize(.large)
                    } else if run.history.isEmpty {Text("None yet.").foregroundStyle(.secondary)}
                    else {
                        ForEach(run.history) {past in
                            Button {desk.open(past.id,from:run)} label:{
                                HStack(spacing:14) {
                                    Text(past.made.formatted(date:.abbreviated,time:.shortened)).font(.headline)
                                    Text(past.title).foregroundStyle(.secondary).lineLimit(1)
                                    Spacer()
                                    Image(systemName:"chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
                                }.padding(.vertical,11).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.panel()
                MakerLine()
            }.frame(maxWidth:760).padding(34).frame(maxWidth:.infinity)
        }.onAppear{films=run.films()}
    }
}
