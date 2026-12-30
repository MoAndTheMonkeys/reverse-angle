#if os(macOS)
import SwiftUI

extension Studio {
    var audienceMarkers:[EditMarker] {(reactions?.moments ?? []).map{EditMarker($0,clock:clock)}+moments.map{EditMarker($0,clock:clock)}}
    func export(_ target:EditTarget,moments include:Bool)->[ExportFile] {
        guard let master,exportHold(moments:include)==nil else {return []}
        let clock=clock,audience=include ? audienceMarkers:[]
        let made=MarkerExport(film:(masterName as NSString).deletingPathExtension,clock:clock,duration:duration,width:Int(picture.width),height:Int(picture.height),
            markers:notes.map{EditMarker($0,clock:clock)}+audience)
        guard target == .csv else {return made.files(target)}
        let summary=summary ?? AudienceSummary([],selection:AudienceSelection(cut:"")){_ in .unaligned}
        return [ExportFile(name:made.fileName(.csv),text:audienceCSV(notes,moments:audience,summary:summary,cut:selection.map{library?.catalog.cite($0.cut) ?? $0.cut} ?? "",master:master,clock:clock))]
    }
    var marksMoments:Bool {master.map{library?.catalog.momentsOff?.contains($0) != true} ?? true}
    func exportHold(moments include:Bool)->String? {
        if master==nil {return "Open the film first. Markers need its timecode."}
        if timing==nil {return "Reading the film’s timecode…"}
        if reviewing {return "Updating the audience view. Export opens when it is done."}
        if testing && include {return "Still testing for audience moments."+(notes.isEmpty ? "":" Switch them off to export the notes now.")}
        guard notes.isEmpty else {return nil}
        if audienceMarkers.isEmpty {return "Nothing to export yet: no notes and no audience moments."}
        return include ? nil:"There are no notes yet. Include the audience moments to export those."
    }
    func step(_ direction:Int) {
        let here=clock.frame(at:time),times=notes.map(\.master)
        let next=direction>0 ? times.first{clock.frame(at:$0)>here}:times.last{clock.frame(at:$0)<here}
        if let next {player.pause();seek(next)}
    }
    func add() {
        let text=draft.trimmingCharacters(in:.whitespacesAndNewlines)
        if !text.isEmpty,note(text,verdict) {draft=""}
    }
    func commit(_ id:UUID) {
        guard var edit=edits[id] else {return}
        edit.text=edit.text.trimmingCharacters(in:.whitespacesAndNewlines)
        if !edit.text.isEmpty,save(edit) {edits[id]=nil}
    }
}

extension FilmClock {
    func span(_ from:Double,_ to:Double?)->String {code(at:from)+(to.map{" to "+code(at:$0)} ?? "")}
}

struct DraftSpan:View {
    @ObservedObject var studio:Studio
    var body:some View {
        let clock=studio.clock
        if let from=studio.draftTime,clock.frame(at:from) != clock.frame(at:studio.time) {
            Button("Start here"){studio.moveDraft()}.help("Move the note to the playhead, "+clock.code(at:studio.time))
            if studio.time>from {Button("End here"){studio.endDraft()}.help("End the note at the playhead, "+clock.code(at:studio.time))}
        }
    }
}

