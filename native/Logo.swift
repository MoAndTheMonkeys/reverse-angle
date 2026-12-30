import SwiftUI

/// The logo's own colour. It marks what to press, what is chosen and what is under way.
/// Gold stays for what was measured and for what needs care.
let coral=Color(red:1,green:0x65/255,blue:0x69/255)

/// The approved icon, drawn from the same outlines as Icon.svg and IconSmall.svg. verify.py stops a build where they differ.
/// It is drawn here because the iPad cannot open an SVG file and the test builds carry no asset catalog.
struct Drawing {
    let shape:Path
    let eye:CGPoint
    let radius:Double
    static let full=Drawing("M319.96 112.00C319.97 111.42 319.88 110.85 319.72 110.30L307.15 67.93C306.28 65.57 304.04 64.00 301.52 64.00L210.10 64.01C207.59 64.17 205.44 65.88 204.73 68.30L192.18 110.68C192.08 111.11 192.04 111.56 192.04 112.00L150.00 112.00L149.99 90.67C149.82 88.04 147.63 86.00 145.00 86.00L104.67 86.01C102.04 86.18 100.00 88.37 100.00 91.00L100.00 112.00L78.54 112.01C74.86 112.26 72.00 115.31 72.00 119.00L72.00 170.17C71.11 169.99 70.19 170.05 69.34 170.35L45.03 178.94C43.19 179.73 42.00 181.54 42.00 183.54L42.01 216.79C42.14 218.78 43.45 220.51 45.34 221.18L69.65 229.75C70.42 229.96 71.22 229.99 72.00 229.83L72.01 281.46C72.26 285.14 75.31 288.00 79.00 288.00L433.46 287.99C437.14 287.74 440.00 284.69 440.00 281.00L440.00 229.83C440.89 230.01 441.81 229.95 442.66 229.65L466.97 221.06C468.81 220.27 470.00 218.46 470.00 216.46L469.99 183.21C469.86 181.22 468.55 179.49 466.66 178.82L442.35 170.25C441.58 170.04 440.78 170.01 440.00 170.17L439.99 118.54C439.74 114.86 436.69 112.00 433.00 112.00L319.96 112.00ZM282.43 259.80C281.68 260.55 280.66 260.98 279.60 260.98L232.14 260.97C231.17 260.90 230.26 260.49 229.57 259.80L196.02 226.24C195.38 225.51 195.02 224.57 195.02 223.60L195.03 176.14C195.10 175.17 195.51 174.26 196.20 173.57L229.76 140.02C230.49 139.38 231.43 139.02 232.40 139.02L279.86 139.03C280.83 139.10 281.74 139.51 282.43 140.20L315.98 173.76C316.62 174.49 316.98 175.43 316.98 176.40L316.97 223.86C316.90 224.83 316.49 225.74 315.80 226.43L282.43 259.80ZM429.00 448.00C431.73 448.16 434.43 447.38 436.65 445.79C438.58 444.11 439.75 441.72 439.88 439.16C440.40 428.35 437.54 417.64 431.70 408.53C418.91 388.43 394.27 379.34 371.48 386.32C348.70 393.31 333.38 414.64 334.05 438.46C334.10 441.07 335.13 443.56 336.94 445.44C338.78 447.01 341.11 447.90 343.54 447.95L345.00 448.00L429.00 448.00ZM167.00 448.00C169.73 448.16 172.43 447.38 174.65 445.79C176.58 444.11 177.75 441.72 177.88 439.16C178.40 428.35 175.54 417.64 169.70 408.53C156.91 388.43 132.27 379.34 109.48 386.32C86.70 393.31 71.38 414.64 72.05 438.46C72.10 441.07 73.13 443.56 74.94 445.44C76.78 447.01 79.11 447.90 81.54 447.95L83.00 448.00L167.00 448.00ZM298.00 448.00C300.73 448.16 303.43 447.38 305.65 445.79C307.58 444.11 308.75 441.72 308.88 439.16C309.40 428.35 306.54 417.64 300.70 408.53C287.91 388.43 263.27 379.34 240.48 386.32C217.70 393.31 202.38 414.64 203.05 438.46C203.10 441.07 204.13 443.56 205.94 445.44C207.78 447.01 210.11 447.90 212.54 447.95L214.00 448.00L298.00 448.00ZM150.00 337.00C150.00 350.81 138.81 362.00 125.00 362.00C111.19 362.00 100.00 350.81 100.00 337.00C100.00 323.19 111.19 312.00 125.00 312.00C138.81 312.00 150.00 323.19 150.00 337.00ZM412.00 337.00C412.00 350.81 400.81 362.00 387.00 362.00C373.19 362.00 362.00 350.81 362.00 337.00C362.00 323.19 373.19 312.00 387.00 312.00C400.81 312.00 412.00 323.19 412.00 337.00ZM281.00 337.00C281.00 350.81 269.81 362.00 256.00 362.00C242.19 362.00 231.00 350.81 231.00 337.00C231.00 323.19 242.19 312.00 256.00 312.00C269.81 312.00 281.00 323.19 281.00 337.00Z",eye:CGPoint(x:272,y:189),radius:27)
    static let small=Drawing("M343.42 102.00L343.18 100.93L329.38 56.48C328.33 53.78 325.74 52.00 322.84 52.00L188.69 52.02C185.80 52.21 183.33 54.16 182.47 56.93L168.70 101.36L168.58 102.00L71.48 102.02C67.27 102.29 64.00 105.78 64.00 110.00L64.00 168.71C63.27 168.71 62.55 168.84 61.86 169.10L31.49 180.68C29.36 181.66 28.00 183.79 28.00 186.13L28.01 230.27C28.17 232.61 29.67 234.64 31.86 235.47L62.23 247.03C62.80 247.20 63.40 247.29 64.00 247.29L64.02 310.52C64.29 314.73 67.78 318.00 72.00 318.00L440.52 317.98C444.73 317.71 448.00 314.22 448.00 310.00L448.00 247.29C448.73 247.29 449.45 247.16 450.14 246.90L480.51 235.32C482.64 234.34 484.00 232.21 484.00 229.87L483.99 185.73C483.83 183.39 482.33 181.36 480.14 180.53L449.77 168.97C449.20 168.80 448.60 168.71 448.00 168.71L447.98 109.48C447.71 105.27 444.22 102.00 440.00 102.00L343.42 102.00ZM330.29 177.16C331.23 178.09 331.76 179.36 331.76 180.69L331.75 239.64C331.67 240.85 331.15 241.99 330.29 242.84L288.61 284.52C287.69 285.32 286.52 285.76 285.31 285.76L226.36 285.75C225.15 285.67 224.01 285.15 223.16 284.29L181.48 242.61C180.68 241.69 180.24 240.52 180.24 239.31L180.25 180.36C180.33 179.15 180.85 178.01 181.71 177.16L223.39 135.48C224.31 134.68 225.48 134.24 226.69 134.24L285.64 134.25C286.85 134.33 287.99 134.85 288.84 135.71L330.29 177.16ZM181.04 395.39C172.98 370.70 149.97 354.00 124.00 354.00C98.03 354.00 75.02 370.70 66.96 395.39C65.04 397.85 64.00 400.88 64.00 404.00L64.02 434.69C64.38 442.14 70.54 448.00 78.00 448.00L170.69 447.98C178.14 447.62 184.00 441.46 184.00 434.00L183.98 403.31C183.84 400.43 182.81 397.66 181.04 395.39ZM313.04 395.39C304.98 370.70 281.97 354.00 256.00 354.00C230.03 354.00 207.02 370.70 198.96 395.39C197.04 397.85 196.00 400.88 196.00 404.00L196.02 434.69C196.38 442.14 202.54 448.00 210.00 448.00L302.69 447.98C310.14 447.62 316.00 441.46 316.00 434.00L315.98 403.31C315.84 400.43 314.81 397.66 313.04 395.39ZM445.04 395.39C436.98 370.70 413.97 354.00 388.00 354.00C362.03 354.00 339.02 370.70 330.96 395.39C329.04 397.85 328.00 400.88 328.00 404.00L328.02 434.69C328.38 442.14 334.54 448.00 342.00 448.00L434.69 447.98C442.14 447.62 448.00 441.46 448.00 434.00L447.98 403.31C447.84 400.43 446.81 397.66 445.04 395.39Z",eye:CGPoint(x:275,y:197),radius:37)
    // The outlines use four commands, all with absolute places: move, line, curve and close.
    private init(_ outline:String,eye:CGPoint,radius:Double) {
        self.eye=eye;self.radius=radius
        shape=Path {path in
            var command:Character="M",numbers=[Double](),word=""
            func draw() {
                if !word.isEmpty {numbers.append(Double(word)!);word=""}
                let p=stride(from:0,to:numbers.count-1,by:2).map {CGPoint(x:numbers[$0],y:numbers[$0+1])}
                switch (command,p.count) {
                case ("M",1):path.move(to:p[0])
                case ("L",1):path.addLine(to:p[0])
                case ("C",3):path.addCurve(to:p[2],control1:p[0],control2:p[1])
                case ("Z",0):path.closeSubpath()
                default:preconditionFailure("The logo has an outline this app cannot draw.")
                }
                numbers=[]
            }
            for (k,letter) in outline.enumerated() {
                if letter.isLetter {if k>0 {draw()};command=letter}
                else if letter==" " {if !word.isEmpty {numbers.append(Double(word)!);word=""}}
                else {word.append(letter)}
            }
            draw()
        }
    }
}

