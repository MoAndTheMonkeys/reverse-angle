#if os(macOS)
import SwiftUI
import AVKit

struct StudioWindow:View {
    @Environment(\.scenePhase) private var phase
    @StateObject private var gate=OperatorGate()
    @StateObject private var sample=SampleRoom()
    @State private var workspace:Studio?
    var body:some View {
        Group {
            if let studio=sample.studio {
                StudioView(studio:studio,leave:{sample.leave()})
            }else if gate.open,let workspace {
                StudioView(studio:workspace,pairing:.resumed(.studio),explore:{lock();sample.enter()})
            }else{
                LockedStudio(refusal:gate.refusal,progress:sample.progress,problem:sample.problem,unlock:unlock,explore:{sample.enter()},cancel:{sample.leave()})
            }
        }
        .onChange(of:phase){_,value in if value == .background {lock()}}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didHideNotification)){_ in lock()}
        .onDisappear {lock();workspace?.close();workspace=nil;sample.leave()}
    }
    private func unlock(){
        Task { @MainActor in
            guard await gate.unlock("Open the private studio review.") else{return}
            sample.leave()
            if workspace==nil {workspace=Studio()}
            workspace?.refresh()
        }
    }
    private func lock(){
        workspace?.player.pause()
        sample.studio?.player.pause()
        gate.lock()
    }
}

struct StageRoom:Equatable {
    static let gap=16.0,margin=24.0
    let film:CGSize
    let list:Double?
    init(_ size:CGSize,aspect:Double,listing:Bool) {
        let wide=max(200,size.width-2*Self.margin),tall=min(560,max(200,size.height*0.42))
        guard listing,wide>=820 else {film=CGSize(width:wide,height:tall);list=nil;return}
        let across=min(tall*aspect,wide*0.6)
        film=CGSize(width:across,height:max(across/aspect,min(tall,240)))
        list=wide-across-Self.gap
    }
}

