import Foundation
import AVFoundation
import CoreGraphics

@main enum ShotChecks {
    static var failures=0
    static func check(_ ok:Bool,_ message:String) {
        if !ok {failures+=1}
        print(ok ? "ok  ":"FAIL",message)
    }
    static func near(_ a:Double?,_ b:Double,_ slack:Double=1e-9)->Bool {a.map{abs($0-b)<=slack} ?? false}

    static let size=CGSize(width:320,height:180),fps=24
    static let grain:CGImage={
        var random=SeededGenerator(77)
        let side=512
        var bytes=(0..<side*side).map{_ in UInt8.random(in:0...255,using:&random)}
        return bytes.withUnsafeMutableBytes{raw in
            CGContext(data:raw.baseAddress,width:side,height:side,bitsPerComponent:8,bytesPerRow:side,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)!.makeImage()!
        }
    }()
    static func film(_ url:URL,_ frames:Int,_ paint:(CGContext,Int)->Void) async throws {
        let writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:Int(size.width),AVVideoHeightKey:Int(size.height),
            AVVideoCompressionPropertiesKey:[AVVideoAverageBitRateKey:1_500_000,AVVideoMaxKeyFrameIntervalKey:48]])
        let pixels=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:Int(size.width),kCVPixelBufferHeightKey as String:Int(size.height)])
        input.expectsMediaDataInRealTime=false
        writer.add(input)
        precondition(writer.startWriting())
        writer.startSession(atSourceTime:.zero)
        for n in 0..<frames {
            try await SampleStudy.ready(writer,input)
            var buffer:CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil,pixels.pixelBufferPool!,&buffer)
            CVPixelBufferLockBaseAddress(buffer!,[])
            let c=CGContext(data:CVPixelBufferGetBaseAddress(buffer!),width:Int(size.width),height:Int(size.height),bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(buffer!),
                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue)!
            paint(c,n)
            CVPixelBufferUnlockBaseAddress(buffer!,[])
            precondition(pixels.append(buffer!,withPresentationTime:CMTime(value:CMTimeValue(n),timescale:CMTimeScale(fps))))
        }
        input.markAsFinished()
        await writer.finishWriting()
        precondition(writer.status == .completed)
    }
    static func place(_ c:CGContext,_ seed:Int,shift:Double=0,light:Double=1,frame:Int=0,noise:Double=0.06) {
        var random=SeededGenerator(UInt64(seed))
        func unit()->Double {Double.random(in:0..<1,using:&random)}
        let base=[unit(),unit(),unit()].map{0.15+0.5*$0}
        func fill(_ k:Double) {c.setFillColor(CGColor(red:min(1,base[0]*k*light),green:min(1,base[1]*k*light),blue:min(1,base[2]*k*light),alpha:1))}
        fill(1);c.fill(CGRect(origin:.zero,size:size))
        fill(0.5);c.fill(CGRect(x:0,y:0,width:size.width,height:size.height*(0.2+0.3*unit())))
        for _ in 0..<14 {
            fill(0.4+1.4*unit())
            c.fill(CGRect(x:size.width*(unit()*3-1)-shift,y:size.height*unit()*0.8,width:size.width*(0.06+0.2*unit()),height:size.height*(0.1+0.4*unit())))
        }
        c.setAlpha(noise)
        c.draw(grain,in:CGRect(x:-Double(frame*37%190),y:-Double(frame*53%330),width:512,height:512))
        c.setAlpha(1)
    }
    static func veil(_ c:CGContext,_ tone:Double,_ alpha:Double) {
        c.setFillColor(CGColor(red:tone,green:tone,blue:tone,alpha:alpha));c.fill(CGRect(origin:.zero,size:size))
    }
    static func score(_ found:[Double],_ truth:[Double],_ rate:Double)->(precision:Double,recall:Double,errors:[Int]) {
        var left=found,errors=[Int]()
        for t in truth {
            guard let i=left.indices.min(by:{abs(left[$0]-t)<abs(left[$1]-t)}) else {continue}
            let e=Int(((left[i]-t)*rate).rounded())
            if abs(e)<=1 {errors.append(e);left.remove(at:i)}
        }
        return (found.isEmpty ? 0:Double(errors.count)/Double(found.count),Double(errors.count)/Double(max(1,truth.count)),errors)
    }
    static func frames(_ s:ShotList)->[Int] {s.starts.dropFirst().map{Int(($0*Double(fps)).rounded())}}

    static func memory()->Double {
        var usage=rusage()
        getrusage(RUSAGE_SELF,&usage)
        return Double(usage.ru_maxrss)/1_048_576
    }
    static func report(_ label:String,_ found:ShotList,_ truth:[Double])->(precision:Double,recall:Double) {
        let s=score(Array(found.starts.dropFirst()),truth,found.fps)
        print(String(format:"MEASURED %@ precision %.1f%% recall %.1f%% of %d cuts, %d found, off by one frame %d, worst %d",label,s.precision*100,s.recall*100,truth.count,found.starts.count-1,
            s.errors.filter{$0 != 0}.count,s.errors.map(abs).max() ?? 0))
        return (s.precision,s.recall)
    }

    static func cuts(_ folder:URL) async throws {
        let sample=folder.appendingPathComponent("sample.mp4")
        try await SampleStudy.film(to:sample)
        let truth=Array(SampleStudy.shotStarts.dropFirst())
        let whole=try await ShotFinder.find(sample)
        let s=report("sample",whole,truth)
        check(s.precision>=0.95 && s.recall>=0.95,"sample film: 95% precision and recall within one frame")
        check(near(whole.duration,SampleStudy.duration,0.1) && near(whole.fps,24,0.01),"length and rate are read from the film")
        let pieces=try await ShotFinder.find(sample,chunk:16,lanes:3)
        check(pieces==whole && whole.starts.count>1,"reading in pieces that meet on a cut changes nothing")
        check(whole.fades.isEmpty,"no fade is reported where none exists")

        let controls:[(String,Int,@Sendable (CGContext,Int)->Void,[Int],Int)]=[
            ("a static shot with grain",144,{c,n in place(c,1,frame:n)},[],0),
            ("a slow pan",192,{c,n in place(c,2,shift:Double(n)*0.8,frame:n)},[],0),
            ("a slow drift with a shaking camera",192,{c,n in place(c,3,shift:Double(n)*0.2+4*sin(Double(n)*1.9),frame:n)},[],0),
            ("a fast pan",144,{c,n in place(c,4,shift:Double(max(0,min(24,n-60)))*24,frame:n)},[],0),
            ("a one-frame flash",144,{c,n in place(c,5,frame:n);if n==70 {veil(c,1,1)}},[],0),
            ("a dying three-frame flash",144,{c,n in place(c,6,frame:n);if (70..<73).contains(n) {veil(c,1,1-0.3*Double(n-70))}},[],0),
            ("a one-frame flash on a cut",144,{c,n in place(c,n<70 ? 7:8,frame:n);if n==70 {veil(c,1,1)}},[70],0),
            ("a strobe",144,{c,n in place(c,9,frame:n);if (48..<96).contains(n) && n/2%2==0 {veil(c,1,0.8)}},[],0),
            ("lights switched off",144,{c,n in place(c,10,light:n<70 ? 1:0.45,frame:n)},[],0),
            ("a title that pops on",144,{c,n in place(c,11,frame:n);if n>=70 {c.setFillColor(CGColor(red:1,green:1,blue:1,alpha:1));c.fill(CGRect(x:70,y:20,width:180,height:26))}},[],0),
            ("a fade through black",192,{c,n in place(c,n<92 ? 12:13,frame:n);veil(c,0,1-min(1,max(0,Double(abs(n-92)-8)/40)))},[],1),
            ("a two-second dissolve",192,{c,n in place(c,14,frame:n);c.setAlpha(min(1,max(0,Double(n-70)/48)));c.beginTransparencyLayer(auxiliaryInfo:nil);place(c,15,frame:n);c.endTransparencyLayer()},[],0),
            ("a cut between two dark shots",144,{c,n in place(c,n<70 ? 16:17,light:0.16,frame:n,noise:0.02)},[70],0),
            ("a cut to black and back",192,{c,n in if n<70 || n>=118 {place(c,n<70 ? 18:19,frame:n)} else {veil(c,0,1)}},[70,118],0),
            ("a cut into a shaking, flickering shot of a very different place",144,{c,n in n<70 ? place(c,64,frame:n):place(c,21,shift:140*sin(Double(n)*2.1),light:n%2==0 ? 1.25:0.85,frame:n)},[70],0),
            ("a cut out of a shaking, flickering shot to a very different place",144,{c,n in n<70 ? place(c,21,shift:140*sin(Double(n)*2.1),light:n%2==0 ? 1.25:0.85,frame:n):place(c,64,frame:n)},[70],0),
            ("ten-frame shots",200,{c,n in place(c,200+n/10,frame:n)},Array(stride(from:10,to:200,by:10)),0),
        ]
        let results=try await withThrowingTaskGroup(of:(Int,ShotList).self) {group in
            var found=[Int:ShotList]()
            for (i,control) in controls.enumerated() {
                if i>=5,let (k,shots)=try await group.next() {found[k]=shots}
                group.addTask {
                    let url=folder.appendingPathComponent("control-\(i).mp4")
                    try await film(url,control.1,control.2)
                    return (i,try await ShotFinder.find(url,lanes:1))
                }
            }
            for try await (k,shots) in group {found[k]=shots}
            return found
        }
        for (i,(name,_,_,expected,fades)) in controls.enumerated() {
            guard let found=results[i] else {check(false,name);continue}
            let hard=found.starts.dropFirst().filter{!found.fades.contains($0)}.map{Int(($0*24).rounded())}
            check(hard.count==expected.count && zip(hard,expected).allSatisfy{abs($0-$1)<=1} && found.fades.count==fades,"\(name): cuts \(hard) expected \(expected), fades \(found.fades.map{Int(($0*24).rounded())})")
        }

        let ticks=Ticks()
        _=try await ShotFinder.find(sample,chunk:20){ticks.add($0)}
        check(ticks.all.count>5 && ticks.all.last==1 && zip(ticks.all,ticks.all.dropFirst()).allSatisfy{$0<=$1},"progress only rises and ends at one")
        let halted=Ticks(),job=Task.detached{try await ShotFinder.find(sample,chunk:2,lanes:2){halted.add($0)}}
        let patience=Date().addingTimeInterval(2)
        while halted.all.isEmpty && Date()<patience {try await Task.sleep(nanoseconds:1_000_000)}
        let asked=Date()
        job.cancel()
        var stopped=false
        do {_=try await job.value} catch is CancellationError {stopped=true}
        check(stopped && Date().timeIntervalSince(asked)<5 && (halted.all.last ?? 1)<1,"stopping ends the search at once")
        let words=folder.appendingPathComponent("words.mp4")
        try Data("not a film".utf8).write(to:words)
        check((try? await ShotFinder.find(words))==nil,"a file that is not a film is refused")

        let cache=ShotCache(folder:folder.appendingPathComponent("Shots")),key=try identity(sample)
        check(cache.load(key)==nil,"nothing is held before the first search")
        try cache.save(whole,key)
        let began=Date()
        check(cache.load(key)==whole && Date().timeIntervalSince(began)<1,"a reopened film returns the same shots at once")
        check(cache.load(String(repeating:"0",count:64))==nil && cache.load("../sample-catalog")==nil,"another film has no shots held")
        try Data("{".utf8).write(to:cache.folder.appendingPathComponent(key+".json"))
        check(cache.load(key)==nil,"a damaged file is searched again")
        try cache.save(ShotList(version:99,duration:10,fps:24,starts:[0],fades:[],proposal:[0]),key)
        check(cache.load(key)==nil,"shots found by another version are searched again")
    }

    static func proposals(_ folder:URL) async throws {
        let url=folder.appendingPathComponent("scenes.mp4")
        let lengths=[6,5,8,6,7],shot=48
        var plan=[Int](),truth=[Double]()
        for (i,n) in lengths.enumerated() {
            truth.append(Double(plan.count*shot)/24)
            for k in 0..<n {plan.append(500+i*10+k%2)}
        }
        try await film(url,plan.count*shot){c,n in place(c,plan[n/shot],shift:Double(n%shot)*0.3,frame:n)}
        let found=try await ShotFinder.find(url)
        check(found.starts.count==plan.count,"alternating shots are all found: \(found.starts.count) of \(plan.count)")
        check(found.proposal.count==truth.count && zip(found.proposal,truth).allSatisfy{abs($0-$1)<=1.0/24+1e-6},"shots that return to one another stay in one scene: \(found.proposal)")
        check(found.proposal.allSatisfy(found.starts.contains),"a proposed scene starts on a shot")
        check(found.ranked.map{Set($0.prefix(found.proposal.count-1))==Set(found.proposal.dropFirst())}==true && found.regrouped(1)?.proposal.count==truth.count+1 && found.regrouped(-1)?.proposal.count==truth.count-1,"a searched film can be regrouped without another search")
    }

    static func editing(_ folder:URL) throws {
        let shots=ShotList(duration:100,fps:24,starts:[0,10,25,40,60,80],fades:[],proposal:[0,25,60])
        let first=shots.scenes
        check(first.map(\.start)==[0,25,60] && first.allSatisfy{$0.name==nil},"the proposal starts unnamed")
        check(first.index(at:0)==0 && first.index(at:24.99)==0 && first.index(at:25)==1 && first.index(at:400)==2 && [FilmScene]().index(at:3)==nil,"a time belongs to one scene")
        check(first.end(0,100)==25 && first.end(2,100)==100,"a scene ends where the next begins")
        check(shots.count(0..<25)==2 && shots.count(60..<100)==2,"shots are counted per scene")
        let named=first.renamed(25,"  The joke ")
        check(named[1].name=="The joke" && named.renamed(25,"  ")[1].name==nil && named[0].name==nil,"a scene takes a name and gives it up")
        let merged=named.merged(0)
        check(merged.map(\.start)==[0,60] && merged[0].name=="The joke","merging keeps the only name there is")
        check(named.merged(60)==named,"the last scene has nothing to merge with")
        check(named.renamed(0,"Dawn").merged(0)[0].name=="Dawn","merging keeps the first name")
        let many=[0.0,10,25,40,60,80].map{FilmScene(start:$0)}.renamed(25,"The joke").renamed(60,"Dinner")
        check(many.merged(10,through:60).map(\.start)==[0,10,80] && many.merged(10,through:60)[1].name=="The joke","several scenes merge in one step and keep the first name among them")
        check(many.merged(60,through:10)==many.merged(10,through:60) && many.merged(25,through:25)==many && many.merged(10,through:61)==many,"a range reads the same from either end, and one scene or a missing one merges nothing")
        check(many.merged(0,through:80).map(\.start)==[0],"every scene can become one")
        let frame=1.0/24
        check(many.stop(-1,from:25+frame/4,frame:frame,rolling:false)==10 && many.stop(-1,from:31,frame:frame,rolling:false)==25 && many.stop(-1,from:frame/4,frame:frame,rolling:false)==nil,"the previous scene button leaves a scene's first frame and returns to the start from its middle")
        check(many.stop(-1,from:25.5,frame:frame,rolling:true)==10 && many.stop(1,from:25+frame/4,frame:frame,rolling:false)==40 && many.stop(1,from:80+frame/4,frame:frame,rolling:false)==nil,"the next scene button moves on and ends at the last scene")

        var history=SceneHistory()
        check(history.undo()==nil && history.redo()==nil,"nothing to undo at first")
        history.add(SceneEdit(name:"Rename",before:nil,after:first))
        history.add(SceneEdit(name:"Merge",before:first,after:merged))
        check(history.undo()?.before==first && history.undo()?.before==[FilmScene]?.none && history.past.isEmpty && history.future.count==2,"several edits undo in turn, back to the suggestion")
        check(history.redo()?.after==first && history.redo()?.after==merged && history.redo()==nil,"undone edits come back in order")
        _=history.undo()
        history.add(SceneEdit(name:"Split",before:first,after:named))
        check(history.redo()==nil && history.past.map(\.name)==["Rename","Split"],"a new edit ends what could be redone")
        let split=named.split(at:40.1,shots:shots)
        check(split?.map(\.start)==[0,25,40,60] && split?[1].name=="The joke" && split?[2].name==nil,"a split lands on a cut a few frames away")
        check(named.split(at:33,shots:shots)?.map(\.start)==[0,25,33,60],"a split away from any cut stays at the playhead")
        check(named.split(at:25,shots:shots)==nil && named.split(at:60.1,shots:shots)==nil && named.split(at:100,shots:shots)==nil,"a split at an existing edge is refused")

        let master=String(repeating:"a",count:64),file=folder.appendingPathComponent("catalog.json")
        try Data(#"{"receipts":[],"conflicts":[],"mappings":[],"notes":{}}"#.utf8).write(to:file)
        var library=try AudienceLibrary(file:file)
        check(library.catalog.scenes==nil,"a catalog without scenes still opens")
        try library.arrange(split,master:master)
        check(try AudienceLibrary(file:file).catalog.scenes?[master]==split,"scenes survive reopening")
        check((try? library.arrange([FilmScene(start:5)],master:master))==nil && (try? library.arrange([FilmScene(start:0),FilmScene(start:9),FilmScene(start:9)],master:master))==nil
            && library.catalog.scenes?[master]==split,"scenes out of order are refused")
        try library.arrange(nil,master:master)
        check(try AudienceLibrary(file:file).catalog.scenes?[master]==nil,"returning to the proposal clears the stored scenes")
        let blocker=folder.appendingPathComponent("blocker")
        try Data().write(to:blocker)
        var stuck=try AudienceLibrary(file:blocker.appendingPathComponent("catalog.json"))
        check((try? stuck.arrange(split,master:master))==nil && stuck.catalog.scenes==nil,"a failed write leaves no unsaved scenes")
    }

    static func regrouping(_ folder:URL) throws {
        let shots=ShotList(duration:200,fps:24,starts:stride(from:0,to:200,by:10).map{Double($0)},fades:[],proposal:[0,50,100],ranked:[100,50,150,20,120,70,10,170])
        var up=[shots]
        while let next=up.last!.regrouped(1) {up.append(next)}
        check(up.map(\.proposal.count)==[3,4,5,6,8,9],"more scenes come in steps until the kept order runs out: \(up.map(\.proposal.count))")
        check(zip(up,up.dropFirst()).allSatisfy{Set($0.proposal).isSubset(of:$1.proposal)} && up.allSatisfy(\.sound) && up[1].proposal==[0,50,100,150],"asking for more keeps every edge already there")
        check(up[1].starts==shots.starts && up[1].regrouped(-1)==shots,"fewer takes the last edges away again and leaves the shots alone")
        check(shots.regrouped(-1)?.proposal==[0,100] && shots.regrouped(-1)?.regrouped(-1)==nil,"two scenes are the fewest")
        let cache=ShotCache(folder:folder.appendingPathComponent("Grouped")),key=String(repeating:"b",count:64)
        try cache.save(up[2],key)
        check(cache.load(key)==up[2],"a chosen grouping is there when the film opens again")
        try Data(#"{"version":1,"duration":200,"fps":24,"starts":[0,50,100],"fades":[],"proposal":[0,100]}"#.utf8).write(to:cache.folder.appendingPathComponent(key+".json"))
        let old=cache.load(key)
        check(old?.starts==[0,50,100] && old?.ranked==nil && old?.regrouped(1)==nil,"shots kept by an older app still open, without a grouping control")
        try cache.save(ShotList(duration:200,fps:24,starts:[0,50,100],fades:[],proposal:[0,100],ranked:[100,60]),key)
        check(cache.load(key)==nil,"an order that names no shot is searched again")
    }

    static func figures() {
        let master=String(repeating:"a",count:64),selection=AudienceSelection(cut:"Cut")
        func viewer(_ i:Int,length:Int=100,face:(Int)->Double={_ in 1},head:Set<Int>=[],mouth:Set<Int>=[],signature:String?=nil)->StudioPackage {
            StudioPackage(id:UUID(),study:"Study",cut:"Cut",site:"Site",participant:"P\(i)",made:Date(timeIntervalSince1970:Double(i)),duration:Double(length),complete:true,signature:signature ?? master,
                bins:(0..<length).map{StudioBin(second:$0,span:1,unknown:1,face:face($0),headTurn:head.contains($0),mouthChange:mouth.contains($0))},retention:.indefinite)
        }
        let shots=ShotList(duration:100,fps:24,starts:[0,10,20,40],fades:[],proposal:[0,20,40]),scenes=shots.scenes
        func table(_ sessions:[StudioPackage],_ moments:[ClosedRange<Double>]=[])->SceneTable {
            SceneTable(scenes,shots:shots,sessions:sessions,selection:selection,moments:moments){$0.signature==master ? .signature:.unaligned}
        }
        let busy=viewer(0,mouth:Set(20..<40)),quiet=(1..<5).map{viewer($0)}
        let t=table([busy]+quiet,[21...23,39...45,50...51])
        guard t.rows.count==3 else {check(false,"one row per scene: \(t.rows.count)");return}
        check(t.rows.map(\.number)==[1,2,3] && t.rows.map(\.length)==[20,20,60] && t.rows.map(\.shots)==[2,1,1],"rows carry place, length and shots")
        check(near(t.rows[1].figures[.mouth]?.share,0.2) && t.rows[1].figures[.mouth]?.viewers==5,"each viewer weighs the same")
        check(near(t.rows[1].figures[.mouth]?.share,0.2) && near(t.rows[0].figures[.mouth]?.share,0),"a scene is set against the rest of the film")
        check(t.rows.map(\.moments)==[0,2,1],"a passed moment counts once, where it starts")
        check(near(t.rows[1].figures[.mouth]?.compared?.usual,0) && near(t.rows[0].figures[.mouth]?.compared?.usual,0.05) && t.rows[1].figures[.mouth]?.compared?.points==20 && t.rows[0].figures[.mouth]?.compared?.points == -5,"a scene carries the film's usual rate and the points between them")
        check(t.rows[1].tested(of:t.viewers)=="5 of 5 tested","people tested are named once when every figure shares them: \(t.rows[1].tested(of:t.viewers))")
        let close=SceneFigure.Compared(share:0.054,usual:0.046,viewers:9)
        check(close.points==0,"the points follow the two figures shown")
        let few=table(quiet)
        check(few.rows.count==3 && few.rows.allSatisfy{$0.figures.values.allSatisfy{$0.share==nil && $0.compared==nil}} && few.viewers==4,"fewer than five viewers stay suppressed")
        check(few.rows[0].tested(of:few.viewers)=="Fewer than 5 people","a group under five is not sized: \(few.rows[0].tested(of:few.viewers))")

        let hidden=(5..<10).map{viewer($0,face:{(20..<40).contains($0) ? 0:1})}
        let h=table(hidden+[busy])
        check(near(h.rows[1].figures[.face]?.share,1.0/6) && h.rows[1].figures[.mouth]?.share==nil && h.rows[1].figures[.mouth]?.viewers==1,"a hidden face leaves movement unknown, not still")
        check(h.rows[1].tested(of:h.viewers)=="fewer than 5 of 6 tested · face visible 6","a figure with other people behind it says so: \(h.rows[1].tested(of:h.viewers))")
        let left=(10..<15).map{viewer($0,length:50)}
        let l=table(left+quiet+[busy])
        check(l.rows[2].figures[.face]?.viewers==5 && l.rows[0].figures[.face]?.viewers==10 && l.rows[0].figures[.face]?.compared?.viewers==5,"five who left early count in the scenes they saw, and stay out of the comparison with a film they mostly missed")
        let steady=(20..<25).map{viewer($0,mouth:Set((0..<100).filter{$0<20 ? $0%5==0:$0%10==0}))},gone=viewer(25,length:20,mouth:Set(0..<20)),g=table(steady+[gone]).rows[0].figures[.mouth],alone=table(steady).rows[0].figures[.mouth]
        check(g==alone && g?.viewers==5 && g?.compared != nil,"the scene, the film and the number of people describe the same people, so nobody is left over to work out: \(g.map{"\($0)"} ?? "none")")
        let walk=table(steady+(30..<36).map{viewer($0,length:20,mouth:Set((0..<20).filter{$0%2==0}))}).rows[0],w=walk.figures[.mouth]
        check(w?.viewers==11 && (w?.share ?? 0)>(alone?.share ?? 1)+0.1 && w?.compared==alone?.compared && w?.apart?.viewers==5 && walk.tested(of:11)=="11 of 11 tested","a walkout stays in the scene's own figure and out of the comparison: \(w.map{"\($0)"} ?? "none")")
        let foreign=(20..<26).map{viewer($0,signature:"other")}
        let mixed=[busy]+quiet+foreign
        check(table(mixed).viewers==5 && table(mixed).viewers==AudienceSummary(mixed,selection:selection){$0.signature==master ? .signature:.unaligned}.sessions,"the scene group is the summary's group")
        let heads=(30..<36).map{viewer($0,head:Set(45..<51))}
        let ranked=table(heads+[busy])
        check(ranked.ordered(.film,falling:false).map(\.number)==[1,2,3] && ranked.ordered(.head,falling:true).first?.number==3 && ranked.ordered(.mouth,falling:true).first?.number==2
            && ranked.ordered(.length,falling:false).map(\.number)==[1,2,3] && ranked.ordered(.shots,falling:true).first?.number==1,"scenes sort by any figure")
        check(h.ordered(.mouth,falling:false).last?.number==2 && h.ordered(.mouth,falling:true).last?.number==2,"a suppressed scene sorts last both ways")
        let half=SceneTable([FilmScene(start:0),FilmScene(start:20.4),FilmScene(start:20.45)],shots:shots,sessions:quiet+[busy],selection:selection){_ in .signature}
        check(half.rows[1].figures[.face]?.share==nil && near(half.rows[2].figures[.face]?.share,1),"a scene shorter than a second has no figure of its own")
        let empty=SceneTable(scenes,shots:shots,sessions:[],selection:nil){_ in .own}
        check(empty.rows.count==3 && empty.rows.allSatisfy{$0.figures.values.allSatisfy{$0.share==nil}},"scenes stand without an audience")

        let long=ShotList(duration:7200,fps:24,starts:(0..<1500).map{Double($0)*4.8},fades:[],proposal:(0..<100).map{Double($0)*72})
        let crowd=(0..<120).map{viewer(100+$0,length:7200)},began=Date()
        let wide=SceneTable(long.scenes,shots:long,sessions:crowd,selection:selection){_ in .signature}
        print(String(format:"MEASURED 120 viewers, 2 hours, 100 scenes in %.2f s",Date().timeIntervalSince(began)))
        check(wide.rows.count==100 && wide.rows[50].figures[.face]?.viewers==120,"a full audience over a long film")
    }

    final class Ticks:@unchecked Sendable {
        private let lock=NSLock()
        private var held=[Double]()
        var all:[Double] {lock.withLock{held}}
        func add(_ x:Double) {lock.withLock{held.append(x)}}
    }

    static func main() async throws {
        setvbuf(stdout,nil,_IOLBF,0)
        if let path=ProcessInfo.processInfo.environment["REVERSE_SHOT_FILM"] {
            let lanes=Int(ProcessInfo.processInfo.environment["REVERSE_SHOT_LANES"] ?? "") ?? 2
            if !FileManager.default.fileExists(atPath:path) {try await SampleStudy.film(to:URL(fileURLWithPath:path));print("WROTE",path);return}
            let before=memory(),began=Date()
            let found=try await ShotFinder.find(URL(fileURLWithPath:path),lanes:lanes)
            let took=Date().timeIntervalSince(began)
            print(String(format:"MEASURED %.0f s of film in %.1f s with %d lanes, %.0f times real time, peak memory %.0f MB from %.0f MB, %d scenes proposed",found.duration,took,lanes,found.duration/took,memory(),before,found.proposal.count))
            let truth=stride(from:0,to:found.duration-1,by:SampleStudy.duration).flatMap{k in SampleStudy.shotStarts.map{$0+k}}.filter{$0>0 && $0<found.duration-0.1}
            _=report("repeated sample",found,truth)
            return
        }
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        figures()
        try editing(folder)
        try regrouping(folder)
        try await cuts(folder)
        try await proposals(folder)
        guard failures==0 else {print("FAILED",failures,"shot checks");exit(1)}
        print("PASS shots")
    }
}
