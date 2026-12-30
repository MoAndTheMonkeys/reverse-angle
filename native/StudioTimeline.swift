#if os(macOS)
import SwiftUI

enum Lane:String {
    case mouth="Mouth changes",head="Head turns",face="Face visible",eyes="Eye position",sides="Left to right"
    var height:Double {
        switch self {case .mouth,.head:return 56;case .face:return 26;case .eyes,.sides:return 40}
    }
    var movement:Movement? {self == .mouth ? .mouth:self == .head ? .head:nil}
    func reading(_ s:AudienceSecond?,_ minimum:Int,whole:Bool=true)->String {
        guard let s,s.eligible>0 else {return "Not playing"}
        let few="Too few people"
        func moved(_ share:Double?)->String {s.count(share).map{"\($0) of \(s.tested)"} ?? (s.tested==0 ? "Not measured":few)}
        switch self {
        case .mouth:return moved(s.mouthChange)
        case .head:return moved(s.headTurn)
        case .face:return s.face.map{"\(Int(($0*100).rounded()))%"} ?? few
        case .eyes:return s.on.map{"\(Int(($0*100).rounded()))% on picture"} ?? (s.suppressed || s.measured>0 ? few:"Not measured")
        case .sides:return !whole ? "Whole audience only":s.side?.rawValue.capitalized ?? (s.sided==0 ? "Not measured":s.sided<minimum ? few:"No shared side")
        }
    }
}

struct LaneWindow:Equatable {
    static let closest=30.0
    let span:Double
    private(set) var start=0.0
    private(set) var length:Double
    init(_ span:Double) {self.span=span;length=span}
    var whole:Bool {length>=span}
    var least:Double {min(span,Self.closest)}
    func holds(_ t:Double)->Bool {t>=start && t<=start+length}
    func x(_ t:Double,_ width:Double)->Double {(t-start)/length*width}
    func time(_ x:Double,_ width:Double)->Double {min(span,max(0,start+x/max(1,width)*length))}
    mutating func show(_ wanted:Double,about t:Double) {
        let point=holds(t) ? t:start+length/2,share=(point-start)/length
        length=min(span,max(least,wanted))
        place(point-share*length)
    }
    mutating func place(_ t:Double) {start=min(span-length,max(0,t))}
    mutating func follow(_ was:Double,_ t:Double) {
        guard !holds(t),holds(was) || abs(t-was)>2 else {return}
        place(t-length*0.1)
    }
    func over(_ next:Double)->LaneWindow {
        guard next != span else {return self}
        var out=LaneWindow(next)
        guard !whole,abs(next-span)<=2 else {return out}
        out.show(length,about:0)
        out.place(start)
        return out
    }
}

struct SceneBand:View,Equatable {
    let scenes:[FilmScene]
    let window:LaneWindow
    let current:Double?
    var body:some View {
        Canvas {ctx,size in
            for (i,s) in scenes.enumerated() {
                let to=i+1<scenes.count ? scenes[i+1].start:window.span,x=max(0,window.x(s.start,size.width)),end=min(size.width,window.x(to,size.width))
                guard end>0,x<size.width,end>x else {continue}
                let here=s.start==current
                ctx.fill(Path(CGRect(x:x,y:0,width:max(0.5,end-x-1),height:size.height)),with:.color(here ? coral.opacity(0.3):.white.opacity(i%2==0 ? 0.12:0.07)))
                guard end-x>=34 else {continue}
                var inside=ctx
                inside.clip(to:Path(CGRect(x:x,y:0,width:end-x-4,height:size.height)))
                inside.draw(Text(scenes.title(at:s.start) ?? "").font(.caption2).foregroundStyle(here ? Color.white:.white.opacity(0.7)),at:CGPoint(x:x+5,y:size.height/2),anchor:.leading)
            }
        }
    }
}

struct NoteLane:View,Equatable {
    static let height=14.0
    let notes:[AudienceNote]
    let window:LaneWindow
    static func near(_ x:Double,_ width:Double,_ notes:[AudienceNote],_ window:LaneWindow)->AudienceNote? {
        let from=notes.map{(note:$0,off:abs(window.x($0.master,width)-x))}.filter{$0.off<=8}.min{$0.off<$1.off}
        let t=window.time(x,width)
        return from?.note ?? notes.filter{n in n.end.map{n.master<=t && t<=$0} ?? false}.min{$0.end!-$0.master<$1.end!-$1.master}
    }
    var body:some View {
        Canvas {ctx,size in
            for n in notes {
                let x=window.x(n.master,size.width),end=n.end.map{window.x($0,size.width)} ?? x,wide=max(6,end-x)
                guard x+wide>=0,x<=size.width else {continue}
                ctx.fill(Path(roundedRect:CGRect(x:n.end==nil ? x-3:x,y:4,width:wide,height:6),cornerRadius:3),with:.color(n.verdict == .keep ? mint:n.verdict == .note ? .white.opacity(0.75):gold))
            }
        }.background(.black.opacity(0.35))
    }
}

