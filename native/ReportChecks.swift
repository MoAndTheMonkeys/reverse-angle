import SwiftUI
import PDFKit
import AVFoundation

@main enum ReportChecks {
    static let start=Date(timeIntervalSince1970:1_797_000_000)
    static let full=StudioPackage.code(study:SampleStudy.study,cut:SampleStudy.fullCut)
    static var failures=[String]()
    static func check(_ ok:Bool,_ why:@autoclosure ()->String) {if !ok {failures.append(why());print("FAIL",failures.last!.prefix(900))}}

    @MainActor static func main() async throws {
        setvbuf(stdout,nil,_IOLBF,0)
        _=NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let film=folder.appendingPathComponent("The Long Way Home.mp4")
        try await SampleStudy.film(to:film)
        let began=Date()
        let only=ProcessInfo.processInfo.environment["REVERSE_REPORT_PARTS"]?.split(separator:" ").map(String.init)
        func part(_ name:String,_ work:() async throws->Void) async throws {guard only?.contains(name) != false else {return};try await work();print("PART",name,String(format:"%.1f s",Date().timeIntervalSince(began)))}
        try await part("layout"){try layout()}
        try await part("sample"){try await sample(folder,film)}
        try await part("sparse"){try await sparse(folder)}
        let long=folder.appendingPathComponent("Two Hours North.mov")
        if only.map({!Set($0).isDisjoint(with:["large","pair"])}) != false {try await reel(long,seconds:7200)}
        try await part("large"){try await large(folder)}
        try await part("pair"){try await pair(folder)}
        try await part("refused"){try await refused(folder,film)}
        try await part("interrupted"){try await interrupted(folder,film)}
        precondition(failures.isEmpty,"\(failures.count) failed")
        print("REPORT_OK")
    }

