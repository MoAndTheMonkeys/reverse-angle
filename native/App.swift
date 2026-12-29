import SwiftUI
import AVKit
import UniformTypeIdentifiers

let gold=Color(red:1,green:0.76,blue:0.39)
let mint=Color(red:0.42,green:0.88,blue:0.77)
let alarm=Color(red:1,green:0.42,blue:0.36)
let paper=Color(red:0.065,green:0.083,blue:0.094)

/// The app's symbol, drawn from the shapes of IconSmall.svg so the test builds, which carry no asset catalog, show it too.
struct Mark:View {
    private static let plum=Color(red:0x27/255,green:0x17/255,blue:0x2C/255),coral=Color(red:1,green:0x53/255,blue:0x41/255)
    private static let amber=Color(red:1,green:0xBE/255,blue:0x63/255),cream=Color(red:1,green:0xF3/255,blue:0xCB/255)
    private static func at(_ x:Double,_ y:Double)->CGPoint {CGPoint(x:x,y:y)}
    private static func band(_ left:Double,_ right:Double,_ top:Double,_ topBend:Double,_ low:Double,_ lowBend:Double)->Path {
        Path {p in
            p.move(to:at(left,top));p.addQuadCurve(to:at(right,top),control:at(512,topBend))
            p.addLine(to:at(right,low));p.addQuadCurve(to:at(left,low),control:at(512,lowBend));p.closeSubpath()
        }
    }
    private static let curtain=Path {p in
        p.move(to:at(75,139));p.addQuadCurve(to:at(274,179),control:at(154,161))
        p.addCurve(to:at(141,436),control1:at(263,286),control2:at(222,384))
        p.addCurve(to:at(207,658),control1:at(184,503),control2:at(202,577))
        p.addQuadCurve(to:at(75,686),control:at(141,669));p.closeSubpath()
    }
    private static let leftEye=Path {p in
        p.move(to:at(235,385));p.addCurve(to:at(486,356),control1:at(304,339),control2:at(401,330))
        p.addCurve(to:at(354,556),control1:at(507,474),control2:at(448,556))
        p.addCurve(to:at(235,385),control1:at(270,556),control2:at(217,488));p.closeSubpath()
    }
    private static let rightEye=Path {p in
        p.move(to:at(531,342));p.addCurve(to:at(775,350),control1:at(590,281),control2:at(703,280))
        p.addCurve(to:at(664,556),control1:at(821,462),control2:at(756,556))
        p.addCurve(to:at(531,342),control1:at(572,556),control2:at(516,476));p.closeSubpath()
    }
    private static let seat=Path {p in
        p.move(to:at(0,126));p.addLine(to:at(0,57));p.addCurve(to:at(57,0),control1:at(0,17),control2:at(18,0))
        p.addLine(to:at(97,0));p.addCurve(to:at(154,57),control1:at(136,0),control2:at(154,17));p.addLine(to:at(154,126));p.closeSubpath()
    }
    private static let mirror=CGAffineTransform(a:-1,b:0,c:0,d:1,tx:1024,ty:0)
    private static let middleSeat=CGAffineTransform(translationX:406,y:711).scaledBy(x:1.37,y:1.08)
    private static let sideSeat=CGAffineTransform(translationX:131,y:733).rotated(by:-4 * .pi/180).scaledBy(x:1.37,y:1.08)
    var body:some View {
        Canvas {c,size in
            c.scaleBy(x:size.width/1024,y:size.height/1024)
            c.fill(Path(roundedRect:CGRect(x:0,y:0,width:1024,height:1024),cornerRadius:236),with:.color(Self.plum))
            c.translateBy(x:0,y:25)
            c.fill(Self.band(141,883,177,262,668,608),with:.color(Self.amber))
            c.fill(Self.band(130,894,240,340,619,512),with:.color(Self.plum))
            for side in [CGAffineTransform.identity,Self.mirror] {
                c.fill(Self.curtain.applying(side),with:.color(Self.coral))
                c.fill(Self.seat.applying(Self.sideSeat.concatenating(side)),with:.color(Self.coral))
            }
            c.fill(Self.seat.applying(Self.middleSeat),with:.color(Self.coral))
            c.fill(Self.leftEye,with:.color(Self.cream));c.fill(Self.rightEye,with:.color(Self.cream))
            c.fill(Path(ellipseIn:CGRect(x:299,y:367,width:136,height:154)),with:.color(Self.plum))
            c.fill(Path(ellipseIn:CGRect(x:576,y:345,width:144,height:172)),with:.color(Self.plum))
        }
    }
}
func rect(_ size:CGSize,_ aspect:Double)->CGRect {
    let w=min(size.width,size.height*aspect),h=w/aspect
    return CGRect(x:(size.width-w)/2,y:(size.height-h)/2,width:w,height:h)
}
extension View {
    func panel()->some View {padding(22).frame(maxWidth:.infinity,alignment:.leading).background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:18))}
    func labelStyle()->some View {font(.caption.bold()).tracking(1.5).foregroundStyle(gold)}
    #if os(macOS)
    func primary()->some View {buttonStyle(LeadButton()).controlSize(.large)}
    #else
    func primary()->some View {buttonStyle(.borderedProminent).foregroundStyle(.black).controlSize(.large)}
    #endif
}
#if os(iOS)
final class Surface:UIView {
    override class var layerClass:AnyClass { AVPlayerLayer.self }
    var screen:AVPlayerLayer {layer as! AVPlayerLayer}
}
struct MovieSurface:UIViewRepresentable {
    let player:AVPlayer
    func makeUIView(context:Context)->Surface {let s=Surface();s.screen.player=player;return s}
    func updateUIView(_ view:Surface,context:Context){}
}
#else
final class DesktopSurface:NSView {
    override func makeBackingLayer()->CALayer {AVPlayerLayer()}
}
struct MovieSurface:NSViewRepresentable {
    let player:AVPlayer
    func makeNSView(context:Context)->DesktopSurface {
        let view=DesktopSurface()
        view.wantsLayer=true
        (view.layer as? AVPlayerLayer)?.player=player
        return view
    }
    func updateNSView(_ view:DesktopSurface,context:Context){}
}
#endif

