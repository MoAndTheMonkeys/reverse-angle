#if os(macOS)
import SwiftUI
import AVFoundation

@MainActor final class SceneDesk:ObservableObject {
    private struct Audience:Equatable {
        var sessions:[UUID]=[]
        var selection:AudienceSelection?
        var mappings:[CutMapping]=[]
        var stored:[FilmScene]?
        var shots:ShotList?
        var moments:[ClosedRange<Double>]=[]
    }
    @Published private(set) var progress:Double?
    @Published private(set) var shots:ShotList?
    @Published private(set) var table:SceneTable?
    @Published private(set) var stored:[FilmScene]?
    @Published private(set) var trouble:String?
    @Published var order=SceneOrder.film
    @Published var falling=true
    @Published var note:String?
    @Published private var reach:(from:Double,to:Double)?
    @Published private var histories=[String:SceneHistory]()
    var moments:[ClosedRange<Double>]=[] {didSet {if moments != oldValue {count()}}}
    private let cache:ShotCache
    private let stills=NSCache<NSNumber,CGImage>()
    private var film:(url:URL,signature:String)?
    private var generator:AVAssetImageGenerator?
    private var search:Task<Void,Never>?
    private var counting:Task<Void,Never>?
    private var sessions=[StudioPackage]()
    private var selection:AudienceSelection?
    private var catalog=AudienceCatalog()
    private var counted:Audience?
    init(catalog file:URL) {
        cache=ShotCache(folder:file.deletingLastPathComponent().appendingPathComponent("Shots"))
        stills.totalCostLimit=64<<20
    }
    var scenes:[FilmScene] {stored ?? shots?.scenes ?? []}
    var chosen:ClosedRange<Int>? {reach.flatMap{scenes.span($0.from,$0.to)}}
    var anchor:Double? {reach?.from}
    func choose(from:Double,to:Double) {reach=(from,to)}
    func unchoose() {if reach != nil {reach=nil}}
    var history:SceneHistory {film.flatMap{histories[$0.signature]} ?? SceneHistory()}
    fileprivate func record(_ change:(inout SceneHistory)->Void) {
        guard let film else {return}
        var next=history
        change(&next)
        histories[film.signature]=next
    }
    func canRegroup(_ way:Int)->Bool {stored==nil && progress==nil && shots?.regrouped(way) != nil}
    func regroup(_ way:Int) {
        guard canRegroup(way),let film,let next=shots?.regrouped(way) else {return}
        shots=next
        unchoose()
        record{$0.forgetUndone()}
        note=(try? cache.save(next,film.signature))==nil ? "This grouping could not be kept for next time.":nil
        count()
    }
    func open(_ url:URL,_ signature:String) {
        close()
        film=(url,signature)
        let maker=AVAssetImageGenerator(asset:AVURLAsset(url:url))
        maker.appliesPreferredTrackTransform=true
        maker.maximumSize=CGSize(width:400,height:400)
        maker.requestedTimeToleranceBefore=CMTime(value:1,timescale:10)
        maker.requestedTimeToleranceAfter=CMTime(value:1,timescale:10)
        generator=maker
        shots=cache.load(signature)
        if shots?.ranked == nil {find()}
    }
    func close() {
        search?.cancel();counting?.cancel()
        generator?.cancelAllCGImageGeneration()
        stills.removeAllObjects()
        film=nil;generator=nil;search=nil;progress=nil;shots=nil;table=nil;stored=nil;trouble=nil;note=nil;counted=nil;reach=nil
        order = .film
    }
    func find() {
        guard let film,progress==nil else {return}
        trouble=nil
        progress=0
        let cache=cache
        search=Task.detached(priority:.utility){[weak self] in
            do {
                let found=try await ShotFinder.find(film.url){share in Task{@MainActor in self?.advance(share,film.signature)}}
                let kept=(try? cache.save(found,film.signature)) != nil
                await self?.finish(found,film.signature,kept ? nil:"The shots were found but could not be kept. They will be searched again next time.")
            } catch is CancellationError {
            } catch {
                await self?.finish(nil,film.signature,"The shots could not be found. "+error.localizedDescription)
            }
        }
    }
    func stop() {
        search?.cancel()
        search=nil
        progress=nil
        trouble="The search was stopped."
    }
    private func advance(_ share:Double,_ signature:String) {
        guard film?.signature==signature,let progress,share>progress else {return}
        self.progress=share
    }
    private func finish(_ found:ShotList?,_ signature:String,_ message:String?) {
        guard film?.signature==signature,progress != nil else {return}
        progress=nil
        if let found {shots=found}
        trouble=message
        count()
    }
    func measure(_ sessions:[StudioPackage],_ selection:AudienceSelection?,_ catalog:AudienceCatalog?) {
        self.sessions=sessions
        self.selection=selection
        self.catalog=catalog ?? AudienceCatalog()
        let held=film.flatMap{self.catalog.scenes?[$0.signature]}
        if held != stored {stored=held;unchoose()}
        count()
    }
    private func count() {
        guard let shots,let film else {return}
        let wanted=Audience(sessions:sessions.map(\.id),selection:selection,mappings:catalog.mappings,stored:stored,shots:shots,moments:moments)
        guard wanted != counted else {return}
        counted=wanted
        counting?.cancel()
        let scenes=scenes,sessions=sessions,selection=selection,catalog=catalog,moments=moments
        counting=Task.detached(priority:.userInitiated){[weak self] in
            let made=SceneTable(scenes,shots:shots,sessions:sessions,selection:selection,moments:moments){catalog.alignment($0,master:film.signature)}
            await self?.show(made,wanted)
        }
    }
    private func show(_ made:SceneTable,_ wanted:Audience) {if counted==wanted {table=made}}
    func held(_ t:Double)->CGImage? {stills.object(forKey:NSNumber(value:t))}
    func still(_ t:Double) async->CGImage? {
        if let image=held(t) {return image}
        guard let generator,let image=try? await generator.image(at:CMTime(seconds:t,preferredTimescale:600)).image,generator===self.generator else {return nil}
        stills.setObject(image,forKey:NSNumber(value:t),cost:image.bytesPerRow*image.height)
        return image
    }
}