    static func read(_ data:Data)->(PDFDocument,String) {
        guard let document=PDFDocument(data:data) else {preconditionFailure("no readable PDF")}
        let text=(0..<document.pageCount).compactMap{document.page(at:$0)?.string}.joined(separator:" ")
        return (document,text.split(whereSeparator:\.isWhitespace).joined(separator:" "))
    }
    static func letters(_ text:String)->[Character:Int] {
        text.precomposedStringWithCompatibilityMapping.filter{$0.isLetter && !$0.isASCII}.reduce(into:[:]){$0[$1,default:0]+=1}
    }
    static func holds(_ text:String,_ words:String)->Bool {
        let there=letters(text)
        return letters(words).allSatisfy{there[$0.key,default:0]>=$0.value}
    }
    static func fits(_ document:PDFDocument,_ name:String) {
        for i in 0..<document.pageCount {
            let page=document.page(at:i)!,box=page.bounds(for:.mediaBox)
            check(box.size==ScreeningReport.page,"\(name) page \(i+1) is A4")
            check(page.string?.range(of:"\(i+1)\\D* of \(document.pageCount)",options:.regularExpression) != nil,"\(name) page \(i+1) lost its footer: \(page.string?.suffix(80).debugDescription ?? "")")
            let safe=box.insetBy(dx:ScreeningReport.margin-3,dy:ScreeningReport.margin-16)
            let lines=page.selection(for:box)!.selectionsByLine().map{($0.string ?? "",$0.bounds(for:page))}.filter{$0.1.width>0}
            for (k,a) in lines.enumerated() {
                check(safe.contains(a.1),"\(name) page \(i+1) clips “\(a.0)” at \(a.1)")
                for b in lines[(k+1)...] {
                    let both=a.1.intersection(b.1)
                    check(both.isNull || both.height<0.45*min(a.1.height,b.1.height) || both.width<1,"\(name) page \(i+1) overlaps “\(a.0)” \(a.1) with “\(b.0)” \(b.1)")
                }
            }
            if i>0,i==document.pageCount-1 {
                let low=lines.map(\.1.minY).filter{$0>ScreeningReport.margin+16}.min() ?? box.maxY
                check(box.maxY-ScreeningReport.margin-low>0.2*(box.height-2*ScreeningReport.margin),"\(name) ends on a nearly empty page: \(page.string ?? "")")
            }
        }
        if let said=page(document,0).range(of:"changed in .*, page [0-9]+\\.",options:.regularExpression) {
            let number=Int(page(document,0)[said].split(separator:" ").last!.dropLast())!
            check((1..<document.pageCount).first{page(document,$0).contains(between)}==number-1,"\(name) page one points to page \(number)")
        }
    }
    static let between="What changed between the cuts"
    static func section(_ text:String,_ name:String,to next:String)->String {
        guard let from=text.range(of:between),let end=text.range(of:next,range:from.upperBound..<text.endIndex) else {check(false,"\(name) has no “\(between)” before “\(next)”: \(text.prefix(1500))");return ""}
        return String(text[from.lowerBound..<end.lowerBound])
    }
    static func keep(_ document:PDFDocument,_ name:String) throws {
        guard let shots=ProcessInfo.processInfo.environment["REVERSE_SHOTS"] else {return}
        try FileManager.default.createDirectory(atPath:shots,withIntermediateDirectories:true)
        for i in 0..<document.pageCount {
            let image=document.page(at:i)!.thumbnail(of:CGSize(width:1190,height:1684),for:.mediaBox)
            try NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:shots).appendingPathComponent("report-\(name)-\(i+1).png"))
        }
    }

    static let arabic="الجمهور تحرك مع هذه اللحظة. نحافظ عليها.",hebrew="להחזיק את השוט הרחב עוד ארבע מסגרות לפני החיתוך."
    static func layout() throws {
        var report=ScreeningReport(title:"The Long Way Home · الطريق الطويل")
        report.title+=String(repeating:" and a very long title",count:9)
        report.subtitle=String(repeating:"A cut with a long name ",count:9)
        report.invented=true
        report.facts=(0..<3).map{.init(label:"Fact \($0)",value:String(repeating:"A long list of places, ",count:9),note:String(repeating:"A long note, ",count:20))}
        report.rule="Strongest first, by a rule that is one line long."
        report.leads=(1...3).map{.init(number:$0,code:"01:0\($0):12:04",place:$0==2 ? arabic:String(repeating:"A scene with a very long name ",count:5),headline:"120 of 120 viewers changed mouth position, fewer than 1 expected",
            detail:"Also 119 of 120 viewers turned their heads, about 10 expected, at 01:0\($0):13:04.\nMore than expected in 12 of 12 screenings.",frame:nil)}
        report.about=[("People","48 people"),("Left out",String(repeating:"3 repeat viewings. ",count:12))]
        report.ticks=["01:00:00:00","02:00:00:00","03:00:00:00"]
        let values=(0..<7200).map{s->Double? in (3000..<3050).contains(s) ? nil:(s%900<4 ? 0.55:0.04)}
        report.movement=[.init(name:"Mouth changes",note:"of tested viewers",values:values,marks:[.init(seconds:900...904,number:2),.init(seconds:910...912,number:1),.init(seconds:7196...7199,number:3),.init(seconds:2700...2703)],fold:.highest),
                         .init(name:"Head turns",note:"of tested viewers",values:values,marks:[],fold:.highest)]
        report.movementLines=["The picture ends page one."]
        report.measured=[.init(name:"Face visible",note:"of playing time",values:values.map{$0.map{1-$0}},marks:[],fold:.lowest)]
        report.listings=[.init(title:"Moments",findings:(0..<14).map{.init(code:"01:0\($0):12:04",place:$0==3 ? hebrew:"Dinner",headline:"\(17+$0) of 48 viewers changed mouth position",detail:"",frame:nil)},lines:["Nothing else passed."])]
        report.chapterFigures=["Face visible","Head turns","Mouth changes"]
        report.chapters=(0..<90).map{.init(name:$0%9==4 ? "\($0+1) · "+arabic:$0%9==5 ? "\($0+1) · "+String(repeating:"A scene with a very long name ",count:5):"\($0+1) · Kitchen",code:"01:00:00:00",length:"1:20",figures:["94% (−2)","suppressed","unknown"],frame:nil)}
        let long=(0..<2400).map{"word\($0)"}.joined(separator:" "),solid=String(repeating:"x",count:3000)
        report.remarks=[.init(code:"01:14:02:11",verdict:"Revise",text:hebrew),.init(code:"01:31:40:00",verdict:"Keep",text:arabic+"\nHold it.\n\n"+hebrew),
                        .init(code:"01:44:09:20",verdict:"Note",text:long),.init(code:"01:45:00:00",verdict:"Retest",text:solid),
                        .init(code:"01:46:00:00",verdict:"Note",text:String(repeating:hebrew+" "+arabic+" ",count:60))]
        report.remarks.append(.init(code:"01:47:00:00",end:"01:48:10:12",verdict:"Retest",text:(0..<900).map{"range\($0)"}.joined(separator:" ")))
        report.remarks+=[.init(code:"01:49:00:00",end:"01:49:10:12",verdict:"Keep",text:hebrew),.init(code:"01:50:00:00",verdict:"Note",text:"One frame.")]
        let named=String(repeating:"Second cut with a long name ",count:3)
        report.changes = .init(cuts:["\(arabic) and \(named)"],lanes:[arabic,named].map{.init(name:$0,note:"60 people",values:values,marks:[.init(seconds:900...904),.init(seconds:2700...2703,strong:false)],fold:.highest,missing:[3900..<4500,7000..<7200])},
            laneLines:["The picture of both cuts."],summary:"2 of 30 moments changed.",limits:[CutChanges(.compared,sessions:[],viewers:[]).limits],
            findings:(0..<30).map{.init(code:"01:0\($0%10):12:04",place:$0%3==0 ? arabic:named,headline:$0%3==1 ? "Cut out of "+named:"Not matched in "+arabic,detail:"\(named): 28 of 28 viewers changed mouth position.\n\(arabic): no footage here.",frame:nil,strong:$0==1)},
            lines:[ComparisonCaveat.sites.rawValue],mention:{"2 of 30 moments changed in \(named.prefix(40)), \($0)."})
        report.grids=[.init(heads:(1...4).map{"01:0\($0):12:04\nMouth changes"},rooms:(0..<60).map{i in .init(name:i%9==4 ? arabic:"Preview theatre \(i), 3 Mar 2031 at 7:30 PM",cells:[("120 of 120",true),("no more",false),("–",false),("3 of 9",true)])})]
        report.unmeasured=["Eye position was not measured."];report.method=["Each viewer is compared with their own usual rate."]
        let (document,text)=read(report.pdf()!)
        try keep(document,"layout")
        for i in [0,1199,2399] {check(text.contains("word\(i)"),"a long note lost word\(i)")}
        check(text.filter{$0=="x"}.count>=3000,"a word longer than a page keeps every letter")
        for i in 1...90 {check(text.contains("\(i) · "),"scene \(i) is missing")}
        check(holds(text,arabic+hebrew),"right-to-left notes stay readable: \(letters(arabic+hebrew).filter{letters(text)[$0.key,default:0]<$0.value})")
        for i in 0..<document.pageCount {
            let page=document.page(at:i)?.string ?? ""
            if page.contains("Kitchen") {check(page.contains("Face visible"),"page \(i+1) of the scene table lost its headings")}
            if page.contains("word"),!page.contains("word0 ") {check(page.contains("continued"),"page \(i+1) does not say which note continues")}
            if page.contains("range"),!page.contains("range0 ") {check(page.contains("01:47:00:00 to 01:48:10:12 continued"),"page \(i+1) does not say which range continues")}
        }
        fits(document,"layout")
        check(page(document,0).contains("The picture ends page one.") && !page(document,0).contains("Moments"),"the longest names still leave the findings and the picture on page one: \(page(document,0))")
        check(right(document,hebrew),"a Hebrew note starts at the right edge")
    }
    static func right(_ document:PDFDocument,_ words:String)->Bool {
        (0..<document.pageCount).contains{i in
            let page=document.page(at:i)!
            return page.selection(for:page.bounds(for:.mediaBox))!.selectionsByLine().contains{
                letters($0.string ?? "")==letters(words) && $0.bounds(for:page).maxX>ScreeningReport.page.width-ScreeningReport.margin-6
            }
        }
    }

    @MainActor static func until(_ seconds:Double=60,_ ready:()->Bool) async throws {
        let deadline=Date().addingTimeInterval(seconds)
        while !ready() && Date()<deadline {try await Task.sleep(for:.milliseconds(10))}
        check(ready(),"nothing happened within \(seconds) seconds")
    }
    @MainActor static func build(_ studio:Studio,_ name:String) async throws -> (file:ReportFile,document:PDFDocument,text:String) {
        let desk=ReportDesk()
        desk.make(studio)
        check(desk.progress != nil,"\(name): the work shows at once")
        await desk.settled()
        guard let file=desk.file else {preconditionFailure("\(name): no report, \(desk.problem ?? "no reason")")}
        check(desk.progress==nil && desk.problem==nil,"\(name): the work ends")
        let (document,text)=read(file.data)
        try keep(document,name)
        fits(document,name)
        return (file,document,text)
    }
    static func page(_ document:PDFDocument,_ i:Int)->String {(document.page(at:i)?.string ?? "").split(whereSeparator:\.isWhitespace).joined(separator:" ")}
    static func times(_ text:String,_ words:String)->Int {text.components(separatedBy:words).count-1}
    static let feelings=["felt","feel","emotion","interest","attention","engag","enjoy","mood"]
    static func opens(_ made:(file:ReportFile,document:PDFDocument,text:String),_ name:String,_ wanted:[String],not:[String]=[]) {
        let first=page(made.document,0)
        var from=first.startIndex
        for words in wanted {
            if let hit=first.range(of:words,range:from..<first.endIndex) {from=hit.upperBound} else {check(false,"\(name) page one lacks “\(words)” in its place: \(first)")}
        }
        for words in not {check(!first.localizedCaseInsensitiveContains(words),"\(name) page one says “\(words)”")}
    }
    static func row(_ text:String,_ name:String,_ cells:[String]) {
        let bare={(s:String) in s.filter{!$0.isWhitespace}}
        check(bare(text).contains(bare(cells.joined())),"\(name) lacks the row \(cells) in \(text.range(of:"Screening by screening").map{String(text[$0.lowerBound...].prefix(700))} ?? text)")
    }
    static func expect(_ text:String,_ name:String,_ wanted:[String],not:[String]=[]) {
        // A narrow column breaks a long code over lines, and macOS 26 reads spaced capitals as single letters, so words are sought with the spaces taken out.
        let solid=text.filter{!$0.isWhitespace}
        for words in wanted {check(solid.contains(words.filter{!$0.isWhitespace}),"\(name) lacks “\(words)” in \(text)")}
        for words in not {check(!text.localizedCaseInsensitiveContains(words) && (words.count<8 || words.contains(" ") || !solid.localizedCaseInsensitiveContains(words)),"\(name) carries “\(words)”")}
    }

    @MainActor static func sample(_ folder:URL,_ film:URL) async throws {
        let library=try SampleStudy.library(in:folder.appendingPathComponent("sample"),film:film),studio=Studio(file:library.file)
        await studio.settled()
        studio.selection=AudienceSelection(cut:full)
        studio.open(film)
        try await until{studio.duration>0 && studio.scenes.shots != nil}
        studio.use(FilmClock(rate:FrameRate(24),starting:"01:00:00:00",drop:false))
        studio.arrange(zip(SampleStudy.starts,SampleStudy.scenes).map{FilmScene(start:$0,name:$1.name)})
        let notes=[(24.0,"Hold two frames longer on the envelope",Verdict.revise),(67.5,arabic,.keep),(110,hebrew,.retest),(3,"Added last, first in the film",.note)],ranges=[24.0:29.5,110:116]
        for (at,text,verdict) in notes {check(studio.save(AudienceNote(master:at,end:ranges[at],text:text,verdict:verdict,made:start)),"the note is kept")}
        studio.compareCut=StudioPackage.code(study:SampleStudy.study,cut:SampleStudy.shortCut)
        let made=try await build(studio,"sample"),text=made.text
        check(made.file.name=="The Long Way Home - Sample full cut screening report.pdf","the file is named after the film and cut: \(made.file.name)")
        check(studio.reactions!.moments.count>=3,"the sample has shared moments")
        let found=studio.reactions!.moments,strongest=found.sorted{Double($0.moved)-$0.expected>Double($1.moved)-$1.expected}
        for m in found {
            let at=studio.scenes.scenes.index(at:Double(m.start))!
            expect(text,"sample",["\(m.moved) of \(m.tested) ",studio.clock.code(at:Double(m.start)),SampleStudy.scenes[at].name])
        }
        check((0..<made.document.pageCount).contains{i in studio.sites.allSatisfy{page(made.document,i).contains(studio.label($0)+", ")}},"a small table of screenings stays on one page")
        for (i,s) in found[0].screenings.enumerated() {
            row(text,"sample",[studio.label(s.site)+", "+s.started.formatted(date:.abbreviated,time:.omitted)]+found.map{"\($0.screenings[i].moved) of \($0.screenings[i].tested)"})
        }
        opens(made,"sample",["28 people","of 48 imported sessions","What stood out","strongest first","The joke","28 of 28 viewers changed mouth position, about 4 expected","The reveal","24 of 28","19 of 28","Long corridor","13 of 25","1 of 4 moments changed in Sample short cut, page 2.","Movement over the film","Mouth changes","Head turns"],not:feelings)
        let changed=section(text,"sample",to:"Screening by screening"),rows=studio.changes.found!.rows,limits=studio.changes.found!.limits
        check(rows.count==4 && page(made.document,1).hasPrefix(between),"the second cut has page two: \(page(made.document,1).prefix(200))")
        expect(changed,"sample changes",["Sample full cut, 28 people","Sample short cut, 20 people","No clear change does not mean the same.",limits,"Sample short cut: no footage here.","Stripes are footage"]+rows.map{r in
            studio.clock.code(at:Double(r.start))+" "+SampleStudy.scenes[studio.scenes.scenes.index(at:Double(r.start))!].name+" "+r.title("Sample full cut","Sample short cut")+" "+r.lines("Sample full cut","Sample short cut").joined(separator:" ")
        },not:feelings.filter{$0 != "felt"}+["No moment changed"])
        for c in studio.comparison!.caveats where c != .partial {expect(changed,"sample caveats",[c.rawValue])}
        check(strongest.first?.moved==28 && pictureCount(made.document,0)>=3,"page one shows the strongest moments with their pictures: \(pictureCount(made.document,0))")
        for words in ["28 of 28 viewers changed mouth position, about","What stood out","Movement over the film","Head turns: "] {check(times(text,words)<=1,"the report repeats “\(words)”")}
        expect(text,"sample",["The Long Way Home",SampleStudy.fullCut,SampleStudy.study,"28 people","28 of 28","First viewings","EVERY VIEWER IS INVENTED",
            "How the test works","1 film in 20","What was not measured","Eye position"]+SampleStudy.sites+SampleStudy.scenes.map(\.name)+notes.filter{$0.1.allSatisfy(\.isASCII)}.map(\.1)+notes.map{$0.2.rawValue})
        check(holds(text,arabic+hebrew),"Arabic and Hebrew notes reach the report")
        check(text.range(of:"Added last")!.lowerBound<text.range(of:"Hold two frames")!.lowerBound,"notes run by timecode")
        for (at,end) in ranges {expect(text,"sample",[studio.clock.code(at:at)+" to "+studio.clock.code(at:end)])}
        let row=SceneTable(studio.scenes.scenes,shots:studio.scenes.shots!,sessions:studio.sessions,selection:studio.selection){library.catalog.alignment($0,master:studio.master)}.rows[3]
        expect(text,"sample",["\(Int((row.figures[.mouth]!.share!*100).rounded()))%"])
        expect(text,"sample",["28 of 28 tested","film \(Int((row.figures[.mouth]!.compared!.usual*100).rounded()))%","(+\(row.figures[.mouth]!.compared!.points))"])
        let days=studio.chosen.map(\.made)
        check(text.contains(String(Calendar.current.component(.day,from:days.min()!))) && text.contains(String(Calendar.current.component(.day,from:days.max()!))),"the dates are there")
        let secrets=studio.sessions.flatMap{[$0.id.uuidString,String($0.id.uuidString.prefix(8)),$0.participant!,String($0.participant!.prefix(8)),String($0.signature!.prefix(12))]}+[film.path,folder.path,NSHomeDirectory(),"viewer 1","mp4",library.file.lastPathComponent]
        let hidden=(made.document.documentAttributes ?? [:]).values.map{"\($0)"}.joined(separator:" ")
        expect(text,"sample",[],not:secrets+["engag","enjoy","first cut only"])
        expect(hidden,"sample properties",["The Long Way Home"],not:secrets)
        for secret in secrets.prefix(5)+[film.path,NSHomeDirectory()] {check(made.file.data.range(of:Data(secret.utf8))==nil,"the file's bytes carry \(secret)")}
        let pictures=pictureCount(made.document)
        check(pictures>=SampleStudy.scenes.count+Set(studio.reactions!.moments.map(\.start)).count,"scenes and moments have stills: \(pictures)")
        check(made.file.data.count<4_000_000,"the file can be mailed: \(made.file.data.count) bytes")

        check(studio.marksMoments && studio.exportHold(moments:studio.marksMoments)==nil && studio.export(.list,moments:studio.marksMoments).first?.text.contains("Moved together")==true,"audience moments go to the edit unless switched off")
        studio.mark(moments:false)
        let again=Studio(file:library.file)
        await again.settled()
        again.open(film)
        check(!again.marksMoments,"the choice is remembered for the film")
        again.close()
        studio.mark(moments:true)
        check(studio.marksMoments && studio.library?.catalog.momentsOff==nil,"and can be turned back on")

        _=studio.name(full,"Festival version",study:nil)
        studio.compareCut=nil
        studio.selection=AudienceSelection(cut:full,sites:[studio.sites[0]],from:start.addingTimeInterval(-9e8))
        check(studio.testing && studio.exportHold(moments:true)?.isEmpty==false && studio.export(.list,moments:true).isEmpty,"an export waits for the test")
        while studio.reviewing {try await Task.sleep(for:.milliseconds(5))}
        if studio.testing {check(studio.exportHold(moments:true)?.contains("Still testing")==true && studio.exportHold(moments:false)==nil,"and says so: \(studio.exportHold(moments:true) ?? "no reason")")}
        let narrow=try await build(studio,"narrow")
        expect(narrow.text,"narrow",["Festival version (studio's own name)",studio.label(studio.sites[0]),"another site 19"],not:[between,SampleStudy.shortCut,"moments changed","28 people"]+studio.sites.dropFirst().map(studio.label))
        studio.selection=AudienceSelection(cut:full,viewing:.repeated)
        let repeats=try await build(studio,"repeats")
        expect(repeats.text,"repeats",["There are no repeat viewings here. Shared movement is tested on first viewings only.","first viewings 28"],not:["viewers turned","viewers changed"])
        opens(repeats,"repeats",["Nobody is counted"],not:feelings)
        studio.selection=AudienceSelection(cut:full)
        for id in studio.chosen.dropFirst(4).map(\.id) {studio.withdraw(id)}
        let few=try await build(studio,"few")
        expect(few.text,"few",["4 people","5 are needed","withdrawn 24","Fewer than 5 viewers are counted, so scene figures are suppressed."],not:["Face visible","of 4 tested","suppressed suppressed","viewers turned","viewers changed","On average"])
        opens(few,"few",["4 people","of 48 imported sessions","Too few people to test","5 are needed"],not:feelings+["strongest","Movement over the film"])
        check(few.text.range(of:"[0-9]%",options:.regularExpression)==nil,"four viewers give no share: \(few.text)")
        try await button(studio)
        studio.close()
    }
    static func pictureCount(_ document:PDFDocument,_ only:Int?=nil)->Int {
        (only.map{$0..<$0+1} ?? 0..<document.pageCount).reduce(0){total,i in
            var here=0
            guard let page=document.page(at:i)?.pageRef?.dictionary else {return total}
            var resources:CGPDFDictionaryRef?,objects:CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(page,"Resources",&resources),let resources,CGPDFDictionaryGetDictionary(resources,"XObject",&objects),let objects {here=CGPDFDictionaryGetCount(objects)}
            return total+here
        }
    }

    static let planted=[1500,2700,4020,6300]
    static func viewer(_ i:Int,_ length:Int,cut:String="C",signature:String?=nil,usual:UInt64=50,rooms:Bool=false,at planted:[Int]=planted)->StudioPackage {
        var random=SeededGenerator(UInt64(500+i)),mouth=Set<Int>(),head=Set<Int>()
        for s in 0..<length {
            if random.next()%usual==0 {mouth.formUnion([s,s+1])}
            if random.next()%70==0 {head.formUnion([s,s+1])}
        }
        for (n,s) in planted.enumerated() where s<length-9 && (i*7+s)%10<6 {if rooms && n==1 {head.formUnion([s,s+1])} else {mouth.formUnion([s,s+1])}}
        let room=i/10,made=rooms ? Calendar.current.startOfDay(for:start).timeIntervalSince(start)+Double(room/4)*86_400+Double(9+room%4*4)*3600+Double(i%10)*60:Double(i)*600
        return StudioPackage(id:UUID(),study:"S",cut:cut,site:"site \(rooms ? room%3:i%3)",participant:"guest-\(i)-code",made:start.addingTimeInterval(made),duration:Double(length),complete:true,signature:signature,
            bins:(0..<length).map{StudioBin(second:$0,span:1,unknown:1,face:0.95,headTurn:head.contains($0),mouthChange:mouth.contains($0))},retention:.indefinite)
    }
    @MainActor static func room(_ folder:URL,_ packages:[StudioPackage],_ names:[String:String]=[:],_ mapping:CutMapping=CutMapping(source:"b",master:"a",spans:[],confirmedBy:"x",confirmed:start)) async throws -> Studio {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var library=try AudienceLibrary(file:folder.appendingPathComponent("catalog.json"),now:start)
        try library.seed(packages,mapping:mapping,names:names,at:start)
        let studio=Studio(file:library.file)
        await studio.settled()
        return studio
    }
    @MainActor static func sparse(_ folder:URL) async throws {
        let quiet=try await room(folder.appendingPathComponent("quiet"),(0..<12).map{viewer($0,900)})
        let made=try await build(quiet,"quiet")
        expect(made.text,"quiet",["12 people","No film was open","no moment stood out from chance"],not:["guest-","INVENTED","Notes from the team"])
        opens(made,"quiet",["12 people","No shared moment stood out","12 viewers over","Movement over the film"],not:["strongest"])
        check(made.document.pageCount<=3 && pictureCount(made.document)==0,"a small result stays short")
        quiet.close()
        let short=try await room(folder.appendingPathComponent("short"),(0..<12).map{viewer($0,90)})
        let brief=try await build(short,"short")
        expect(brief.text,"short",["Shared movement needs a film of at least 2 minutes"],not:["No shared moment stood out"])
        opens(brief,"short",["12 people","The film is too short to test"],not:["strongest"])
        short.close()
    }

    @MainActor final class Pulse {
        private(set) var longest=0.0
        private var stopped=false
        init() {beat(CACurrentMediaTime())}
        private func beat(_ last:Double) {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.004){[weak self] in
                MainActor.assumeIsolated {
                    guard let self,!self.stopped else {return}
                    let now=CACurrentMediaTime()
                    self.longest=max(self.longest,now-last)
                    self.beat(now)
                }
            }
        }
        func stop() {stopped=true}
    }
    static func reel(_ url:URL,seconds:Int,step:Int=10) async throws {
        let writer=try AVAssetWriter(outputURL:url,fileType:.mov)
        let picture=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:480,AVVideoHeightKey:200])
        let pixels=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:picture,sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:480,kCVPixelBufferHeightKey as String:200])
        writer.add(picture)
        guard writer.startWriting() else {throw writer.error!}
        writer.startSession(atSourceTime:.zero)
        for n in 0..<seconds/step {
            try await SampleStudy.ready(writer,picture)
            var buffer:CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil,pixels.pixelBufferPool!,&buffer)
            CVPixelBufferLockBaseAddress(buffer!,[])
            let c=CGContext(data:CVPixelBufferGetBaseAddress(buffer!),width:480,height:200,bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(buffer!),
                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue)!
            func tone(_ k:Double)->CGColor {NSColor(hue:(Double(n)*0.137+k).truncatingRemainder(dividingBy:1),saturation:0.4,brightness:0.25+k,alpha:1).cgColor}
            c.setFillColor(tone(0.1));c.fill(CGRect(x:0,y:0,width:480,height:200))
            c.setFillColor(tone(0.3));c.fill(CGRect(x:0,y:0,width:480,height:50+n%5*12))
            c.setFillColor(tone(0.6));c.fillEllipse(in:CGRect(x:60+n%11*28,y:40,width:70,height:120))
            CVPixelBufferUnlockBaseAddress(buffer!,[])
            pixels.append(buffer!,withPresentationTime:CMTime(value:CMTimeValue(n*step),timescale:1))
        }
        picture.markAsFinished()
        writer.endSession(atSourceTime:CMTime(value:CMTimeValue(seconds),timescale:1))
        await writer.finishWriting()
        guard writer.status == .completed else {throw writer.error!}
    }
    @MainActor static func large(_ folder:URL) async throws {
        let film=folder.appendingPathComponent("Two Hours North.mov"),place=folder.appendingPathComponent("large")
        let signature=try identity(film)
        try ShotCache(folder:place.appendingPathComponent("Shots")).save(ShotList(duration:7200,fps:24,starts:(0..<720).map{Double($0)*10},fades:[],proposal:[0]),signature)
        let studio=try await room(place,(0..<120).map{viewer($0,7200,signature:signature,rooms:true)})
        studio.open(film)
        try await until{studio.duration>0 && studio.scenes.shots != nil}
        studio.use(FilmClock(rate:FrameRate(24),starting:"01:00:00:00",drop:false))
        studio.arrange((0..<90).map{FilmScene(start:Double($0)*80,name:$0%7==3 ? "\(arabic) \($0+1)":"Scene name \($0+1)")})
        let lines=["Trim the walk and keep the footsteps.","Hold the wide shot four frames longer before the cut. The line lands late in two of the screenings, so check it against the shorter take first.","Good as it is.","Try the alternate music entrance here and test it again with the same group."]
        for i in 0..<60 {_=studio.save(AudienceNote(master:Double(i)*117+41,text:"Note number \(i). "+lines[i%4],verdict:Verdict.allCases[i%4],made:start))}
        while studio.busy != nil || studio.testing {await studio.settled();try await Task.sleep(for:.milliseconds(20))}
        let pulse=Pulse(),began=CACurrentMediaTime(),desk=ReportDesk()
        desk.make(studio)
        await desk.settled()
        let took=CACurrentMediaTime()-began
        pulse.stop()
        guard let file=desk.file else {preconditionFailure("large: \(desk.problem ?? "no file")")}
        print(String(format:"LARGE %.2f s, longest main-thread wait %.0f ms, %d bytes",took,pulse.longest*1000,file.data.count))
        check(took<15,"120 viewers for two hours took \(took) seconds")
        check(pulse.longest<0.1,"the window froze for \(pulse.longest) seconds")
        let (document,text)=read(file.data)
        try keep(document,"large")
        fits(document,"large")
        expect(text,"large",["120 people","Scene name 90","Note number 59"])
        let found=studio.reactions!.moments
        check(found.count==4,"four planted moments: \(found.map(\.sentence))")
        let twice=found[0].screenings.filter{$0.site=="site 0"}.prefix(2)
        check(twice.count==2 && Calendar.current.isDate(twice[0].started,inSameDayAs:twice[1].started),"one site screened twice in a day")
        for s in twice {row(text,"large",["site 0, "+s.started.formatted(date:.abbreviated,time:.shortened),"\(s.moved) of \(s.tested)"])}
        opens((file,document,text),"large",["120 people","3 of 4 shared moments, strongest first","Movement over the film"],not:feelings)
        let ranked=found.sorted{Double($0.moved)-$0.expected>Double($1.moved)-$1.expected}.map{studio.clock.code(at:Double($0.start))}
        opens((file,document,text),"large order",Array(ranked.prefix(3)))
        let last=text.range(of:ranked[3]),others=text.range(of:"Other shared moments")
        check(last != nil && others != nil && others!.upperBound<=last!.lowerBound,"the fourth moment is listed after the strongest three")
        studio.close()
    }

    @MainActor static func ready(_ studio:Studio) async throws {
        while studio.busy != nil || studio.testing {await studio.settled();try await Task.sleep(for:.milliseconds(5))}
    }
    @MainActor static func pair(_ folder:URL) async throws {
        let film=folder.appendingPathComponent("Two Hours North.mov"),place=folder.appendingPathComponent("pair"),master=try identity(film),other=String(repeating:"5",count:64)
        try ShotCache(folder:place.appendingPathComponent("Shots")).save(ShotList(duration:7200,fps:24,starts:(0..<720).map{Double($0)*10},fades:[],proposal:[0]),master)
        // The second cut drops master seconds 3900 to 4500 and replaces 5000 to 5060.
        let map=CutMapping(source:other,master:master,spans:[CutSpan(source:0...3900,master:0,rate:1),CutSpan(source:3900...4400,master:4500,rate:1),CutSpan(source:4460...6600,master:5060,rate:1)],confirmedBy:"x",confirmed:start)
        let studio=try await room(place,(0..<120).map{$0<60 ? viewer($0,7200,signature:master,rooms:true,at:[1500,2700,4020,5030,6300]):viewer($0,6600,cut:"D",signature:other,rooms:true,at:[1500,4430,5700])},["C":"Festival version","D":"Shorter version for the second festival"],map)
        studio.selection=AudienceSelection(cut:"C")
        studio.open(film)
        try await until{studio.duration>0 && studio.scenes.shots != nil}
        studio.use(FilmClock(rate:FrameRate(24),starting:"01:00:00:00",drop:false))
        studio.arrange((0..<90).map{FilmScene(start:Double($0)*80,name:"Scene name \($0+1)")})
        studio.compareCut="D"
        try await ready(studio)
        if studio.changes.testing {check(!studio.reportReady,"the report waits for the comparison")}
        let desk=ReportDesk(),comparing=Pulse()
        desk.make(studio)
        await studio.changes.settled()
        comparing.stop()
        let pulse=Pulse()
        await desk.settled()
        pulse.stop()
        check(desk.file != nil,"the pair report is made: \(desk.problem ?? "")")
        let made=try await build(studio,"pair")
        print("PAIR",Int(comparing.longest*1000),"ms while comparing,",Int(pulse.longest*1000),"ms while making",made.file.data.count,"bytes")
        check(pulse.longest<0.1,"the window froze for \(pulse.longest) seconds")
        let found=studio.changes.found!,kinds=found.rows.map(\.verdict)
        for kind in [CutChange.Verdict.changed,.similar,.absent(.other),.unmatched(.other),.unplaced(.other)] {check(kinds.contains(kind),"\(kind) is planted: \(found.rows)")}
        opens(made,"pair",["60 people","\(kinds.filter{$0 == .changed}.count) of \(kinds.count) moments changed in ","for the second festival","Movement over the film"],not:feelings)
        let part=section(made.text,"pair",to:"Other shared moments")
        expect(part,"pair",["Changed","No clear change","Cut out of Shorter version for the second festival","Not matched in Shorter version","Not matched to the open film","The time is in that cut.",found.reach!,found.limits]+found.rows.flatMap{r in r.lines("Festival version","Shorter version for the second festival").prefix(1)})
        studio.compareCut=nil
        let plain=try await build(studio,"pair-alone")
        expect(plain.text,"pair alone",["60 people"],not:[between,"Shorter version","moments changed"])
        studio.close()
    }
    @MainActor static func refused(_ folder:URL,_ film:URL) async throws {
        let studio=Studio(file:try SampleStudy.library(in:folder.appendingPathComponent("refused"),film:film).file),short=StudioPackage.code(study:SampleStudy.study,cut:SampleStudy.shortCut)
        await studio.settled()
        studio.selection=AudienceSelection(cut:full)
        studio.compareCut=short
        let blind=try await build(studio,"refused")
        expect(section(blind.text,"refused",to:"Screening by screening"),"refused",["Sample full cut and Sample short cut were not compared.",ComparisonRefusal.noMaster.rawValue],not:["28 people","Stripes"])
        check(!page(blind.document,0).contains("moments changed"),"a refused comparison claims no change")
        studio.open(film)
        try await until{studio.duration>0 && studio.scenes.shots != nil}
        for p in studio.sessions.filter({$0.cut==short}).dropFirst(4) {studio.withdraw(p.id)}
        let few=try await build(studio,"few-other"),part=section(few.text,"few other",to:"Screening by screening")
        expect(part,"few other",["Sample short cut, 4 people",studio.changes.found!.line!,"Too few viewers","Sample short cut: fewer than 5 viewers measured."],not:["moments changed"])
        check(part.range(of:"Sample short cut: [0-9]",options:.regularExpression)==nil,"four viewers of the second cut give no count: \(part)")
        studio.close()
        let twice=try await room(folder.appendingPathComponent("twice"),(0..<12).flatMap{i in [viewer(i,208,signature:try! identity(film)),viewer(i,208,cut:"D",signature:try! identity(film))]})
        twice.selection=AudienceSelection(cut:"C")
        twice.open(film)
        try await until{twice.duration>0 && twice.scenes.shots != nil}
        twice.compareCut="D"
        try await ready(twice)
        let why=twice.comparison?.refusal?.rawValue ?? twice.changes.found!.line!
        let same=try await build(twice,"seen")
        expect(same.text,"seen",["C and D were not compared. "+why],not:["moments changed"])
        twice.close()
    }

    @MainActor static func interrupted(_ folder:URL,_ film:URL) async throws {
        let studio=Studio(file:try SampleStudy.library(in:folder.appendingPathComponent("interrupted"),film:film).file)
        await studio.settled()
        studio.selection=AudienceSelection(cut:full)
        studio.open(film)
        try await until{studio.duration>0 && studio.scenes.shots != nil}
        let desk=ReportDesk()
        desk.make(studio)
        desk.cancel()
        await desk.settled()
        check(desk.file==nil && desk.progress==nil && desk.problem==nil,"a cancelled report leaves nothing behind")
        desk.make(studio)
        try await until{(desk.progress ?? 0)>0}
        studio.withdraw(studio.chosen[0].id)
        await desk.settled()
        check(desk.file==nil && desk.problem != nil,"a guest withdrawn during the work never reaches the file")
        desk.make(studio)
        await desk.settled()
        check(desk.file.map{read($0.data).1.contains("27 people")}==true,"the next report counts the guests who remain")
        desk.make(studio)
        studio.close()
        await desk.settled()
        check(desk.file==nil && desk.progress==nil,"closing the studio ends the work")
    }

    @MainActor static func button(_ studio:Studio) async throws {
        let desk=ReportDesk(),size=CGSize(width:234,height:90)
        let host=NSHostingView(rootView:ReportButton(studio:studio,desk:desk).frame(width:size.width,height:size.height).background(paper).foregroundStyle(.white).tint(coral).environment(\.colorScheme,.dark))
        let window=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
        window.appearance=NSAppearance(named:.darkAqua)
        window.contentView=host
        defer {window.contentView=nil}
        func shoot(_ name:String) throws {
            // A nested run loop redraws the view while the report's own work waits, so the save panel never opens here.
            RunLoop.main.run(until:Date().addingTimeInterval(0.15))
            host.layoutSubtreeIfNeeded()
            guard let shots=ProcessInfo.processInfo.environment["REVERSE_SHOTS"] else {return}
            let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:shots).appendingPathComponent("report-button-\(name).png"))
        }
        try shoot("ready")
        let press=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command,.shift],timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"r",charactersIgnoringModifiers:"r",isARepeat:false,keyCode:15)!
        check(window.performKeyEquivalent(with:press) && desk.progress != nil,"Command-Shift-R starts the report")
        try shoot("working")
        desk.cancel()
        await desk.settled()
    }
}
