#if os(macOS)
import SwiftUI

extension Studio {
    var withdrawable:Bool {library?.catalog.receipts.isEmpty==false}
}

struct BasisLine:View {
    @ObservedObject var studio:Studio
    @State private var shown=false
    var body:some View {
        if let basis=studio.basis {
            HStack(spacing:10) {
                Text(basis.sentence).foregroundStyle(.secondary)
                Button("Who is counted"){shown.toggle()}.buttonStyle(.borderless).foregroundStyle(coral)
                    .popover(isPresented:$shown,arrowEdge:.bottom){ScrollView{BasisPanel(studio:studio,basis:basis)}.frame(width:460).frame(maxHeight:560).background(paper)}
            }
            if basis.count(.unaligned)>0 {Text("\(basis.count(.unaligned)) not aligned to this film. Match the cut below.").foregroundStyle(gold)}
        } else {Text(studio.busy ?? "Review a test audience against your own film.").foregroundStyle(.secondary)}
    }
}

struct BasisPanel:View {
    @ObservedObject var studio:Studio
    let basis:AudienceBasis
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            VStack(alignment:.leading,spacing:12) {
                Text("Who is counted").font(.system(size:22,weight:.medium,design:.serif))
                Text(basis.sentence).fixedSize(horizontal:false,vertical:true)
                Grid(alignment:.leadingFirstTextBaseline,horizontalSpacing:14,verticalSpacing:8) {
                    row(basis.sessions,"counted",basis.counted<basis.sessions ? "From \(basis.who). Each person counts once.":nil,mint)
                    ForEach(basis.left,id:\.reason){row($0.count,$0.reason.title(basis.viewing),$0.reason.detail(basis.viewing),.white)}
                    Divider().gridCellUnsizedAxes(.horizontal)
                    row(basis.imported,"imported",nil,.white)
                }
                if basis.anonymous>0 {small("Anonymous sessions cannot be told apart, so one person may count more than once.")}
                if basis.conflicts>0 {small("\(basis.conflicts) later files differed from a session already here. The first copy was kept.")}
            }
            if let summary=studio.summary {
                part("MOVEMENT",studio.reactions?.coverage ?? ["Testing now…"])
                part("EYE POSITION",[summary.eyes])
                part("AT "+studio.clock.code(at:studio.time),now(summary))
                small("Groups under \(summary.minimum) people are never shown. None of this measures attention, interest or emotion.")
            }
        }.padding(22).frame(maxWidth:.infinity,alignment:.leading)
    }
    private func row(_ n:Int,_ title:String,_ detail:String?,_ color:Color)->some View {
        GridRow {
            Text("\(n)").font(.title3.monospacedDigit().weight(.semibold)).foregroundStyle(color).gridColumnAlignment(.trailing)
            VStack(alignment:.leading,spacing:1) {
                Text(title)
                if let detail {small(detail)}
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.accessibilityElement(children:.combine)
    }
    private func small(_ text:String)->some View {Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
    private func part(_ title:String,_ lines:[String])->some View {
        VStack(alignment:.leading,spacing:5) {
            Text(title).labelStyle()
            ForEach(lines,id:\.self){Text($0).fixedSize(horizontal:false,vertical:true)}
        }
    }
    private func now(_ summary:AudienceSummary)->[String] {
        guard let s=summary.at(studio.time) else {return ["Nobody is playing."]}
        var out=["\(s.eligible) playing · \(s.tested) measured for movement · \(s.missing) missing or paused"]
        if s.measured>0 {
            func pct(_ share:Double?)->String {share.map{String(format:"%.1f%%",$0*100)} ?? "too few people"}
            out.append("\(s.measured) with a measured eye position. On picture \(pct(s.on)) of playing time and \(pct(s.picture)) of measured time, outside \(pct(s.outside)), unknown \(pct(s.unknown)).")
            if !summary.whole {out.append("Where on the picture is shown only for the whole audience, so nobody can be found by comparing two views.")}
            if s.withheldPoints>0 {out.append("\(s.withheldPoints) not drawn on the picture, because fewer than \(summary.minimum) looked there.")}
        }
        if s.sided>=summary.minimum && summary.whole {
            out.append("\(s.sided) with a measured left to right position. "+(s.side.map{"More than half of them \($0 == .middle ? "in the middle":"on the \($0.rawValue)")."} ?? "No side is named: that needs at least \(summary.minimum) viewers and more than half of them."))
        }
        return out
    }
}
#endif
