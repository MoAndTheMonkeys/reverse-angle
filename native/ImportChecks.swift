import SwiftUI
import AVFoundation

@MainActor @main enum ImportChecks {
    static var failures=[String]()
    static func check(_ ok:Bool,_ message:@autoclosure ()->String) {if !ok {failures.append(message())}}
    static func viewer(_ n:Int,made:Double=1_700_000_000)->StudioPackage {
        StudioPackage(id:UUID(uuidString:String(format:"5A%06X-0000-4000-8000-%012X",n,n))!,study:"S",cut:"A",site:"North",participant:nil,made:Date(timeIntervalSince1970:made),duration:3,complete:true,
            signature:nil,bins:(0..<3).map{StudioBin(second:$0,span:1,unknown:1,face:1)},retention:.indefinite)
    }
    static func urls(_ names:String...)->[URL] {names.map{URL(fileURLWithPath:"/results/"+$0)}}
    static func take(_ studio:Studio,_ files:[URL],_ read:@escaping (URL) throws->StudioPackage) async {
        studio.ingest(files,read:read)
        await studio.settled()
    }

    static func messages(_ root:URL) async throws {
        let studio=Studio(file:root.appendingPathComponent("messages.json")),clip=root.appendingPathComponent("clip.mov")
        try Data(repeating:7,count:1000).write(to:clip)
        await studio.settled()
        await take(studio,urls("a.reverse","bad.reverse")){url in
            guard url.lastPathComponent=="a.reverse" else {throw DeliveryError.integrity}
            return viewer(1)
        }
        check(studio.message?.contains("bad.reverse: Damaged.")==true,"the refused file is named: \(studio.message ?? "")")
        studio.open(clip)
        let deadline=Date().addingTimeInterval(20)
        while studio.message?.contains("could not be read") != true && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
        check(studio.message?.contains("could not be read")==true,"the film error is shown: \(studio.message ?? "")")
        check(studio.message?.contains("bad.reverse: Damaged.")==true,"a film error keeps the refused files: \(studio.message ?? "")")
        studio.close()
    }

    static func names(_ studio:Studio)->[String] {studio.imports.past.flatMap(\.files).compactMap(\.file)}
    static func saved(_ file:URL)->String {(try? String(contentsOf:file.deletingPathExtension().appendingPathExtension("imports.json"),encoding:.utf8)) ?? ""}

    static func history(_ root:URL) async throws {
        let file=root.appendingPathComponent("history/catalog.json")
        var studio=Studio(file:file,now:{Date(timeIntervalSince1970:1_700_000_500)})
        let read:(URL) throws->StudioPackage={url in
            switch url.lastPathComponent {
            case "one.reverse","one again.reverse":return viewer(1)
            case "two.reverse":return viewer(2)
            case "renamed copy.reverse":return viewer(1,made:1_700_000_100)
            case "stranger.reverse":throw DeliveryError.unauthorized
            default:throw DeliveryError.integrity
            }
        }
        await studio.settled()
        let own=viewer(1).id.uuidString.lowercased()+".reverse"
        await take(studio,urls("stranger.reverse","two.reverse",own)){url in if url.lastPathComponent=="two.reverse" {throw DeliveryError.unauthorized};return try read(url)}
        check(studio.sessions.isEmpty && studio.imports.past.map(\.line)==["3 not imported"],"an import where every file is refused is kept: \(studio.imports.past.map(\.line))")
        await take(studio,urls("one.reverse","two.reverse"),read)
        await take(studio,urls("one again.reverse","renamed copy.reverse","bad.reverse"),read)
        studio.close()

        studio=Studio(file:file)
        await studio.settled()
        let past=studio.imports.past
        check(past.map(\.line)==["1 already received · 2 not imported","2 added","3 not imported"] && past.allSatisfy{$0.made==Date(timeIntervalSince1970:1_700_000_500)},"the history survives reopening, newest first: \(past.map(\.line))")
        check(past.first?.files.contains{$0.file=="bad.reverse" && $0.reason=="Damaged."}==true && past.first?.files.contains{$0.file=="renamed copy.reverse" && $0.reason.contains("first copy was kept")}==true,"each refused file has its reason: \(past.first?.files ?? [])")
        check(names(studio).sorted()==["bad.reverse","renamed copy.reverse","stranger.reverse","two.reverse",own].sorted(),"only refused files are named: \(names(studio))")
        let text=saved(file),keys=Set((try JSONSerialization.jsonObject(with:Data(text.utf8)) as? [[String:Any]] ?? []).flatMap{Array($0.keys)+(($0["files"] as? [[String:Any]]) ?? []).flatMap(\.keys)})
        check(keys==["made","added","known","refused","files","file","reason","mark"] && !text.contains("North") && !text.contains("one again"),"the file holds what the message showed: \(keys)")

        await take(studio,urls("renamed copy.reverse"),read)
        let before=saved(file)
        studio.withdraw(viewer(1).id)
        await studio.settled()
        check(names(studio).sorted()==["bad.reverse","stranger.reverse","two.reverse"],"withdrawing takes out every name of that session: \(names(studio))")
        check(!saved(file).contains("renamed copy") && !saved(file).lowercased().contains(own.prefix(8)) && saved(file).contains("stranger"),"and takes them off the disk")
        check(studio.message==nil,"and off the message on screen: \(studio.message ?? "")")
        check(studio.imports.past.map(\.line).contains("1 already received · 2 not imported"),"the counts stay")
        await take(studio,urls("one.reverse",own),read)
        check(studio.message?.contains("one.reverse: This session was withdrawn")==true && !names(studio).contains("one.reverse") && !names(studio).contains(own) && studio.imports.past.first?.refused==2,"a withdrawn session does not come back through the list: \(names(studio))")
        studio.withdraw(viewer(2).id)
        await studio.settled()
        check(names(studio).sorted()==["bad.reverse","stranger.reverse"],"a file refused first and imported later loses its name too: \(names(studio))")
        studio.close()

        let list=file.deletingPathExtension().appendingPathExtension("imports.json")
        try Data(before.utf8).write(to:list)
        studio=Studio(file:file)
        await studio.settled()
        check(!names(studio).contains("renamed copy.reverse") && !names(studio).contains("two.reverse") && !saved(file).contains("renamed copy"),"a quit between the withdrawal and the list is put right at the next opening: \(names(studio))")
        studio.clearImports()
        check(studio.imports.past.isEmpty && !FileManager.default.fileExists(atPath:list.path),"the list can be cleared")
        studio.close()
    }

