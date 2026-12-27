import Foundation

func csvField(_ value:String)->String {
    let guarded=value.unicodeScalars.first.map{"=+-@\t\r".unicodeScalars.contains($0)} == true ? "'"+value : value
    guard guarded.unicodeScalars.contains(where:{",\"\n\r".unicodeScalars.contains($0)}) else {return guarded}
    return "\""+guarded.replacingScalars{$0=="\"" ? "\"\"":nil}+"\""
}
func audienceCSV(_ notes:[AudienceNote],moments:[EditMarker]=[],summary:AudienceSummary,cut:String,master:String,clock:FilmClock)->String {
    let percent:(Double?)->String={$0.map{String(format:"%.1f",$0*100)} ?? ""}
    let header=["timecode","frame","seconds","cut","master_signature","verdict","note","sessions","playing","measured","missing","on_picture_pct_of_playing","on_picture_pct_of_measured","outside_pct","unknown_pct","suppressed_below","aligned","unit","tested","mouth_changes","head_turns","face_visible_pct","end_timecode"]
    let entries=notes.map{(seconds:$0.master,frame:clock.frame(at:$0.master),end:$0.end.map{clock.frame(at:$0)},kind:$0.verdict.rawValue,text:$0.text)}
        + moments.map{(seconds:clock.seconds($0.frame),frame:$0.frame,end:$0.length>1 ? $0.frame+$0.length:nil,kind:$0.name,text:$0.comment)}
    let rows=entries.sorted{$0.seconds<$1.seconds}.map{n->[String] in
        let head=[clock.label(n.frame),String(n.frame),String(format:"%.3f",n.seconds),cut,master,n.kind,n.text,String(summary.sessions)]
        let basis=[summary.overlay ? "yes":"no",summary.people == nil ? "sessions":"people"]
        if let end=n.end {return head+Array(repeating:"",count:8)+basis+Array(repeating:"",count:4)+[clock.label(end)]}
        let s=summary.at(n.seconds)
        return head+[s.map{String($0.eligible)} ?? "0",s.map{String($0.measured)} ?? "0",s.map{String($0.missing)} ?? String(summary.sessions),
            percent(s?.on),percent(s?.picture),percent(s?.outside),percent(s?.unknown),
            s?.suppressed ?? true ? String(summary.minimum) : ""]+basis+[s.flatMap{$0.suppressed || $0.tested<summary.minimum ? nil:String($0.tested)} ?? "",s?.count(s?.mouthChange).map(String.init) ?? "",s?.count(s?.headTurn).map(String.init) ?? "",percent(s?.face),""]
    }
    return ([header]+rows).map{$0.map(csvField).joined(separator:",")}.joined(separator:"\r\n")+"\r\n"
}

extension AudienceCatalog {
    func clock(master:String)->FilmClock? {clocks?[master].flatMap{$0.valid ? $0:nil}}
}
