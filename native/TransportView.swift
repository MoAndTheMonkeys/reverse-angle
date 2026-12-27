import SwiftUI
import AVFoundation

struct PlayButton:View {
    let playing:Bool
    let action:()->Void
    var body:some View {
        Button(action:action) {
            Label(playing ? "Pause":"Play",systemImage:playing ? "pause.fill":"play.fill").frame(width:74)
        }.buttonStyle(.bordered).help(playing ? "Pause (Space)":"Play (Space)")
    }
}

struct ShortcutList:View {
    let mark,stops:String
    var more:[(keys:[String],meaning:String)]=[]
    @Environment(\.dismiss) private var dismiss
    private var rows:[(keys:[String],meaning:String)] {
        [(["Space"],"Play or pause"),(["←","→"],"One frame back or forward"),(["⇧ ←","⇧ →"],"One second back or forward"),
         (["J","K","L"],"Play backward, stop, play forward. Press J or L again to go faster."),
         (["↑","↓"],"Previous or next "+stops),(["M"],mark)]+more+[(["Esc"],"Leave a text field, so these keys work again"),(["?"],"Show this list")]
    }
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text("Keyboard shortcuts").font(.system(size:26,weight:.medium,design:.serif))
                Spacer()
                Button("Done"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            Grid(alignment:.leading,horizontalSpacing:20,verticalSpacing:12) {
                ForEach(rows,id:\.meaning) {row in
                    GridRow {
                        HStack(spacing:6) {
                            ForEach(row.keys,id:\.self) {key in
                                Text(key).font(.callout.monospaced().bold()).padding(.horizontal,9).padding(.vertical,5)
                                    .background(.white.opacity(0.1),in:RoundedRectangle(cornerRadius:6))
                            }
                        }
                        Text(row.meaning).fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
            Text("Letters you type in a text field stay text.").font(.callout).foregroundStyle(.secondary)
        }.padding(26).frame(width:500,alignment:.leading).background(paper)
    }
}

extension View {
    func transportKeys(typing:Bool=false,_ act:@escaping (TransportCommand)->Bool)->some View {
        #if os(macOS)
        background(KeyCatcher(act:act).frame(width:0,height:0).accessibilityHidden(true))
        #else
        modifier(KeyListener(typing:typing,act:act))
        #endif
    }
}

#if os(macOS)
struct KeyCatcher:NSViewRepresentable {
    let act:(TransportCommand)->Bool
    func makeNSView(context:Context)->KeyCatcherView {KeyCatcherView()}
    func updateNSView(_ view:KeyCatcherView,context:Context) {view.act=act}
    static func dismantleNSView(_ view:KeyCatcherView,coordinator:()) {view.listen(false)}
}
final class KeyCatcherView:NSView {
    var act:(TransportCommand)->Bool={_ in false}
    private var monitor:Any?
    override func viewDidMoveToWindow() {listen(window != nil)}
    func listen(_ on:Bool) {
        if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
        guard on else {return}
        monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) {[weak self] event in
            guard let self else {return event}
            return MainActor.assumeIsolated {self.take(event) ? nil:event}
        }
    }
    static func focus(in window:NSWindow)->KeyFocus {
        guard let responder=window.firstResponder,responder !== window,responder !== window.contentView else {return .film}
        if responder is NSText {return .text}
        // The film slider is the only slider on these screens, and its arrows belong to the frame step.
        if responder is NSSlider || responder is NSScrollView || responder is NSClipView {return .film}
        return .control
    }
    // Virtual key codes from HIToolbox/Events.h. They keep J K L M in place on a keyboard set to Hebrew or Arabic.
    private static let places:[UInt16:Character]=[38:"j",40:"k",37:"l",46:"m"]
    static func key(_ event:NSEvent)->TransportKey? {
        switch event.keyCode {
        case 49:return .space
        case 123:return .left
        case 124:return .right
        case 125:return .down
        case 126:return .up
        case 53:return .escape
        default:
            if event.characters=="?" {return .letter("?")}
            guard let typed=event.charactersIgnoringModifiers?.first else {return nil}
            return .letter(typed.isASCII ? typed:places[event.keyCode] ?? typed)
        }
    }
    func take(_ event:NSEvent)->Bool {
        guard let window,event.window===window,window.attachedSheet==nil,let key=Self.key(event) else {return false}
        if let text=window.firstResponder as? NSTextView,text.hasMarkedText() {return false}
        let flags=event.modifierFlags
        guard let command=TransportCommand(key,shift:flags.contains(.shift),chord:!flags.isDisjoint(with:[.command,.control,.option]),held:event.isARepeat,focus:Self.focus(in:window)) else {return false}
        let taken=act(command)
        if command == .leave {window.makeFirstResponder(nil);return true}
        return taken
    }
}
#else
private struct KeyListener:ViewModifier {
    let typing:Bool
    let act:(TransportCommand)->Bool
    @FocusState private var here:Bool
    func body(content:Content)->some View {
        content.focusable(!typing).focusEffectDisabled().focused($here).onAppear{here=true}
            .onKeyPress(phases:[.down,.repeat]) {press in
                guard let key=Self.key(press),let command=TransportCommand(key,shift:press.modifiers.contains(.shift),chord:!press.modifiers.isDisjoint(with:[.command,.control,.option]),
                    held:press.phase == .repeat,focus:typing ? .text:.film) else {return .ignored}
                let taken=act(command)
                if command == .leave {here=true;return .handled}
                return taken ? .handled:.ignored
            }
    }
    static func key(_ press:KeyPress)->TransportKey? {
        switch press.key {
        case .space:return .space
        case .leftArrow:return .left
        case .rightArrow:return .right
        case .upArrow:return .up
        case .downArrow:return .down
        case .escape:return .escape
        default:return press.characters.first.map{.letter($0)}
        }
    }
}
#endif
