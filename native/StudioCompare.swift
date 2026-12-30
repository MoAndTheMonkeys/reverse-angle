#if os(macOS)
import SwiftUI

struct CutLane:Identifiable {
    let lane:Lane
    let side:CutSide
    let name:String
    let summary:AudienceSummary
    let missing:[Range<Int>]
    var id:String {lane.rawValue+(side == .first ? " first":" other")}
    func reading(_ t:Double)->String {
        if missing.contains(where:{$0.contains(Int(t))}) {return "No footage"}
        return lane.reading(summary.at(t),summary.minimum)
    }
}

struct CutLaneCanvas:View,Equatable {
    let lane:CutLane
    let rows:[CutChange]
    let span:Double
    let revision:Int
    nonisolated static func ==(a:CutLaneCanvas,b:CutLaneCanvas)->Bool {a.revision==b.revision && a.span==b.span && a.rows==b.rows && a.lane.id==b.lane.id && a.lane.missing==b.lane.missing}
    var body:some View {
        Canvas {ctx,size in
            let w=size.width/span
            func block(_ seconds:Range<Int>)->CGRect {CGRect(x:Double(seconds.lowerBound)*w,y:0,width:Double(seconds.count)*w,height:size.height)}
            let columns=LaneColumn.fold(lane.summary.seconds.map(lane.lane == .mouth ? \.mouthChange:\.headTurn),span:span,width:size.width){$0.max()!}
            for c in columns where c.value != nil {ctx.fill(Path(block(c.seconds)),with:.color(.white.opacity(0.09)))}
            for r in rows {
                let wide=max(4,Double(r.end-r.start+1)*w),mark=CGRect(x:Double(r.start+r.end+1)/2*w-wide/2,y:0,width:wide,height:size.height),tone=r.verdict == .changed ? gold:.white
                ctx.fill(Path(mark),with:.color(tone.opacity(r.verdict == .changed ? 0.22:0.12)))
                ctx.fill(Path(CGRect(x:mark.minX,y:0,width:wide,height:3)),with:.color(tone))
            }
            for c in columns {
                guard let v=c.value,v>0 else {continue}
                let wide=Double(c.seconds.count)*w,changed=rows.contains{$0.verdict == .changed && $0.start<c.seconds.upperBound && c.seconds.lowerBound<=$0.end}
                ctx.fill(Path(CGRect(x:Double(c.seconds.lowerBound)*w,y:size.height*(1-v),width:wide>4 ? wide-1:wide,height:size.height*v)),with:.color(changed ? gold:.white.opacity(0.55)))
            }
            for gap in lane.missing {
                let box=block(gap)
                ctx.fill(Path(box),with:.color(paper))
                var hatch=Path()
                for x in stride(from:box.minX-size.height,to:box.maxX,by:7) {hatch.move(to:CGPoint(x:x,y:size.height));hatch.addLine(to:CGPoint(x:x+size.height,y:0))}
                ctx.drawLayer{layer in
                    layer.clip(to:Path(box))
                    layer.stroke(hatch,with:.color(.white.opacity(0.22)),lineWidth:1)
                }
            }
        }.background(.black.opacity(0.35))
    }
}