struct NotesPanel:View {
    @ObservedObject var studio:Studio
    @State private var shown:Verdict?
    @State private var dropping:AudienceNote?
    var body:some View {
        let clock=studio.clock,notes=studio.notes,visible=notes.filter{shown==nil || $0.verdict==shown}
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("NOTES ON THE MASTER").labelStyle()
                Spacer()
                if !notes.isEmpty {
                    Picker("Show",selection:$shown) {
                        Text("All \(notes.count)").tag(Verdict?.none)
                        ForEach(Verdict.allCases,id:\.self) {v in Text("\(v.rawValue) \(notes.filter{$0.verdict==v}.count)").tag(Verdict?.some(v))}
                    }.fixedSize()
                    Button {studio.step(-1)} label:{Image(systemName:"chevron.left")}.accessibilityLabel("Previous note")
                    Button {studio.step(1)} label:{Image(systemName:"chevron.right")}.accessibilityLabel("Next note")
                }
            }
            composer(clock)
            LazyVStack(alignment:.leading,spacing:8) {
                ForEach(visible) {row($0,clock)}
            }
            if visible.isEmpty && !notes.isEmpty {Text("No notes with this verdict.").foregroundStyle(.secondary)}
            Divider()
            let moments=studio.audienceMarkers.count
            let possible=moments>0 || studio.testing,include=possible && studio.marksMoments
            Toggle(possible ? "Include audience moments"+(studio.testing ? "":" (\(moments))"):"No audience moments to include",isOn:Binding(get:{include},set:{studio.mark(moments:$0)})).disabled(!possible)
            EditExport(clock:clock,timing:studio.timing,chosen:studio.chosenClock != nil,hold:studio.exportHold(moments:include),
                use:{studio.use($0)},files:{studio.export($0,moments:include)},failed:{studio.message=$0})
            if !studio.draft.isEmpty || notes.contains(where:{studio.edits[$0.id] != nil}) {Text("Text you have not added or saved yet is not exported.").font(.caption).foregroundStyle(gold)}
            Text("Every saved note is exported, whichever verdict is shown. Notes on one frame become one marker.").font(.caption).foregroundStyle(.secondary)
        }.panel()
        .confirmationDialog("Delete this note?",isPresented:Binding(get:{dropping != nil},set:{if !$0 {dropping=nil}}),presenting:dropping) {n in
            Button("Delete note",role:.destructive) {studio.edits[n.id]=nil;studio.drop(n.id)}
        } message:{Text($0.text)}
    }
    private func composer(_ clock:FilmClock)->some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text("Note at "+clock.span(studio.draftTime ?? studio.time,studio.draftEnd)).monospacedDigit().foregroundStyle(studio.draftTime==nil ? .secondary:mint)
                DraftSpan(studio:studio)
            }.font(.callout)
            HStack {
                TextField("What should the edit do here?",text:$studio.draft,axis:.vertical).textFieldStyle(.roundedBorder).lineLimit(1...5).onSubmit{studio.add()}
                Picker("",selection:$studio.verdict){ForEach(Verdict.allCases,id:\.self){Text($0.rawValue)}}.frame(width:110)
                Button("Add"){studio.add()}.disabled(studio.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }
    }
    @ViewBuilder private func row(_ n:AudienceNote,_ clock:FilmClock)->some View {
        HStack(alignment:.firstTextBaseline,spacing:12) {
            if let edit=studio.edits[n.id] {
                VStack(alignment:.leading,spacing:4) {
                    Text(clock.span(edit.master,edit.end)).foregroundStyle(coral)
                    HStack {
                        Button("Start here"){studio.edits[n.id]?.start(at:studio.time)}.help("Start at the playhead, "+clock.code(at:studio.time))
                        Button("End here"){studio.edits[n.id]?.finish(at:studio.time)}.disabled(studio.time<=edit.master).help("End at the playhead, "+clock.code(at:studio.time))
                    }.controlSize(.small)
                }.monospacedDigit()
                TextField("Note",text:Binding(get:{edit.text},set:{studio.edits[n.id]?.text=$0}),axis:.vertical).textFieldStyle(.roundedBorder).lineLimit(1...5).onSubmit{studio.commit(n.id)}
                Picker("",selection:Binding(get:{edit.verdict},set:{studio.edits[n.id]?.verdict=$0})){ForEach(Verdict.allCases,id:\.self){Text($0.rawValue)}}.frame(width:110)
                Button("Save"){studio.commit(n.id)}.disabled(edit.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                Button("Cancel"){studio.edits[n.id]=nil}
            }else{
                Button(clock.span(n.master,n.end)){studio.seek(n.master)}.monospacedDigit().help("Go to this frame")
                Text(n.verdict.rawValue).foregroundStyle(tone(n.verdict)).frame(width:54,alignment:.leading)
                Text(n.text).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                Button("Edit"){studio.edits[n.id]=n}
                Button("Delete"){dropping=n}
            }
        }
    }
    private func tone(_ verdict:Verdict)->Color {verdict == .keep ? mint:verdict == .note ? .secondary:gold}
}
#endif