extension Studio {
    func rearrange(_ name:String,_ next:[FilmScene]?) {
        let before=scenes.stored
        guard next==nil ? before != nil:next != scenes.scenes else {return}
        scenes.note=nil
        arrange(next)
        if scenes.stored==next {scenes.record{$0.add(SceneEdit(name:name,before:before,after:next))}}
    }
    @discardableResult func retrace(back:Bool)->Bool {
        guard let edit=back ? scenes.history.past.last:scenes.history.future.last else {return false}
        let wanted=back ? edit.before:edit.after
        scenes.note=nil
        arrange(wanted)
        if scenes.stored==wanted {scenes.record{if back {$0.undo()} else {$0.redo()}}}
        return true
    }
}

struct UndoCatcher:NSViewRepresentable {
    let act:(Bool)->Bool
    func makeNSView(context:Context)->UndoCatcherView {UndoCatcherView()}
    func updateNSView(_ view:UndoCatcherView,context:Context) {view.act=act}
    static func dismantleNSView(_ view:UndoCatcherView,coordinator:()) {view.listen(false)}
}
final class UndoCatcherView:NSView {
    var act:(Bool)->Bool={_ in false}
    private var monitor:Any?
    override func viewDidMoveToWindow() {listen(window != nil)}
    func listen(_ on:Bool) {
        if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
        guard on else {return}
        monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) {[weak self] event in
            guard let self else {return event}
            return MainActor.assumeIsolated {self.take(event) ? nil:event}
        }
    }
    func take(_ event:NSEvent)->Bool {
        guard let window,event.window===window,window.attachedSheet==nil,KeyCatcherView.focus(in:window) != .text else {return false}
        let flags=event.modifierFlags.intersection([.command,.control,.option,.shift]),typed=event.charactersIgnoringModifiers?.lowercased().first
        // Virtual key code 6 is Z in HIToolbox/Events.h. It keeps the shortcut on a keyboard set to Hebrew or Arabic.
        guard flags==[.command] || flags==[.command,.shift],typed=="z" || typed?.isASCII==false && event.keyCode==6 else {return false}
        return act(!flags.contains(.shift))
    }
}

struct SceneStill:View {
    let desk:SceneDesk
    let time:Double
    @State private var image:CGImage?
    var body:some View {
        let shown=image ?? desk.held(time)
        return (shown==nil ? Color.white.opacity(0.06):Color.black).overlay {
            if let shown {Image(decorative:shown,scale:1).resizable().scaledToFit()}
        }.clipped().task(id:time){image=await desk.still(time)}
    }
}