#if os(macOS)
final class QuitGuard:NSObject,NSApplicationDelegate {
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        switch Screening.depart(Screening.rooms,then:{sender.reply(toApplicationShouldTerminate:true)}) {
        case .now: return .terminateNow
        case .wait: return .terminateLater
        case .stay: return .terminateCancel
        }
    }
}
#endif

struct RecordStatus:View {
    @ObservedObject var run:Screening
    private var checked:Bool {run.receipt.hasPrefix("Verified") || run.receipt.hasPrefix("Saved and verified")}
    private var working:Bool {run.saving || run.receipt=="Checking the saved copy"}
    var body:some View {
        if !run.receipt.isEmpty {
            HStack(spacing:8) {
                if working {ProgressView().controlSize(.small)}
                else {Image(systemName:checked ? "checkmark.shield":"exclamationmark.triangle").accessibilityHidden(true)}
                Text(run.saving ? "Saving. Keep the app open.":run.receipt).lineLimit(2)
                Spacer(minLength:0)
            }.font(.caption).foregroundStyle(working ? Color.secondary:checked ? mint:gold)
                .padding(.horizontal,28).padding(.vertical,8).background(paper)
        }
    }
}

struct ReverseAngleApp:App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(QuitGuard.self) private var quitting
    #endif
    var body:some Scene {
        WindowGroup("Reverse Angle") {
            RoomView()
                .preferredColorScheme(.dark)
                #if os(macOS)
                .frame(minWidth:780,minHeight:580)
                #endif
        }
        #if os(macOS)
        .defaultSize(width:1050,height:760)
        .commands {CommandGroup(replacing:.newItem){}}
        #endif
        #if os(macOS)
        Window("Reverse Angle Studio",id:"studio"){
            StudioWindow().preferredColorScheme(.dark).frame(minWidth:960,minHeight:660)
        }.defaultSize(width:1240,height:820)
        #endif
    }
}

