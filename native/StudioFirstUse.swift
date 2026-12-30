#if os(macOS)
import SwiftUI

// The system prominent button turns grey with black text when its window is not in front.
struct LeadButton:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    func makeBody(configuration:Configuration)->some View {
        let large=size == .large
        configuration.label.fontWeight(.semibold).foregroundStyle(.black).padding(.horizontal,large ? 18:14).padding(.vertical,large ? 6:7)
            .background(coral.opacity(!enabled ? 0.35 : configuration.isPressed ? 0.75 : 1),in:RoundedRectangle(cornerRadius:large ? 24:8))
            .contentShape(Rectangle())
    }
}

@MainActor final class SampleRoom:ObservableObject {
    enum State {
        case closed,making(Double),open(Studio),failed(String)
    }
    @Published private(set) var state=State.closed
    private let home:URL
    private var visit:SampleStudy.Visit?
    private var task:Task<Void,Never>?
    init(home:URL=SampleStudy.home) {self.home=home}
    var studio:Studio? {if case .open(let studio)=state {return studio};return nil}
    var progress:Double? {if case .making(let part)=state {return part};return nil}
    var problem:String? {if case .failed(let reason)=state {return reason};return nil}
    func enter() {
        guard studio==nil,progress==nil else {return}
        state = .making(0)
        let home=home
        task=Task {@MainActor [weak self] in
            do {
                let visit=try await SampleStudy.visit(in:home) {part in
                    Task {@MainActor [weak self] in if let now=self?.progress,part>now {self?.state = .making(part)}}
                }
                guard let self,!Task.isCancelled else {visit.discard();return}
                self.visit=visit
                let studio=Studio(file:visit.catalog)
                studio.selection=AudienceSelection(cut:StudioPackage.code(study:SampleStudy.study,cut:SampleStudy.fullCut))
                studio.open(visit.film)
                self.state = .open(studio)
            } catch {
                guard let self,!Task.isCancelled else {return}
                self.state = .failed("The sample study could not be opened. "+error.localizedDescription)
            }
        }
    }
    func leave() {
        task?.cancel()
        task=nil
        studio?.close()
        visit?.discard()
        visit=nil
        state = .closed
    }
}