struct LaneOverview:View {
    let window:LaneWindow
    let shared:[SharedMoment]
    let move:(Double)->Void
    var body:some View {
        GeometryReader {geo in
            let w=geo.size.width/window.span
            ZStack(alignment:.leading) {
                RoundedRectangle(cornerRadius:3).fill(.white.opacity(0.08))
                ForEach(shared){m in Rectangle().fill(gold).frame(width:max(2,Double(m.end-m.start+1)*w)).offset(x:Double(m.start)*w)}
                RoundedRectangle(cornerRadius:3).strokeBorder(.white,lineWidth:1).background(.white.opacity(0.18),in:RoundedRectangle(cornerRadius:3))
                    .frame(width:max(8,window.length*w)).offset(x:window.start*w)
            }.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged{move($0.location.x/w-window.length/2)})
        }.frame(height:12).accessibilityLabel("Part of the film shown").help("Drag to move along the film")
    }
}

struct LaneCanvas:View,Equatable {
    let lane:Lane
    let summary:AudienceSummary
    let shared:[SharedMoment]
    let window:LaneWindow
    let revision:Int
    nonisolated static func ==(a:LaneCanvas,b:LaneCanvas)->Bool {
        a.lane==b.lane && a.revision==b.revision && a.window==b.window && a.shared==b.shared
    }
    var body:some View {
        Canvas {ctx,size in
            let w=size.width/window.length,span=window.length,from=window.start
            func bar(_ c:LaneColumn,_ low:Double,_ high:Double,_ color:Color) {
                let x=(Double(c.seconds.lowerBound)-from)*w,wide=Double(c.seconds.count)*w
                ctx.fill(Path(CGRect(x:x,y:size.height*(1-high),width:wide>4 ? wide-1:wide,height:size.height*(high-low))),with:.color(color))
            }
            func columns(_ value:KeyPath<AudienceSecond,Double?>,_ pick:([Double])->Double)->[LaneColumn] {
                LaneColumn.fold(summary.seconds.map{$0[keyPath:value]},span:span,width:size.width,pick).filter{Double($0.seconds.upperBound)>=from && Double($0.seconds.lowerBound)<=from+span}
            }
            func ground(_ cs:[LaneColumn]) {
                for c in cs where c.value != nil {
                    ctx.fill(Path(CGRect(x:(Double(c.seconds.lowerBound)-from)*w,y:0,width:Double(c.seconds.count)*w,height:size.height)),with:.color(.white.opacity(0.09)))
                }
            }
            switch lane {
            case .mouth,.head:
                let cs=columns(lane == .mouth ? \.mouthChange:\.headTurn){$0.max()!}
                ground(cs)
                for m in shared {
                    let wide=max(4,Double(m.end-m.start+1)*w),x=(Double(m.start+m.end+1)/2-from)*w-wide/2
                    ctx.fill(Path(CGRect(x:x,y:0,width:wide,height:size.height)),with:.color(gold.opacity(0.22)))
                    ctx.fill(Path(CGRect(x:x,y:0,width:wide,height:3)),with:.color(gold))
                }
                for c in cs {
                    guard let v=c.value,v>0 else {continue}
                    bar(c,0,v,shared.contains{$0.start<c.seconds.upperBound && c.seconds.lowerBound<=$0.end} ? gold:.white.opacity(0.55))
                }
            case .face:
                let cs=columns(\.face){$0.min()!}
                ground(cs)
                for c in cs {if let v=c.value {bar(c,0,v,.white.opacity(0.3))}}
            case .eyes:
                let mean:([Double])->Double={$0.reduce(0,+)/Double($0.count)}
                let unknown=columns(\.unknown,mean),on=columns(\.on,mean),outside=columns(\.outside,mean)
                for (i,c) in unknown.enumerated() {
                    guard c.value != nil,on[i].value != nil || !summary.seconds[c.seconds].contains(where:{$0.measured>0}) else {continue}
                    let a=on[i].value ?? 0,b=a+(outside[i].value ?? 0)
                    bar(c,0,a,gold);bar(c,a,b,mint);bar(c,b,1,.gray.opacity(0.45))
                }
            case .sides:
                for row in [1.0,2] {ctx.fill(Path(CGRect(x:0,y:size.height*row/3,width:size.width,height:1)),with:.color(.white.opacity(0.12)))}
                for s in summary.seconds {
                    guard let shared=s.side,Double(s.second+1)>=from,Double(s.second)<=from+span else {continue}
                    let row=shared == .left ? 0.0:shared == .middle ? 1:2
                    ctx.fill(Path(CGRect(x:(Double(s.second)-from)*w,y:size.height*row/3,width:max(1,w),height:size.height/3)),with:.color(gold.opacity(0.8)))
                }
            }
        }.background(.black.opacity(0.35)).clipped()
    }
}