    static func faults(_ root:URL) async throws {
        let folder=root.appendingPathComponent("faults"),file=folder.appendingPathComponent("catalog.json"),list=folder.appendingPathComponent("catalog.imports.json")
        var studio=Studio(file:file)
        await studio.settled()
        await take(studio,urls("one.reverse")){_ in viewer(1)}
        studio.close()
        try Data("[{\"made\":".utf8).write(to:list)
        studio=Studio(file:file)
        await studio.settled()
        check(studio.library != nil && studio.sessions.count==1 && studio.imports.past.isEmpty && studio.message?.contains("not affected")==true,"a damaged list never blocks the studio: \(studio.message ?? "")")
        await take(studio,urls("two.reverse","bad.reverse")){url in if url.lastPathComponent=="bad.reverse" {throw DeliveryError.integrity};return viewer(2)}
        check(studio.sessions.count==2 && names(studio)==["bad.reverse"] && saved(file).contains("bad.reverse"),"and the list starts again")
        let sessions=folder.appendingPathComponent("catalog.audience/sessions"),files=FileManager.default
        try files.setAttributes([.posixPermissions:0o500],ofItemAtPath:sessions.path)
        studio.withdraw(viewer(2).id)
        try files.setAttributes([.posixPermissions:0o700],ofItemAtPath:sessions.path)
        studio.close()

        try files.removeItem(at:list)
        try files.createDirectory(at:list,withIntermediateDirectories:true)
        try Data().write(to:list.appendingPathComponent("x"))
        studio=Studio(file:file)
        await studio.settled()
        await take(studio,urls("three.reverse","bad.reverse")){url in if url.lastPathComponent=="bad.reverse" {throw DeliveryError.integrity};return viewer(3)}
        check(studio.sessions.count==2 && studio.message?.contains("bad.reverse: Damaged.")==true && studio.message?.contains("could not be saved")==true,"a list that cannot be written leaves the import and its message alone: \(studio.message ?? "")")
        studio.dismiss(.history)
        check(studio.message?.hasPrefix("1 added · 1 not imported")==true,"each message is dismissed by itself: \(studio.message ?? "")")
        studio.close()

        var library=try AudienceLibrary(file:file)
        let waiting=library.receive(urls("four.reverse","bad.reverse"),read:{url in if url.lastPathComponent=="bad.reverse" {throw DeliveryError.integrity};return viewer(4)})
        let stale=sessions.appendingPathComponent(viewer(1).id.uuidString+".json")
        try files.setAttributes([.immutable:true],ofItemAtPath:stale.path)
        defer {try? files.setAttributes([.immutable:false],ofItemAtPath:stale.path)}
        try? library.withdraw(viewer(1).id)
        let result=try library.accept(waiting)
        check(result.lingering==1 && result.tally[.added]==1 && result.reasons==["bad.reverse: Damaged."],"a file that cannot be deleted does not cost the import its result: \(result.lingering) \(result.reasons)")
    }

    static func bounds(_ root:URL) throws {
        let file=root.appendingPathComponent("bounds.json"),gone=Set((0..<500).map{viewer($0).id})
        var list=ImportHistory(beside:file),result=AudienceImport()
        result.refusals=(0..<5000).map{AudienceRefusal(file:UUID().uuidString+"-\($0).reverse",error:DeliveryError.unauthorized)}
        var slowest=0.0
        for i in 0..<60 {
            let began=clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            try list.record(result,at:Date(timeIntervalSince1970:Double(i)),withdrawn:gone)
            slowest=max(slowest,Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)-began)/1e9)
        }
        check(list.past.count==5 && list.past[0].made==Date(timeIntervalSince1970:59) && list.past[0].files.count==200 && list.past[0].unlisted==4800,"long lists are cut and say so: \(list.past.count) \(list.past[0].files.count)")
        result.refusals=[]
        for i in 0..<60 {try list.record(result,at:Date(timeIntervalSince1970:Double(100+i)),withdrawn:gone)}
        check(list.past.count==ImportHistory.imports,"the newest \(ImportHistory.imports) are kept: \(list.past.count)")
        check(slowest<0.25,"writing a full list took \(slowest) s of processor time")
        print("a full list is written in",String(format:"%.0f ms",slowest*1000))
    }

    static func main() async throws {
        setvbuf(stdout,nil,_IONBF,0)
        let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        try await messages(root)
        try await history(root)
        try await faults(root)
        try bounds(root)
        for f in failures {print("FAIL",f)}
        precondition(failures.isEmpty,"\(failures.count) import checks failed")
        print("PASS import messages, history, withdrawal, damage and size")
    }
}