struct LockedStudio:View {
    let refusal:String
    let progress:Double?
    let problem:String?
    let unlock:()->Void
    let explore:()->Void
    let cancel:()->Void
    var body:some View {
        GeometryReader {geo in
            ScrollView {
                page(geo.size.height<760 ? 144:184).frame(maxWidth:460).padding(28).frame(maxWidth:.infinity,minHeight:geo.size.height)
            }
        }.background(paper)
    }
    private func page(_ size:Double)->some View {
        VStack(spacing:22) {
            Spacer(minLength:0)
            VStack(spacing:12) {
                // The logo itself shows the wait while the sample is made, so the screen never carries it twice.
                Mark(size:size,life:progress==nil ? .opening:.waiting)
                Text("Reverse Angle").font(.system(size:52,weight:.medium,design:.serif)).accessibilityAddTraits(.isHeader)
                Text("STUDIO REVIEW").labelStyle()
                Text("See how a test audience behaved against your own film, then take notes back to the edit.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                if !refusal.isEmpty {Text(refusal).foregroundStyle(gold).multilineTextAlignment(.center)}
                Button(action:unlock) {Label("Unlock studio",systemImage:"lock.fill")}.buttonStyle(LeadButton()).keyboardShortcut(.defaultAction)
            }
            VStack(spacing:12) {
                Text("NEW HERE?").labelStyle()
                if let progress {
                    ProgressView(value:progress) {Text("Making the sample film… \(Int(progress*100))%").monospacedDigit()}.frame(width:300)
                    Button("Cancel",action:cancel).keyboardShortcut(.cancelAction)
                } else {
                    Button("Explore a sample study",action:explore).controlSize(.large)
                    Text("A short made-up film with 48 invented viewers. No unlocking, camera or pairing.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                if let problem {Text(problem).font(.callout).foregroundStyle(gold).multilineTextAlignment(.center)}
            }.frame(maxWidth:.infinity).panel()
            Spacer(minLength:0)
            MakerLine()
        }
    }
}

struct SampleBanner:View {
    let leave:()->Void
    var body:some View {
        HStack(spacing:14) {
            Text(SampleStudy.banner).font(.headline).foregroundStyle(.black)
            Text("Notes you write here are thrown away when you leave.").font(.callout).foregroundStyle(.black.opacity(0.75)).lineLimit(1)
            Spacer(minLength:8)
            Button(action:leave) {
                Text("Leave sample").fontWeight(.semibold).foregroundStyle(.white).padding(.horizontal,12).padding(.vertical,6)
                    .background(.black.opacity(0.8),in:RoundedRectangle(cornerRadius:7))
            }.buttonStyle(.plain)
        }.padding(.horizontal,18).padding(.vertical,9).frame(maxWidth:.infinity).background(mint)
    }
}

struct MessageBar:View {
    let text:String
    let most:Double
    let dismiss:()->Void
    var body:some View {
        HStack(alignment:.top,spacing:12) {
            Image(systemName:"info.circle.fill").foregroundStyle(gold).accessibilityHidden(true)
            ViewThatFits(in:.vertical) {
                words
                ScrollView {words}
            }.frame(maxHeight:most).fixedSize(horizontal:false,vertical:true)
            Button(action:dismiss) {Image(systemName:"xmark")}.buttonStyle(.borderless).accessibilityLabel("Dismiss message").help("Dismiss")
        }.padding(.horizontal,18).padding(.vertical,12).background(gold.opacity(0.13))
    }
    private var words:some View {
        Text(text).font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct DamageBar:View {
    let lines:[String]
    var body:some View {
        VStack(alignment:.leading,spacing:4) {ForEach(lines,id:\.self){Text($0)}}
            .font(.callout).foregroundStyle(gold).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,18).padding(.vertical,10).background(gold.opacity(0.08))
    }
}

struct FirstSteps {
    enum Step:Int,CaseIterable {case pair=1,results,film}
    let paired,granted:Bool
    let sessions:Int
    let film:String
    func done(_ step:Step)->Bool {
        switch step {
        case .pair:return paired && granted || sessions>0
        case .results:return sessions>0
        case .film:return !film.isEmpty
        }
    }
    var next:Step? {Step.allCases.first{!done($0)}}
    func title(_ step:Step)->String {
        switch step {
        case .pair:return "Pair a sender"
        case .results:return "Import results"
        case .film:return "Open the film"
        }
    }
    func detail(_ step:Step)->String {
        switch step {
        case .pair:
            if done(step) {return "Done"}
            return paired ? "Paired. Now allow the study it may deliver.":"A sender is the device your guests watch on. Pair it with this Mac once."
        case .results:return sessions>0 ? "\(sessions) sessions imported":"Choose the .reverse files the sender delivered."
        case .film:return film.isEmpty ? "Your own movie file. It stays where it is.":film
        }
    }
    func action(_ step:Step)->String {
        switch step {
        case .pair:return "Sender pairing…"
        case .results:return sessions>0 ? "Import more…":"Import results…"
        case .film:return film.isEmpty ? "Open film…":"Change film…"
        }
    }
}

struct StepList:View {
    let steps:FirstSteps
    let act:(FirstSteps.Step)->Void
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            Text("GET STARTED").labelStyle()
            ForEach(FirstSteps.Step.allCases,id:\.self) {step in
                let done=steps.done(step),next=steps.next==step
                HStack(alignment:.top,spacing:11) {
                    Image(systemName:done ? "checkmark.circle.fill":"\(step.rawValue).circle"+(next ? ".fill":""))
                        .font(.title2).foregroundStyle(done ? mint : next ? coral : .secondary)
                        .accessibilityLabel(done ? "Done":next ? "Next step":"Later")
                    VStack(alignment:.leading,spacing:6) {
                        Text(steps.title(step)).font(.headline)
                        Text(steps.detail(step)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        if next {Button(steps.action(step)){act(step)}.buttonStyle(LeadButton())}
                        else {Button(steps.action(step)){act(step)}.controlSize(.small)}
                    }
                }
            }
        }
    }
}

extension StudioView {
    var steps:FirstSteps {
        FirstSteps(paired:!pairing.partners.isEmpty,granted:pairing.granted,sessions:studio.sessions.count,film:studio.masterName)
    }
    func take(_ step:FirstSteps.Step) {
        switch step {
        case .pair:pairingOpen=true
        case .results:forMaster=false;picking=true
        case .film:forMaster=true;picking=true
        }
    }
    @ViewBuilder var welcome:some View {
        if let busy=studio.busy {Text(busy).foregroundStyle(.secondary).panel()}
        else if studio.library==nil {
            Text("The studio catalog could not be read, so nothing is shown and nothing can be imported. The file was left as it is.").panel()
        } else {
            VStack(alignment:.leading,spacing:14) {
                Text("No results yet").font(.system(size:24,weight:.medium,design:.serif))
                Text("Your guests watch on a sender. It delivers sealed results: when a face was visible, when a head turned, when a mouth moved. Here you see them against your own film and write notes for the edit.")
                    .fixedSize(horizontal:false,vertical:true)
                Text("The results never say what a viewer thought or felt.").foregroundStyle(.secondary)
                if let next=steps.next {
                    HStack(spacing:12) {
                        Button("\(next.rawValue). "+steps.title(next)){take(next)}.buttonStyle(LeadButton())
                        if let explore {Button("Explore a sample study",action:explore)}
                    }
                }
            }.panel()
        }
    }
    var filmless:some View {
        HStack(spacing:16) {
            Image(systemName:"film").font(.title).foregroundStyle(coral).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                Text("Open the film to see these results against the picture").font(.headline)
                Text("Notes need the film too. It is never copied or uploaded.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open film…"){take(.film)}.buttonStyle(LeadButton())
        }.panel()
    }
    var tour:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("TRY THIS").labelStyle()
            tip("Watch the joke","Many mouths change at once. It could be a laugh, a word or a yawn.") {visit("The joke",9)}
            tip("Watch the long corridor","More heads turn here than nearby.") {visit("Long corridor",10)}
            tip(studio.compareCut==nil ? "Compare the short cut":"Stop comparing","The same film without one scene, seen by other viewers.") {
                studio.compareCut=studio.compareCut==nil ? StudioPackage.code(study:SampleStudy.study,cut:SampleStudy.shortCut):nil
            }
            tip("Write a note","Or press M while the film plays.") {_=act(.mark)}
            Button{shortcuts=true} label:{Label("Keyboard shortcuts",systemImage:"keyboard")}.controlSize(.small)
        }
    }
    private func visit(_ scene:String,_ offset:Int) {
        studio.seek(Double(SampleStudy.within(scene,offset..<offset+1).lowerBound)-3)
        studio.player.play()
    }
    private func tip(_ title:String,_ detail:String,_ action:@escaping ()->Void)->some View {
        Button(action:action) {
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).multilineTextAlignment(.leading)
            }.padding(11).frame(maxWidth:.infinity,alignment:.leading).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
#endif
