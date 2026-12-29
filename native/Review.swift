import Foundation

func stamp(_ t:Double)->String {
    let s=Int(max(0,t))
    return String(format:"%02d:%02d:%02d",s/3600,s/60%60,s%60)
}

func reviewTime(_ time:Double)->String {
    let ms=Int((max(0,time)*1000).rounded())
    return stamp(Double(ms/1000))+String(format:".%03d",ms%1000)
}

enum Movement:String {
    case head="Head turn",mouth="Mouth movement"
    func value(_ s:Sample)->Double? {self == .head ? s.yaw:s.mouth}
    func threshold(camera:String)->Double {
        self == .head ? 0.25:(camera.contains("Vision") ? 0.045:0.2)
    }
    func change(_ current:[Sample],from prior:[Sample],camera:String)->Double {
        abs(middle(current.compactMap(value))-middle(prior.compactMap(value)))/threshold(camera:camera)
    }
}

struct ReviewWindow {
    struct Second {
        let time:Int
        let change:Double?
    }
    let start,end:Double
    let seconds:[Second]
    static let before=3,after=4

    init(_ moment:Moment,duration:Double,seconds:[Second]=[]) {
        start=max(0,moment.time-Double(Self.before))
        end=min(duration,moment.time+Double(Self.after))
        self.seconds=seconds
    }
}

extension Point {
    var near:Bool {(-Report.reach.x...1+Report.reach.x).contains(x) && (-Report.reach.y...1+Report.reach.y).contains(y)}
}

extension Report {
    var horizontalTrack:[Double?] {
        guard placed else{return []}
        let source=reviewed()
        let count=max(1,Int(min(1200,ceil(duration*30))))
        return (0..<count).map{i in
            let time=duration*(Double(i)+0.5)/Double(count)
            if source.pointed {return source.smoothed(time).flatMap{$0.inside ? $0.x:nil}}
            return source.smoothedSide(time).flatMap{(0...1).contains($0) ? $0:nil}
        }
    }

    enum Side:String {
        case left="Left",middle="Middle",right="Right",between="Between two parts",edge="At the edge",outside="Outside the picture",unseen="Eyes not seen"
        static let unsure=0.06
        init(_ x:Double) {
            guard (-Report.reach.x...1+Report.reach.x).contains(x) else {self = .outside;return}
            guard (0...1).contains(x) else {self = .edge;return}
            if min(abs(x-1.0/3),abs(x-2.0/3))<Self.unsure {self = .between}
            else {self=x<1.0/3 ? .left:x<2.0/3 ? .middle:.right}
        }
    }
    func side(at time:Double)->Side? {
        guard placed else{return nil}
        if pointed {
            guard let p=smoothed(time) else{return .unseen}
            return !p.near ? .outside:p.inside ? Side(p.x):.edge
        }
        return smoothedSide(time).map{Side($0)} ?? .unseen
    }

    var eyeSummary:String {
        if camera=="Off" {return "Eye tracking off"}
        if gaze {return String(format:"%.1f%% on picture",100*on/duration)}
        if placed {
            let limits=[pointed ? nil:"Left and right only",unchecked ? "Not checked at the end":nil].compactMap{$0}
            return (limits+[String(format:"%.1f%% of the film",100*placedSeconds/duration)]).joined(separator:" · ")
        }
        if !complete {return "Unknown · incomplete session"}
        if closingMissed==true {return "Unknown · closing check missed"}
        if invalidated {return "Unknown · tracking invalidated"}
        if scarce {return "Unknown · too few eye readings"}
        if startError==nil {return "Unknown · no opening check"}
        if endError==nil {return "Unknown · no closing check"}
        if let startError,let endError,max(startError,endError)>Report.tolerance {return "Unknown · check outside tolerance"}
        return "Unknown · insufficient reliable readings"
    }

    func window(for moment:Moment)->ReviewWindow {
        let bounds=ReviewWindow(moment,duration:duration)
        guard let movement=Movement(rawValue:moment.signal) else{return bounds}
        let t=Int(moment.time)
        let bins=Dictionary(grouping:samples.filter{
            $0.t>=bounds.start && $0.t<bounds.end && $0.yaw != nil && movement.value($0) != nil
        },by:{Int($0.t)})
        let before=(t-ReviewWindow.before..<t).map{bins[$0] ?? []}
        let supported=before.allSatisfy{$0.count>=5}
        let prior=before.flatMap{$0}
        let seconds=(Int(bounds.start)..<Int(ceil(bounds.end))).map{index in
            let group=bins[index] ?? []
            let value=supported && group.count>=5 ? movement.change(group,from:prior,camera:camera):nil
            return ReviewWindow.Second(time:index,change:value)
        }
        return ReviewWindow(moment,duration:duration,seconds:seconds)
    }

    private func eyes(at time:Double)->String {
        guard let side=side(at:time) else{return "Unknown"}
        return side.rawValue+(unchecked ? ", not checked at the end":"")
    }

    func reviewCSV(_ clock:FilmClock)->String {
        let header=["film_time","review_from","review_until","signal","editor_note","timecode","eyes"]
        let rows=moments.sorted{$0.time<$1.time}.map{m in
            let span=ReviewWindow(m,duration:duration)
            return [reviewTime(m.time),reviewTime(span.start),reviewTime(span.end),m.signal,m.note,clock.code(at:m.time),eyes(at:m.time)]
        }
        return ([header]+rows).map{$0.map(csvField).joined(separator:",")}.joined(separator:"\r\n")+"\r\n"
    }
}

extension Report {
    func markerFiles(_ target:EditTarget,clock:FilmClock,at date:Date=Date())->[ExportFile] {
        let made=MarkerExport(film:"Screening review",clock:clock,duration:duration,markers:moments.map{m in
            EditMarker(frame:clock.frame(at:m.time),name:m.signal,comment:m.note,kind:m.removable ? .note:.moment)
        })
        return target == .csv ? [ExportFile(name:made.fileName(.csv),text:reviewCSV(clock))]:made.files(target,at:date)
    }
}

extension Moment {
    static let placed="Editor marker"
    var removable:Bool {signal==Moment.placed}
}

extension Screening {
    func removeMarker(_ time:Double)->Bool {
        guard phase == .review,let index=report.moments.firstIndex(where:{$0.time==time && $0.removable}) else{return false}
        report.moments.remove(at:index)
        edited()
        return true
    }
    func markHere()->Double? {
        guard phase == .review,report.duration>0,elapsed.isFinite else{return nil}
        let time=min(report.duration,max(0,(elapsed*1000).rounded()/1000))
        if let existing=report.moments.first(where:{abs($0.time-time)<0.0005}) {return existing.time}
        report.moments.append(Moment(time:time,signal:Moment.placed))
        report.moments.sort{$0.time<$1.time}
        edited()
        return time
    }
}
