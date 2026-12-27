#if os(macOS)
import SwiftUI

struct StudioMessage:Equatable,Identifiable {
    enum Kind {case storage,imports,history,film,matching,edit,draft,notice}
    let id:Kind
    let text:String
}

struct RefusedFile:Codable,Equatable {
    var file:String?
    var reason:String
    var mark:String?
    static func mark(_ session:UUID)->String {String(digest(Data(session.uuidString.utf8)).prefix(16))}
}
struct PastImport:Codable,Equatable {
    let made:Date
    let added,known,refused:Int
    var files:[RefusedFile]
    var line:String {Self.line(added:added,known:known,refused:refused)}
    var unlisted:Int {max(0,refused-files.count)}
    var reasons:[(reason:String,names:[String],unnamed:Int)] {
        var out=[(reason:String,names:[String],unnamed:Int)]()
        for f in files {
            let i=out.firstIndex{$0.reason==f.reason} ?? out.count
            if i==out.count {out.append((f.reason,[],0))}
            if let name=f.file {out[i].names.append(name)} else {out[i].unnamed+=1}
        }
        return out
    }
    static func line(added:Int,known:Int,refused:Int)->String {
        [(added,"added"),(known,"already received"),(refused,"not imported")].filter{$0.0>0}.map{"\($0.0) \($0.1)"}.joined(separator:" · ")
    }
}

struct ImportHistory {
    static let imports=50,filesEach=200,filesInAll=1000
    static let withdrawn="Its session was removed, so the file name is not kept."
    private(set) var past=[PastImport]()
    private(set) var problem:String?
    private let file:URL
    init(beside catalog:URL) {file=catalog.deletingPathExtension().appendingPathExtension("imports.json")}
    init(reading catalog:URL,withdrawn:Set<UUID>) {
        self.init(beside:catalog)
        guard FileManager.default.fileExists(atPath:file.path) else {return}
        guard let data=try? Data(contentsOf:file) else {problem="The list of past imports could not be read. Your results are not affected.";return}
        do {
            past=try JSONDecoder().decode([PastImport].self,from:data)
            try forget(withdrawn)
        } catch is DecodingError {
            problem="The list of past imports was damaged, so it starts again. Your results are not affected."
            try? save()
        } catch {problem=Self.unsaved(error)}
    }
    static func unsaved(_ error:Error)->String {"The list of past imports could not be saved. "+error.localizedDescription}
    mutating func record(_ result:AudienceImport,at now:Date,withdrawn:Set<UUID>) throws {
        let read=Dictionary(result.read.map{($0.file,$0.session)},uniquingKeysWith:{$1})
        let files=result.refused.prefix(Self.filesEach).map{RefusedFile(file:$0.file,reason:String($0.reason.prefix(300)),mark:$0.session.map(RefusedFile.mark))}
        past.insert(PastImport(made:now,added:result.tally[.added] ?? 0,known:result.tally[.duplicate] ?? 0,refused:result.refused.count,files:files),at:0)
        for i in past.indices {
            for j in past[i].files.indices where past[i].files[j].mark==nil {
                past[i].files[j].mark=past[i].files[j].file.flatMap{read[$0]}.map(RefusedFile.mark)
            }
        }
        var names=0
        past=Array(past.prefix(Self.imports).enumerated().prefix{i,p in names+=p.files.count;return i==0 || names<=Self.filesInAll}.map(\.element))
        strike(withdrawn)
        try save()
    }
    @discardableResult
    mutating func forget(_ sessions:Set<UUID>) throws -> Bool {
        guard strike(sessions) else {return false}
        try save()
        return true
    }
    mutating func clear() throws {
        past=[]
        try save()
    }
    @discardableResult
    private mutating func strike(_ sessions:Set<UUID>)->Bool {
        guard !sessions.isEmpty else {return false}
        let marks=Set(sessions.map(RefusedFile.mark)),codes=Set(sessions.map(\.code))
        var struck=false
        for i in past.indices {
            for j in past[i].files.indices {
                let f=past[i].files[j]
                guard f.mark.map(marks.contains)==true || f.file.map({Self.carries($0,codes)})==true else {continue}
                past[i].files[j]=RefusedFile(file:nil,reason:Self.withdrawn,mark:nil)
                struck=true
            }
        }
        return struck
    }
    private static func carries(_ name:String,_ codes:Set<String>)->Bool {
        name.uppercased().utf8.split{!(48...57).contains($0) && !(65...70).contains($0)}.contains{run in
            run.count>=8 && (0...run.count-8).contains{codes.contains(String(decoding:run.dropFirst($0).prefix(8),as:UTF8.self))}
        }
    }
    private func save() throws {
        guard !past.isEmpty else {
            if FileManager.default.fileExists(atPath:file.path) {try FileManager.default.removeItem(at:file)}
            return
        }
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(past).write(to:file,options:.atomic)
    }
}

struct MessageStack:View {
    @ObservedObject var studio:Studio
    var body:some View {
        ViewThatFits(in:.vertical) {
            bars
            ScrollView {bars}
        }.frame(maxHeight:174).fixedSize(horizontal:false,vertical:true)
    }
    private var bars:some View {
        VStack(spacing:1) {
            ForEach(studio.messages) {m in MessageBar(text:m.text,most:studio.messages.count>1 ? 66:150){studio.dismiss(m.id)}}
        }
    }
}

struct ImportsButton:View {
    @ObservedObject var studio:Studio
    @State private var shown=false
    var body:some View {
        if let last=studio.imports.past.first {
            VStack(alignment:.leading,spacing:4) {
                Button("Imports…"){shown.toggle()}
                    .popover(isPresented:$shown,arrowEdge:.trailing){ScrollView{ImportList(studio:studio)}.frame(width:460).frame(maxHeight:560).background(paper)}
                Text("Last: "+last.line).font(.callout).foregroundStyle(last.refused>0 ? gold:Color.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}

struct ImportList:View {
    @ObservedObject var studio:Studio
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(alignment:.firstTextBaseline) {
                Text("Imports").font(.system(size:22,weight:.medium,design:.serif))
                Spacer()
                Button("Clear list"){studio.clearImports()}.disabled(studio.imports.past.isEmpty)
            }
            Text(studio.imports.past.isEmpty ? "No past imports.":"The last \(ImportHistory.imports) at most, newest first. Clearing the list keeps your results.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            ForEach(Array(studio.imports.past.enumerated()),id:\.offset) {_,p in
                Divider()
                VStack(alignment:.leading,spacing:8) {
                    Text(p.made.formatted(date:.abbreviated,time:.shortened)).font(.headline)
                    Text(p.line).foregroundStyle(p.refused>0 ? gold:mint)
                    ForEach(p.reasons,id:\.reason) {group in
                        VStack(alignment:.leading,spacing:2) {
                            Text(group.reason)
                            Text((group.names+(group.unnamed>0 ? [group.unnamed==1 ? "1 file":"\(group.unnamed) files"]:[])).joined(separator:"\n")).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        }.fixedSize(horizontal:false,vertical:true)
                    }
                    if p.unlisted>0 {Text("\(p.unlisted) more files are not listed.").font(.callout).foregroundStyle(.secondary)}
                }
            }
        }.padding(22).frame(maxWidth:.infinity,alignment:.leading)
    }
}

extension AudienceCatalog {
    var removedSessions:Set<UUID> {
        Set(receipts.values.compactMap{r in
            switch r.standing {case .withdrawn,.expired:return r.id;default:return nil}
        })
    }
}
#endif