enum Preflight {
    @MainActor static func start(_ run:Screening,lengthOf:(URL?) async -> Double? = StorageBudget.length(of:)) async {
        let chosen=run.inputs
        let source=run.streaming ? nil:run.movieURL
        let transfer=run.transferConsent,analysis=run.analyzeVideo
        let token=run.token
        func current()->Bool {
            guard run.phase == .home,run.token==token else{return false}
            guard chosen==run.inputs,transfer==run.transferConsent,analysis==run.analyzeVideo,
                  source==(run.streaming ? nil:run.movieURL) else{
                run.status="Your choices changed. Check them before starting."
                return false
            }
            return true
        }
        let length=await lengthOf(source)
        guard current() else{return}
        let needed=StorageBudget.required(seconds:length,inputs:chosen)
        let space=StorageBudget.free()
        if chosen.any && space==nil {
            run.status="Free space on this device can’t be read. Check storage and try again."
            return
        }
        if let space,space<needed {
            run.status="Not enough free space for this film and your choices. Free \(StorageBudget.text(needed-space)), then start. \(StorageBudget.text(needed)) needed, \(StorageBudget.text(space)) free."
            return
        }
        if chosen.audio && AVCaptureDevice.authorizationStatus(for:.audio) != .authorized {
            guard await AVCaptureDevice.requestAccess(for:.audio) else {
                run.status="Microphone access is off. Turn off voice recording or allow the microphone in Settings."
                return
            }
        }
        guard current() else{return}
        run.begin()
    }
}

struct TestPrompt:View {
    let issue:TestIssue
    @ObservedObject var run:Screening
    private var guidance:(String,String) {
        switch issue {
        case .opening: return ("Opening check failed","Face the camera, keep the screen steady and follow the light again.")
        case .tracking: return ("Eye tracking paused","Face the camera and return to your starting position. Keep the screen steady. Missing measurements will stay unknown.")
        case .closing: return ("Closing check failed","Hold still and follow the light again. Until the check passes, eye tracking stays unavailable.")
        case .geometry: return ("The screen moved","Eye tracking is no longer reliable. Finish this test and start a new one with the screen in a fixed position.")
        case .coverage: return ("Too many tracking gaps","Even a perfect reading for the rest of the film can’t reach the \(Int(Report.minimumCoverage*100))% needed for eye tracking. Finish now or continue with movement measurements only.")
        case .checkpoint: return ("Recovery copy failed","The app couldn’t save a recovery copy. Finish now, or resume at the risk of losing progress.")
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Text("DIAGNOSTIC TEST  /  "+stamp(run.elapsed)).labelStyle()
            Text(guidance.0).font(.title2.bold())
            Text(guidance.1).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:16){
                switch issue {
                case .opening,.closing:
                    Button("Retry check"){run.retryCheck()}.primary()
                case .tracking,.checkpoint:
                    Button("Resume"){run.resumeTest()}.primary()
                case .coverage:
                    Button("Continue without eye tracking"){run.resumeTest()}
                case .geometry: EmptyView()
                }
                if issue == .opening {Button("Cancel"){run.home()}}
                else {Button("Finish now"){run.finish()}}
            }.buttonStyle(.bordered).controlSize(.large)
        }.padding(24).frame(maxWidth:440,alignment:.leading)
            .background(paper,in:RoundedRectangle(cornerRadius:18)).tint(gold).padding()
    }
}

