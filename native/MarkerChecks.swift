import SwiftUI
import AVFoundation

@main enum MarkerChecks {
    nonisolated(unsafe) static var failures=[String]()
    static func expect(_ ok:Bool,_ what:@autoclosure ()->String) {if !ok {failures.append(what());print("FAIL",what())}}

    static func film(_ url:URL,step:CMTime,frames:Int,start:Int32?=nil,quanta:UInt32=30,drop:Bool=false) async throws {
        let writer=try AVAssetWriter(outputURL:url,fileType:.mov)
        let picture=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:160,AVVideoHeightKey:90])
        picture.mediaTimeScale=step.timescale
        let pixels=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:picture,sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:160,kCVPixelBufferHeightKey as String:90])
        writer.add(picture)
        var clock:(AVAssetWriterInput,CMSampleBuffer)?
        if let start {
            var format:CMTimeCodeFormatDescription?,block:CMBlockBuffer?,sample:CMSampleBuffer?
            CMTimeCodeFormatDescriptionCreate(allocator:nil,timeCodeFormatType:kCMTimeCodeFormatType_TimeCode32,frameDuration:step,frameQuanta:quanta,
                flags:kCMTimeCodeFlag_24HourMax|(drop ? kCMTimeCodeFlag_DropFrame:0),extensions:nil,formatDescriptionOut:&format)
            CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:4,blockAllocator:nil,customBlockSource:nil,offsetToData:0,dataLength:4,flags:kCMBlockBufferAssureMemoryNowFlag,blockBufferOut:&block)
            var number=start.bigEndian,size=4
            CMBlockBufferReplaceDataBytes(with:&number,blockBuffer:block!,offsetIntoDestination:0,dataLength:4)
            var timing=CMSampleTimingInfo(duration:CMTimeMultiply(step,multiplier:Int32(frames)),presentationTimeStamp:.zero,decodeTimeStamp:.invalid)
            CMSampleBufferCreateReady(allocator:nil,dataBuffer:block,formatDescription:format,sampleCount:1,sampleTimingEntryCount:1,sampleTimingArray:&timing,sampleSizeEntryCount:1,sampleSizeArray:&size,sampleBufferOut:&sample)
            let input=AVAssetWriterInput(mediaType:.timecode,outputSettings:nil,sourceFormatHint:format)
            picture.addTrackAssociation(withTrackOf:input,type:AVAssetTrack.AssociationType.timecode.rawValue)
            writer.add(input)
            clock=(input,sample!)
        }
        guard writer.startWriting() else {throw writer.error!}
        writer.startSession(atSourceTime:.zero)
        if let (input,sample)=clock {precondition(input.append(sample));input.markAsFinished()}
        for n in 0..<frames {
            try await SampleStudy.ready(writer,picture)
            var buffer:CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil,pixels.pixelBufferPool!,&buffer)
            CVPixelBufferLockBaseAddress(buffer!,[])
            memset(CVPixelBufferGetBaseAddress(buffer!),Int32(n%200),CVPixelBufferGetDataSize(buffer!))
            CVPixelBufferUnlockBaseAddress(buffer!,[])
            precondition(pixels.append(buffer!,withPresentationTime:CMTimeMultiply(step,multiplier:Int32(n))))
        }
        picture.markAsFinished()
        writer.endSession(atSourceTime:CMTimeMultiply(step,multiplier:Int32(frames)))
        await writer.finishWriting()
        guard writer.status == .completed else {throw writer.error!}
    }
    static func frameTimes(_ url:URL) async throws -> (rate:Float,times:[Double]) {
        let asset=AVURLAsset(url:url),track=try await asset.loadTracks(withMediaType:.video)[0]
        let reader=try AVAssetReader(asset:asset),output=AVAssetReaderTrackOutput(track:track,outputSettings:nil)
        reader.add(output);reader.startReading()
        var times=[Double]()
        while let sample=output.copyNextSampleBuffer() {if CMSampleBufferGetNumSamples(sample)>0 {times.append(sample.presentationTimeStamp.seconds)}}
        return (try await track.load(.nominalFrameRate),times.sorted())
    }
    @MainActor static func settle(_ done:()->Bool) async throws {
        let deadline=Date().addingTimeInterval(60)
        while !done() && Date()<deadline {try await Task.sleep(for:.milliseconds(30))}
    }
    static func viewer(_ i:Int,length:Int,signature:String)->StudioPackage {
        StudioPackage(id:UUID(),study:"S",cut:"A",site:"L\(i%3)",participant:"p\(i)",made:Date(timeIntervalSince1970:Double(i)),duration:Double(length),complete:true,
            signature:signature,bins:(0..<length).map{StudioBin(second:$0,span:1,unknown:1,face:1)},retention:.indefinite)
    }
    @MainActor static func tick(_ studio:Studio)->Double {
        let host=NSHostingView(rootView:StudioView(studio:studio).frame(width:1240,height:1500))
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1240,height:1500),styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView=host
        host.layoutSubtreeIfNeeded()
        var spent=[Double]()
        for n in 0..<12 {
            studio.time=10+Double(n)/10
            let began=CFAbsoluteTimeGetCurrent()
            RunLoop.main.run(until:Date().addingTimeInterval(0.001))
            host.layoutSubtreeIfNeeded()
            spent.append((CFAbsoluteTimeGetCurrent()-began)*1000)
        }
        window.contentView=nil
        return spent.sorted()[6]
    }

    static let rates=FrameRate.standard
    static let thirty=FrameRate(30000,1001),sixty=FrameRate(60000,1001)
    static func label(_ d:(Int,Int,Int,Int))->String {[d.0,d.1,d.2,d.3].map{String(format:"%02d",$0)}.joined(separator:":")}

    static func arithmetic() {
        let df30=FilmClock(rate:thirty,drop:true),df60=FilmClock(rate:sixty,drop:true)
        for (clock,frame,code) in [(df30,1799,"00;00;59;29"),(df30,1800,"00;01;00;02"),(df30,17981,"00;09;59;29"),(df30,17982,"00;10;00;00"),(df30,107892,"01;00;00;00"),(df30,2589407,"23;59;59;29"),
            (df60,3599,"00;00;59;59"),(df60,3600,"00;01;00;04"),(df60,35964,"00;10;00;00"),(df60,215784,"01;00;00;00"),
            (FilmClock(rate:FrameRate(24000,1001)),86400,"01:00:00:00"),(FilmClock(),86400,"01:00:00:00"),(FilmClock(rate:FrameRate(25)),90000,"01:00:00:00"),
            (FilmClock(rate:thirty),108000,"01:00:00:00"),(FilmClock(rate:FrameRate(30)),108000,"01:00:00:00"),(FilmClock(rate:FrameRate(50)),180000,"01:00:00:00"),(FilmClock(rate:sixty),216000,"01:00:00:00")] {
            expect(clock.label(frame)==code && clock.number(code)==frame,"frame \(frame) at \(clock.rate.name) reads \(clock.label(frame)), not \(code)")
        }
        for bad in ["00;01;00;00","00;01;00;01","24;00;00;00","00;60;00;00","00;00;00;30","01;00;00","","1a;00;00;00","01;00;00;00;00"] {expect(df30.number(bad)==nil,"accepted \(bad)")}
        expect(df60.number("00;01;00;03")==nil && df30.number("00;10;00;00")==17982 && df30.number(" 01000000 ")==107892 && df30.number("1:0:0:0")==107892,"typed timecodes")
        expect(!FilmClock(rate:FrameRate(24000,1001),drop:true).drop && !FilmClock(rate:FrameRate(30),drop:true).drop,"drop-frame exists only at 29.97 and 59.94")
        expect(FrameRate.nearest(Double(Float(29.97003)))==thirty && FrameRate.nearest(23.98)==FrameRate(24000,1001) && FrameRate.nearest(24)==FrameRate(24) && FrameRate.nearest(48)==nil && FrameRate.nearest(0)==nil,"nominal rates")

        let slices=24
        nonisolated(unsafe) var wrong=[Int](repeating:0,count:slices*2)
        let lock=NSLock()
        for (k,clock) in [df30,df60].enumerated() {
            let day=clock.number(23,59,59,clock.rate.base-1)!+1
            expect(day==(k==0 ? 2_589_408:5_178_816),"frames in a day")
            DispatchQueue.concurrentPerform(iterations:slices){i in
                var bad=0
                for n in day/slices*i..<(i==slices-1 ? day:day/slices*(i+1)) {
                    let (h,m,s,f)=clock.digits(n)
                    if clock.number(h,m,s,f) != n {bad+=1}
                }
                lock.lock();wrong[k*slices+i]=bad;lock.unlock()
            }
            for n in stride(from:0,to:day,by:997) {expect(clock.number(clock.label(n))==n,"text round trip at \(n)")}
        }
        expect(wrong.allSatisfy{$0==0},"drop-frame round trip failed on \(wrong.reduce(0,+)) frames")

        nonisolated(unsafe) var missed=[Int](repeating:0,count:rates.count)
        DispatchQueue.concurrentPerform(iterations:rates.count){i in
            let clock=FilmClock(rate:rates[i]),step=1/rates[i].value
            var bad=0
            for n in stride(from:0,to:Int(7200*rates[i].value),by:3) {
                let t=clock.seconds(n)
                for at in [t,(t*600).rounded()/600,(t*1000).rounded()/1000,t+step*0.5,t+step*0.9] where clock.frame(at:at) != n {bad+=1}
            }
            lock.lock();missed[i]=bad;lock.unlock()
        }
        expect(missed.allSatisfy{$0==0},"frame picked wrongly \(missed) times over two hours")
    }

    static func reading(_ root:URL) async throws {
        let master=root.appendingPathComponent("hour-one.mov")
        let (rate,times)=try await frameTimes(master)
        let asset=AVURLAsset(url:master),timing=try await FilmTiming.read(asset),clock=timing.clock
        expect(timing.rate==thirty && clock==FilmClock(rate:thirty,start:107_892,drop:true) && timing.needs==nil,"the master reads as \(clock.summary)")
        let low=times.indices.filter{clock.frame(at:times[$0]) != $0}
        expect(times.count==300 && low.isEmpty,"\(low.count) of \(times.count) real frame times at \(rate) name another frame")
        expect(clock.code(at:times[0])=="01;00;00;00" && clock.code(at:times[299])=="01;00;09;29","first and last frame")
        let generator=AVAssetImageGenerator(asset:asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for n in [7,58,199] {
            for share in [0.0,0.5,0.9] {
                let t=clock.seconds(n)+share*clock.seconds(1)
                let shown=try await generator.image(at:CMTime(seconds:t,preferredTimescale:120_000))
                expect(Int((shown.actualTime.seconds*rates[3].value).rounded())==n && clock.frame(at:t)==n,"AVFoundation shows the frame at \(shown.actualTime.seconds) for \(t)")
            }
        }
        let old=try await FileTimecode.read(asset)
        expect(abs((old?.seconds ?? 0)-3599.9964)<0.001,"fingerprints keep the start in seconds")
        for (name,step,start,quanta,want,needs) in [
            ("film",CMTime(value:1001,timescale:24000),Int32(86400),UInt32(24),"01:00:00:00 · 23.976 fps",false),
            ("plain",CMTime(value:1,timescale:25),nil,25,"00:00:00:00 · 25 fps",true),
            ("half",CMTime(value:1001,timescale:60000),107_892,30,"01;00;00;00 · 59.94 fps drop-frame",false),
            ("odd",CMTime(value:1,timescale:48),nil,48,"00:00:00:00 · 24 fps",true)] as [(String,CMTime,Int32?,UInt32,String,Bool)] {
            let url=root.appendingPathComponent(name+".mov")
            try await film(url,step:step,frames:48,start:start,quanta:quanta,drop:name=="half")
            let found=try await FilmTiming.read(AVURLAsset(url:url))
            expect(found.clock.summary==want && (found.needs != nil)==needs,"\(name) reads \(found.clock.summary), \(found.needs ?? "complete")")
        }
    }

    static func attributes(_ item:XMLElement)->[String:String] {
        var out=[String:String]()
        for e in item.elements(forName:"List")[0].elements(forName:"ListElem") {
            let props=e.elements(forName:"AvProp")
            if props.count==3 {out[props[1].stringValue!]=props[2].stringValue!}
        }
        return out
    }
    struct Landed:Equatable {let frame,length:Int;let name,comment:String}
    static func xml(_ file:ExportFile) throws -> XMLDocument {try XMLDocument(data:Data(file.text.utf8),options:[.nodePreserveWhitespace,.nodeLoadExternalEntitiesNever])}
    static func landed(_ made:MarkerExport,_ target:EditTarget) throws -> [Landed] {
        let clock=made.clock
        let text=made.files(target)[0].text
        switch target {
        case .resolve:
            let lines=text.components(separatedBy:"\r\n")
            expect(!text.replacingOccurrences(of:"\r\n",with:"").contains{$0.isNewline},"EDL line endings")
            expect(lines[1]==(clock.drop ? "FCM: DROP FRAME":"FCM: NON-DROP FRAME"),lines[1])
            return stride(from:3,to:lines.count-2,by:3).map{i in
                let codes=lines[i].split(separator:" ").suffix(4).map{clock.number(String($0))!-clock.start}
                expect(codes[1]==codes[0]+1 && codes[2]==codes[0] && codes[3]==codes[1],lines[i])
                let parts=lines[i+1].components(separatedBy:" |")
                expect(parts.count==4 && parts[1].hasPrefix("C:ResolveColor"),lines[i+1])
                return Landed(frame:codes[0],length:Int(parts[3].dropFirst(2))!,name:String(parts[2].dropFirst(2)),comment:parts[0])
            }
        case .avid:
            return try xml(made.files(target)[0]).nodes(forXPath:"//AvClass").map{node in
                let a=attributes(node as! XMLElement)
                expect(a.count==12 && a["_ATN_CRM_USER"]=="Reverse Angle" && a["_ATN_CRM_TRK"]=="V1","Avid attributes \(a.count)")
                let open:(String)->String={$0.replacingOccurrences(of:"//",with:"\u{1}").replacingOccurrences(of:"/13",with:"\n").replacingOccurrences(of:"\u{1}",with:"/")}
                return Landed(frame:clock.number(a["_ATN_CRM_TC"]!)!-clock.start,length:Int(a["_ATN_CRM_LENGTH"]!)!,name:open(a["_ATN_CRM_MARKNAME"]!),comment:open(a["_ATN_CRM_COM"]!))
            }
        case .premiere:
            let doc=try xml(made.files(target)[0]),tc=try doc.nodes(forXPath:"/xmeml/sequence/timecode")[0] as! XMLElement
            let value:(XMLElement,String)->String={$0.elements(forName:$1)[0].stringValue!}
            expect(value(tc,"frame")==String(clock.start) && clock.number(value(tc,"string"))==clock.start && value(tc,"displayformat")==(clock.drop ? "DF":"NDF"),"xmeml start")
            return try doc.nodes(forXPath:"/xmeml/sequence/marker").map{node in
                let e=node as! XMLElement,from=Int(value(e,"in"))!,to=Int(value(e,"out"))!
                return Landed(frame:from,length:to == -1 ? 1:to-from,name:value(e,"name"),comment:value(e,"comment"))
            }
        case .finalCut:
            let doc=try xml(made.files(target)[0]),sequence=try doc.nodes(forXPath:"//sequence")[0] as! XMLElement
            let frames:(String)->Int={text in
                let parts=text.dropLast().split(separator:"/").map{Int($0)!},top=parts[0]*clock.rate.frames,bottom=(parts.count==2 ? parts[1]:1)*clock.rate.seconds
                expect(top%bottom==0,"\(text) is not a whole frame")
                return top/bottom
            }
            expect(frames(sequence.attribute(forName:"tcStart")!.stringValue!)==clock.start && sequence.attribute(forName:"tcFormat")!.stringValue==(clock.drop ? "DF":"NDF"),"FCPXML start")
            return try doc.nodes(forXPath:"//gap/marker").map{node in
                let e=node as! XMLElement,get:(String)->String={e.attribute(forName:$0)?.stringValue ?? ""}
                return Landed(frame:frames(get("start"))-clock.start,length:frames(get("duration")),name:get("value"),comment:get("note"))
            }
        case .csv,.list:return []
        }
    }
    static let awkward="صمت طويل بعد \"آنا\" 🎬👩‍👩‍👧 <cut> & hold | a/b /13 é\nSecond line\tend"

    static func writing() throws {
        for rate in rates {
            for drop in rate.dropsAllowed ? [false,true]:[false] {
                let clock=FilmClock(rate:rate,starting:"01:00:00:00",drop:drop)!
                let total=rate.base*7200
                let spots=[0,1,rate.base*60-1,rate.base*60,rate.base*600,rate.base*3600-7,total-1]
                let made=MarkerExport(film:"Reel & \"cut\" <3>",clock:clock,duration:clock.seconds(total),markers:spots.enumerated().map{EditMarker(frame:$1,length:$0==3 ? 48:1,name:"Revise",comment:awkward,kind:MarkerKind.allCases[$0%5])})
                expect(made.frames==total,"total frames at \(rate.name)")
                for target in EditTarget.editors {
                    let flat=target == .resolve || target == .premiere
                    var comment=flat ? awkward.replacingOccurrences(of:"\n",with:" ").replacingOccurrences(of:"\t",with:" "):awkward
                    if target == .resolve {comment=comment.replacingOccurrences(of:"|",with:"/")}
                    let want=spots.enumerated().map{Landed(frame:$1,length:$0==3 ? 48:1,name:"Revise \($0+1)",comment:comment)}
                    let got=try landed(made,target)
                    expect(got==want,"\(target.rawValue) at \(rate.name) drop \(drop) returned \(got.first.map{"\($0)"} ?? "nothing")")
                }
                let list=made.files(.list)[0].text
                expect(list.contains(clock.label(spots[4])) && list.contains("صمت طويل") && list.contains("First frame "+clock.summary),"plain list")
            }
        }
        let clock=FilmClock(rate:FrameRate(24000,1001),starting:"01:00:00:00",drop:false)!
        let mark={(frame:Int,length:Int,kind:MarkerKind,text:String) in EditMarker(frame:frame,length:length,name:"\(kind)".capitalized,comment:text,kind:kind)}
        let reference=MarkerExport(film:"Reel_v12",clock:clock,duration:clock.seconds(14400),markers:[mark(2160,48,.keep,"Big laugh. Leave room before the next line"),mark(240,1,.revise,"Trim the pause & hold on \"Anna\" / 6 of 8 looked away")])
        expect(reference.files(.resolve)[0].text=="TITLE: Reel_v12\r\nFCM: NON-DROP FRAME\r\n\r\n001  001      V     C        01:00:10:00 01:00:10:01 01:00:10:00 01:00:10:01  \r\nTrim the pause & hold on \"Anna\" / 6 of 8 looked away |C:ResolveColorRed |M:Revise 1 |D:1\r\n\r\n002  001      V     C        01:01:30:00 01:01:30:01 01:01:30:00 01:01:30:01  \r\nBig laugh. Leave room before the next line |C:ResolveColorGreen |M:Keep 2 |D:48\r\n\r\n","the EDL keeps Resolve's own layout")

        let crowded=MarkerExport(film:"x",clock:clock,duration:100,markers:[mark(10,50,.moment,"Range"),mark(10,1,.revise,"Trim"),mark(30,1,.note,""),mark(999_999,9,.keep,"Past the end"),mark(-4,1,.keep,"Before")])
        expect(crowded.markers.map(\.frame)==[0,10,30,crowded.frames-1] && crowded.markers[1].name=="Revise + Moment 2" && crowded.markers[1].comment=="Revise: Trim\nMoment: Range" && crowded.markers[1].kind == .revise,"notes on one frame merge and markers stay inside the film")
        expect(crowded.markers[3].length==1,"a marker cannot run past the film")
        for target in EditTarget.editors {
            let clipped=target == .avid || target == .finalCut
            expect(try landed(crowded,target).map(\.length)==[1,clipped ? 20:50,1,1],"overlap in \(target.rawValue)")
        }
        let pair=MarkerExport(film:"x",clock:clock,duration:100,markers:[mark(10,24,.revise,"Short"),mark(10,96,.keep,"Long"),mark(10,1,.note,"Here")])
        expect(pair.markers.count==1 && pair.markers[0].length==96 && pair.markers[0].comment=="Revise: Short\nRuns to 01:00:01:10\nKeep: Long\nNote: Here","the shorter of two notes on one frame keeps its own end: \(pair.markers[0].comment)")
        for target in [EditTarget.avid,.finalCut] {expect(try landed(crowded,target)[1].comment.hasSuffix("\nRuns to 01:00:02:12") && landed(crowded,target)[2].comment.isEmpty,"a shortened range keeps its end in \(target)")}
        let many=MarkerExport(film:"x",clock:clock,duration:7200,markers:(0..<2005).map{mark($0*30,1,.note,"n\($0)")}),parts=many.files(.resolve)
        expect(parts.map{$0.text.components(separatedBy:"|C:").count-1}==[999,999,7] && Set(parts.map(\.name)).count==3 && parts[1].text.contains("\r\n001  001 "),"Resolve files split at 999 events")
        let folder=MarkerDocument(parts)
        expect(folder.wrapper.isDirectory && folder.wrapper.fileWrappers?.count==3 && folder.type(.resolve) == .folder,"a split export saves a folder")
        for target in EditTarget.allCases where target != .csv {
            let file=reference.files(target)[0],type=MarkerDocument([file]).type(target)
            expect(type.preferredFilenameExtension==(file.name as NSString).pathExtension && MarkerDocument.readableContentTypes.contains(type),"\(target) saves as \(type.preferredFilenameExtension ?? "nothing")")
            expect(!Data(file.text.utf8).starts(with:[0xEF,0xBB,0xBF]) && file.text.unicodeScalars.allSatisfy{$0.value>=32 || $0=="\n" || $0=="\r"},"\(target) encoding")
        }
        expect(MarkerExport.clean("a\u{0}b\u{1B}\r\nc\u{2028}d\u{FFFF}\n")=="ab\nc\nd","unwritable characters")
        expect(MarkerExport.xml("&\u{301}<\u{20DD}")=="&amp;\u{301}&lt;\u{20DD}","combining marks cannot hide a character from escaping")
        expect(csvField("a\r\nb")=="\"a\r\nb\"" && csvField("=1")=="'=1" && csvField("a\"\u{301}b")=="\"a\"\"\u{301}b\"","CSV quoting")
    }

    @MainActor static func studioNotes(_ root:URL) async throws {
        let folder=root.appendingPathComponent("studio",isDirectory:true),file=folder.appendingPathComponent("catalog.json")
        let master=root.appendingPathComponent("hour-one.mov"),plain=root.appendingPathComponent("plain.mov"),junk=root.appendingPathComponent("junk.mov")
        try Data(repeating:7,count:20_000).write(to:junk)
        var catalog=AudienceCatalog()
        for url in [master,plain] {
            let signature=try identity(url)
            for i in 0..<6 {let p=viewer(i,length:10,signature:signature);catalog.receipts[p.id]=AudienceReceipt(id:p.id,digest:"d",received:Date(),standing:.active(p))}
        }
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let old=try JSONEncoder().encode(catalog)
        expect(!String(decoding:old,as:UTF8.self).contains("clocks"),"an old catalog has no clock field")
        try old.write(to:file)
        let studio=Studio(file:file)
        await studio.settled()
        studio.open(master)
        try await settle{studio.timing != nil}
        await studio.settled()
        expect(studio.clock.code(at:5)=="01;00;04;29","five seconds into a film starting at 01;00;00;00 reads "+studio.clock.code(at:5))
        expect(studio.clock.second(at:5)=="01:00:04","the ruler reads in the film's own timecode: "+studio.clock.second(at:5))
        studio.seek(5)
        studio.draft="T"
        studio.seek(9)
        studio.draft="The pause runs long"
        studio.verdict = .revise
        studio.add()
        expect(studio.notes.count==1 && studio.notes[0].master==5 && studio.draft.isEmpty && studio.draftTime==nil,"typing began at 5 s and the note landed at \(studio.notes.first?.master ?? -1)")
        studio.draft="Second";studio.seek(2);studio.moveDraft();studio.verdict = .keep;studio.add()
        expect(studio.notes.map(\.master)==[2,5],"a draft moves only when asked")
        studio.seek(0);studio.step(1)
        expect(studio.time==2,"next note");studio.step(1)
        expect(studio.time==5,"next note again");studio.step(1)
        expect(studio.time==5,"no note after the last");studio.step(-1)
        expect(studio.time==2,"previous note")

        let id=studio.notes[1].id
        studio.edits[id]=studio.notes[1]
        studio.edits[id]?.text="Trim the pause"
        studio.edits[id]?.verdict = .retest
        studio.draft="Not saved yet"
        try FileManager.default.setAttributes([.posixPermissions:0o555],ofItemAtPath:folder.path)
        studio.commit(id);studio.add()
        expect(studio.edits[id]?.text=="Trim the pause" && studio.draft=="Not saved yet" && studio.notes[1].text=="The pause runs long" && studio.message?.contains("not saved")==true,"a failed save keeps what was typed")
        try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:folder.path)
        studio.commit(id);studio.draft=""
        let saved=try AudienceLibrary(file:file).catalog.notes[try identity(master)]
        expect(studio.edits.isEmpty && saved?.count==2 && saved?[1].id==id && saved?[1].text=="Trim the pause" && saved?[1].verdict == .retest && saved?[1].master==5,"an edited note keeps its place")

        for target in EditTarget.allCases {
            let out=studio.export(target,moments:true)
            expect(out.count==1 && out[0].name.hasPrefix("hour-one - ") && !out[0].text.contains(root.path) && !out[0].text.contains("p1"),"\(target) export")
            if target != .premiere && target != .finalCut {expect(out[0].text.contains(target == .resolve ? "01:00:04:29":"01;00;04;29"),"\(target) exports hour-one times")}
        }
        let list=studio.export(.csv,moments:false)[0].text.components(separatedBy:"\r\n")
        expect(list.count==4 && list[1].hasPrefix("01;00;01;29,59,2.000,A,"),list[1])

        studio.open(plain)
        try await settle{studio.timing != nil}
        await studio.settled()
        expect(studio.timing?.needs != nil && studio.chosenClock==nil && studio.notes.isEmpty,"a film without timecode asks for one")
        studio.use(FilmClock(rate:FrameRate(25),starting:"10:00:00:00",drop:false))
        studio.close()
        let again=Studio(file:file)
        await again.settled()
        again.open(plain)
        try await settle{again.timing != nil}
        await again.settled()
        expect(again.clock.code(at:1)=="10:00:01:00","the start timecode is remembered, reads "+again.clock.code(at:1))
        again.seek(1)
        again.open(junk)
        try await settle{again.message != nil}
        await again.settled()
        expect(again.clock==FilmClock() && again.duration==0 && again.aspect==16.0/9 && again.time==0,"an unreadable master keeps \(again.clock.summary), \(again.duration) s, aspect \(again.aspect)")
        again.open(master)
        try await settle{again.timing?.rate != nil}
        await again.settled()
        expect(again.clock.summary=="01;00;00;00 · 29.97 fps drop-frame","a good master after a bad one reads \(again.clock.summary)")
        again.close()
        let alone=Studio(file:root.appendingPathComponent("alone.json"))
        await alone.settled()
        func held(_ wanted:String,_ why:String) {expect(alone.exportHold(moments:true)?.contains(wanted)==true && alone.export(.resolve,moments:true).isEmpty,why+": "+(alone.exportHold(moments:true) ?? "no reason"))}
        held("Open the film","no film says so")
        alone.open(master)
        held("timecode","a film whose timecode is not read yet says so")
        try await settle{alone.timing != nil}
        await alone.settled()
        held("no notes and no audience moments","nothing to export says so")
        alone.draft="No sessions yet";alone.add()
        expect(alone.exportHold(moments:true)==nil,"one note is enough to export: \(alone.exportHold(moments:true) ?? "")")
        for target in EditTarget.allCases {expect(alone.export(target,moments:false).first?.text.contains("No sessions yet")==true,"\(target) needs only a master and a note")}
        alone.close()
        var broken=try AudienceLibrary(file:file).catalog
        broken.clocks=["x":try JSONDecoder().decode(FilmClock.self,from:Data(#"{"rate":{"frames":0,"seconds":0},"start":1,"drop":true}"#.utf8))]
        expect(broken.clock(master:"x")==nil,"a damaged clock is ignored")
    }

    @MainActor static func privateReview(_ root:URL) async throws {
        let store=SessionStore(root:root.appendingPathComponent("sessions"),reserve:0)
        var report=SampleStudy.report(signature:nil)
        report.title="Private cut"
        let recorder=try store.open(Manifest(id:report.id,camera:true,header:report))
        _=try recorder.sealNow(report)
        store.ended(report.id)
        let run=Screening(store:store)
        await run.restore(report.id)
        let measured=run.report.moments
        run.seek(10.55)
        let time=run.markHere()!
        run.report.moments[run.report.moments.firstIndex{$0.time==time}!].note=awkward
        run.edited()
        let clock=FilmClock(rate:thirty,starting:"01:00:00:00",drop:true)!
        for target in EditTarget.allCases {
            let text=run.report.markerFiles(target,clock:clock)[0].text
            expect(!text.contains("Private cut") && !text.contains("Sample, Vision") && !text.contains(report.id.uuidString),"\(target) leaves the session's details out")
            expect(text.contains("صمت طويل"),"\(target) carries the note")
        }
        expect(run.report.markerFiles(.avid,clock:clock)[0].text.contains(clock.code(at:10.55)) && run.report.markerFiles(.csv,clock:clock)[0].text.contains("01;00;10;16"),"private review uses the film's timecode")
        expect(!run.removeMarker(measured[0].time) && run.report.moments.count==measured.count+1,"a measured movement cannot be removed")
        run.save()
        expect(try store.load(report.id).moments.count==measured.count+1,"the marker is saved")
        expect(run.removeMarker(time) && run.notesDirty,"an editor marker can be removed")
        run.save()
        expect(try store.load(report.id).moments==measured && store.receipt(report.id)?.damaged.isEmpty==true,"removal is saved and the sealed session is intact")
        run.home()
    }

    static func examples(_ root:URL) throws {
        let folder=root.appendingPathComponent("exports",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let clock=FilmClock(rate:FrameRate(SampleStudy.fps),starting:"01:00:00:00",drop:false)!
        let at:(String,Double)->Double={name,offset in SampleStudy.starts[SampleStudy.scenes.firstIndex{$0.name==name}!]+offset}
        let made=Date(timeIntervalSince1970:1_800_000_000)
        let notes=[(at("The letter",6),"Hold two frames longer on the envelope",Verdict.note),(at("The joke",11.5),"Leave room before the next line",.keep),
            (at("Long corridor",14),"Trim the second half & keep the footsteps / \"door\" sound",.revise),(at("Phone call",9),"الصمت هنا أطول من اللازم 🎬\nTry the shorter take",.retest)]
            .map{AudienceNote(master:$0.0,text:$0.1,verdict:$0.2,made:made)}
        let moments=SampleStudy.reactions.map{r in EditMarker(from:Double(r.seconds.lowerBound),to:Double(r.seconds.upperBound),name:"Sample moment",comment:"Synthetic audience moment from the sample study",clock:clock)}
        let export=MarkerExport(film:"Sample film",clock:clock,duration:SampleStudy.duration,width:640,height:360,markers:notes.map{EditMarker($0,clock:clock)}+moments)
        let signature=String(repeating:"a",count:64)
        let summary=AudienceSummary(SampleStudy.sessions(signature:signature,made:made),selection:AudienceSelection(cut:StudioPackage.code(study:SampleStudy.study,cut:SampleStudy.fullCut))){$0.signature==signature ? .signature:.unaligned}
        var files=EditTarget.allCases.flatMap{export.files($0,at:made)}
        files.append(ExportFile(name:export.fileName(.csv),text:audienceCSV(notes,moments:moments,summary:summary,cut:SampleStudy.fullCut,master:signature,clock:clock)))
        for (label,rate,drop) in [("2398",FrameRate(24000,1001),false),("2997df",thirty,true)] {
            let clock=FilmClock(rate:rate,starting:"01:00:00:00",drop:drop)!
            let reel=MarkerExport(film:"Reel_v12",clock:clock,duration:clock.seconds(rate.base*600),markers:[
                EditMarker(frame:240,name:"Revise",comment:"Trim the pause & hold on \"Anna\" / 6 of 8 looked away",kind:.revise),
                EditMarker(frame:2160,length:48,name:"Keep",comment:"Big laugh. Leave room before the next line",kind:.keep)])
            for (target,suffix) in [(EditTarget.resolve,"resolve.edl"),(.avid,"avid.xml"),(.premiere,"premiere.xml"),(.finalCut,"finalcut.fcpxml")] {
                files.append(ExportFile(name:"Reel_v12_\(label)_"+suffix,text:reel.files(target,at:made)[0].text))
            }
        }
        for file in files {try Data(file.text.utf8).write(to:folder.appendingPathComponent(file.name))}
    }

    @MainActor static func playback(_ root:URL) async throws {
        var catalog=AudienceCatalog()
        let master=root.appendingPathComponent("hour-one.mov"),signature=try identity(master)
        for i in 0..<120 {let p=viewer(i,length:900,signature:signature);catalog.receipts[p.id]=AudienceReceipt(id:p.id,digest:"d",received:Date(),standing:.active(p))}
        let made=Date(timeIntervalSince1970:0)
        func measure(_ count:Int) async throws -> Double {
            catalog.notes[signature]=(0..<count).map{AudienceNote(master:Double($0)/50,text:"Note \($0)",verdict:.note,made:made)}
            let file=root.appendingPathComponent("large-\(count).json")
            try JSONEncoder().encode(catalog).write(to:file)
            let studio=Studio(file:file)
            await studio.settled()
            studio.open(master)
            try await settle{studio.timing != nil}
            await studio.settled()
            defer {studio.close()}
            return tick(studio)
        }
        let none=try await measure(0),one=try await measure(1),many=try await measure(200)
        print(String(format:"one playback tick %.1f ms without notes, %.1f ms with one, %.1f ms with 200",none,one,many))
        expect(one<none*2+10,String(format:"one note takes a playback tick from %.1f to %.1f ms",none,one))
    }

    @MainActor static func main() async throws {
        _=NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        func timed(_ name:String,_ body:() async throws -> Void) async throws {
            let began=Date()
            try await body()
            print(String(format:"%@ %.1f s",name,Date().timeIntervalSince(began)))
        }
        try await timed("arithmetic"){arithmetic()}
        try await film(root.appendingPathComponent("hour-one.mov"),step:CMTime(value:1001,timescale:30000),frames:300,start:107_892,drop:true)
        try await timed("reading"){try await reading(root)}
        try await timed("writing"){try writing()}
        try await timed("examples"){try examples(root)}
        try await timed("studio notes"){try await studioNotes(root)}
        try await timed("private review"){try await privateReview(root)}
        try await timed("playback"){try await playback(root)}
        guard failures.isEmpty else {print("MARKERS_FAILED",failures.count);exit(1)}
        print("MARKERS_OK")
    }
}
