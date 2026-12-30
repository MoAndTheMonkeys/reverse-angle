import SwiftUI
import AVKit

extension Screening:Reel {
    var position:Double {elapsed}
    var length:Double {report.duration}
    func cue(_ t:Double) {seek(t)}
}

struct ReportView:View {
    @ObservedObject var run:Screening
    @StateObject private var deck:Deck
    @FocusState private var writing:Bool
    @State private var shortcuts=false
    @State private var selected:Double?
    @State private var window:ReviewWindow?
    @State private var viewerMedia=false
    @State private var track=[Double?]()
    @State private var timing:FilmTiming?
    @State private var chosen:FilmClock?
    @State private var removing:Moment?
    init(run:Screening) {
        self.run=run
        _deck=StateObject(wrappedValue:Deck(run))
    }
    private var film:Bool {run.player.currentItem != nil}
    private var report:Report {run.report}
    private var clock:FilmClock {chosen ?? timing?.clock ?? FilmClock()}
    private var current:Moment? {report.moments.first{$0.time==selected}}
    private var index:Int? {report.moments.firstIndex{$0.time==selected}}

    var body:some View {
        GeometryReader {geo in
            let beside=film && !viewerMedia && geo.size.width>=960 && !report.moments.isEmpty
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    header
                    if beside {
                        HStack(alignment:.top,spacing:18) {
                            VStack(spacing:12) {movie;transport}
                            inspector.frame(width:385)
                        }
                    }else if film {
                        if viewerMedia && geo.size.width>=960 {
                            HStack(alignment:.top,spacing:16) {
                                movie
                                ResearchReplay(run:run).frame(width:280)
                            }
                        }else{
                            movie
                            if viewerMedia {ResearchReplay(run:run)}
                        }
                    }else{
                        Label(report.streamID != nil
                            ? "Use these times in the original Frame.io share. You can review the readings here."
                            : "Choose the original movie in Operator setup to play excerpts. The timeline is available here.",
                            systemImage:"clock").foregroundStyle(.secondary).font(.callout)
                    }
                    if !beside {transport}
                    ReviewTimeline(report:report,elapsed:run.elapsed,selection:selected,track:run.showGaze && report.placed ? track:[]) {time,marker in
                        if let marker {select(marker)} else {run.seek(time)}
                    }
                    if report.moments.isEmpty {
                        empty
                    }else if beside {
                        markers
                    }else if geo.size.width>=745 {
                        HStack(alignment:.top,spacing:18) {
                            markers.frame(width:min(325,geo.size.width*0.32))
                            inspector
                        }
                    }else{
                        markers
                        inspector
                    }
                    if run.cameraActive {quality}
                    if !report.info.isEmpty {Text(report.info).font(.callout).foregroundStyle(gold)}
                    Divider()
                    exports
                }.padding(geo.size.width<600 ? 16:28).frame(maxWidth:1150).frame(maxWidth:.infinity)
            }
        }
        .background(paper)
        .transportKeys(typing:writing,act)
        .sheet(isPresented:$shortcuts){ShortcutList(mark:"Mark this time",stops:"moment")}
        .onAppear {
            if let first=report.moments.first,selected==nil {select(first,jump:!film)}
        }
        .task(id:report.id) {
            chosen=nil
            timing=nil
            let asset=run.player.currentItem?.asset
            if let asset {timing=try? await FilmTiming.read(asset)}
            if timing==nil {timing=FilmTiming()}
            deck.frames=timing!.steps
        }
        .task(id:report.id) {
            track=report.horizontalTrack
            if let manifest=try? run.store?.layout(report.id).load() {
                viewerMedia=manifest.video || manifest.audio
            }
        }
        .confirmationDialog("Remove this marker and its note?",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing=nil}}),presenting:removing) {m in
            Button("Remove marker",role:.destructive) {remove(m)}
        } message:{Text($0.note)}
    }

    private func leave() {run.edited();run.save();if !run.notesDirty {run.home()}}
    private var header:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Brand(place:"PRIVATE REVIEW",home:leave)
                Spacer()
                Button("Close",action:leave).buttonStyle(.bordered)
            }
            Text(report.title).font(.system(size:32,weight:.medium,design:.serif)).lineLimit(2)
            ViewThatFits(in:.horizontal) {
                HStack(spacing:18) {facts}
                VStack(alignment:.leading,spacing:6) {facts}
            }.font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var facts:some View {
        Label(stamp(report.duration),systemImage:"clock").monospacedDigit()
        if !report.complete {Text("Partial session").foregroundStyle(gold)}
        if run.cameraActive {
            Label(String(format:"%.1f%% face coverage",100*report.faceSeconds/max(0.01,report.duration)),systemImage:"person.crop.rectangle")
            Label("Eye tracking · "+report.eyeSummary,systemImage:report.unchecked ? "eye.trianglebadge.exclamationmark":report.placed ? "eye":"eye.slash")
                .foregroundStyle(report.unchecked ? gold:report.placed ? mint:Color.secondary)
        }else{Text("Eye tracking off")}
    }

    private var movie:some View {
        GeometryReader {geo in
            let f=rect(geo.size,report.aspect)
            ZStack {
                Color.black
                MovieSurface(player:run.player)
                if run.showGaze,report.pointed,let p=report.smoothed(run.elapsed),p.near {
                    EyeArea(at:p,unchecked:report.unchecked).frame(width:f.width,height:f.height).clipped().position(x:f.midX,y:f.midY)
                }else if run.showGaze,report.placed,!report.pointed,let x=report.smoothedSide(run.elapsed),(-Report.reach.x...1+Report.reach.x).contains(x) {
                    SideBand(x:x,unchecked:report.unchecked).frame(width:f.width,height:f.height).clipped().position(x:f.midX,y:f.midY)
                }
            }
        }.aspectRatio(report.aspect,contentMode:.fit).frame(maxHeight:360)
        .clipShape(RoundedRectangle(cornerRadius:12)).frame(maxWidth:.infinity)
    }

    @ViewBuilder private var transport:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:12) {
                if film {
                    PlayButton(playing:deck.playing){_=act(.play)}
                }
                Text(reviewTime(run.elapsed)).font(.system(.body,design:.monospaced)).foregroundStyle(coral)
                if run.showGaze,let side=report.side(at:run.elapsed) {
                    Label(side.rawValue,systemImage:"eye").font(.callout.weight(.semibold)).accessibilityLabel("Eye position: "+side.rawValue)
                }
                if let speed=deck.speed {Text(speed).font(.caption.bold()).foregroundStyle(coral)}
                Spacer()
                if film && report.placed {
                    Toggle("Eye tracking",isOn:$run.showGaze).toggleStyle(.switch).fixedSize()
                }
                Button{shortcuts=true} label:{Image(systemName:"keyboard")}.buttonStyle(.bordered).accessibilityLabel("Keyboard shortcuts").help("Keyboard shortcuts (?)")
                Button(action:mark) {Label("Mark here",systemImage:"bookmark")}.buttonStyle(.bordered).disabled(!markable).help("Mark this time (M)")
            }
            Slider(value:Binding(get:{min(run.elapsed,report.duration)},set:{run.elapsed=$0}),
                   in:0...max(0.01,report.duration),onEditingChanged:{run.scrub($0)})
                .accessibilityLabel("Film time")
        }
    }

    private var markable:Bool {report.duration>0 && run.store != nil}
    private func mark() {
        if markable,let time=run.markHere(),let m=report.moments.first(where:{$0.time==time}) {select(m,jump:false)}
    }
    private func act(_ command:TransportCommand)->Bool {
        let times=report.moments.map(\.time)
        switch command {
        case .previous:go(Stops.previous(before:run.elapsed,in:times,rolling:deck.playing))
        case .next:go(Stops.next(after:run.elapsed,in:times))
        case .mark:mark()
        case .help:shortcuts=true
        case .leave:writing=false
        default:return deck.perform(command)
        }
        return true
    }
    private func go(_ time:Double?) {
        if let time,let m=report.moments.first(where:{$0.time==time}) {select(m)}
    }

    private var markers:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("MOMENTS").labelStyle()
                Spacer()
                Text(String(report.moments.count)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:235),spacing:8)],spacing:8) {
                ForEach(report.moments) {m in
                    let active=m.time==selected
                    Button {select(m)} label:{
                        HStack(spacing:10) {
                            Text(Movement(rawValue:m.signal)==nil ? reviewTime(m.time):stamp(m.time)).font(.system(.callout,design:.monospaced)).foregroundStyle(active ? coral:.secondary)
                            Text(m.signal).font(.callout.weight(.medium))
                            Spacer(minLength:0)
                            if !m.note.isEmpty {Image(systemName:"note.text").foregroundStyle(mint)}
                        }
                        .padding(.horizontal,12).frame(minHeight:44)
                        .background(active ? coral.opacity(0.11):Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:9))
                        .overlay(RoundedRectangle(cornerRadius:9).stroke(active ? coral.opacity(0.8):Color.clear))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
                }
            }
        }
    }

    private var empty:some View {
        Label("No movement flags. Choose a time and use Mark here to add an editorial note.",systemImage:"bookmark")
            .font(.callout).foregroundStyle(.secondary).panel()
    }

    private func remove(_ m:Moment) {
        let next=index.map{$0>0 ? $0-1:0}
        guard run.removeMarker(m.time) else{return}
        if let next,report.moments.indices.contains(next) {select(report.moments[next],jump:false)} else {selected=nil;window=nil}
    }

    private func select(_ m:Moment,jump:Bool=true) {
        selected=m.time
        window=report.window(for:m)
        if jump {run.seek(m.time)}
    }

    @ViewBuilder private var inspector:some View {
        if let m=current,let i=index,let window {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text(m.signal).font(.title2.weight(.semibold))
                    Spacer()
                    Button {if i>0 {select(report.moments[i-1])}} label:{Image(systemName:"chevron.left")}
                        .disabled(i==0).accessibilityLabel("Previous moment")
                    Button {if report.moments.indices.contains(i+1) {select(report.moments[i+1])}} label:{Image(systemName:"chevron.right")}
                        .disabled(i+1>=report.moments.count).accessibilityLabel("Next moment")
                }
                HStack {
                    Text(reviewTime(window.start)+" – "+reviewTime(window.end))
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer()
                    if film {
                        Button {run.seek(window.start,resume:true,until:window.end)} label:{
                            Label("Play excerpt",systemImage:"play.fill")
                        }.buttonStyle(.bordered)
                    }
                }
                if !window.seconds.isEmpty {MovementPlot(moment:m,window:window)}
                Divider()
                Text("EDITORIAL NOTE  /  "+reviewTime(m.time)).labelStyle()
                TextField("What should the team revisit?",text:Binding(get:{
                    run.report.moments.first{$0.time==m.time}?.note ?? ""
                },set:{text in
                    if let index=run.report.moments.firstIndex(where:{$0.time==m.time}) {
                        run.report.moments[index].note=text
                        run.edited()
                    }
                }),axis:.vertical)
                    .textFieldStyle(.plain).lineLimit(2...6).padding(12)
                    .background(.black.opacity(0.25),in:RoundedRectangle(cornerRadius:8))
                    .id(m.time).focused($writing)
                HStack {
                    Text(run.notesStatus).font(.caption).foregroundStyle(run.notesDirty ? gold:mint)
                    Spacer()
                    if m.removable {
                        Button("Remove marker",role:.destructive) {if m.note.isEmpty {remove(m)} else {removing=m}}.buttonStyle(.bordered).controlSize(.large)
                    }
                    Button("Save notes"){run.save()}.buttonStyle(.bordered).controlSize(.large).disabled(!run.notesDirty || run.saving)
                }
            }.panel()
        }
    }

    private var quality:some View {
        DisclosureGroup("Measurement details") {
            VStack(alignment:.leading,spacing:8) {
                Text(report.camera)
                Text("Worst cue error as a share of picture width · Opening "+percent(report.startError)+" · Closing "+percent(report.endError))
                if report.gaze {
                    Text("On picture "+percent(report.on/report.duration)+" · Outside "+percent(report.off/report.duration)+" · Unknown "+percent(report.unknown/report.duration))
                }else if report.sides {
                    Text("Left to right error · Opening "+percent(report.startAcross)+" · Closing "+percent(report.endAcross))
                    Text("The band on the picture shows left to right only. Up and down is unknown, so a look above or below the picture cannot be told apart.")
                }
                if report.placed {Text("In tests with known places, about \(report.pointed ? "6":"8") of 10 moments fell inside the mark. Left, middle or right was correct in 6 of 7 answers. The tests had one viewer, on an iPad.")}
                Text("Movement and eye estimates cannot establish attention or emotion.")
            }.frame(maxWidth:.infinity,alignment:.leading).font(.callout).foregroundStyle(.secondary).padding(.vertical,8)
        }
    }

    private func percent(_ x:Double?)->String {x.map{String(format:"%.1f%%",$0*100)} ?? "unknown"}

    @ViewBuilder private var exports:some View {
        EditExport(clock:clock,timing:timing,chosen:chosen != nil,hold:run.saving ? "Export opens when this session is saved.":report.moments.isEmpty ? "There are no moments or notes to export yet.":nil,use:{chosen=$0},files:{target in
            run.edited();run.save()
            return run.notesDirty ? []:report.markerFiles(target,clock:clock)
        },failed:{run.message=$0})
        ExportButton(run:run).disabled(run.saving)
    }
}

