import Foundation

enum MarkerKind:Int,CaseIterable {
    case revise,retest,keep,note,moment
    init(_ verdict:Verdict) {
        switch verdict {
        case .note:self = .note
        case .keep:self = .keep
        case .revise:self = .revise
        case .retest:self = .retest
        }
    }
    var color:String {["Red","Yellow","Green","Blue","Cyan"][rawValue]}
    // Premiere's own colour numbers. Green is its default and has no element.
    var premiere:Int? {[4281740498,4281049552,nil,4294741314,4292277273][rawValue]}
    var todo:Bool {self == .revise || self == .retest}
}

struct EditMarker:Equatable {
    var frame:Int
    var length=1
    var name:String
    var comment:String
    var kind:MarkerKind
}
extension EditMarker {
    init(_ note:AudienceNote,clock:FilmClock) {
        let frame=clock.frame(at:note.master)
        self.init(frame:frame,length:max(1,note.end.map{clock.frame(at:$0)-frame} ?? 1),name:note.verdict.rawValue,comment:note.text,kind:MarkerKind(note.verdict))
    }
    init(from:Double,to:Double,name:String,comment:String,clock:FilmClock) {
        let start=clock.first(from:from)
        self.init(frame:start,length:max(1,clock.first(from:to)-start),name:name,comment:comment,kind:.moment)
    }
    init(_ moment:AudienceMoment,clock:FilmClock) {
        self.init(from:Double(moment.start),to:Double(moment.end+1),name:"Moment",
            comment:"On picture \(Int(moment.picture*100))% of measured time, around \(Int(moment.around*100))% nearby. Eye-tracking estimate.",clock:clock)
    }
    init(_ moment:SharedMoment,clock:FilmClock) {
        self.init(from:Double(moment.start),to:Double(moment.end+1),name:"Moved together",comment:moment.sentence+".",clock:clock)
    }
}
private extension FilmClock {
    func first(from seconds:Double)->Int {
        let shown=frame(at:seconds)
        return self.seconds(shown)<seconds-FrameRate.slack ? shown+1:shown
    }
}

enum EditTarget:String,CaseIterable,Identifiable {
    case resolve="DaVinci Resolve",avid="Avid Media Composer",premiere="Premiere Pro",finalCut="Final Cut Pro",csv="Spreadsheet (CSV)",list="Plain text list"
    static let editors:[EditTarget]=[.resolve,.avid,.premiere,.finalCut]
    static let documents:[EditTarget]=[.csv,.list]
    var id:String {rawValue}
    var suffix:String {
        switch self {
        case .resolve:return "Resolve markers.edl"
        case .avid:return "Avid markers.xml"
        case .premiere:return "Premiere markers.xml"
        case .finalCut:return "Final Cut markers.fcpxml"
        case .csv:return "notes.csv"
        case .list:return "notes.txt"
        }
    }
    func steps(_ clock:FilmClock)->String {
        let match="start at \(clock.label(0)) and run at \(clock.pace)",check=" Check one marker against the picture."
        switch self {
        case .resolve:return "In Resolve, right-click the timeline in the Media Pool, then Timelines > Import > Timeline Markers from EDL. The timeline must \(match)."+check
        case .avid:return "In Media Composer, load the sequence, open Tools > Markers, right-click and choose Import Markers. The sequence must \(match), with a V1 track."+check
        case .premiere:return "In Premiere Pro, choose File > Import. It makes a new sequence that holds the markers. Copy them to your edit from there."+check
        case .finalCut:return "In Final Cut Pro, choose File > Import > XML. It adds a new event and project that hold the markers."+check
        case .csv:return "Opens in Numbers, Excel or Google Sheets. Editing apps do not import markers from it."
        case .list:return "Opens in any text editor. Editing apps do not import markers from it."
        }
    }
}

struct ExportFile:Equatable {
    let name:String
    let text:String
}

struct MarkerExport {
    // Resolve numbers EDL events with three digits.
    static let resolveLimit=999
    let film:String
    let clock:FilmClock
    let frames,width,height:Int
    let markers:[EditMarker]

    init(film:String,clock:FilmClock,duration:Double,width:Int=1920,height:Int=1080,markers:[EditMarker]) {
        let title=MarkerExport.flat(MarkerExport.clean(film))
        self.film=title.isEmpty ? "Reverse Angle":title
        self.clock=clock
        self.width=width
        self.height=height
        let known=duration>0 ? Int((duration*clock.rate.value).rounded()):0
        let frames=known>0 ? known:max(1,markers.map{$0.frame+$0.length}.max() ?? 1)
        self.frames=frames
        let placed=Dictionary(grouping:markers){min(frames-1,max(0,$0.frame))}.sorted{$0.key<$1.key}
        self.markers=placed.enumerated().map{index,entry in
            let same=entry.value.enumerated().sorted{($0.element.kind.rawValue,$0.offset)<($1.element.kind.rawValue,$1.offset)}.map(\.element)
            let names=same.reduce(into:[String]()){all,m in if !all.contains(m.name) {all.append(m.name)}}
            let longest=same.map(\.length).max()!
            let comments=same.map{m in
                let ends=m.length>1 && m.length<longest ? (m.comment.isEmpty ? "":"\n")+"Runs to "+clock.label(entry.key+m.length):""
                return (names.count>1 && !(m.comment+ends).isEmpty ? m.name+": ":"")+m.comment+ends
            }.filter{!$0.isEmpty}
            return EditMarker(frame:entry.key,length:min(frames-entry.key,max(1,longest)),
                name:MarkerExport.flat(MarkerExport.clean(names.joined(separator:" + ")))+" \(index+1)",comment:MarkerExport.clean(comments.joined(separator:"\n")),kind:same[0].kind)
        }
    }

