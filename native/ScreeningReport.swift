#if os(macOS)
import AppKit
import CoreText

struct ScreeningReport {
    enum Fold {case highest,lowest,mean}
    struct Fact {
        let label,value:String
        var note=""
    }
    struct Mark {
        let seconds:ClosedRange<Int>
        var number:Int?=nil
        var strong=true
    }
    struct Lane {
        let name,note:String
        let values:[Double?]
        let marks:[Mark]
        let fold:Fold
        var missing=[Range<Int>]()
    }
    struct Finding {
        var number:Int?=nil
        let code,place,headline,detail:String
        let frame:CGImage?
        var strong=false,absent=false
    }
    struct Changes {
        var cuts=[String]()
        var lanes=[Lane]()
        var laneLines=[String]()
        var summary=""
        var limits=[String]()
        var findings=[Finding]()
        var lines=[String]()
        var mention:((_ place:String)->String)?
    }
    struct Listing {
        let title:String
        var findings=[Finding]()
        var lines=[String]()
    }
    struct Chapter {
        let name,code,length:String
        let figures:[String]
        let frame:CGImage?
    }
    struct Room {
        let name:String
        let cells:[(text:String,strong:Bool)]
    }
    struct Grid {
        let heads:[String]
        let rooms:[Room]
    }
    struct Remark {
        let code:String
        var end:String?=nil
        let verdict,text:String
    }
    var title:String
    var subtitle=""
    var facts=[Fact]()
    var invented=false
    var verdict=""
    var reason=""
    var rule=""
    var leads=[Finding]()
    var leadLines=[String]()
    var ticks=[String]()
    var movement=[Lane]()
    var movementLines=[String]()
    var changes:Changes?
    var about=[(String,String)]()
    var measured=[Lane]()
    var measuredLines=[String]()
    var listings=[Listing]()
    var grids=[Grid]()
    var gridLines=[String]()
    var chapterFigures=[String]()
    var chapters=[Chapter]()
    var chapterLines=[String]()
    var remarks=[Remark]()
    var remarkLines=[String]()
    var unmeasured=[String]()
    var method=[String]()
    var made=Date()

    // A4 in points, ISO 216.
    static let page=CGSize(width:595,height:842)
    static let margin=44.0
    private static let width=page.width-margin*2,floor=margin+26,body=page.height-margin-floor
    private static let figure=72.0,label=84.0,strip=30.0
    // The number of columns a lane has room for, at 1.5 points each.
    static let columns=Int((width-label)/1.5)