// Drawn as large as the measured error, so the mark never points closer than the camera can tell.
struct EyeArea:View {
    let at:Point
    let unchecked:Bool
    static func edge(_ unchecked:Bool)->StrokeStyle {StrokeStyle(lineWidth:3,dash:unchecked ? [9,8]:[])}
    var body:some View {
        GeometryReader {geo in
            ZStack {
                Ellipse().fill(gold.opacity(0.14))
                Ellipse().stroke(gold,style:Self.edge(unchecked)).shadow(color:.black.opacity(0.8),radius:2)
            }.frame(width:2*Report.reach.x*geo.size.width,height:2*Report.reach.y*geo.size.height)
                .position(x:at.x*geo.size.width,y:at.y*geo.size.height)
        }.allowsHitTesting(false).accessibilityLabel("Eye position")
    }
}

struct SideBand:View {
    let x:Double
    let unchecked:Bool
    var body:some View {
        GeometryReader {geo in
            let half=Report.reach.x*geo.size.width,centre=x*geo.size.width
            let left=max(0,centre-half),right=min(geo.size.width,centre+half)
            ZStack(alignment:.topLeading) {
                Rectangle().fill(gold.opacity(0.22)).frame(width:right-left).offset(x:left)
                Path {p in
                    for x in [centre-half,centre+half] {p.move(to:CGPoint(x:x,y:0));p.addLine(to:CGPoint(x:x,y:geo.size.height))}
                }.stroke(gold,style:EyeArea.edge(unchecked)).shadow(color:.black.opacity(0.8),radius:2)
            }
        }.allowsHitTesting(false).accessibilityLabel("Eye position from left to right")
    }
}

