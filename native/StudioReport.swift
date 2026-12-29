#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers
import ImageIO

struct ReportFile:Equatable {
    let name:String
    let data:Data
}
enum ReportError:Error,LocalizedError {
    case nothing,changed,unwritable
    var errorDescription:String? {
        switch self {
        case .nothing:return "There is no audience result to report yet."
        case .changed:return "The film or the audience changed while the report was being made. Save it again."
        case .unwritable:return "The report could not be made. Check the free space on this Mac and try again."
        }
    }
}

struct ReportSource {
    let film:String?
    let sessions:[StudioPackage]
    let selection:AudienceSelection
    let catalog:AudienceCatalog
    let master:String?
    let summary:AudienceSummary
    let drops:[AudienceMoment]
    let reactions:SharedReactions?
    let clock:FilmClock
    let duration:Double
    let notes:[AudienceNote]
    let shots:ShotList?
    let scenes:[FilmScene]
    let arranged,searching:Bool
    let compared:Compared?
    struct Compared {
        let cut:String
        let comparison:AudienceComparison
        let changes:CutChanges?
    }
}
extension Studio {
    var reportReady:Bool {busy==nil && !testing && !changes.testing && (master==nil || timing != nil)}
    var reportHold:String? {
        if summary != nil {return nil}
        if let busy {return busy}
        return sessions.isEmpty ? "No results to report yet. Import them first.":"There is no result for this view yet."
    }
    var reportSource:ReportSource? {
        guard let library,let selection,let summary else {return nil}
        return ReportSource(film:master.map{_ in (masterName as NSString).deletingPathExtension},sessions:sessions,selection:selection,catalog:library.catalog,master:master,summary:summary,drops:moments,reactions:reactions,
            clock:clock,duration:duration,notes:notes,shots:scenes.shots,scenes:scenes.scenes,arranged:scenes.stored != nil,searching:scenes.progress != nil,compared:compareCut.flatMap{cut in comparison.map{.init(cut:cut,comparison:$0,changes:changes.found)}})
    }
    func still(matches s:ReportSource)->Bool {master==s.master && sessions.map(\.id)==s.sessions.map(\.id)}
}

struct ReportDraft {
    // The studio's stills land within a tenth of a second, so a moment's picture is taken just after its first frame.
    static let settle=0.12,longest=20,leading=3
    let source:ReportSource
    let counted:[StudioPackage]
    let table:SceneTable?
    let drops:[AudienceMoment]
    let stretches:[SharedStretch]
    init(_ s:ReportSource) {
        source=s
        stretches=SharedStretch.group(s.reactions?.moments ?? [])
        let align={(p:StudioPackage) in s.catalog.alignment(p,master:s.master)}
        let group=cohort(s.sessions,s.selection,align:align)
        counted=group.chosen.map(\.0)
        table=s.shots.map{SceneTable(s.scenes,shots:$0,sessions:s.sessions,selection:s.selection,moments:s.reactions?.moments.map{Double($0.start)...Double($0.end)} ?? [],align:align)}
        drops=s.drops.sorted{($1.end-$1.start,$0.start)<($0.end-$0.start,$1.start)}.prefix(Self.longest).sorted{$0.start<$1.start}
    }
    private func still(_ second:Int)->Double {Double(second)+Self.settle}
    private func still(_ row:SceneRow)->Double? {source.shots?.still(row.scene.start)}
    var stills:[Double] {
        guard source.master != nil else {return []}
        return Set(stretches.map{still($0.lead.start)}+drops.map{still($0.start)}+(table?.rows.compactMap(still) ?? [])+(source.compared?.changes?.rows ?? []).filter{$0.cue != nil}.map{still($0.start)}).sorted()
    }

    private static func brief(_ text:String,_ limit:Int=160)->String {
        let line=text.split(whereSeparator:\.isNewline).joined(separator:" ")
        return line.count>limit ? line.prefix(limit)+"…":line
    }
    private static func count(_ n:Int,_ one:String,_ many:String?=nil)->String {"\(n) "+(n==1 ? one:many ?? one+"s")}
    private func cite(_ codes:[String])->String {
        let names=codes.map{Self.brief(source.catalog.cite($0),60)}
        return names.prefix(6).joined(separator:", ")+(names.count>6 ? " and \(names.count-6) more":"")
    }
    private static func day(_ date:Date)->String {date.formatted(date:.long,time:.omitted)}
    private var cut:String {cite([source.selection.cut])}
    private var title:String {source.film.map{Self.brief($0)} ?? cut}
    var name:String {
        let named=source.film != nil && source.catalog.names?[source.selection.cut] != nil
        let safe=(title+(named ? " - "+Self.brief(source.catalog.label(source.selection.cut),40):"")).map{"/:\\".contains($0) ? "-":String($0)}.joined().trimmingCharacters(in:CharacterSet(charactersIn:". "))
        return safe.prefix(130)+" screening report.pdf"
    }