struct LaneStack:View {
    let lanes:[Lane]
    let summary:AudienceSummary
    let reactions:SharedReactions?
    let span,time:Double
    let clock:FilmClock
    let revision:Int
    let seek:(Double)->Void
    var scenes=[FilmScene]()
    var notes=[AudienceNote]()
    var zooms=false
    @State private var pointer:Double?
    @State private var kept=LaneWindow(1)
    @State private var pinched:Double?
    static let names=126.0
    var body:some View {
        let shown=pointer ?? time,second=summary.at(shown),window=kept.over(span)
        VStack(alignment:.leading,spacing:6) {
            HStack(alignment:.top,spacing:0) {
                VStack(alignment:.leading,spacing:5) {
                    if !scenes.isEmpty {Text(scenes.title(at:shown) ?? "Scenes").font(.caption.weight(.semibold)).lineLimit(1).frame(width:Self.names-8,height:Self.band,alignment:.leading)}
                    ForEach(lanes,id:\.self){lane in
                        VStack(alignment:.leading,spacing:1) {
                            if lane.height<30 {
                                Text(lane.rawValue+" "+lane.reading(second,summary.minimum,whole:summary.whole)).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                            } else {
                                Text(lane.rawValue).font(.caption.weight(.semibold))
                                Text(lane.reading(second,summary.minimum,whole:summary.whole)).font(.caption).foregroundStyle(.secondary)
                            }
                        }.monospacedDigit().frame(width:Self.names,height:lane.height,alignment:.leading)
                        .accessibilityElement(children:.combine)
                    }
                    if !notes.isEmpty {Text(notes.count==1 ? "1 note":"\(notes.count) notes").font(.caption2).frame(width:Self.names,height:NoteLane.height,alignment:.leading)}
                }
                VStack(spacing:5) {
                    if !scenes.isEmpty {SceneBand(scenes:scenes,window:window,current:scenes.index(at:time).map{scenes[$0].start}).equatable().frame(height:Self.band)}
                    ForEach(lanes,id:\.self){lane in
                        LaneCanvas(lane:lane,summary:summary,shared:lane.movement.flatMap{reactions?.of($0)} ?? [],window:window,revision:revision)
                            .equatable().frame(height:lane.height)
                    }
                    if !notes.isEmpty {NoteLane(notes:notes,window:window).equatable().frame(height:NoteLane.height)}
                }
                .overlay{GeometryReader {geo in
                    let width=geo.size.width
                    if let pointer,window.holds(pointer) {Rectangle().fill(.white.opacity(0.5)).frame(width:1).offset(x:window.x(pointer,width))}
                    if window.holds(time) {Rectangle().fill(.white).frame(width:2).offset(x:min(width-2,max(0,window.x(time,width)-1)))}
                    Color.clear.contentShape(Rectangle())
                        .onContinuousHover{phase in
                            if case .active(let at)=phase {pointer=window.time(at.x,width)} else {pointer=nil}
                        }
                        .onTapGesture(coordinateSpace:.local){at in
                            let t=window.time(at.x,width)
                            if !scenes.isEmpty,at.y<Self.band,let i=scenes.index(at:t) {seek(scenes[i].start)}
                            else if at.y>geo.size.height-NoteLane.height,let n=NoteLane.near(at.x,width,notes,window) {seek(n.master)}
                            else {seek(t)}
                        }
                        .simultaneousGesture(MagnifyGesture().onChanged{g in
                            guard zooms else {return}
                            let base=pinched ?? window.length
                            pinched=base
                            change{$0.show(base/max(0.05,g.magnification),about:$0.time(g.startLocation.x,width))}
                        }.onEnded{_ in pinched=nil})
                }}
            }
            LaneAxis(window:window,clock:clock)
            if !window.whole {LaneOverview(window:window,shared:reactions?.moments ?? []){t in change{$0.place(t)}}.padding(.leading,Self.names)}
            HStack(spacing:8) {
                Text((pointer == nil ? "Counts at the playhead, ":"Counts at the pointer, ")+clock.code(at:shown)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Spacer(minLength:0)
                if zooms {
                    if !window.whole {Button("Whole film"){change{$0=LaneWindow(span)}}.keyboardShortcut("0",modifiers:.command)}
                    Button{change{$0.show($0.length*2,about:time)}} label:{Image(systemName:"minus.magnifyingglass")}.disabled(window.whole).keyboardShortcut("-",modifiers:.command).accessibilityLabel("Show more of the film").help("Show more of the film (Command -)")
                    Button{change{$0.show($0.length/2,about:time)}} label:{Image(systemName:"plus.magnifyingglass")}.disabled(window.length<=window.least).keyboardShortcut("=",modifiers:.command).accessibilityLabel("Look closer").help("Look closer (Command =)")
                }
            }.controlSize(.small)
        }.onChange(of:time){was,t in if !window.holds(t) {change{$0.follow(was,t)}}}
    }
    static let band=18.0
    private func change(_ edit:(inout LaneWindow)->Void) {
        var next=kept.over(span)
        edit(&next)
        kept=next
    }
}

struct LaneAxis:View {
    let window:LaneWindow
    let clock:FilmClock
    var body:some View {
        GeometryReader {geo in
            let width=max(1,geo.size.width-LaneStack.names),step=[5.0,10,30,60,120,300,600,900,1800,3600].first{$0/window.length*width>=74} ?? 7200
            let from=Int((window.start/step).rounded(.up)),to=max(from,Int((window.start+window.length)/step))
            ForEach(from...to,id:\.self){i in
                let x=window.x(Double(i)*step,width)
                if x<width-50 {Text(clock.second(at:Double(i)*step)).font(.caption2).monospacedDigit().foregroundStyle(.secondary).offset(x:LaneStack.names+x)}
            }
        }.frame(height:14)
    }
}

struct SharedMomentsPanel:View {
    let reactions:SharedReactions?
    let testing:Bool
    let time:Double
    let clock:FilmClock
    var place:(Double)->String?={_ in nil}
    var desk:SceneDesk?
    var also:String?
    var tight=false
    var label:(String)->String={$0}
    let watch:(SharedMoment)->Void
    var note:((SharedMoment)->Void)?
    var showing=false
    var all:(()->Void)?
    var stop:()->Void={}
    @ViewBuilder private func opening(_ reactions:SharedReactions)->some View {
        let count=reactions.moments.count
        if count>0 {
            Text(count==1 ? "Viewers shared 1 moment":"Viewers shared \(count) moments").font(.system(size:tight ? 19:22,weight:.medium,design:.serif)).fixedSize(horizontal:false,vertical:true)
            if showing {
                HStack(spacing:12) {
                    Text("Moment \(reactions.reached(time)) of \(count)").monospacedDigit().foregroundStyle(coral)
                    Button("Stop",action:stop)
                }
            } else if let all,count>1 {
                Button("Play all \(count) in a row",systemImage:"play.fill",action:all).buttonStyle(LeadButton()).help("Play each moment from 5 seconds before to 3 seconds after, one after the other")
            }
        }
    }
    private func hint(_ m:SharedMoment)->String {
        let split=m.split(label).map{" \($0)."} ?? ""
        return "Play from 5 seconds before to 3 seconds after. \(m.sentence).\(split)"
    }
    private func words(_ m:SharedMoment,_ live:Bool)->some View {
        VStack(alignment:.leading,spacing:3) {
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Image(systemName:"play.fill").font(.caption2).foregroundStyle(coral)
                Text(clock.code(at:Double(m.start))).monospacedDigit().foregroundStyle(live ? coral:.white).fixedSize()
                if let scene=place(Double(m.start)) {Text(scene).foregroundStyle(.secondary).lineLimit(1)}
            }.padding(.trailing,note==nil ? 0:22)
            Text(m.counted).fixedSize(horizontal:false,vertical:true)
            Text(m.against).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.multilineTextAlignment(.leading)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("MOVED TOGETHER").labelStyle()
                Spacer()
                if let reactions,!reactions.moments.isEmpty {
                    let before=reactions.previous(before:time),after=reactions.next(after:time)
                    Button{if let before {watch(before)}} label:{Image(systemName:"chevron.left")}.disabled(before==nil).accessibilityLabel("Previous moment").help("Play the previous moment")
                    Button{if let after {watch(after)}} label:{Image(systemName:"chevron.right")}.disabled(after==nil).accessibilityLabel("Next moment").help("Play the next moment")
                }
            }
            if testing {
                HStack {ProgressView().controlSize(.small);Text("Testing shared movement…").foregroundStyle(.secondary)}
            }
            if let reactions {
                opening(reactions)
                ForEach(reactions.moments){m in
                    let live=m.cue<=time && time<=Double(m.end+1)
                    Button{watch(m)} label:{
                        HStack(alignment:.top,spacing:12) {
                            if let desk {
                                SceneStill(desk:desk,time:Double(m.start)+ReportDraft.settle).frame(width:96,height:54).clipShape(RoundedRectangle(cornerRadius:6))
                                    .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(live ? coral:.clear,lineWidth:2))
                            }
                            words(m,live)
                            Spacer(minLength:0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(hint(m))
                    .overlay(alignment:.topTrailing) {
                        if let note {Button{note(m)} label:{Image(systemName:"square.and.pencil")}.buttonStyle(.borderless).foregroundStyle(coral).accessibilityLabel("Write a note about this moment").help("Write a note that covers this moment")}
                    }
                }
                ForEach([reactions.empty(.mouth),reactions.empty(.head)].compactMap{$0},id:\.self){Text($0)}
                Text(SharedReactions.limits).font(.callout).foregroundStyle(.secondary)
                if let also {Text(also).font(.callout).foregroundStyle(.secondary)}
                DisclosureGroup("How this is tested"){ReactionDetails(reactions:reactions).padding(.top,6)}.font(.callout)
            }
        }.padding(tight ? 14:22).frame(maxWidth:.infinity,alignment:.leading).background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:tight ? 14:18))
    }
}