struct StudioView:View {
    @ObservedObject var studio:Studio
    @StateObject var pairing:PairingDesk
    @StateObject var deck:Deck
    let explore:(()->Void)?
    let leave:(()->Void)?
    @State var pairingOpen=false
    @State var grantStudy=""
    @State var picking=false
    @State var forMaster=false
    @State var withdrawal:UUID?
    @State var withdrawing=false
    @State var confirmer=""
    @State var framed=false
    @State var wide=false
    @State var naming:String?
    @State var noting=false
    @State var shortcuts=false
    @State private var homeward=0
    @FocusState var noteFocus:Bool
    init(studio:Studio,pairing:@autoclosure @escaping @MainActor ()->PairingDesk=PairingDesk(.studio),explore:(()->Void)?=nil,leave:(()->Void)?=nil) {
        self.studio=studio;self.explore=explore;self.leave=leave
        _pairing=StateObject(wrappedValue:pairing())
        _deck=StateObject(wrappedValue:Deck(studio))
    }
    var body:some View {
        VStack(spacing:0) {
            if let leave {SampleBanner(leave:leave)}
            HStack(spacing:0) {
                if !wide {sidebar.frame(width:270).background(Color.black.opacity(0.25))}
                VStack(spacing:0) {
                    MessageStack(studio:studio)
                    if !studio.damage.isEmpty {DamageBar(lines:studio.damage)}
                    GeometryReader {geo in
                        let room=StageRoom(geo.size,aspect:studio.aspect,listing:listing)
                        VStack(spacing:0) {
                            if studio.master != nil {stage(room).padding(.horizontal,24).padding(.top,20).padding(.bottom,14)}
                            ScrollViewReader {page in
                                ScrollView {
                                    VStack(alignment:.leading,spacing:18) {panels(room)}.padding(.horizontal,24).padding(.top,studio.master==nil ? 24:4).padding(.bottom,24).id(Self.top)
                                }.onChange(of:homeward){withAnimation {page.scrollTo(Self.top,anchor:.top)}}
                            }
                        }
                    }
                }
            }
        }
        .background(paper)
        .transportKeys(act)
        .overlay(alignment:.topTrailing){StudioBusy(studio:studio)}
        .onChange(of:studio.timing?.steps ?? studio.clock.rate,initial:true){_,rate in deck.frames=rate}
        .sheet(isPresented:$shortcuts){ShortcutList(mark:"Write a note at the playhead",stops:"scene, moment or note",more:Self.keys)}
        .alert("Withdraw this session?",isPresented:Binding(get:{withdrawal != nil},set:{if !$0 {withdrawal=nil}}),presenting:withdrawal){id in
            Button("Withdraw permanently",role:.destructive){studio.withdraw(id)}
            Button("Cancel",role:.cancel){}
        } message:{id in
            Text("This removes session \(id.uuidString.prefix(8)) from the studio and recalculates results. The studio will reject later imports of this session. Copies saved elsewhere remain.")
        }
        .fileImporter(isPresented:$picking,allowedContentTypes:forMaster ? [.movie] : [.item],allowsMultipleSelection:!forMaster) {result in
            guard case .success(let urls)=result else {return}
            if !forMaster {studio.ingest(urls,read:pairing.reader())} else if let url=urls.first {studio.open(url)}
        }
        .sheet(isPresented:$pairingOpen,onDismiss:learnStudy) {
            NavigationStack {
                PairingView(desk:pairing,study:$grantStudy)
                    .toolbar {ToolbarItem(placement:.confirmationAction){Button("Done"){pairingOpen=false}}}
            }.frame(minWidth:560,minHeight:520)
        }
    }
    static let keys=[(keys:["⌘ =","⌘ -","⌘ 0"],meaning:"Look closer at the timeline, show more, show the whole film"),(keys:["⌘ Z","⇧ ⌘ Z"],meaning:"Undo a scene edit or a deleted note, redo a scene edit"),(keys:["⇧ ⌘ R"],meaning:"Save the report"),(keys:["⌃ ⌘ S"],meaning:"Hide or show the sidebar")]
    static let top="top"
    // The logo closes what stands open over the results and returns to the top of them. Words in a note are kept.
    func home() {
        noting=false
        withdrawing=false
        homeward+=1
    }
    var listing:Bool {studio.summary != nil && studio.role != .colorist}
    @ViewBuilder func panels(_ room:StageRoom)->some View {
        if studio.master==nil {heading;if !studio.sessions.isEmpty {filmless}}
        if withdrawing && (studio.role != .research || studio.summary==nil) {finder}
        if let summary=studio.summary {
            timeline(summary)
            if studio.matchable {relink}
            if studio.compareCut != nil {comparing}
            if listing && (studio.master==nil || room.list==nil) {moments(tight:false)}
            if studio.master != nil {ScenePanel(studio:studio).equatable().id(studio.master);NotesPanel(studio:studio)}
            if studio.role == .research {finder;individuals}
        } else {
            welcome
            if studio.master != nil {ScenePanel(studio:studio).equatable().id(studio.master);NotesPanel(studio:studio)}
        }
    }
    var finder:some View {SessionFinder(studio:studio){withdrawal=$0}}
    var sidebar:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Brand(place:"STUDIO REVIEW",home:home)
                ReportButton(studio:studio)
                if leave != nil {tour;Divider()}
                else if steps.next != nil {StepList(steps:steps,act:take)}
                if let selection=studio.selection {
                    if leave==nil && steps.next != nil {Divider()}
                    Picker("Role",selection:$studio.role){ForEach(StudioRole.allCases,id:\.self){Text($0.rawValue)}}
                    filters(selection)
                }
                if leave==nil && (studio.withdrawable || !studio.imports.past.isEmpty) {
                    Divider()
                    Text("LIBRARY").labelStyle()
                    if steps.next==nil {
                        ForEach([FirstSteps.Step.results,.film,.pair],id:\.self) {step in Button(steps.action(step)){take(step)}}
                    }
                    ImportsButton(studio:studio)
                    if studio.withdrawable && (studio.role != .research || studio.summary==nil) {Button(withdrawing ? "Close withdrawal":"Withdraw a session…"){withdrawing.toggle()}}
                }
            }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    func filters(_ selection:AudienceSelection)->some View {
        let bound=Binding(get:{studio.selection ?? selection},set:{studio.selection=$0})
        let sites=studio.sites,cuts=studio.cuts
        return VStack(alignment:.leading,spacing:12) {
            Text("SHOWING").labelStyle()
            VStack(alignment:.leading,spacing:5) {
                Picker("Cut",selection:Binding(get:{bound.wrappedValue.cut},set:{bound.wrappedValue=AudienceSelection(cut:$0)})) {
                    ForEach(cuts,id:\.self){Text(studio.label($0))}
                }
                nameLine(bound.wrappedValue.cut,"cut")
            }
            Text("STUDY").labelStyle()
            ForEach(studio.studies,id:\.self) {study in
                VStack(alignment:.leading,spacing:5) {
                    Text(studio.label(study))
                    nameLine(study,"study")
                }
            }
            Picker("Viewing",selection:bound.viewing){ForEach(Viewing.allCases,id:\.self){Text($0.rawValue)}}
            if cuts.count>1 {
                Picker("Compare with",selection:$studio.compareCut) {
                    Text("No second cut").tag(String?.none)
                    ForEach(cuts.filter{$0 != bound.wrappedValue.cut},id:\.self){Text(studio.label($0)).tag(String?.some($0))}
                }
            }
            Text("SITES").labelStyle()
            ForEach(sites,id:\.self){site in
                HStack {
                    Toggle(studio.label(site),isOn:Binding(get:{bound.wrappedValue.shows(site)},set:{bound.wrappedValue.show(site,$0,of:sites)}))
                        .disabled(bound.wrappedValue.only(site,of:sites))
                    Spacer(minLength:0)
                    if DeliveryWriter.hex(site,32) {nameButton(site)}
                }
            }
            Text("DATES").labelStyle()
            Toggle("From",isOn:Binding(get:{bound.wrappedValue.from != nil},set:{on in bound.wrappedValue.start(on:on ? studio.chosen.map(\.made).min() ?? Date() : nil)}))
            if let from=bound.wrappedValue.from {DatePicker("From",selection:Binding(get:{from},set:{bound.wrappedValue.start(on:$0)}),displayedComponents:.date).labelsHidden()}
            Toggle("Through",isOn:Binding(get:{bound.wrappedValue.through != nil},set:{on in bound.wrappedValue.end(on:on ? Date() : nil)}))
            if let through=bound.wrappedValue.through {DatePicker("Through",selection:Binding(get:{through},set:{bound.wrappedValue.end(on:$0)}),displayedComponents:.date).labelsHidden()}
        }
    }
    func learnStudy() {
        guard pairing.enrollment?.grant(study:grantStudy) != nil else {return}
        _=studio.name(StudioPackage.code(study:grantStudy.trimmingCharacters(in:.whitespacesAndNewlines)),grantStudy,study:nil)
    }
    var stops:[Double] {studio.moments.map{Double($0.start)}+(studio.reactions?.moments.map(\.cue) ?? [])+studio.scenes.scenes.map(\.start)+studio.notes.map(\.master)}
    func act(_ command:TransportCommand)->Bool {
        switch command {
        case .previous:if let t=Stops.previous(before:studio.time,in:stops,rolling:deck.playing) {studio.seek(t)}
        case .next:if let t=Stops.next(after:studio.time,in:stops) {studio.seek(t)}
        case .mark:
            guard studio.master != nil else {studio.message="Open the film first. Notes are kept on the film's own clock.";return true}
            studio.player.pause()
            noting=true
            noteFocus=true
        case .help:shortcuts=true
        case .leave:noting=false
        default:return deck.perform(command)
        }
        return true
    }
    var heading:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:12) {
                Button{wide.toggle()} label:{Image(systemName:"sidebar.left")}.buttonStyle(.borderless).foregroundStyle(.secondary).keyboardShortcut("s",modifiers:[.command,.control])
                    .accessibilityLabel(wide ? "Show the sidebar":"Hide the sidebar").help((wide ? "Show":"Hide")+" the sidebar (⌃⌘S)")
                if wide {Button(action:home) {Mark(size:40)}.buttonStyle(.plain).accessibilityLabel("Reverse Angle, back to the start").help("Back to the start")}
                Text(studio.masterName.isEmpty ? "Audience review" : studio.masterName).font(.system(size:26,weight:.medium,design:.serif)).lineLimit(1).truncationMode(.middle)
            }
            BasisLine(studio:studio)
        }
    }
    func stage(_ room:StageRoom)->some View {
        VStack(alignment:.leading,spacing:10) {
            heading
            HStack(alignment:.top,spacing:StageRoom.gap) {
                GeometryReader {geo in
                    let frame=rect(geo.size,studio.aspect)
                    ZStack {
                        Color.black
                        MovieSurface(player:studio.player)
                        if !studio.clean,let summary=studio.summary,summary.overlay,let second=summary.at(studio.time) {
                            if let cells=second.cells {heat(cells,second,frame)}
                            else if let shared=second.side {third(shared,frame)}
                        }
                    }
                }.frame(width:room.film.width,height:room.film.height).clipShape(RoundedRectangle(cornerRadius:14))
                if let wide=room.list {ScrollView {moments(tight:true)}.frame(width:wide,height:room.film.height).clipShape(RoundedRectangle(cornerRadius:14))}
            }
            transport
            if noting {quickNote}
        }
    }
    var transport:some View {
        HStack(spacing:12) {
            PlayButton(playing:deck.playing){_=deck.perform(.play)}
            Slider(value:Binding(get:{min(studio.time,max(0.01,studio.duration))},set:{studio.seek($0)}),in:0...max(0.01,studio.duration)).accessibilityLabel("Film time")
            Text(studio.clock.code(at:studio.time)).monospacedDigit()
            if let speed=deck.speed {Text(speed).font(.caption.bold()).foregroundStyle(coral).fixedSize()}
            Button{_=act(.mark)} label:{Image(systemName:"square.and.pencil")}.accessibilityLabel("Write a note here").help("Write a note here (M)")
            Button{shortcuts=true} label:{Image(systemName:"keyboard")}.accessibilityLabel("Keyboard shortcuts").help("Keyboard shortcuts (?)")
            Toggle("Clean view",isOn:$studio.clean).toggleStyle(.switch).fixedSize()
        }
    }
    var quickNote:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:10) {
                Text(studio.clock.span(studio.draftTime ?? studio.time,studio.draftEnd)).monospacedDigit().foregroundStyle(coral)
                DraftSpan(studio:studio)
                Spacer(minLength:0)
                Picker("Verdict",selection:$studio.verdict){ForEach(Verdict.allCases,id:\.self){Text($0.rawValue)}}.labelsHidden().frame(width:100)
                Button{noting=false} label:{Image(systemName:"xmark")}.buttonStyle(.borderless).accessibilityLabel("Close note").help("Close (Esc). Your words are kept.")
            }.controlSize(.small)
            HStack(spacing:10) {
                TextField("Write a note, then press Return",text:$studio.draft).textFieldStyle(.roundedBorder).focused($noteFocus).onSubmit(keepNote).onAppear{noteFocus=true;typeOn()}
                Button("Add note",action:keepNote).buttonStyle(LeadButton()).disabled(studio.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(12).background(coral.opacity(0.1),in:RoundedRectangle(cornerRadius:10))
    }
    // A field takes focus with all its text selected, so the first key would replace words already there.
    private func typeOn() {
        Task {@MainActor in
            for _ in 0..<25 {
                if let editor=NSApp.windows.lazy.compactMap({$0.firstResponder as? NSTextView}).first(where:{$0.isFieldEditor && $0.string==studio.draft}) {
                    editor.setSelectedRange(NSRange(location:(editor.string as NSString).length,length:0))
                    return
                }
                try? await Task.sleep(for:.milliseconds(20))
            }
        }
    }
    func note(_ m:SharedMoment) {
        studio.begin(m)
        openNote()
    }
    func openNote() {
        noting=true
        noteFocus=true
        typeOn()
    }
    func keepNote() {
        studio.add()
        noting = !studio.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }
    func third(_ shared:StudioSide,_ frame:CGRect)->some View {
        let w=frame.width/3,column=shared == .left ? 0.0:shared == .middle ? 1:2
        return Rectangle().fill(gold.opacity(0.28))
            .overlay(alignment:.bottom) {
                Text("Most looked here").font(.callout.bold()).foregroundStyle(.white)
                    .padding(.horizontal,8).padding(.vertical,3).background(.black.opacity(0.7),in:Capsule()).padding(.bottom,10)
            }
            .frame(width:w,height:frame.height).position(x:frame.minX+(column+0.5)*w,y:frame.midY)
            .allowsHitTesting(false).accessibilityLabel("Most of the measured viewers looked at this part: "+shared.rawValue)
    }
    func heat(_ cells:[Int],_ second:AudienceSecond,_ frame:CGRect)->some View {
        let n=AudienceSecond.grid,w=frame.width/Double(n),h=frame.height/Double(n)
        return ZStack {
            ForEach(cells.indices.filter{cells[$0]>0},id:\.self){i in
                Rectangle().fill(gold.opacity(0.65*Double(cells[i])/Double(max(1,second.measured))))
                    .overlay(Text("\(cells[i])").font(.caption2.bold()).foregroundStyle(.white))
                    .frame(width:w,height:h)
                    .position(x:frame.minX+(Double(i%n)+0.5)*w,y:frame.minY+(Double(i/n)+0.5)*h)
            }
        }.allowsHitTesting(false)
    }
}

extension AudienceSelection {
    func shows(_ site:String)->Bool {sites.isEmpty || sites.contains(site)}
    func only(_ site:String,of all:[String])->Bool {shows(site) && all.filter(shows).count==1}
    mutating func show(_ site:String,_ on:Bool,of all:[String]) {
        var next=sites.isEmpty ? Set(all) : sites
        if on {next.insert(site)} else {next.remove(site)}
        guard all.contains(where:next.contains) else {return}
        sites=all.allSatisfy(next.contains) ? [] : next
    }
    mutating func start(on day:Date?) {from=day.map{Calendar.current.startOfDay(for:$0)}}
    // Sessions carry whole seconds, so the last second of the day closes it.
    mutating func end(on day:Date?) {
        through=day.flatMap{Calendar.current.date(byAdding:.day,value:1,to:Calendar.current.startOfDay(for:$0))}?.addingTimeInterval(-1)
    }
}

extension Studio:Reel {
    var position:Double {time}
    var length:Double {duration>0 ? duration : Double(summary?.seconds.count ?? 0)}
    func cue(_ t:Double) {seek(t)}
}
#endif