    private var basis:AudienceBasis {AudienceBasis(source.catalog,sessions:source.sessions,selection:source.selection,master:source.master)}
    private var sites:[String] {Set(counted.map(\.site)).sorted{source.catalog.label($0)<source.catalog.label($1)}}
    private func facts(_ basis:AudienceBasis)->[ScreeningReport.Fact] {
        let days=counted.map(\.made),sites=sites,all=Self.count(basis.imported,"imported session")
        var span="None"
        if let first=days.min(),let last=days.max() {
            span=Calendar.current.isDate(first,inSameDayAs:last) ? first.formatted(date:.abbreviated,time:.omitted):(first..<last).formatted(date:.abbreviated,time:.omitted)
        }
        return [.init(label:"Counted",value:basis.counted==0 ? "Nobody":basis.who,note:basis.sessions==basis.counted ? "of \(all)":"in \(basis.sessions) of \(all)"),
            .init(label:"Screened",value:span,note:source.selection.viewing.rawValue+(source.selection.from==nil && source.selection.through==nil ? "":", chosen dates only")),
            .init(label:sites.count==1 ? "Site":"Sites",value:sites.count==1 ? cite(sites):sites.isEmpty ? "None":String(sites.count),note:sites.count==1 ? (source.selection.sites.isEmpty ? "":"Chosen site only"):cite(sites))]
    }
    private func about(_ basis:AudienceBasis)->[(String,String)] {
        let s=source.summary,few=s.viewers<s.minimum
        let studies=Set(source.sessions.filter(source.selection.admits).map(\.study)).sorted()
        var showing=[source.selection.viewing.rawValue,source.selection.sites.isEmpty ? "all sites":"chosen sites only"]
        if source.selection.from==nil && source.selection.through==nil {showing.append("all dates")}
        if let from=source.selection.from {showing.append("from "+Self.day(from))}
        if let through=source.selection.through {showing.append("through "+Self.day(through))}
        var out=[("Study",cite(studies)),("Showing",showing.joined(separator:", "))]
        if source.film != nil {out.append(("First frame",source.clock.summary))}
        if s.sessions>0,s.people==nil {out.append(("Viewers","People cannot be counted, because "+Self.count(counted.filter{$0.participant==nil}.count,"session has","sessions have")+" no viewer code. One person may count more than once."))}
        if source.reactions?.state == .tested {out.append(("Tested for movement",tested))}
        if few {out.append(("Withheld","Fewer than \(s.minimum) viewers are counted, so shares and moments are suppressed."))}
        else {
            let span=max(1,Int(source.duration),s.seconds.count),missing=s.seconds.map(\.missing)+Array(repeating:s.viewers,count:span-s.seconds.count)
            let mean=Double(missing.reduce(0,+))/Double(span)
            out.append(("Missing or paused",missing.allSatisfy{$0==0} ? "Nobody. Every viewer was playing for the whole film.":
                "On average "+(mean<0.1 ? "fewer than 0.1":String(format:"%.1f",mean))+" of \(s.viewers) viewers at any second, and \(missing.max()!) at most."))
            let early=counted.filter{!$0.complete}.count
            if early>0 {out.append(("Ended early",Self.count(early,"session")+" did not reach the end of the film. They count until they stop."))}
        }
        out.append(("Left out",basis.left.isEmpty ? "Nobody. Every imported session is counted.":"Of \(basis.imported) imported sessions: "+basis.left.map{"\($0.reason.title(basis.viewing)) \($0.count)"}.joined(separator:", ")+"."))
        return out
    }
    private func versus(_ frames:[Double:CGImage])->ScreeningReport.Changes? {
        guard let pair=source.compared else {return nil}
        let c=pair.comparison,codes=[source.selection.cut,pair.cut],full=codes.map{cite([$0])},names=codes.map{Self.brief(source.catalog.label($0),60)}
        var out=ScreeningReport.Changes()
        guard c.refusal==nil,let first=c.first,let other=c.other,let found=pair.changes,found.state == .compared || !found.rows.isEmpty else {
            out.cuts=["\(full[0]) and \(full[1]) were not compared. "+(c.refusal?.rawValue ?? pair.changes?.line ?? "")]
            return out
        }
        let who=[first,other].map{s in s.people.map{Self.count($0,"person","people")} ?? Self.count(s.sessions,"session")}
        out.cuts=["\(full[0]), \(who[0]), beside \(full[1]), \(who[1]). The rest of this report covers \(full[0]) only."]
        let span=max(1,Int(source.duration.rounded(.up)),source.summary.seconds.count,c.seconds.count),rows=found.rows.filter{$0.cue != nil}
        let marks=rows.sorted{$0.verdict != .changed && $1.verdict == .changed}.map{ScreeningReport.Mark(seconds:$0.start...$0.end,strong:$0.verdict == .changed)}
        out.lanes=[(first,c.firstMissing),(other,c.otherMissing)].enumerated().map{i,row in
            let values=row.0.seconds.map{s in [s.mouthChange,s.headTurn].compactMap{$0}.max()}
            return .init(name:names[i],note:"of tested viewers",values:values+Array(repeating:nil,count:span-values.count),marks:marks,fold:.highest,missing:row.1)
        }
        let changed=found.rows.filter{$0.verdict == .changed}.count,missing=out.lanes.map{lane in Set(lane.missing.joined())}
        var words=["Full height is every tested viewer, for mouth changes or head turns, whichever is higher in that second."]
        if changed>0 {words.append("Amber marks a changed moment"+(rows.count>changed ? ", and grey the others listed.":"."))} else if !rows.isEmpty {words.append("Grey marks the moments listed.")}
        if missing.contains(where:{!$0.isEmpty}) {words.append("Stripes are footage the cut does not have or that was not matched.")}
        if zip(out.lanes,missing).contains(where:{lane,gone in lane.values.indices.contains{lane.values[$0]==nil && !gone.contains($0)}}) {words.append("A thin line means fewer than \(first.minimum) viewers.")}
        out.laneLines=[(words+["Bar heights depend on the camera, so compare the counts, not the bars."]).joined(separator:" ")]
        let share="\(changed) of \(Self.count(found.rows.count,"moment")) changed"
        if changed>0 {
            out.summary=share+"."
            out.mention={"\(share) in \(Self.brief(names[1],40)), \($0)."}
        } else {out.summary=found.line ?? ""}
        out.limits=[found.reach,found.rows.isEmpty ? nil:found.limits].compactMap{$0}
        out.findings=found.rows.map{row in
            let lines=row.lines(names[0],names[1])
            if row.cue==nil {return .init(code:stamp(Double(row.start)),place:"",headline:row.title(names[0],names[1]),detail:lines[0]+"\nThe time is in that cut. "+(row.title(names[0],names[1])+", so it cannot be compared."),frame:nil,absent:true)}
            return .init(code:source.clock.code(at:Double(row.start)),place:place(row.start),headline:row.title(names[0],names[1]),detail:(lines+[row.besideLine(names[0],names[1])].compactMap{$0}).joined(separator:"\n"),
                frame:frames[still(row.start)],strong:row.verdict == .changed)
        }
        out.lines=c.caveats.filter{$0 != .partial}.map(\.rawValue)
        return out
    }
    private var tested:String {
        guard let r=source.reactions else {return "Not tested."}
        switch r.state {
        case .tested:return "\(r.viewers) of \(Self.count(r.sessions,"session")) had enough measured time."
        case .tooFew where r.sessions<ReactionRules.minimum:return "Not tested. This view has \(Self.count(r.sessions,"session")) and \(ReactionRules.minimum) are needed."
        case .tooFew:return "Not tested. \(r.viewers) of \(Self.count(r.sessions,"session")) had enough measured time and \(ReactionRules.minimum) are needed."
        case .tooShort:return "Not tested. The film is under \(ReactionRules.shortest/60) minutes."
        case .repeats:return "Not tested. The test covers first viewings only."
        }
    }
    private func place(_ second:Int)->String {
        guard let rows=table?.rows,let row=rows.first(where:{$0.scene.start<=Double(second) && Double(second)<$0.end}) else {return ""}
        return Self.brief(row.title,80)
    }
    private func lane(_ span:Int,_ name:String,_ note:String,_ value:KeyPath<AudienceSecond,Double?>,_ fold:ScreeningReport.Fold,_ marks:[ScreeningReport.Mark]=[])->ScreeningReport.Lane {
        .init(name:name,note:note,values:source.summary.seconds.map{$0[keyPath:value]}+Array(repeating:nil,count:span-source.summary.seconds.count),marks:marks,fold:fold)
    }
    private func finding(_ stretch:SharedStretch,_ number:Int?,_ frames:[Double:CGImage])->ScreeningReport.Finding {
        let m=stretch.lead,at={(m:SharedMoment) in source.clock.code(at:Double(m.start))}
        let also=stretch.also.map{"Also "+$0.headline+($0.start==m.start ? ".":", at \(at($0)).")}
        return .init(number:number,code:at(m),place:place(m.start),headline:m.headline,detail:(also+[m.tally.map{"More than expected in \($0) screenings."}].compactMap{$0}).joined(separator:"\n"),frame:frames[still(m.start)])
    }
    private func rooms(_ found:[SharedMoment])->([ScreeningReport.Grid],[String]) {
        guard found.contains(where:{$0.tally != nil}) else {return ([],[found.first?.split(source.catalog.label)].compactMap{$0.map{$0+"."}})}
        func same(_ a:SharedMoment.Screening,_ b:SharedMoment.Screening)->Bool {a.site==b.site && a.started==b.started}
        var shown=[(room:SharedMoment.Screening,name:String)]()
        for m in found {
            for r in m.measurable where !shown.contains(where:{same($0.room,r)}) {shown.append((r,Self.brief(source.catalog.label(r.site),60)+", "+m.day(r)))}
        }
        shown.sort{$0.room.started<$1.room.started}
        func cell(_ m:SharedMoment,_ room:SharedMoment.Screening)->(text:String,strong:Bool) {
            guard let r=m.measurable.first(where:{same($0,room)}) else {return ("–",false)}
            return (m.whole ? "\(r.moved) of \(r.tested)":r.above ? "more":"no more",r.above)
        }
        let grids=stride(from:0,to:found.count,by:4).map{found[$0..<min($0+4,found.count)]}.map{part in
            ScreeningReport.Grid(heads:part.map{source.clock.code(at:Double($0.start))+"\n"+($0.movement == .head ? "Head turns":"Mouth changes")},rooms:shown.map{s in .init(name:s.name,cells:part.map{cell($0,s.room)})})
        }
        var lines=["Viewers who moved, of those tested in that screening. Bold is more than expected."]
        if !found.allSatisfy(\.whole) {lines.append("Screenings with fewer than \(ReactionRules.minimum) tested viewers are not shown. A moment with one of them carries no counts for the others.")}
        return (grids,lines)
    }
    private var silence:(verdict:String,why:String)? {
        guard source.summary.sessions>0 else {return ("Nobody is counted in this view",source.selection.viewing == .repeated ? "There are no repeat viewings here. Shared movement is tested on first viewings only.":"No imported session fits it, so there is nothing to test.")}
        guard let r=source.reactions else {return ("Shared movement was not tested","There is no result for this view.")}
        switch r.state {
        case .tested where !r.moments.isEmpty:return nil
        case .tested:return ("No shared moment stood out","Tested, nothing found. Mouth changes and head turns: \(r.viewers) viewers over \(Self.length(Double(r.measured))) of the film’s \(Self.length(Double(r.length))), and no moment stood out from chance.")
        case .tooFew where r.sessions<ReactionRules.minimum:return ("Too few people to test","This view counts \(basis.who), and \(ReactionRules.minimum) are needed before any share or moment is shown.")
        case .tooFew where r.viewers==0:return ("Movement was not measured","No viewer’s face was visible long enough to test movement.")
        case .tooFew:return ("Too few people to test","\(r.viewers) of \(r.sessions) viewers had enough measured time, and \(ReactionRules.minimum) are needed.")
        case .tooShort:return ("The film is too short to test","Shared movement needs a film of at least \(ReactionRules.shortest/60) minutes.")
        case .repeats:return ("Repeat viewings are not tested","Shared movement is tested on first viewings only.")
        }
    }
    private func figure(_ f:SceneFigure?)->String {
        guard let share=f?.share else {return (f?.viewers ?? 0)==0 ? "unknown":"suppressed"}
        let whole:(Double)->String={"\(Int(($0*100).rounded()))%"}
        guard let c=f?.compared else {return whole(share)}
        let points=c.points==0 ? " (same)":" ("+(c.points>0 ? "+":"−")+"\(abs(c.points)))"
        return whole(share)+(f?.apart==nil ? points:"\nof \(c.viewers): "+whole(c.share)+points)+"\nfilm "+whole(c.usual)
    }
    private static func length(_ t:Double)->String {
        let s=Int(t.rounded())
        return s<3600 ? String(format:"%d:%02d",s/60,s%60):String(format:"%d:%02d:%02d",s/3600,s/60%60,s%60)
    }
    func report(_ frames:[Double:CGImage])->ScreeningReport {
        let s=source.summary,clock=source.clock
        var out=ScreeningReport(title:title)
        let basis=basis,span=max(1,Int(source.duration.rounded(.up)),s.seconds.count),found=source.reactions?.moments ?? []
        out.subtitle=source.film==nil ? "No film was open. Times run from the start of each session.":cut
        out.facts=facts(basis)
        out.about=about(basis)
        out.invented=source.sessions.contains{$0.cut==source.selection.cut && $0.study==StudioPackage.code(study:SampleStudy.study)}
        out.ticks=(0...4).map{clock.code(at:Double(span)*Double($0)/4)}
        let leads=SharedStretch.strongest(stretches).prefix(Self.leading),rest=stretches.filter{!leads.contains($0)}
        if let silence {
            out.verdict=silence.verdict
            out.reason=silence.why
            out.leadLines=[source.reactions?.reach].compactMap{$0}
        } else {
            let share=stretches.count==1 ? "One shared moment":rest.isEmpty ? "\(stretches.count) shared moments, strongest first":"\(leads.count) of \(stretches.count) shared moments, strongest first"
            out.rule=share+": the most viewers above the number expected."
            out.leads=leads.enumerated().map{finding($1,$0+1,frames)}
            out.leadLines=[source.reactions?.empty(.mouth),source.reactions?.empty(.head)].compactMap{$0}
        }
        if !rest.isEmpty {out.listings=[.init(title:"Other shared moments",findings:rest.map{finding($0,nil,frames)})]}
        if s.viewers>=s.minimum {
            let marks={(movement:Movement) in found.filter{$0.movement==movement}.map{m in ScreeningReport.Mark(seconds:m.seconds,number:leads.firstIndex{$0.moments.contains(m)}.map{$0+1})}}
            if s.seconds.contains(where:{$0.mouthChange != nil || $0.headTurn != nil}) {
                out.movement=[lane(span,"Mouth changes","of tested viewers",\.mouthChange,.highest,marks(.mouth)),lane(span,"Head turns","of tested viewers",\.headTurn,.highest,marks(.head))]
                let gaps=out.movement.contains{$0.values.contains{$0==nil}}
                var words=["Full height is every tested viewer."]
                if !leads.isEmpty {words.append("Numbers mark the moments above"+(rest.isEmpty ? ".":", and paler amber the other shared moments."))}
                if span>ScreeningReport.columns {words.append("Each column shows its highest second.")}
                if gaps {words.append("A thin line means fewer than \(s.minimum) viewers.")}
                out.movementLines=[(words+["Movement does not show why."]).joined(separator:" ")]
            } else {out.movementLines=["Movement was never measured for \(s.minimum) viewers at once, so it is not drawn."]}
            if s.seconds.contains(where:{$0.face != nil}) {
                out.measured=[lane(span,"Face visible","of playing time",\.face,.lowest)]+(s.measured ? [lane(span,"On the picture","of playing time",\.on,.mean)]:[])
                out.measuredLines=["Full height is all of the playing time."+(span>ScreeningReport.columns ? " Each column shows its lowest second for faces"+(s.measured ? " and its average for eyes.":"."):"")]
            }
        }
        out.changes=versus(frames)
        (out.grids,out.gridLines)=rooms(found)
        if s.measured {
            var left=ScreeningReport.Listing(title:"Moments viewers left the picture",lines:[s.eyeLine(source.drops)].compactMap{$0})
            left.findings=drops.map{m in
                .init(code:clock.code(at:Double(m.start)),place:place(m.start),headline:"On picture \(Int(m.picture*100))% of measured time, usually \(Int(m.around*100))% in this film",detail:"",frame:frames[still(m.start)])
            }
            if source.drops.count>drops.count {left.lines.append("These are the \(drops.count) longest of \(source.drops.count).")}
            out.listings.append(left)
        }
        if let table,!table.rows.isEmpty {
            let audience=table.rows.contains{$0.figures.values.contains{$0.share != nil}}
            out.chapterFigures=audience ? SceneMeasure.allCases.map(\.rawValue):[]
            out.chapters=table.rows.map{r in
                .init(name:r.scene.name==nil ? r.title:"\(r.number) · "+Self.brief(r.title,80),code:clock.code(at:r.scene.start)+(r.moments>0 ? " · "+Self.count(r.moments,"moment"):"")+(audience ? "\n"+r.tested(of:table.viewers):""),length:Self.length(r.length),
                    figures:audience ? SceneMeasure.allCases.map{figure(r.figures[$0])}:[],frame:still(r).flatMap{frames[$0]})
            }
            out.chapterLines=[source.arranged ? "Scenes arranged by the team.":"Scenes suggested by the app from the film's cuts. Nobody has checked them."]
            out.chapterLines.append(audience ? "Head turns and mouth changes are the share of a scene's seconds with one. Each viewer is averaged first, then the group. Film is the usual rate of the same viewers in the rest of the film. In brackets: the points between the two. The difference can be chance. "+SceneTable.basis:table.viewers==0 ? "No session in this view matches the film, so the scenes carry no audience figures.":
                table.viewers<table.minimum ? "Fewer than \(table.minimum) viewers are counted, so scene figures are suppressed.":"No scene has \(table.minimum) viewers with enough readings, so scene figures are suppressed.")
        } else if source.film==nil {out.chapterLines=["No film was open, so this report has no scenes, stills or notes."]}
        else {out.chapterLines=[source.searching ? "The app was still finding the film's scenes when this report was made.":"The film's scenes were not available."]}
        out.remarks=source.notes.sorted{$0.master<$1.master}.map{.init(code:clock.code(at:$0.master),end:$0.end.map{clock.code(at:$0)},verdict:$0.verdict.rawValue,text:$0.text)}
        if source.film != nil && source.notes.isEmpty {out.remarkLines=["No notes were written on this film."]}
        out.unmeasured=[eyes,"What anyone thought or felt. Movement does not show attention, interest or emotion.",
            "Seconds without a clear view of the face. They are left out and never counted as still.",
            "Nods, leaning and small movements. A mouth change can be a word, a yawn or a bite of food.",
            "Groups of fewer than \(s.minimum) viewers. Their results are suppressed."]
        if let r=source.reactions,r.state == .tested {out.unmeasured.append("The first \(r.rules.skipped) seconds, for shared movement. People are still settling.")}
        out.method=["Each viewer is compared with their own usual movement. The app slides everyone's movement to random times \(ReactionRules.rounds) times, and lists a moment only when more viewers moved within the same 3 seconds than those shuffled films explain. About 1 film in 20 with no shared movement still shows a moment by chance."]
        if let c=source.compared?.changes,c.state == .compared,!c.rows.isEmpty {out.method.append(c.details[1...2].joined(separator:" "))}
        return out
    }
    private var eyes:String {
        let s=source.summary
        guard s.measured else {
            if s.sided {return "Whether viewers looked at the picture. Only the left to right position of their eyes was measured."}
            return "Eye position. It is unknown for this whole audience, so the report cannot say where anyone looked."
        }
        let known=s.seconds.compactMap(\.unknown)
        guard !known.isEmpty else {return "Eye position. Too few viewers have it to show."}
        return "Eye position, for \(Int((known.reduce(0,+)/Double(known.count)*100).rounded()))% of playing time. Where it is known, it is an estimate."
    }
    // A picture read back from JPEG stays JPEG inside the PDF, about a tenth of the size.
    static func compact(_ image:CGImage)->CGImage {
        let data=NSMutableData()
        guard let sink=CGImageDestinationCreateWithData(data,UTType.jpeg.identifier as CFString,1,nil) else {return image}
        CGImageDestinationAddImage(sink,image,[kCGImageDestinationLossyCompressionQuality:0.75] as CFDictionary)
        guard CGImageDestinationFinalize(sink),let read=CGImageSourceCreateWithData(data,nil) else {return image}
        return CGImageSourceCreateImageAtIndex(read,0,nil) ?? image
    }
}