private struct ReviewTimeline:View {
    let report:Report
    let elapsed:Double
    let selection:Double?
    let track:[Double?]
    let seek:(Double,Moment?)->Void
    private var span:Double {max(0.01,report.duration)}

    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(!track.isEmpty ? "EYE POSITION  /  HORIZONTAL":report.camera=="Off" ? "FILM TIME":"MOUTH MOVEMENT").labelStyle()
                Spacer()
                if !report.moments.isEmpty {Label("Markers",systemImage:"diamond.fill").font(.caption).foregroundStyle(mint)}
            }
            GeometryReader {geo in
                Canvas {ctx,size in
                    if !track.isEmpty {
                        let w=size.width/Double(track.count)
                        let mid=6+(size.height-12)/2
                        ctx.fill(Path(CGRect(x:0,y:mid,width:size.width,height:1)),with:.color(.secondary.opacity(0.35)))
                        for (i,x) in track.enumerated() {
                            guard let x else{continue}
                            let y=6+(1-x)*(size.height-12)
                            let dot=CGRect(x:(Double(i)+0.5)*w-1.65,y:y-1.65,width:3.3,height:3.3)
                            ctx.fill(Path(ellipseIn:dot),with:.color(gold))
                        }
                    }else if report.camera != "Off",let series=report.series,!series.isEmpty {
                        let w=size.width/Double(series.count)
                        for (i,v) in series.enumerated() {
                            let h=v.map{max(2,min(1,$0)*(size.height-12))} ?? size.height-12
                            let bar=CGRect(x:Double(i)*w,y:size.height-h,width:max(1,w-1),height:h)
                            ctx.fill(Path(bar),with:.color(v==nil ? Color.gray.opacity(0.35):gold))
                        }
                    }
                    for m in report.moments {
                        let x=size.width*m.time/span
                        let color=m.time==selection ? Color.white:mint
                        ctx.fill(Path(CGRect(x:x-0.75,y:8,width:1.5,height:size.height-8)),with:.color(color.opacity(0.8)))
                        var flag=Path()
                        flag.move(to:CGPoint(x:x,y:0))
                        flag.addLines([CGPoint(x:x+5,y:5),CGPoint(x:x,y:10),CGPoint(x:x-5,y:5)])
                        flag.closeSubpath()
                        ctx.fill(flag,with:.color(color))
                    }
                    ctx.fill(Path(CGRect(x:size.width*elapsed/span,y:0,width:2,height:size.height)),with:.color(.white))
                }.contentShape(Rectangle())
                .onTapGesture(coordinateSpace:.local){p in
                    let width=max(1,geo.size.width),time=span*p.x/width
                    let hit=report.moments.min{abs($0.time-time)<abs($1.time-time)}
                    seek(time,hit.flatMap{abs($0.time-time)*width/span<=6 ? $0:nil})
                }
            }.frame(height:76)
            HStack(spacing:0) {
                ForEach(0...4,id:\.self) {i in
                    if i>0 {Spacer(minLength:2)}
                    Text(stamp(span*Double(i)/4)).font(.caption.monospacedDigit())
                }
            }.foregroundStyle(.secondary)
            if !track.isEmpty {
                Text("Higher dots are farther right in the picture. Gaps mean outside the picture or unknown.")
                    .font(.caption).foregroundStyle(.secondary)
            }else if report.camera != "Off" {
                Text("Gold shows change from the viewer’s usual mouth position. Grey marks missing readings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(16).background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:14))
    }
}