struct CalibrationRing:View {
    @ObservedObject var run:Screening
    @Environment(\.accessibilityReduceMotion) private var still
    private var first:Int {run.phase == .closing ? Calibration.checks.lowerBound : 0}
    private var total:Int {run.phase == .closing ? Calibration.checks.count : Calibration.path.count}
    private var done:Int {min(total,max(0,Int(run.progress)))}
    var body:some View {
        GeometryReader {geo in
            let frame=rect(geo.size,run.report.aspect)
            let index=min(12,first+min(total-1,done))
            let fraction=run.progress-floor(run.progress)
            let travel=still ? 1 : min(1,fraction/0.32)
            let ease=travel*travel*(3-2*travel)
            let a=Calibration.path[index==first ? first:index-1],b=Calibration.path[index]
            let x=frame.minX+frame.width*(a.x+(b.x-a.x)*ease)
            let y=frame.minY+frame.height*(a.y+(b.y-a.y)*ease)
            let hold=max(0,min(1,(fraction-0.32)/0.68))
            ZStack {
                RadialGradient(colors:[Color(red:0.09,green:0.15,blue:0.18),paper],center:.center,startRadius:0,endRadius:max(geo.size.width,geo.size.height)*0.6)
                ZStack {
                    Circle().stroke(Color.white.opacity(0.25),lineWidth:2).frame(width:66,height:66)
                    if still {
                        Circle().trim(from:0,to:hold).stroke(gold,style:StrokeStyle(lineWidth:4,lineCap:.round)).rotationEffect(.degrees(-90)).frame(width:66,height:66)
                    } else {
                        Circle().stroke(gold,lineWidth:3).frame(width:66,height:66).scaleEffect(1-0.64*hold).opacity(1-0.6*hold)
                    }
                    Circle().fill(Color.white).frame(width:12,height:12).shadow(color:gold.opacity(0.65),radius:12)
                    Circle().stroke(gold,lineWidth:5).frame(width:22,height:22)
                }.position(x:x,y:y).accessibilityLabel("Calibration light")
                VStack(spacing:12) {
                    HStack {
                        Text(run.needsPosition ? "LOOK AT THE SCREEN" : run.phase == .closing ? "CLOSING CHECK":"EYE CHECK").labelStyle()
                        Spacer()
                        Text("\(min(total,done+1)) / \(total)").font(.caption.monospacedDigit().bold()).foregroundStyle(mint)
                    }
                    Spacer()
                    Text("Follow the light.").font(.system(size:30,weight:.regular,design:.serif)).foregroundStyle(.white)
                        .opacity(Calibration.showsInstruction(targetY:y,height:geo.size.height) ? 1:0)
                    HStack(spacing:5) {
                        ForEach(0..<total,id:\.self){i in
                            Capsule().fill(i<done ? mint : i==done ? gold : Color.white.opacity(0.18)).frame(height:4)
                        }
                    }.frame(maxWidth:520).accessibilityElement().accessibilityLabel("Check progress \(done) of \(total)")
                }.padding(28)
                if run.needsPosition {
                    LivePictureView(mirror:run.mirror).frame(width:240,height:240).clipShape(Circle()).overlay(Circle().stroke(gold,lineWidth:4))
                        .position(x:x<geo.size.width/2 ? geo.size.width*0.72:geo.size.width*0.28,y:geo.size.height/2).accessibilityHidden(true)
                }
            }
        }
    }
}

struct CheckOffer:View {
    @ObservedObject var run:Screening
    var body:some View {
        VStack(spacing:18) {
            Text("The film is over.").font(.system(size:48,weight:.regular,design:.serif))
            Text("One last look: follow a light for about 6 seconds. It checks that the app still knows where you look.").font(.title3)
            Text("You can skip it. The rest of what you shared is saved either way.").foregroundStyle(.secondary)
            ViewThatFits(in:.horizontal) {
                HStack(spacing:16){buttons}
                VStack(spacing:12){buttons}
            }.padding(.top,8)
            TimelineView(.periodic(from:.now,by:1)) { _ in
                Text("Recording continues until you finish. The light starts by itself in \(run.offerLeft) seconds.").monospacedDigit()
            }.font(.callout).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true).frame(maxWidth:560).padding(34)
    }
    @ViewBuilder private var buttons:some View {
        Button("Start now"){run.acceptCheck()}.primary()
        Button("Skip and finish"){run.skipCheck()}.buttonStyle(.bordered).controlSize(.large)
    }
}

struct RecordingBadge:View {
    let streams:[String]
    var body:some View {
        HStack(spacing:8) {
            Circle().fill(alarm).frame(width:10,height:10)
            Text(streams.joined(separator:" · ").uppercased()).font(.caption.bold()).tracking(1.2)
        }.padding(.horizontal,12).padding(.vertical,7).background(.black.opacity(0.7),in:Capsule())
            .overlay(Capsule().stroke(alarm.opacity(0.8),lineWidth:1))
            .accessibilityElement(children:.combine)
    }
}