    func fileName(_ target:EditTarget)->String {film.replacingScalars{"/:\\".unicodeScalars.contains($0) ? "-":nil}+" - "+target.suffix}
    func files(_ target:EditTarget,at date:Date=Date())->[ExportFile] {
        let name=fileName(target)
        switch target {
        case .resolve:
            let parts=stride(from:0,to:max(1,markers.count),by:MarkerExport.resolveLimit).map{Array(markers.dropFirst($0).prefix(MarkerExport.resolveLimit))}
            return parts.enumerated().map{i,part in ExportFile(name:parts.count==1 ? name:name.replacingOccurrences(of:".edl",with:" \(i+1).edl"),text:resolve(part))}
        case .avid:return [ExportFile(name:name,text:avid(date))]
        case .premiere:return [ExportFile(name:name,text:premiere)]
        case .finalCut:return [ExportFile(name:name,text:finalCut)]
        case .list:return [ExportFile(name:name,text:list)]
        case .csv:return []
        }
    }

    // Avid can refuse overlapping markers and Final Cut Pro drops one that starts inside another.
    private var separate:[EditMarker] {
        markers.indices.map{i in
            var m=markers[i]
            if i+1<markers.count,m.frame+m.length>markers[i+1].frame {
                m.comment+=(m.comment.isEmpty ? "":"\n")+"Runs to "+clock.label(m.frame+m.length)
                m.length=markers[i+1].frame-m.frame
            }
            return m
        }
    }

    private func resolve(_ part:[EditMarker])->String {
        let plain:(String)->String={MarkerExport.flat($0).replacingScalars{$0=="|" ? "/":nil}}
        var lines=["TITLE: "+film,"FCM: "+(clock.drop ? "DROP FRAME":"NON-DROP FRAME"),""]
        for (i,m) in part.enumerated() {
            let from=clock.label(m.frame,colons:true),to=clock.label(m.frame+1,colons:true)
            lines+=[String(format:"%03d",i+1)+"  001      V     C        \(from) \(to) \(from) \(to)  ",
                "\(plain(m.comment)) |C:ResolveColor\(m.kind.color) |M:\(plain(m.name)) |D:\(m.length)",""]
        }
        return lines.joined(separator:"\r\n")+"\r\n"
    }

    private func avid(_ date:Date)->String {
        let day=DateFormatter()
        day.locale=Locale(identifier:"en_US_POSIX")
        day.calendar=Calendar(identifier:.gregorian)
        let stamped:(String)->String={day.dateFormat=$0;return day.string(from:date)}
        let made=String(Int(date.timeIntervalSince1970)),written=stamped("MM'//'dd'//'yyyy"),clocked=stamped("HH:mm")
        let text:(String)->String={MarkerExport.xml($0.replacingScalars{$0=="/" ? "//":$0=="\n" ? "/13":nil})}
        var out="""
        <?xml version="1.0" encoding="UTF-8" standalone="no" ?>
        <!DOCTYPE Avid:StreamItems SYSTEM "AvidSettingsFile.dtd">
        <Avid:StreamItems xmlns:Avid="http://www.avid.com">

          <Avid:XMLFileData>
            <AvProp name="DomainMagic" type="string">Domain</AvProp>
            <AvProp name="DomainKey" type="char4">1480739396x</AvProp>

        """
        for m in separate {
            let fields:[(Bool,String,String)]=[(true,"LONG_CREATE_DATE",made),(false,"USER","Reverse Angle"),(false,"DATE",written),(false,"TIME",clocked),
                (false,"MARKNAME",text(m.name)),(false,"COLOR_EXTENDED",m.kind.color),(false,"COLOR",m.kind.color),(false,"COM",text(m.comment)),
                (true,"LONG_MOD_DATE",made),(false,"TC",clock.label(m.frame)),(false,"TRK","V1"),(true,"LENGTH",String(m.length))]
            out+="    <AvClass id=\"ATTR\">\n      <AvProp id=\"ATTR\" name=\"__OMFI:ATTR:NumItems\" type=\"int32\">\(fields.count)</AvProp>\n      <List id=\"OMFI:ATTR:AttrRefs\">\n"
            for (number,name,value) in fields {
                out+="        <ListElem>\n          <AvProp id=\"ATTR\" name=\"OMFI:ATTB:Kind\" type=\"int32\">\(number ? 1:2)</AvProp>\n"
                out+="          <AvProp id=\"ATTR\" name=\"OMFI:ATTB:Name\" type=\"string\">_ATN_CRM_\(name)</AvProp>\n"
                out+="          <AvProp id=\"ATTR\" name=\"OMFI:ATTB:\(number ? "Int":"String")Attribute\" type=\"\(number ? "int32":"string")\">\(value)</AvProp>\n        </ListElem>\n"
            }
            out+="        <ListElem/>\n      </List>\n    </AvClass>\n"
        }
        return out+"  </Avid:XMLFileData>\n</Avid:StreamItems>\n"
    }