@MainActor final class ReportDesk:ObservableObject {
    @Published private(set) var progress:Double?
    @Published private(set) var file:ReportFile?
    @Published private(set) var problem:String?
    private var task:Task<Void,Never>?
    private var round=0
    func make(_ studio:Studio) {
        guard progress==nil else {return}
        round+=1
        let asked=round
        progress=0;file=nil;problem=nil
        task=Task {[weak self] in
            let made:Result<ReportFile,Error>
            do {made = .success(try await Self.build(studio){share in if self?.round==asked {self?.progress=share}})} catch {made = .failure(error)}
            guard let self,self.round==asked else {return}
            self.progress=nil
            switch made {
            case .success(let file):self.file=file
            case .failure(is CancellationError):break
            case .failure(let error):self.problem=error.localizedDescription
            }
        }
    }
    func cancel() {
        round+=1
        task?.cancel()
        progress=nil
    }
    func settled() async {await task?.value}
    private static func build(_ studio:Studio,_ advance:(Double)->Void) async throws->ReportFile {
        while !studio.reportReady {
            try Task.checkCancellation()
            await studio.settled()
            try await Task.sleep(for:.milliseconds(30))
        }
        guard let source=studio.reportSource else {throw ReportError.nothing}
        let draft=await Task.detached(priority:.userInitiated){ReportDraft(source)}.value
        let stills=draft.stills
        var frames=[Double:CGImage]()
        for (i,t) in stills.enumerated() {
            try Task.checkCancellation()
            guard studio.still(matches:source) else {throw ReportError.changed}
            advance(0.1+0.8*Double(i)/Double(stills.count))
            if let image=await studio.scenes.still(t) {frames[t]=image}
        }
        advance(0.9)
        let pictures=frames
        let made=await Task.detached(priority:.userInitiated){
            draft.report(pictures.mapValues(ReportDraft.compact)).pdf().map{ReportFile(name:draft.name,data:$0)}
        }.value
        try Task.checkCancellation()
        guard studio.still(matches:source) else {throw ReportError.changed}
        guard let made else {throw ReportError.unwritable}
        return made
    }
}