    private enum Ink {
        static let ink=shade(0.10,0.12,0.14),soft=shade(0.38,0.41,0.44),line=shade(0.84,0.85,0.86)
        static let amber=shade(0.62,0.38,0.03),sea=shade(0.05,0.45,0.38),wash=shade(0.965,0.96,0.945),white=shade(1,1,1)
        // The app's own background, gold and mint.
        static let paper=shade(0.065,0.083,0.094),gold=shade(1,0.76,0.39),mint=shade(0.42,0.88,0.77),mist=shade(0.74,0.77,0.79),grey=shade(0.60,0.63,0.65)
        static func shade(_ r:Double,_ g:Double,_ b:Double)->CGColor {CGColor(srgbRed:r,green:g,blue:b,alpha:1)}
    }
    private struct Face {
        var size:Double
        var weight=NSFont.Weight.regular
        var design=NSFontDescriptor.SystemDesign.default
        var color=Ink.ink
        var tracking=0.0
        var gap=1.0
        var side=CTTextAlignment.natural
        var font:NSFont {
            let plain=NSFont.monospacedDigitSystemFont(ofSize:size,weight:weight)
            // SF Arabic draws its dots as separate glyphs, so PDFKit cannot read, search or copy its letters. Geeza Pro reads back whole.
            let arabic=NSFontDescriptor(name:weight.rawValue>=NSFont.Weight.medium.rawValue ? "GeezaPro-Bold":"GeezaPro",size:size)
            return NSFont(descriptor:(plain.fontDescriptor.withDesign(design) ?? plain.fontDescriptor).addingAttributes([.cascadeList:[arabic]]),size:size) ?? plain
        }
        func colored(_ color:CGColor)->Face {var f=self;f.color=color;return f}
        func sided(_ side:CTTextAlignment)->Face {var f=self;f.side=side;return f}
        static let heading=Face(size:17,weight:.medium,design:.serif),quiet=Face(size:9.5,color:Ink.soft,gap:2)
        static let small=Face(size:8.5,color:Ink.soft),code=Face(size:9,design:.monospaced,color:Ink.amber)
    }
    private struct Prose {
        struct Line {let line:CTLine;let x,top,base,bottom:Double}
        let lines:[Line]
        var height:Double {lines.last?.bottom ?? 0}
        var width:Double {lines.map{$0.x+CTLineGetTypographicBounds($0.line,nil,nil,nil)}.max() ?? 0}
        init(_ text:String,_ face:Face,_ width:Double) {
            var side=face.side,gap=CGFloat(face.gap)
            let style=withUnsafePointer(to:&side){s in withUnsafePointer(to:&gap){g in
                CTParagraphStyleCreate([CTParagraphStyleSetting(spec:.alignment,valueSize:MemoryLayout<CTTextAlignment>.size,value:s),
                    CTParagraphStyleSetting(spec:.lineSpacingAdjustment,valueSize:MemoryLayout<CGFloat>.size,value:g)],2)
            }}
            let words=NSAttributedString(string:text,attributes:[NSAttributedString.Key(kCTFontAttributeName as String):face.font,NSAttributedString.Key(kCTForegroundColorAttributeName as String):face.color,
                NSAttributedString.Key(kCTKernAttributeName as String):face.tracking,NSAttributedString.Key(kCTParagraphStyleAttributeName as String):style])
            let tall=1_000_000.0
            let frame=CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(words),CFRange(location:0,length:0),CGPath(rect:CGRect(x:0,y:0,width:width,height:tall),transform:nil),nil)
            let found=CTFrameGetLines(frame) as! [CTLine]
            var origins=[CGPoint](repeating:.zero,count:found.count)
            CTFrameGetLineOrigins(frame,CFRange(location:0,length:0),&origins)
            var out=[Line](),top=0.0
            for (line,origin) in zip(found,origins) {
                var descent=CGFloat(0)
                CTLineGetTypographicBounds(line,nil,&descent,nil)
                let base=tall-origin.y,bottom=base+descent+face.gap
                out.append(Line(line:line,x:origin.x,top:top,base:base,bottom:bottom))
                top=bottom
            }
            lines=out
        }
        func draw(_ c:CGContext,_ x:Double,_ top:Double) {
            for l in lines {
                c.textPosition=CGPoint(x:x+l.x,y:top-l.base)
                CTLineDraw(l.line,c)
            }
        }
    }
    private struct Block {
        let height:Double
        var leads=false
        var opens=false,changes=false
        var again=[Block]()
        let draw:(CGContext,Double)->Void
        init(_ height:Double,leads:Bool=false,again:[Block]=[],_ draw:@escaping (CGContext,Double)->Void) {
            self.height=height;self.leads=leads;self.again=again;self.draw=draw
        }
    }
    private static let left=margin
    private static func space(_ height:Double)->Block {Block(height,leads:true){_,_ in}}
    private static func text(_ words:String,_ face:Face,above:Double=0,below:Double=0,leads:Bool=false)->Block {
        let p=Prose(words,face,width)
        return Block(above+p.height+below,leads:leads){c,top in p.draw(c,left,top-above)}
    }
    private static func fill(_ c:CGContext,_ color:CGColor,_ x:Double,_ top:Double,_ w:Double,_ h:Double) {
        c.setFillColor(color)
        c.fill(CGRect(x:x,y:top-h,width:w,height:h))
    }
    private static func heading(_ words:String)->Block {
        var block=text(words,.heading,above:16,below:6,leads:true)
        block.opens=true
        return block
    }

    private func blocks(_ changed:String)->[Block] {
        var out=cover()
        func section(_ title:String,_ content:[Block]) {if !content.isEmpty {out.append(Self.heading(title));out+=content}}
        func quiet(_ lines:[String])->[Block] {lines.map{Self.text($0,.quiet,below:4)}}
        section(verdict.isEmpty ? "What stood out":verdict,stood()+quiet(leadLines)+[changes?.mention.map{Self.text($0(changed),Face(size:10.5,weight:.semibold,color:Ink.amber),above:2,below:2)}].compactMap{$0})
        section("Movement over the film",(movement.isEmpty ? []:[chart(movement)])+quiet(movementLines))
        if let changes {
            let at=out.count
            section("What changed between the cuts",versus(changes))
            if at<out.count {out[at].changes=true}
        }
        for l in listings {
            let pictured=l.findings.contains{$0.frame != nil}
            section(l.title,l.findings.map{Self.finding($0,pictured)}+quiet(l.lines))
        }
        section("Screening by screening",grids.flatMap(grid)+quiet(gridLines))
        if !chapters.isEmpty || !chapterLines.isEmpty {
            let pictured=chapters.contains{$0.frame != nil}
            var top=row(["Scene","Length"]+chapterFigures)
            top.leads=true
            var lines=quiet(chapterLines)+[Self.space(6)]
            if !chapters.isEmpty {for i in lines.indices {lines[i].leads=true}}
            section("Scene by scene",lines+(chapters.isEmpty ? []:[top])+chapters.map{chapter($0,pictured,top)})
        }
        section("Notes from the team",remarks.flatMap(Self.remark)+quiet(remarkLines))
        section("About this audience",about.map{Self.pair($0.0,$0.1)})
        section("How much was measured",(measured.isEmpty ? []:[chart(measured)])+quiet(measuredLines))
        section("What was not measured",quiet(unmeasured))
        section("How the test works",quiet(method))
        return out
    }
    private static func paginate(_ blocks:[Block])->[[Block]] {
        let pages=flow(blocks)
        func tall(_ page:[Block])->Double {page.reduce(0){$0+$1.height}}
        guard pages.count>1,tall(pages.last!)<body/4 else {return pages}
        var best=pages
        for i in blocks.indices.reversed() where blocks[i].opens {
            let next=flow(blocks,breaking:i)
            guard next.count==pages.count else {continue}
            guard tall(next[next.count-2])>=body/3 else {break}
            if tall(next.last!)>tall(best.last!) {best=next}
            if tall(best.last!)>=body/4 {break}
        }
        return best
    }
    private static func flow(_ blocks:[Block],breaking:Int?=nil)->[[Block]] {
        var pages=[[Block]](),current=[Block](),used=0.0
        for (i,b) in blocks.enumerated() {
            var need=b.height,j=i
            while blocks[j].leads && j+1<blocks.count {j+=1;need+=blocks[j].height}
            if !current.isEmpty && (i==breaking || used+min(need,body)>body) {
                pages.append(current)
                current=b.again
                used=b.again.reduce(0){$0+$1.height}
            }
            current.append(b);used+=b.height
        }
        if !current.isEmpty {pages.append(current)}
        return pages
    }
    func pdf()->Data? {
        var pages=Self.paginate(blocks("page 2"))
        if changes?.mention != nil,let at=pages.firstIndex(where:{$0.contains(where:\.changes)}),at != 1 {pages=Self.paginate(blocks(at==0 ? "below":"page \(at+1)"))}
        let data=NSMutableData()
        var box=CGRect(origin:.zero,size:Self.page)
        guard let consumer=CGDataConsumer(data:data),
              let c=CGContext(consumer:consumer,mediaBox:&box,[kCGPDFContextTitle:title,kCGPDFContextCreator:"Reverse Angle"] as CFDictionary) else {return nil}
        let foot=Face(size:8,color:Ink.soft)
        for (i,page) in pages.enumerated() {
            c.beginPDFPage(nil)
            c.textMatrix = .identity
            var top=Self.page.height-Self.margin
            for b in page {b.draw(c,top);top-=b.height}
            Self.clip(invented ? "Sample · every viewer is invented":title,foot.sided(.left),Self.width-70).draw(c,Self.left,Self.margin)
            Prose("\(i+1) of \(pages.count)",foot.sided(.right),60).draw(c,Self.left+Self.width-60,Self.margin)
            c.endPDFPage()
        }
        c.closePDF()
        return data as Data
    }
    private static func clip(_ words:String,_ face:Face,_ width:Double,lines:Int=1)->Prose {
        let whole=Prose(words,face,width)
        guard whole.lines.count>lines else {return whole}
        var low=0,high=words.count
        while low<high {
            let mid=(low+high+1)/2
            if Prose(words.prefix(mid)+"…",face,width).lines.count>lines {high=mid-1} else {low=mid}
        }
        return Prose(words.prefix(low)+"…",face,width)
    }

    private func cover()->[Block] {
        let label=Prose("SCREENING REPORT",Face(size:8.5,weight:.bold,color:Ink.gold,tracking:1.6),250)
        let day=Prose(made.formatted(date:.long,time:.omitted),Face(size:9,color:Ink.mist,side:.right),200)
        let name=Self.clip(title,Face(size:30,weight:.medium,design:.serif,color:Ink.white),Self.width,lines:2),under=Self.clip(subtitle,Face(size:11,color:Ink.mist),Self.width)
        let badge=Prose("SAMPLE · EVERY VIEWER IS INVENTED",Face(size:8.5,weight:.bold,color:Ink.paper,tracking:1),300)
        let tall=30+name.height+(subtitle.isEmpty ? 0:under.height+4)+18
        var out=[Block(tall){c,top in
            Self.fill(c,Ink.paper,0,Self.page.height,Self.page.width,Self.page.height-top+tall)
            label.draw(c,Self.left,top)
            if invented {
                Self.fill(c,Ink.mint,Self.left+label.width+14,top+3.5,badge.width+16,17)
                badge.draw(c,Self.left+label.width+22,top)
            }
            day.draw(c,Self.left+Self.width-200,top)
            var y=top-30
            name.draw(c,Self.left,y);y-=name.height+4
            under.draw(c,Self.left,y)
        }]
        let gap=18.0,cell=(Self.width-gap*Double(max(0,facts.count-1)))/Double(max(1,facts.count))
        let cells=facts.map{(Prose($0.label,Face.small.sided(.left),cell),Self.clip($0.value,Face(size:15,weight:.medium,design:.serif,side:.left),cell,lines:2),Self.clip($0.note,Face.small.sided(.left),cell,lines:2))}
        let height=cells.map{$0.0.height+$0.1.height+$0.2.height+5}.max() ?? 0
        if !cells.isEmpty {
            out.append(Block(height+30){c,top in
                for (i,f) in cells.enumerated() {
                    let x=Self.left+Double(i)*(cell+gap)
                    f.0.draw(c,x,top-18);f.1.draw(c,x,top-20-f.0.height);f.2.draw(c,x,top-23-f.0.height-f.1.height)
                    if i>0 {Self.fill(c,Ink.line,x-gap/2-1,top-18,0.7,height)}
                }
                Self.fill(c,Ink.line,Self.left,top-height-28,Self.width,0.7)
            })
        }
        return out
    }
    private func stood()->[Block] {
        let pictured=leads.contains{$0.frame != nil}
        var out=[Block]()
        if !reason.isEmpty {out.append(Self.text(reason,Face(size:11.5,gap:3),below:7))}
        if !rule.isEmpty {out.append(Self.text(rule,.quiet,below:8,leads:true))}
        return out+leads.map{Self.finding($0,pictured)}
    }
    private func versus(_ v:Changes)->[Block] {
        let pictured=v.findings.contains{$0.frame != nil}
        var top=v.cuts.map{Self.text($0,Face(size:11,gap:3),below:7)}
        if !v.lanes.isEmpty {
            for i in top.indices {top[i].leads=true}
            var picture=chart(v.lanes)
            picture.leads=true
            top.append(picture)
        }
        top+=v.laneLines.map{Self.text($0,.quiet,below:10)}
        if !v.summary.isEmpty {top.append(Self.text(v.summary,Face(size:11.5,weight:.semibold),below:4))}
        return top+v.limits.map{Self.text($0,.quiet,below:4)}+(v.findings.isEmpty ? []:[Self.space(5)])+v.findings.map{Self.finding($0,pictured)}+v.lines.map{Self.text($0,.quiet,below:4)}
    }
    private static func pair(_ name:String,_ value:String)->Block {
        let a=Prose(name,Face(size:10,weight:.semibold,side:.left),112),b=Prose(value,Face(size:10,gap:2,side:.left),width-124)
        return Block(max(a.height,b.height)+5){c,top in a.draw(c,left,top);b.draw(c,left+124,top)}
    }
    private static func columns(_ lane:Lane)->[(seconds:Range<Int>,value:Double?)] {
        let count=lane.values.count,columns=min(count,Self.columns)
        return (0..<columns).map{k in
            let seconds=k*count/columns..<max(k*count/columns+1,(k+1)*count/columns),known=lane.values[seconds].compactMap{$0}
            guard !known.isEmpty else {return (seconds,nil)}
            switch lane.fold {
            case .highest:return (seconds,known.max())
            case .lowest:return (seconds,known.min())
            case .mean:return (seconds,known.reduce(0,+)/Double(known.count))
            }
        }
    }
    private static func badge(_ n:Int,_ c:CGContext,_ x:Double,_ y:Double) {
        c.setFillColor(Ink.amber)
        c.fillEllipse(in:CGRect(x:x-7,y:y-7,width:14,height:14))
        let word=Prose(String(n),Face(size:8.5,weight:.bold,color:Ink.white,gap:0,side:.center),20)
        word.draw(c,x-10,y+word.height/2+0.3)
    }
    private func chart(_ lanes:[Lane])->Block {
        let x0=Self.left+Self.label,wide=Self.width-Self.label,count=Double(max(1,lanes.map(\.values.count).max() ?? 1))
        let names=lanes.map{(Self.clip($0.name,Face(size:$0.name.count>14 ? 8.5:9.5,weight:.semibold,side:.left),Self.label-8,lines:2),Prose($0.note,Face(size:7.5,color:Ink.soft),Self.label-8),Self.columns($0))}
        let marks=ticks.indices.map{i in Prose(ticks[i],Face(size:7.5,color:Ink.soft,side:i==0 ? .left:i==ticks.count-1 ? .right:.center),90)}
        let middle={(r:ClosedRange<Int>) in wide*(Double(r.lowerBound)+Double(r.count)/2)/count}
        var numbers=[(n:Int,at:Double,x:Double,lane:Int)]()
        for (i,m) in lanes.enumerated().flatMap({i,lane in lane.marks.map{(i,$0)}}) {
            if let n=m.number,!numbers.contains(where:{$0.n==n}) {numbers.append((n,middle(m.seconds),middle(m.seconds),i))}
        }
        numbers.sort{$0.at<$1.at}
        for i in numbers.indices.dropFirst() {numbers[i].x=max(numbers[i].x,numbers[i-1].x+16)}
        for i in numbers.indices.reversed() {numbers[i].x=min(numbers[i].x,(i+1<numbers.count ? numbers[i+1].x-16:wide-7))}
        let head=numbers.isEmpty ? 0:21.0,step=Self.strip+5
        return Block(head+Double(lanes.count)*step+16){c,top in
            for (i,lane) in lanes.enumerated() {
                let y=top-head-Double(i)*step,(name,note,bars)=names[i],text=name.height+note.height
                name.draw(c,Self.left,y-(Self.strip-text)/2);note.draw(c,Self.left,y-(Self.strip-text)/2-name.height)
                Self.fill(c,Ink.wash,x0,y,wide,Self.strip)
                for m in lane.marks {
                    let w=max(3,wide*Double(m.seconds.count)/count)
                    Self.fill(c,m.strong ? Ink.amber.copy(alpha:m.number==nil ? 0.14:0.28)!:Ink.line,x0+min(wide-w,max(0,middle(m.seconds)-w/2)),y,w,Self.strip)
                }
                let w=wide/Double(max(1,bars.count))
                for (k,b) in bars.enumerated() {
                    let h=b.value.map{max(0.6,min(1,$0)*Self.strip)} ?? 2,shared=lane.marks.contains{$0.strong && $0.seconds.overlaps(b.seconds.lowerBound...b.seconds.upperBound-1)}
                    Self.fill(c,b.value==nil ? Ink.line:shared ? Ink.amber:Ink.grey,x0+Double(k)*w,y-Self.strip+h,k+1<bars.count ? w+0.3:w,h)
                }
                for gap in lane.missing {Self.hatch(c,x0+wide*Double(gap.lowerBound)/count,y,wide*Double(gap.count)/count,Self.strip)}
            }
            for n in numbers {
                c.setStrokeColor(Ink.amber);c.setLineWidth(0.8)
                c.move(to:CGPoint(x:x0+n.x,y:top-13));c.addLine(to:CGPoint(x:x0+n.at,y:top-head));c.addLine(to:CGPoint(x:x0+n.at,y:top-head-Double(n.lane)*step));c.strokePath()
                Self.badge(n.n,c,x0+n.x,top-8)
            }
            for (i,m) in marks.enumerated() {
                let at=marks.count>1 ? wide*Double(i)/Double(marks.count-1):0
                m.draw(c,x0+(i==0 ? 0:i==marks.count-1 ? wide-90:at-45),top-head-Double(lanes.count)*step+2)
            }
        }
    }
    private static func hatch(_ c:CGContext,_ x:Double,_ top:Double,_ w:Double,_ h:Double) {
        c.saveGState()
        c.clip(to:CGRect(x:x,y:top-h,width:w,height:h))
        fill(c,Ink.white,x,top,w,h)
        c.setStrokeColor(Ink.grey);c.setLineWidth(0.6)
        for from in stride(from:x-h,to:x+w,by:4) {c.move(to:CGPoint(x:from,y:top-h));c.addLine(to:CGPoint(x:from+h,y:top))}
        c.strokePath()
        c.restoreGState()
    }
    private static func fit(_ image:CGImage?,_ width:Double,_ tall:Double)->(size:CGSize,draw:(CGContext,Double,Double)->Void) {
        guard let image else {
            let size=CGSize(width:width,height:width*9/16)
            return (size,{c,x,top in fill(c,Ink.wash,x,top,size.width,size.height)})
        }
        let scale=min(width/Double(image.width),tall/Double(image.height)),w=Double(image.width)*scale,h=Double(image.height)*scale
        return (CGSize(width:w,height:h),{c,x,top in c.draw(image,in:CGRect(x:x+(width-w)/2,y:top-h,width:w,height:h))})
    }
    private static func finding(_ f:Finding,_ pictured:Bool)->Block {
        let still=fit(f.frame,112,63),shift=pictured ? 126.0:f.number==nil ? 0:24,room=width-shift
        let code=Prose(f.code,.code,room),place=clip(f.place,Face(size:9.5,color:Ink.soft,side:.left),room-code.width-10)
        let line=Prose(f.headline,Face(size:12,weight:.semibold,color:f.strong ? Ink.amber:Ink.ink,side:.left),room),detail=Prose(f.detail,Face.quiet.sided(.left),room)
        let words=code.height+3+line.height+3+detail.height
        return Block(max(pictured ? still.size.height:0,words)+12){c,top in
            if pictured {still.draw(c,left,top)}
            if pictured && f.absent {hatch(c,left,top,still.size.width,still.size.height)}
            if let n=f.number {badge(n,c,left+(pictured ? 11:7),top-(pictured ? 11:6))}
            code.draw(c,left+shift,top);place.draw(c,left+shift+code.width+10,top)
            line.draw(c,left+shift,top-code.height-3);detail.draw(c,left+shift,top-code.height-line.height-6)
        }
    }
    private func names(_ columns:Int)->Double {Self.width-Double(columns)*(Self.figure+4)}
    private func row(_ cells:[String])->Block {
        let first=names(cells.count-1),all=cells.enumerated().map{Prose($1,Face.small.sided($0==0 ? .left:.right),$0==0 ? first:Self.figure)}
        let height=all.map(\.height).max() ?? 0
        return Block(height+6){c,top in
            for (i,cell) in all.enumerated() {cell.draw(c,Self.left+(i==0 ? 0:first+Double(i-1)*(Self.figure+4)+4),top)}
            Self.fill(c,Ink.line,Self.left,top-height-4,Self.width,0.7)
        }
    }
    private func grid(_ g:Grid)->[Block] {
        var top=row(["Screening"]+g.heads)
        top.leads=true
        let first=names(g.heads.count)
        let together=g.rooms.count<=8
        return [top]+g.rooms.enumerated().map{i,r in
            let name=Prose(r.name,Face(size:10,weight:.medium,side:.left),first-8)
            let cells=r.cells.map{Prose($0.text,Face(size:10,weight:$0.strong ? .bold:.regular,color:$0.strong ? Ink.ink:Ink.soft,side:.right),Self.figure)}
            return Block(name.height+9,leads:together && i<g.rooms.count-1,again:[top]){c,at in
                name.draw(c,Self.left,at-4)
                for (i,f) in cells.enumerated() {f.draw(c,Self.left+first+Double(i)*(Self.figure+4)+4,at-4)}
                Self.fill(c,Ink.line,Self.left,at-name.height-7,Self.width,0.5)
            }
        }+[Self.space(6)]
    }
    private func chapter(_ s:Chapter,_ pictured:Bool,_ again:Block)->Block {
        let cells=[s.length]+s.figures,first=names(cells.count),shift=pictured ? 62.0:0
        let still=Self.fit(s.frame,54,40.5),name=Prose(s.name,Face(size:10,weight:.medium,side:.left),first-shift),code=Prose(s.code,Face(size:8,design:.monospaced,color:Ink.soft,side:.left),first-shift)
        let figures=cells.map{Prose($0,Face(size:9.5,side:.right),Self.figure)},words=name.height+code.height
        let block=figures.map(\.height).max() ?? 0,tall=max(words,block,pictured ? still.size.height:0)
        return Block(tall+9,again:[again]){c,top in
            if pictured {still.draw(c,Self.left,top-4)}
            let y=top-4-(tall-words)/2
            name.draw(c,Self.left+shift,y);code.draw(c,Self.left+shift,y-name.height)
            for (i,f) in figures.enumerated() {f.draw(c,Self.left+first+Double(i)*(Self.figure+4)+4,top-4-(tall-block)/2)}
            Self.fill(c,Ink.line,Self.left,top-tall-8,Self.width,0.5)
        }
    }
    private static func remark(_ r:Remark)->[Block] {
        let code=Prose(r.code+(r.end.map{" to\n"+$0} ?? ""),.code,86),verdict=Prose(r.verdict,Face(size:9,weight:.semibold,color:Ink.sea),86),shift=96.0
        let lines=Prose(r.text,Face(size:10.5,gap:2.5),width-shift).lines
        let more=text(r.code+(r.end.map{" to "+$0} ?? "")+" continued",.code,below:5)
        let opening=lines.prefix(3),side=code.height+verdict.height+1
        func draw(_ lines:ArraySlice<Prose.Line>,_ c:CGContext,_ top:Double) {
            let from=lines.first?.top ?? 0
            for l in lines {c.textPosition=CGPoint(x:left+shift+l.x,y:top-(l.base-from));CTLineDraw(l.line,c)}
        }
        let last=lines.count<=3
        return [Block(max(side,opening.last?.bottom ?? 0)+(last ? 10:0)){c,top in
            code.draw(c,left,top);verdict.draw(c,left,top-code.height-1);draw(opening,c,top)
        }]+lines.indices.dropFirst(3).map{i in
            Block(lines[i].bottom-lines[i].top+(i==lines.count-1 ? 10:0),again:[more]){c,top in draw(lines[i...i],c,top)}
        }
    }
}
#endif