struct SceneCard:View,Equatable {
    let desk:SceneDesk
    let row:SceneRow
    let still:Double
    let clock:FilmClock
    let current,chosen:Bool
    let people:Int
    let open,extend:()->Void
    private var summary:String {
        let length=String(format:"%.1f s",row.length)
        let shots="\(row.shots) \(row.shots==1 ? "shot":"shots")"
        guard row.moments>0 else {return "\(length) · \(shots)"}
        return "\(length) · \(shots) · \(row.moments) shared \(row.moments==1 ? "moment":"moments")"
    }
    static func ==(a:SceneCard,b:SceneCard)->Bool {a.row==b.row && a.still==b.still && a.clock==b.clock && a.current==b.current && a.chosen==b.chosen && a.people==b.people && a.desk===b.desk}
    var body:some View {
        Button {press(NSApp.currentEvent?.modifierFlags ?? [])} label:{
            VStack(alignment:.leading,spacing:8) {
                SceneStill(desk:desk,time:still).frame(width:224,height:126).clipShape(RoundedRectangle(cornerRadius:8))
                Text(row.title).font(.system(size:17,weight:.medium,design:.serif)).lineLimit(1)
                VStack(alignment:.leading,spacing:2) {
                    Text(clock.code(at:row.scene.start)+" to "+clock.code(at:row.end)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(summary)
                }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
                if people>0 {
                    VStack(spacing:3) {ForEach(SceneMeasure.allCases,id:\.self){figure($0)}}.font(.callout)
                    Text(row.tested(of:people)).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .padding(10).frame(width:244,alignment:.leading)
            .background(chosen ? coral.opacity(0.16):Color.white.opacity(current ? 0.12:0.04),in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(current ? coral:chosen ? coral.opacity(0.5):.clear,lineWidth:current ? 2:1))
            .contentShape(RoundedRectangle(cornerRadius:12))
        }.buttonStyle(.plain).help("Click to go to this scene. Shift-click another scene to choose every scene between them.")
        .accessibilityAddTraits(current ? .isSelected:[]).accessibilityValue(chosen ? "Chosen":"").accessibilityAction(named:"Choose scenes up to this one",extend)
    }
    func press(_ flags:NSEvent.ModifierFlags) {if flags.contains(.shift) {extend()} else {open()}}
    func figure(_ m:SceneMeasure)->some View {
        let f=row.figures[m]
        return VStack(alignment:.trailing,spacing:1) {
            HStack(spacing:6) {
                Text(m.rawValue).foregroundStyle(.secondary)
                Spacer(minLength:0)
                if let f,f.share != nil {
                    Text(f.reading)
                    if f.apart==nil {against(f.compared)}
                } else {Text(f?.reading ?? "not measured").foregroundStyle(.secondary)}
            }
            if let apart=f?.apart {
                HStack(spacing:6) {
                    Text("\(apart.viewers) in the rest too: \(Int((apart.share*100).rounded()))%").font(.caption).foregroundStyle(.secondary)
                    against(apart)
                }
            }
        }.lineLimit(1).minimumScaleFactor(0.8).monospacedDigit()
    }
    @ViewBuilder func against(_ c:SceneFigure.Compared?)->some View {
        if let c {Text("film \(Int((c.usual*100).rounded()))%").font(.caption).foregroundStyle(.secondary).frame(minWidth:44,alignment:.trailing)}
        Text(c.map{$0.points==0 ? "same":String(format:"%+d",$0.points)} ?? "").foregroundStyle((c?.points ?? 0)==0 ? Color.secondary:c!.points>0 ? gold:mint).frame(width:34,alignment:.trailing)
    }
}

struct ScenePanel:View,Equatable {
    @ObservedObject var desk:SceneDesk
    let studio:Studio
    let current,shot,back,ahead:Double?
    let clock:FilmClock
    @State private var naming:(start:Double,title:String)?
    @State private var draft=""
    @State private var clearing=false
    init(studio:Studio) {
        desk=studio.scenes;self.studio=studio;clock=studio.clock
        let t=studio.time+0.1/studio.clock.rate.value,scenes=studio.scenes.scenes
        current=scenes.index(at:t).map{scenes[$0].start}
        shot=studio.scenes.shots?.starts.last{$0<=t}
        let frame=1/studio.clock.rate.value
        back=scenes.stop(-1,from:studio.time,frame:frame,rolling:studio.player.rate != 0)
        ahead=scenes.stop(1,from:studio.time,frame:frame,rolling:false)
    }
    nonisolated static func ==(a:ScenePanel,b:ScenePanel)->Bool {a.studio===b.studio && a.current==b.current && a.shot==b.shot && a.back==b.back && a.ahead==b.ahead && a.clock==b.clock}
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("SCENES").labelStyle()
                Spacer()
                if let shots=desk.shots {
                    let history=desk.history
                    Text("\(shots.starts.count) shots · \(desk.scenes.count) scenes").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Button{_=retrace(true)} label:{Label("Undo",systemImage:"arrow.uturn.backward")}.disabled(history.past.isEmpty).help(history.past.last.map{"Undo: \($0.name) (⌘Z)"} ?? "No scene edit to undo")
                    Button{_=retrace(false)} label:{Label("Redo",systemImage:"arrow.uturn.forward")}.disabled(history.future.isEmpty).help(history.future.last.map{"Redo: \($0.name) (⇧⌘Z)"} ?? "No scene edit to redo")
                    Button{if let back {go(back)}} label:{Image(systemName:"chevron.left")}.disabled(back==nil).accessibilityLabel("Previous scene").help("Go to the start of this scene, then to the one before")
                    Button{if let ahead {go(ahead)}} label:{Image(systemName:"chevron.right")}.disabled(ahead==nil).accessibilityLabel("Next scene").help("Go to the next scene")
                }
            }
            if let progress=desk.progress {
                HStack(spacing:14) {
                    ProgressView(value:progress)
                    Text("Finding the shots, \(Int(progress*100))%").monospacedDigit()
                    Button("Stop"){desk.stop()}
                }
                Text("This runs on this Mac only. You can keep working.").font(.callout).foregroundStyle(.secondary)
            }
            if let trouble=desk.trouble {
                HStack {
                    Text(trouble).foregroundStyle(gold)
                    if desk.shots?.ranked==nil {Button("Find the shots"){desk.find()}}
                }
            }
            if let shots=desk.shots,let table=desk.table {
                if desk.stored==nil {
                    HStack(alignment:.top) {
                        Text("Suggested scenes. The app groups shots that look alike and come back to one another. Rename, merge or split them to match your film.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        Button("Fewer scenes"){regroup(-1)}.disabled(!desk.canRegroup(-1))
                        Button("More scenes"){regroup(1)}.disabled(!desk.canRegroup(1))
                    }
                } else {Text("Scenes arranged by your team.").foregroundStyle(.secondary)}
                sorting
                strip(table,shots)
                if let chosen=desk.chosen {range(chosen)}
                if let row=table.rows.first(where:{$0.id==current}) {inside(row,shots)}
                if let note=desk.note {Text(note).foregroundStyle(gold)}
                DisclosureGroup("How to read these figures"){legend(table).frame(maxWidth:.infinity,alignment:.leading).padding(.top,6)}.font(.callout)
            }
        }.panel()
        .background(UndoCatcher(act:key).frame(width:0,height:0).accessibilityHidden(true))
        .alert("Return to the suggested scenes?",isPresented:$clearing) {
            Button("Remove your scenes and names",role:.destructive){naming=nil;studio.rearrange("Return to suggestion",nil)}
            Button("Cancel",role:.cancel){}
        } message:{Text("Your scene names, merges and splits for this master are removed. Notes stay. You can undo this until you close the studio.")}
    }
    var sorting:some View {
        HStack {
            Picker("Sort by",selection:$desk.order){ForEach(SceneOrder.allCases,id:\.self){Text($0.rawValue)}}.fixedSize()
            if desk.order != .film {
                Picker("",selection:$desk.falling){Text("High to low").tag(true);Text("Low to high").tag(false)}.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Spacer()
            if desk.stored != nil {Button("Return to suggestion…"){clearing=true}}
        }
    }
    func range(_ chosen:ClosedRange<Int>)->some View {
        let scenes=desk.scenes,first=scenes[chosen.lowerBound].start,last=scenes[chosen.upperBound].start
        return HStack {
            Text("\(chosen.count) scenes chosen in film order: \(title(chosen.lowerBound)) to \(title(chosen.upperBound))").lineLimit(2)
            Spacer()
            Button("Merge \(chosen.count) scenes"){naming=nil;studio.rearrange("Merge \(chosen.count) scenes",scenes.merged(first,through:last))}.buttonStyle(LeadButton())
            Button("Clear choice"){desk.unchoose()}
        }.padding(12).background(coral.opacity(0.1),in:RoundedRectangle(cornerRadius:10))
    }
    func title(_ i:Int)->String {desk.scenes[i].name ?? "Scene \(i+1)"}
    func strip(_ table:SceneTable,_ shots:ShotList)->some View {
        let chosen=desk.chosen,people=table.viewers
        return ScrollViewReader {reader in
            ScrollView(.horizontal) {
                LazyHStack(alignment:.top,spacing:10) {
                    ForEach(table.ordered(desk.order,falling:desk.order != .film && desk.falling)) {row in
                        SceneCard(desk:desk,row:row,still:shots.still(row.scene.start),clock:clock,current:row.id==current,chosen:chosen?.contains(row.number-1)==true,people:people,open:{visit(row.scene.start)},extend:{extend(row.scene.start)}).equatable().id(row.id)
                    }
                }.padding(.bottom,12)
            }
            .frame(height:people>0 ? 312:228)
            .task {reader.scrollTo(current,anchor:.center)}
            .onChange(of:current){_,scene in withAnimation{reader.scrollTo(scene,anchor:.center)}}
            .onChange(of:desk.order){_,_ in if let first=table.ordered(desk.order,falling:desk.order != .film && desk.falling).first {reader.scrollTo(first.id,anchor:.leading)}}
        }
    }
    func inside(_ row:SceneRow,_ shots:ShotList)->some View {
        VStack(alignment:.leading,spacing:10) {
            Text("SHOTS IN "+row.title.uppercased()).labelStyle().lineLimit(1)
            ScrollView(.horizontal) {
                LazyHStack(spacing:6) {
                    ForEach(shots.starts.filter{$0>=row.scene.start && $0<row.end},id:\.self) {start in
                        Button {go(start)} label:{
                            VStack(alignment:.leading,spacing:4) {
                                SceneStill(desk:desk,time:shots.still(start)).frame(width:112,height:63).clipShape(RoundedRectangle(cornerRadius:5))
                                    .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(start==shot ? coral:.clear,lineWidth:2))
                                Text(clock.code(at:start)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(.bottom,10)
            }.frame(height:96)
            if let naming {
                HStack {
                    TextField("Name for "+naming.title,text:$draft).textFieldStyle(.roundedBorder).onSubmit(rename)
                    Button("Save name",action:rename)
                    Button("Cancel"){self.naming=nil}
                }
            } else {
                HStack {
                    Button("Rename…"){draft=row.scene.name ?? "";naming=(row.scene.start,row.title)}
                    Button("Merge with next"){studio.rearrange("Merge",desk.scenes.merged(row.scene.start))}.disabled(row.end>=shots.duration)
                    Menu("Choose a range") {
                        ForEach(Array(desk.scenes.enumerated()),id:\.element.id) {i,scene in
                            if scene.start != row.scene.start {Button((scene.start<row.scene.start ? "Back to ":"Through ")+title(i)){desk.choose(from:row.scene.start,to:scene.start)}}
                        }
                    }.fixedSize().disabled(desk.scenes.count<2).help("Choose several scenes to merge. You can also shift-click a scene above.")
                    Button("Split at playhead"){split(shots)}.help("Moves to a cut when one is within a quarter of a second.")
                }
            }
        }
    }
    func legend(_ table:SceneTable)->some View {
        VStack(alignment:.leading,spacing:6) {
            if table.viewers>0 {
                Text("Head turns and mouth changes are the share of a scene's seconds with one. Each viewer is averaged first, then the group. Film is the usual rate of the same viewers in the rest of the film, and the coloured number is the points between the two. It can be chance.")
                Text("A second counts for movement only while the face stayed visible. \(SceneTable.basis) Fewer than \(table.minimum) viewers stay suppressed. None of this shows attention, interest or emotion.")
            } else {Text("No aligned session in this view, so the scenes carry no audience figures.")}
            Text("The search finds hard cuts and fades through black. It misses dissolves, wipes, cuts inside strobe light and shots shorter than about a fifth of a second.")
        }.font(.caption).foregroundStyle(.secondary)
    }
    func go(_ start:Double) {studio.seek(start+0.25/clock.rate.value)}
    func rename() {
        if let naming {studio.rearrange("Rename",desk.scenes.renamed(naming.start,draft))}
        naming=nil
    }
    func split(_ shots:ShotList) {
        guard let next=desk.scenes.split(at:studio.time,shots:shots) else {desk.note="A scene already starts here. Move the playhead to where the new scene begins.";return}
        studio.rearrange("Split",next)
    }
    func visit(_ start:Double) {
        desk.unchoose()
        go(start)
    }
    func extend(_ start:Double) {
        let scenes=desk.scenes
        guard let anchor=desk.chosen==nil ? scenes.index(at:studio.time+0.1/clock.rate.value).map({scenes[$0].start}):desk.anchor else {return}
        desk.choose(from:anchor,to:start)
    }
    func regroup(_ way:Int) {
        desk.regroup(way)
        studio.objectWillChange.send()
    }
    func retrace(_ back:Bool)->Bool {
        naming=nil
        return studio.retrace(back:back)
    }
    func key(_ back:Bool)->Bool {
        naming=nil
        return back ? studio.undo():studio.retrace(back:false)
    }
}
#endif