struct RoomView:View {
    @StateObject private var run:Screening
    @StateObject private var gate=OperatorGate()
    @StateObject private var desk=TransferDesk()
    @StateObject private var revealing=RevealDesk()
    @State private var side:Side
    @Environment(\.scenePhase) private var life
    @State private var operating=false
    @State private var controls=true
    @State private var hide:Task<Void,Never>?
    @State private var forget=false
    @State private var starting=false
    init(run:@autoclosure @escaping @MainActor ()->Screening=RoomView.launched(),side:Side = .developer) {
        _run=StateObject(wrappedValue:run())
        _side=State(initialValue:side)
    }
    @MainActor static func launched()->Screening {
        let run=Screening(store:CommandLine.arguments.contains("--verify-playback") ? nil:.standard)
        run.prepare(CommandLine.arguments)
        return run
    }
    var body:some View {
        ZStack {
            paper.ignoresSafeArea()
            #if os(iOS)
            if let room=run.remote {
                FrameSurface(room:room,crop:run.phase != .home)
                    .ignoresSafeArea()
                    .allowsHitTesting(run.phase == .home)
            }
            #endif
            if run.developer && (run.phase == .home || run.phase == .done) {
                VStack(spacing:0) {
                    SideBar(side:$side,action:side == .viewer ? nil:run.phase == .done ? ("New run",{run.home()}):revealing.shown != nil ? ("Back",{revealing.close()}):nil)
                    if side == .viewer || run.streaming {stage.frame(maxHeight:.infinity)}
                    else {DeveloperView(run:run,gate:gate,desk:revealing,begin:startOwn,watch:{side = .viewer}).disabled(starting)}
                }
            } else {stage}
            if run.departing {
                Color.black.opacity(0.65).ignoresSafeArea()
                VStack(spacing:16){ProgressView();Text("Saving the session. The app closes when it is done.")}
                    .padding(28).background(paper,in:RoundedRectangle(cornerRadius:18))
            }
        }
        .tint(gold)
        .onAppear {
            run.verifyPlayback()
            if run.developer,let i=CommandLine.arguments.firstIndex(of:"--reveal"),i+1<CommandLine.arguments.count,let id=UUID(uuidString:CommandLine.arguments[i+1]) {
                revealing.open(id,from:run)
            }
            #if os(iOS)
            if let i=CommandLine.arguments.firstIndex(of:"--frame"),i+1<CommandLine.arguments.count {
                run.linkText=CommandLine.arguments[i+1]
                run.consent=false
            }
            #endif
        }
        .sheet(isPresented:$operating,onDismiss:{if run.phase != .review {gate.lock()}}){
            OperatorView(run:run,desk:desk,close:{operating=false})
                #if os(macOS)
                .frame(minWidth:720,minHeight:620)
                #endif
        }
        .alert("Delete this session?",isPresented:$forget){
            Button("Delete",role:.destructive){if !run.saving {run.erase(run.report.id);run.home()}}
            Button("Cancel",role:.cancel){}
        } message:{Text("Your recordings and measurements from this screening are removed from this device now.")}
        .alert("Reverse Angle",isPresented:Binding(get:{!run.message.isEmpty},set:{if !$0{run.message=""}})){Button("OK"){run.message=""}} message:{Text(run.message)}
        .alert("Operator locked",isPresented:Binding(get:{!gate.refusal.isEmpty},set:{if !$0{gate.refusal=""}})){Button("OK"){gate.refusal=""}} message:{Text(gate.refusal)}
        .onChange(of:life){ _,state in if state == .background {backgrounded()} }
        .task(id:life) {
            guard life == .active,let store=run.store else{return}
            await run.recovery?.value
            await desk.recover()
            while !Task.isCancelled {
                await Task.detached(priority:.utility){store.purge()}.value
                if let shown=revealing.shown,!run.saving,!store.ids().contains(shown) {revealing.close()}
                if run.phase == .review && !run.saving && !store.ids().contains(run.report.id) {
                    gate.lock()
                    run.home()
                }
                run.history=store.reports()
                do {try await Task.sleep(for:.seconds(60))} catch {return}
            }
        }
        .onChange(of:run.phase){ _,phase in
            if phase != .review && !operating {gate.lock()}
            if phase == .home {revealing.close();side = .developer}
            if phase == .done && run.developer {side = .developer;revealing.open(run.report.id,from:run)}
        }
        .onChange(of:run.recordVideo){ _,on in if !on {run.analyzeVideo=false} }
        .onChange(of:transferReady){ _,ready in if !ready {run.transferConsent=false} }
        .onDisappear{run.leave()}
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in run.leave()}
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didMoveNotification)){event in
            if let window=event.object as? NSWindow,window == NSApp.mainWindow {run.geometryChanged()}
        }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didChangeScreenNotification)){event in
            if let window=event.object as? NSWindow,window == NSApp.mainWindow {run.geometryChanged()}
        }
        #endif
        #if os(iOS)
        .statusBarHidden([.placing,.opening,.offer,.closing,.film].contains(run.phase))
        #endif
    }
    @ViewBuilder var stage:some View {
        switch run.phase {
        case .home:
            #if os(iOS)
            if run.remote != nil {streamBar.disabled(starting)} else {setup.disabled(starting)}
            #else
            setup.disabled(starting)
            #endif
        case .preparing:
            VStack(spacing:24){ProgressView();Text(run.status);Button("Cancel"){run.home()}.buttonStyle(.bordered)}
        case .placing,.opening,.offer,.closing,.film: theatre
        case .review:
            if gate.open {ReportView(run:run).safeAreaInset(edge:.top,spacing:0){RecordStatus(run:run)}} else {sealedResults}
        case .done: DoneView(run:run,forget:{forget=true})
        }
    }
    var streams:[String] {
        var s=[String]()
        if run.consent {s.append("Measuring")}
        if run.recordVideo {s.append("Video")}
        if run.recordAudio {s.append("Voice")}
        return s
    }
    var transferReady:Bool {
        run.consent && ![run.studyCode,run.cutCode,run.siteCode].contains{$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    }
    func backgrounded(){
        operating=false
        gate.lock()
        switch run.phase {
        case .review: run.player.pause();run.save();run.flushWrites();if !run.notesDirty {run.home()}
        default: run.interrupt("Screening interrupted. Partial results only.")
        }
    }
    func operate(){
        guard !operating else{return}
        Task { @MainActor in
            if await gate.unlock("Open operator settings and saved sessions.") {operating=true}
        }
    }
    func start(){
        guard !starting else{return}
        starting=true
        Task { @MainActor in
            await Preflight.start(run)
            starting=false
        }
    }
    func startOwn(){
        guard !starting else{return}
        starting=true
        run.chooseOwn()
        Task { @MainActor in
            await Preflight.start(run)
            // A start that did not happen must not leave the guest's page switched on.
            if run.phase == .home {run.forgetChoices()}
            starting=false
        }
    }
    @ScaledMetric(relativeTo:.title) private var markSize=36.0
    var header:some View {
        HStack(spacing:12) {
            Mark().frame(width:markSize,height:markSize).accessibilityHidden(true)
            Text("REVERSE ANGLE").labelStyle()
            if !run.recovering.isEmpty || !run.sealing.isEmpty {
                ProgressView().controlSize(.small)
                Text(run.sealing.isEmpty ? "Recovering the last session":"Saving the last session. Keep the app open.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Label("Private viewing",systemImage:"lock.fill").font(.callout).foregroundStyle(.secondary)
            Button{operate()} label:{Label("Team",systemImage:"slider.horizontal.3").font(.callout).fixedSize()}
                .buttonStyle(.borderless).foregroundStyle(.secondary).help("For the team running this screening. Locked.")
                #if os(macOS)
                .keyboardShortcut(",",modifiers:[.command,.shift])
                #endif
        }
    }
    func choice(_ title:String,_ detail:String,_ value:Binding<Bool>,enabled:Bool=true)->some View {
        Toggle(isOn:value){
            VStack(alignment:.leading,spacing:3){
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.toggleStyle(.switch).disabled(!enabled)
    }
    var setup:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22){
                header
                Divider()
                Text("Settle in.").font(.system(size:46,weight:.medium,design:.serif))
                Text("Choose what you’re comfortable sharing. Each choice starts off. You can stop at any time.").foregroundStyle(.secondary)
                Label("Film: "+run.filmName,systemImage:"film").font(.headline).foregroundStyle(gold).accessibilityElement(children:.combine)
                VStack(alignment:.leading,spacing:18){
                    Text("YOUR CHOICES").labelStyle()
                    choice("Eye tracking and movement","The camera measures where your head is, where you look and how your face moves. After the film a 6-second check starts by itself. You can skip it. No pictures are kept unless you also choose video.",$run.consent,enabled:Sensor.available)
                    choice("Record video of me","Keeps a video of your face while you watch. Nothing is measured from it unless you also choose eye tracking or video analysis.",$run.recordVideo,enabled:MediaSession.cameraAvailable)
                    choice("Analyze my video on this device",run.recordVideo ? "After the film, Apple Vision looks for changes in face visibility, hand position and posture. Video and analysis stay on this device." : "Needs a video of you.",$run.analyzeVideo,enabled:run.recordVideo)
                    choice("Record my voice","Keeps audio from the microphone while you watch. The camera stays off unless you choose it. You’ll be asked for microphone access before the film starts.",$run.recordAudio,enabled:true)
                    choice("Send to the studio",transferReady ? "Shares timed measurements, study codes and a fingerprint of the film’s sound with the studio. Your video, voice and private notes are not sent. The operator controls delivery." : run.consent ? "Unavailable until the operator sets the study, cut and site." : "Needs eye tracking and movement.",$run.transferConsent,enabled:transferReady)
                    if !MediaSession.cameraAvailable {Text("Camera unavailable on this device.").font(.callout).foregroundStyle(.secondary)}
                    Text(run.keeps ? "Test sessions stay on this device until the operator deletes them." : "Saved sessions are deleted after \(run.guestDays) days. You can delete yours right after the film.").font(.callout).foregroundStyle(mint)
                    Text("The person running the screening can also export your measurements and notes from this device by hand. “Send to the studio” covers only sending.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Text(run.inputs.any ? "Nothing is processed on this device beyond the choices you turned on." : "With every choice off, the camera and microphone stay off.").font(.callout).foregroundStyle(.secondary)
                }.panel()
                if !run.status.isEmpty {Text(run.status).foregroundStyle(gold).fixedSize(horizontal:false,vertical:true)}
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:16){startButton;Spacer()}
                    VStack(alignment:.leading,spacing:12){startButton}
                }
            }.frame(maxWidth:760).padding(34).frame(maxWidth:.infinity)
        }
    }
    var startButton:some View {
        Button {start()} label:{
            Label(streams.isEmpty ? "Watch without capture":"Begin screening",systemImage:"play.fill")
                .font(.headline).padding(.horizontal,12).padding(.vertical,5)
        }.primary().disabled(starting)
    }
    #if os(iOS)
    var streamBar:some View {
        VStack {
            Spacer()
            HStack {
                Button("Back"){run.home()}
                Text(run.remoteReady ? stamp(run.remote?.seconds ?? 0)+" · "+(streams.isEmpty ? "Capture off":streams.joined(separator:" · ")) : run.status)
                    .font(.callout).lineLimit(2)
                Spacer()
                Button(streams.isEmpty ? "Watch without capture":"Begin screening"){start()}
                    .primary().disabled(!run.remoteReady || starting)
            }.padding(12).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:16)).padding(16)
        }
    }
    #endif
    func reveal(){
        controls=true;hide?.cancel()
        hide=Task { @MainActor in
            try? await Task.sleep(for:.seconds(2.4))
            if !Task.isCancelled && !run.paused {controls=false}
        }
    }
    var theatre:some View {
        GeometryReader {geo in
            ZStack {
                if run.phase == .film {
                    #if os(iOS)
                    if run.remote == nil { Color.black; MovieSurface(player:run.player).allowsHitTesting(false) }
                    #else
                    Color.black
                    MovieSurface(player:run.player).allowsHitTesting(false)
                    #endif
                } else if run.phase == .offer || run.phase == .placing {paper}
                else {CalibrationRing(run:run)}
                if let placement=run.placement {
                    if run.phase == .film {Color.black.opacity(0.84)}
                    PlacementView(placement:placement,mirror:run.mirror,again:run.phase == .placing && run.retried)
                }
                Color.clear.contentShape(Rectangle()).onTapGesture{reveal()}
                if !streams.isEmpty {
                    VStack {
                        HStack {
                            RecordingBadge(streams:streams).opacity(controls || run.paused || run.phase != .film ? 1 : 0.55)
                            Spacer()
                        }
                        Spacer()
                    }.padding(.top,run.phase == .film ? 18 : 64).padding(.horizontal,20)
                }
                if let issue=run.issue {
                    Color.black.opacity(0.65)
                    TestPrompt(issue:issue,run:run)
                }else if run.phase == .offer {
                    CheckOffer(run:run)
                }else if run.canSkipCheck {
                    Button("Skip and finish"){run.skipCheck()}.buttonStyle(.bordered).controlSize(.large)
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom).padding(.bottom,96)
                }else if controls || run.paused {
                    VStack {
                        Spacer()
                        HStack(spacing:22) {
                            if run.phase == .film && run.placement == nil {
                                Button(run.paused ? "Resume":"Pause"){run.toggle();reveal()}
                            }
                            if run.phase == .placing || run.phase == .opening {
                                Button("Cancel"){run.home()}
                            } else if !streams.isEmpty {
                                Button(role:.destructive){run.stopCapture();reveal()} label:{Label("Stop recording",systemImage:"stop.circle.fill")}
                            } else {
                                Button("End film"){run.finish()}
                            }
                        }.buttonStyle(.bordered).controlSize(.large).padding(14).background(.ultraThinMaterial,in:Capsule()).padding(28)
                    }
                }
            }
            .onAppear{run.bounds=geo.size;controls=false}
            .onChange(of:run.phase){_,p in if p != .film {controls=false}}
            .onChange(of:geo.size){_,size in run.resize(size)}
            #if os(macOS)
            .onContinuousHover { event in if case .active = event,run.phase == .film {reveal()} }
            #endif
        }.ignoresSafeArea()
    }
    var sealedResults:some View {
        VStack(spacing:18){
            Image(systemName:"lock.fill").font(.largeTitle).foregroundStyle(gold).accessibilityHidden(true)
            Text("Results are private.").font(.system(size:36,weight:.regular,design:.serif))
            Text("The operator unlocks this report.").foregroundStyle(.secondary)
            HStack(spacing:16){
                Button("Unlock"){Task{_=await gate.unlock("View this session’s private results.")}}.primary()
                Button("Finish"){run.save();if !run.notesDirty {run.home()}}.buttonStyle(.bordered).controlSize(.large)
            }
        }.padding(34).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

struct DoneView:View {
    @ObservedObject var run:Screening
    let forget:()->Void
    var body:some View {
        let end=run.farewell
        VStack(spacing:18){
            Spacer()
            Text("Thank you.").font(.system(size:48,weight:.regular,design:.serif))
            Text(end.detail).font(.title3).foregroundStyle(run.stopped.isEmpty ? Color.secondary:gold)
            HStack(spacing:10) {
                if run.saving {ProgressView().controlSize(.small)}
                Text(end.note)
            }.foregroundStyle(run.saving || end.note.contains("tell the operator") ? gold:mint)
            if !end.code.isEmpty {Text("Session "+end.code).font(.title2.monospaced()).textSelection(.enabled)}
            Spacer()
            ViewThatFits(in:.horizontal) {
                HStack(spacing:16){buttons}
                VStack(spacing:12){buttons}
            }
            if !end.code.isEmpty {
                Text("Deleting removes the local copy. To withdraw delivered results, give the operator the code \(end.code).").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }.frame(maxWidth:520).padding(34).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    @ViewBuilder private var buttons:some View {
        Button("Finish"){run.home()}.primary()
        if !run.receipt.isEmpty {
            Button(run.saving ? "Saving…":"Delete my session",role:.destructive,action:forget)
                .buttonStyle(.bordered).controlSize(.large).disabled(run.saving)
        }
    }
}

struct ExportButton:View {
    @ObservedObject var run:Screening
    @State private var document:Export?
    @State private var exporting=false
    @State private var preparing=false
    var body:some View {
        Button(preparing ? "Preparing…":"Export report JSON…"){
            run.edited();run.save()
            guard !run.notesDirty else{return}
            let report=run.report
            preparing=true
            Task {
                defer {preparing=false}
                do{document=try await Task.detached(priority:.userInitiated){try Export(report)}.value;exporting=true}
                catch{run.message=error.localizedDescription}
            }
        }.buttonStyle(.bordered).controlSize(.large).disabled(preparing)
        .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"screening-"+String(run.report.id.uuidString.prefix(8))) { result in
            if case .failure(let error)=result {run.message=error.localizedDescription}
        }
    }
}