struct ReactionDetails:View {
    let reactions:SharedReactions
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            ForEach([reactions.reach].compactMap{$0}+reactions.details,id:\.self){Text($0).fixedSize(horizontal:false,vertical:true)}
        }.font(.callout).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
    }
}

extension StudioView {
    func timeline(_ summary:AudienceSummary)->some View {
        let span=max(Double(summary.seconds.count),studio.duration,1)
        return VStack(alignment:.leading,spacing:8) {
            Text("AUDIENCE OVER TIME").labelStyle()
            LaneStack(lanes:[.mouth,.head,.face]+(summary.measured ? [.eyes]:[])+(summary.sided ? [.sides]:[]),summary:summary,reactions:studio.reactions,span:span,time:studio.time,clock:studio.clock,revision:studio.revision,seek:studio.seek,
                scenes:studio.scenes.scenes,notes:studio.notes,zooms:true)
            Text(legend(summary,span)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
    func legend(_ summary:AudienceSummary,_ span:Double)->String {
        var out="Full height is every tested viewer. Gold: more moved together than chance explains. Dark: fewer than \(summary.minimum) viewers."
        if span>480 {out+=" Where a column covers several seconds, it shows the highest second, or the lowest for face visible."}
        if summary.measured {out+=" Eye position: gold is on picture, mint is outside, grey is unknown."}
        if summary.sided {out+=" Left to right: the top row is the left of the picture, the bottom row the right. Gold is the part more than half of the measured viewers shared. It is hidden while sites or dates are filtered, or while a session matches the film only in part or not at all."}
        return out
    }
    @ViewBuilder func moments(tight:Bool)->some View {
        SharedMomentsPanel(reactions:studio.reactions,testing:studio.testing,time:studio.time,clock:studio.clock,place:studio.scenes.scenes.title(at:),desk:studio.master==nil ? nil:studio.scenes,
            also:studio.summary?.measured==true ? nil:studio.summary?.eyeLine(studio.moments),tight:tight,label:studio.label,watch:{studio.watch($0)},note:studio.master==nil ? nil:{note($0)},
            showing:studio.showing,all:studio.master==nil ? nil:{studio.watch(studio.reactions?.moments ?? [])},stop:{studio.player.pause();studio.release()})
        if studio.summary?.measured==true {
            VStack(alignment:.leading,spacing:8) {
                Text("MOMENTS VIEWERS LEFT THE PICTURE").labelStyle()
                if let line=studio.summary?.eyeLine(studio.moments) {Text(line).foregroundStyle(.secondary)}
                ForEach(studio.moments) {m in
                    Button(studio.clock.code(at:Double(m.start))+"  On picture \(Int(m.picture*100))% of measured time, usually \(Int(m.around*100))% in this film") {
                        studio.watch(from:Double(m.start)-5,to:Double(m.end)+4)
                    }.buttonStyle(.plain)
                }
            }.panel()
        }
    }
}
#endif