struct Mark:View {
    enum Life {case still,opening,waiting}
    let size:Double
    var life=Life.still
    private static let night=Color(red:0x11/255,green:0x13/255,blue:0x1B/255),yellow=Color(red:1,green:0xD0/255,blue:0x70/255)
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var look=CGSize.zero
    @State private var open=1.0
    @State private var turn=0
    @State private var busy=false
    private var small:Bool {size<=32}
    var body:some View {
        let drawing=small ? Drawing.small:.full,k=size/512
        ZStack(alignment:.topLeading) {
            Canvas {c,_ in
                c.scaleBy(x:k,y:k)
                c.fill(Path(roundedRect:CGRect(x:0,y:0,width:512,height:512),cornerRadius:112,style:.circular),with:.color(Self.night))
                c.fill(drawing.shape,with:.color(coral),style:FillStyle(eoFill:true))
            }
            if life == .waiting && !calm {
                TimelineView(.animation) {time in
                    // Once round the lens in 1.4 seconds, as in the approved loading icon.
                    let a=time.date.timeIntervalSinceReferenceDate/1.4*2 * .pi
                    eye(drawing,k,CGSize(width:-16+23*sin(a),height:11-23*cos(a)))
                }
            } else {eye(drawing,k,look)}
        }
        .frame(width:size,height:size)
        .contentShape(Rectangle())
        .onHover {over in if over && !busy && !small && life != .waiting {turn+=1}}
        .task(id:turn) {if life == .opening || turn>0 {await glance()}}
        .accessibilityHidden(true)
    }
    private func eye(_ drawing:Drawing,_ k:Double,_ look:CGSize)->some View {
        Circle().fill(Self.yellow).frame(width:drawing.radius*2*k,height:drawing.radius*2*k).scaleEffect(y:open)
            .position(x:(drawing.eye.x+look.width)*k,y:(drawing.eye.y+look.height)*k)
    }
    /// The eye checks the three viewers below it, looks back up and blinks, once, with the times of the approved moving icon.
    private func glance() async {
        guard !calm else{return}
        busy=true
        defer {busy=false}
        for (x,y,pause) in [(-38.0,28.0,0.44),(-16,38,0.64),(6,28,0.64),(0,0,0.72)] {
            do {try await Task.sleep(for:.seconds(pause))} catch {return}
            withAnimation(.timingCurve(0.3,0.9,0.3,1,duration:0.28)) {look=CGSize(width:x,height:y)}
        }
        for lid in [0.14,1] {
            do {try await Task.sleep(for:.seconds(lid<1 ? 0.84:0.12))} catch {return}
            withAnimation(.linear(duration:0.12)) {open=lid}
        }
    }
}

/// The logo and the name at the top of a working screen. Pressing it leads back to the start of that side of the app.
struct Brand:View {
    var place:String?=nil
    var home:(()->Void)?=nil
    var body:some View {
        if let home {
            Button(action:home) {label.contentShape(Rectangle())}.buttonStyle(.plain).accessibilityLabel("Reverse Angle, back to the start").help("Back to the start")
        } else {label.accessibilityElement(children:.combine)}
    }
    private var label:some View {
        HStack(spacing:11) {
            Mark(size:44)
            VStack(alignment:.leading,spacing:2) {
                Text("Reverse Angle").font(.system(size:20,weight:.medium,design:.serif)).foregroundStyle(.white)
                if let place {Text(place).labelStyle()}
            }.fixedSize()
        }
    }
}

/// A wait that fills a screen or a card.
struct Waiting:View {
    let words:String
    var body:some View {
        VStack(spacing:18) {Mark(size:96,life:.waiting);Text(words).font(.title3).multilineTextAlignment(.center)}
    }
}

struct MakerLine:View {
    var body:some View {Text("Made by MO and The Monkeys").font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity)}
}