private struct MovementPlot:View {
    let moment:Moment
    let window:ReviewWindow
    private var scale:Double {max(3,window.seconds.compactMap(\.change).max() ?? 0)}
    private var value:Double? {window.seconds.first{$0.time==Int(moment.time)}?.change}

    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(alignment:.bottom,spacing:4) {
                ForEach(window.seconds,id:\.time){s in
                    let selected=s.time==Int(moment.time)
                    VStack(spacing:6) {
                        if let change=s.change {
                            RoundedRectangle(cornerRadius:3)
                                .fill(selected ? mint:mint.opacity(0.37))
                                .frame(maxWidth:44).frame(height:max(2,change*68/scale))
                        }else{Text("–").foregroundStyle(.secondary)}
                        Text(String(format:"%02d:%02d",s.time/60,s.time%60)).monospacedDigit()
                            .foregroundStyle(selected ? mint:.secondary).lineLimit(1).minimumScaleFactor(0.65)
                    }.font(.caption).frame(maxWidth:.infinity)
                }
            }.frame(height:92,alignment:.bottom)
            .overlay(alignment:.top) {
                GeometryReader {geo in
                    Path {path in
                        let y=geo.size.height-68/scale
                        path.move(to:CGPoint(x:0,y:y))
                        path.addLine(to:CGPoint(x:geo.size.width,y:y))
                    }.stroke(.secondary,style:StrokeStyle(lineWidth:1,dash:[4,4]))
                }.padding(.bottom,21)
            }
            if let value {
                Text(String(format:"Change from the prior three seconds · %.2f× the review threshold (dashed line).",value))
                    .font(.caption).foregroundStyle(.secondary)
            }else{
                Text("Too few readings for a local comparison.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