    private var premiere:String {
        let rate="<rate><timebase>\(clock.rate.base)</timebase><ntsc>\(clock.rate.fractional ? "TRUE":"FALSE")</ntsc></rate>"
        let rows=markers.map{m in
            """
                <marker>
                  <comment>\(MarkerExport.xml(MarkerExport.flat(m.comment)))</comment>
                  <name>\(MarkerExport.xml(m.name))</name>
                  <in>\(m.frame)</in>
                  <out>\(m.length==1 ? -1:m.frame+m.length)</out>
            \(m.kind.premiere.map{"      <pproColor>\($0)</pproColor>\n"} ?? "")    </marker>

            """
        }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE xmeml>
        <xmeml version="4">
          <sequence id="sequence-1">
            <duration>\(frames)</duration>
            \(rate)
            <name>\(MarkerExport.xml(film))</name>
            <media>
              <video>
                <format><samplecharacteristics>\(rate)<width>\(width)</width><height>\(height)</height><anamorphic>FALSE</anamorphic><pixelaspectratio>square</pixelaspectratio><fielddominance>none</fielddominance></samplecharacteristics></format>
                <track/>
              </video>
            </media>
            <timecode>\(rate)<string>\(clock.label(0))</string><frame>\(clock.start)</frame><displayformat>\(clock.drop ? "DF":"NDF")</displayformat></timecode>
        \(rows)  </sequence>
        </xmeml>

        """
    }

    private var finalCut:String {
        let time:(Int)->String={n in
            let top=n*clock.rate.seconds
            return top%clock.rate.frames==0 ? "\(top/clock.rate.frames)s":"\(top)/\(clock.rate.frames)s"
        }
        let rows=separate.map{m in
            "              <marker start=\"\(time(clock.start+m.frame))\" duration=\"\(time(m.length))\" value=\"\(MarkerExport.xml(m.name))\"\(m.kind.todo ? " completed=\"0\"":"")\(m.comment.isEmpty ? "":" note=\"\(MarkerExport.xml(m.comment))\"")/>\n"
        }.joined()
        let start=time(clock.start),length=time(frames)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10">
          <resources>
            <format id="r1" frameDuration="\(time(1))" width="\(width)" height="\(height)"/>
          </resources>
          <event name="Reverse Angle">
            <project name="\(MarkerExport.xml(film))">
              <sequence format="r1" duration="\(length)" tcStart="\(start)" tcFormat="\(clock.drop ? "DF":"NDF")">
                <spine>
                  <gap name="Review notes" offset="\(start)" start="\(start)" duration="\(length)">
        \(rows)          </gap>
                </spine>
              </sequence>
            </project>
          </event>
        </fcpxml>

        """
    }

    private var list:String {
        let rows=markers.map{m in
            clock.label(m.frame)+(m.length>1 ? " to "+clock.label(m.frame+m.length):"")+"  "+m.name+"\n"+(m.comment.isEmpty ? "":"    "+m.comment.replacingScalars{$0=="\n" ? "\n    ":nil}+"\n")
        }
        return film+"\nFirst frame "+clock.summary+"\n\n"+rows.joined(separator:"\n")
    }

    static func clean(_ text:String)->String {
        let lines=text.split(omittingEmptySubsequences:false,whereSeparator:\.isNewline).joined(separator:"\n")
        // XML 1.0 has no way to write these characters.
        let kept=lines.unicodeScalars.filter{$0=="\n" || $0=="\t" || $0.value>=0x20 && $0.value != 0x7F && $0.value != 0xFFFE && $0.value != 0xFFFF}
        return String(String.UnicodeScalarView(kept)).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func flat(_ text:String)->String {text.replacingScalars{$0=="\n" || $0=="\t" ? " ":nil}}
    static func xml(_ text:String)->String {
        text.replacingScalars{["&":"&amp;","<":"&lt;",">":"&gt;","\"":"&quot;","\n":"&#10;","\t":"&#9;"][$0]}
    }
}
extension String {
    func replacingScalars(_ swap:(Unicode.Scalar)->String?)->String {
        var out=String.UnicodeScalarView()
        for scalar in unicodeScalars {if let text=swap(scalar) {out.append(contentsOf:text.unicodeScalars)} else {out.append(scalar)}}
        return String(out)
    }
}