struct CutLanes:View {
    let lanes:[CutLane]
    let rows:[CutChange]
    let span,time:Double
    let clock:FilmClock
    let revision:Int
    let seek:(Double)->Void
    @State private var pointer:Double?
    var body:some View {
        let shown=pointer ?? time
        VStack(alignment:.leading,spacing:6) {
            HStack(alignment:.top,spacing:0) {
                VStack(alignment:.leading,spacing:4) {
                    ForEach(lanes) {lane in
                        VStack(alignment:.leading,spacing:1) {
                            if lane.side == .first {Text(lane.lane.rawValue).font(.caption.weight(.semibold))}
                            Text(lane.name).font(.caption).lineLimit(1).truncationMode(.middle)
                            Text(lane.reading(shown)).font(.caption).foregroundStyle(.secondary)
                        }.monospacedDigit().frame(width:LaneStack.names-8,height:46,alignment:.leading).padding(.trailing,8).padding(.bottom,gap(lane))
                        .accessibilityElement(children:.combine)
                    }
                }
                VStack(spacing:4) {
                    ForEach(lanes) {lane in
                        CutLaneCanvas(lane:lane,rows:rows.filter{$0.movement==lane.lane.movement && $0.cue != nil},span:span,revision:revision).equatable().frame(height:46).padding(.bottom,gap(lane))
                    }
                }
                .overlay{GeometryReader {geo in
                    if let pointer {Rectangle().fill(.white.opacity(0.5)).frame(width:1).offset(x:pointer/span*geo.size.width)}
                    Rectangle().fill(.white).frame(width:2).offset(x:min(geo.size.width-2,max(0,time/span*geo.size.width-1)))
                    Color.clear.contentShape(Rectangle())
                        .onContinuousHover{phase in
                            if case .active(let at)=phase {pointer=min(span,max(0,at.x/max(1,geo.size.width)*span))} else {pointer=nil}
                        }
                        .onTapGesture(coordinateSpace:.local){at in seek(at.x/max(1,geo.size.width)*span)}
                }}
            }
            LaneAxis(window:LaneWindow(span),clock:clock)
            Text((pointer == nil ? "Counts at the playhead, ":"Counts at the pointer, ")+clock.code(at:shown)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }
    private func gap(_ lane:CutLane)->Double {lane.side == .other && lane.id != lanes.last?.id ? 10:0}
}

struct CutChangeList:View {
    let changes:CutChanges
    let first,other:String
    let time:Double
    let clock:FilmClock
    let watch:(Double,Double)->Void
    var desk:SceneDesk?
    var note:((CutChange)->Void)?
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("MOMENTS IN EITHER CUT").labelStyle()
            if let line=changes.line {Text(line).foregroundStyle(changes.state == .compared ? .white:gold).fixedSize(horizontal:false,vertical:true)}
            ForEach(changes.rows) {row in
                if let cue=row.cue {
                    Button{watch(cue,Double(row.end)+4)} label:{line(row,live:cue<=time && time<=Double(row.end+1))}.buttonStyle(.plain).help("Play from 5 seconds before to 3 seconds after")
                        .overlay(alignment:.topTrailing) {
                            if let note {Button{note(row)} label:{Image(systemName:"square.and.pencil")}.buttonStyle(.borderless).foregroundStyle(coral).accessibilityLabel("Write a note about this moment").help("Write a note that covers this moment")}
                        }
                } else {line(row,live:false)}
            }
            if let reach=changes.reach {Text(reach).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
            if changes.state == .compared || !changes.rows.isEmpty {
                Text(changes.limits).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                DisclosureGroup("How this is compared") {CutChangeDetails(changes:changes).padding(.top,6)}.font(.callout)
            }
        }
    }
    private func line(_ row:CutChange,live:Bool)->some View {
        HStack(alignment:.top,spacing:12) {
            if let desk {
                Group {
                    if row.cue==nil {Color.white.opacity(0.06).overlay{Image(systemName:"film").foregroundStyle(.secondary)}}
                    else {SceneStill(desk:desk,time:Double(row.start)+ReportDraft.settle)}
                }.frame(width:96,height:54).clipShape(RoundedRectangle(cornerRadius:6)).overlay(RoundedRectangle(cornerRadius:6).strokeBorder(live ? coral:.clear,lineWidth:2))
            }
            Image(systemName:row.cue==nil ? "film":"play.fill").font(.caption2).foregroundStyle(row.cue==nil ? Color.secondary:coral).frame(width:12)
            Text(row.cue==nil ? stamp(Double(row.start)):clock.code(at:Double(row.start))).monospacedDigit().foregroundStyle(live ? coral:.white).frame(width:86,alignment:.leading)
            VStack(alignment:.leading,spacing:2) {
                Text(row.title(first,other)).fontWeight(.semibold).foregroundStyle(row.verdict == .changed ? gold:.white)
                ForEach(row.lines(first,other),id:\.self){Text($0).fixedSize(horizontal:false,vertical:true)}
                if row.cue==nil {Text("Time in that cut, not in the open film.").font(.caption).foregroundStyle(.secondary)}
                if let beside=row.besideLine(first,other) {Text(beside).font(.caption).foregroundStyle(.secondary)}
            }
            Spacer(minLength:0)
        }.contentShape(Rectangle()).accessibilityElement(children:.combine)
    }
}

struct CutChangeDetails:View {
    let changes:CutChanges
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            ForEach(changes.details,id:\.self){Text($0).fixedSize(horizontal:false,vertical:true)}
        }.font(.callout).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct CutComparisonPanel:View {
    @ObservedObject var studio:Studio
    @ObservedObject var desk:CutChangeDesk
    let note:(CutChange)->Void
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("COMPARE TWO CUTS ON THIS MASTER").labelStyle()
            if let c=studio.comparison {
                if let refusal=c.refusal {
                    Text(refusal.rawValue).foregroundStyle(gold)
                } else if let first=c.first,let other=c.other {
                    let span=max(Double(c.seconds.count),studio.duration,1),names=[c.firstCut,c.otherCut].map(studio.label)
                    Text("\(c.study.map(studio.label) ?? "") · \(studio.selection?.viewing.rawValue ?? "") of each cut, same filters, on the master clock").foregroundStyle(.secondary)
                    CutLanes(lanes:lanes(c,first,other,names),rows:desk.found?.rows ?? [],span:span,time:studio.time,clock:studio.clock,revision:studio.revision,seek:studio.seek)
                    Text("Full height is every tested viewer. Gold marks a changed moment, white any other moment listed below. Stripes are footage the cut does not have or that was not matched. Dark means fewer than \(first.minimum) viewers. Bar heights depend on the camera, so compare the counts below, not the bars.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    if desk.testing {
                        HStack {ProgressView().controlSize(.small);Text("Comparing movement…").foregroundStyle(.secondary)}
                    }
                    if let found=desk.found {CutChangeList(changes:found,first:names[0],other:names[1],time:studio.time,clock:studio.clock,watch:studio.watch(from:to:),desk:studio.scenes,note:note)}
                    if first.measured || other.measured {eyes(c,first,other,span)} else {Text(first.sided || other.sided ? AudienceGap.sides:AudienceGap.eyes).font(.callout).foregroundStyle(.secondary)}
                    ForEach(c.caveats,id:\.self){Text($0.rawValue).foregroundStyle(gold).fixedSize(horizontal:false,vertical:true)}
                }
            }
        }.panel()
    }
    private func lanes(_ c:AudienceComparison,_ first:AudienceSummary,_ other:AudienceSummary,_ names:[String])->[CutLane] {
        [Lane.mouth,.head].flatMap{lane in [
            CutLane(lane:lane,side:.first,name:names[0],summary:first,missing:c.firstMissing),
            CutLane(lane:lane,side:.other,name:names[1],summary:other,missing:c.otherMissing)]}
    }
    @ViewBuilder private func eyes(_ c:AudienceComparison,_ first:AudienceSummary,_ other:AudienceSummary,_ span:Double)->some View {
        let now=c.at(studio.time)
        ForEach([("First: "+code(c.firstCut,c.firstSignatures),first),("Second: "+code(c.otherCut,c.otherSignatures),other)],id:\.0) {name,summary in
            Text(name).monospacedDigit()
            LaneStack(lanes:[.eyes],summary:summary,reactions:nil,span:span,time:studio.time,clock:studio.clock,revision:studio.revision,seek:studio.seek)
        }
        Text("DIFFERENCE IN ON-PICTURE SHARE, SECOND MINUS FIRST").labelStyle()
        if let gap=c.gap {Text(gap.line)} else {
            difference(c,span:span).padding(.leading,LaneStack.names)
            Text("Gold: higher in the second cut · Mint: lower · Dark: no measured comparison, missing footage or fewer than \(first.minimum) playing").font(.caption).foregroundStyle(.secondary)
        }
        Text("AT "+studio.clock.code(at:studio.time)).labelStyle()
        Text("First: "+cohort(first,now?.first))
        Text("Second: "+cohort(other,now?.other))
        Text(verbatim:"Difference: \(points(now?.on,"playing")) · \(points(now?.picture,"measured"))")
        Text("The eye position difference is descriptive. It is not a significance test and does not show that the cut caused it.").font(.callout).foregroundStyle(.secondary)
    }
    private func points(_ share:Double?,_ time:String)->String {
        guard let share else {return "not shown"}
        return String(format:"%+.1f points of ",share*100)+time+" time"
    }
    private func difference(_ c:AudienceComparison,span:Double)->some View {
        GeometryReader {geo in Canvas {ctx,size in
            let w=size.width/span,mid=size.height/2
            ctx.fill(Path(CGRect(x:0,y:mid,width:size.width,height:1)),with:.color(.white.opacity(0.3)))
            for s in c.seconds {
                let x=Double(s.second)*w
                guard let d=s.on else {
                    ctx.fill(Path(CGRect(x:x,y:0,width:max(1,w),height:size.height)),with:.color(.white.opacity(0.06)));continue
                }
                let h=abs(d)*mid
                ctx.fill(Path(CGRect(x:x,y:d>0 ? mid-h : mid,width:max(1,w),height:h)),with:.color(d>0 ? gold : mint))
            }
            ctx.fill(Path(CGRect(x:studio.time*w,y:0,width:2,height:size.height)),with:.color(.white))
        }
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace:.local){location in studio.seek(location.x/max(1,geo.size.width)*span)}}
        .frame(height:70).background(.black.opacity(0.3))
    }
    private func cohort(_ summary:AudienceSummary,_ s:AudienceSecond?)->String {
        let unit=summary.people.map{"\($0) people"} ?? "\(summary.sessions) sessions (unique people cannot be counted)"
        let pct=s?.on.map{String(format:"%.1f%%",$0*100)} ?? (s?.suppressed==false ? "unknown":"suppressed")
        return unit+" · \(s?.eligible ?? 0) playing · \(s?.missing ?? summary.sessions) missing or paused"+(summary.measured ? " · on picture \(pct) of playing time":"")
    }
    private func code(_ cut:String,_ signatures:[String])->String {
        (studio.library?.catalog.cite(cut) ?? cut)+" · picture "+(signatures.isEmpty ? "unsigned" : signatures.map{String($0.prefix(12))+"…"}.joined(separator:", "))
    }
}

extension StudioView {
    var comparing:some View {
        CutComparisonPanel(studio:studio,desk:studio.changes) {row in
            guard let c=studio.comparison else {return}
            studio.begin(row.start...row.end,row.lines(studio.label(c.firstCut),studio.label(c.otherCut)).joined(separator:" ")+" ")
            openNote()
        }
    }
}
#endif