struct ReportDocument:FileDocument {
    static let readableContentTypes=[UTType.pdf]
    let data:Data
    init(_ data:Data) {self.data=data}
    init(configuration:ReadConfiguration) throws {throw CocoaError(.fileReadUnsupportedScheme)}
    func fileWrapper(configuration:WriteConfiguration) throws->FileWrapper {FileWrapper(regularFileWithContents:data)}
}

struct ReportButton:View {
    @ObservedObject var studio:Studio
    @StateObject private var desk:ReportDesk
    @State private var saving=false
    @State private var saved=""
    init(studio:Studio,desk:@autoclosure @escaping @MainActor ()->ReportDesk=ReportDesk()) {
        self.studio=studio
        _desk=StateObject(wrappedValue:desk())
    }
    var body:some View {
        if studio.selection != nil || desk.progress != nil {
            VStack(alignment:.leading,spacing:6) {
                if let progress=desk.progress {
                    ProgressView(value:progress) {Text(progress==0 && (studio.testing || studio.changes.testing) ? "Waiting for the movement test…":"Making the report…").font(.callout)}
                    Button("Cancel"){desk.cancel()}.controlSize(.small)
                } else {
                    Button {saved="";desk.make(studio)} label:{Label("Save report…",systemImage:"doc.richtext")}
                        .keyboardShortcut("r",modifiers:[.command,.shift]).help("A PDF of this view to send to anyone (⇧⌘R)").disabled(studio.reportHold != nil)
                    if let hold=studio.reportHold {Text(hold).foregroundStyle(gold)}
                    else if let problem=desk.problem {Text(problem).foregroundStyle(gold)}
                    else if !saved.isEmpty {Text(saved).foregroundStyle(mint)}
                    else if !studio.draft.isEmpty {Text("The note you have not added yet will not be in it.").foregroundStyle(gold)}
                }
            }
            .font(.caption).fixedSize(horizontal:false,vertical:true)
            .onChange(of:desk.file){_,file in saving=file != nil}
            .onDisappear {desk.cancel()}
            .fileExporter(isPresented:$saving,document:desk.file.map{ReportDocument($0.data)},contentType:.pdf,defaultFilename:desk.file?.name ?? "") {result in
                switch result {
                case .success(let url):saved="Saved as "+url.lastPathComponent
                case .failure(let error):studio.message="The report was not saved. "+error.localizedDescription
                }
            }
        }
    }
}
#endif
