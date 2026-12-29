import Foundation

@main enum ReviewChecks {
    @MainActor static func main() async throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1])
        let store=SessionStore(root:root,reserve:0)
        var report=Report(id:UUID(),title:"Private cut",camera:"Synthetic")
        report.duration=11;report.complete=true;report.startError=0.05;report.streamID="redacted"
        for i in 0..<110 {
            let t=Double(i)/10
            report.samples.append(Sample(t:t,point:nil,mouth:0.1,brow:0,yaw:i>=40 && i<50 ? 0.5:0,pitch:0))
        }
        report.analyze()
        let rec=try store.open(Manifest(id:report.id,camera:true,header:report))
        _=try rec.sealNow(report)
        store.ended(report.id)
        let run=Screening(store:store)
        await run.restore(report.id)
        precondition(run.report.moments.count==1 && !run.report.gaze)
        run.seek(4)
        precondition(run.elapsed==4 && run.paused && run.player.currentItem==nil,"timestamp review must work without a movie")

        let first=run.report.moments[0]
        let context=run.report.window(for:first)
        precondition(context.start==1 && context.end==8 && context.seconds.count==7)
        precondition(context.seconds[3].change==2 && context.seconds[2].change==0)
        precondition(run.report.eyeSummary=="Unknown · too few eye readings")
        precondition(report.horizontalTrack.isEmpty)
        var guided=report
        guided.endError=0.04
        for i in guided.samples.indices {
            guided.samples[i].point=i==20 ? nil:Point(x:i<50 ? 0.2:0.9,y:0.5)
        }
        for i in 33...37 {guided.samples[i].point=Point(x:-0.3,y:0.4)}
        guided.analyze()
        let track=guided.horizontalTrack
        precondition(track[10]==0.2 && track[60]==nil && track[105]==nil && track[210]==0.9)
        guided.endError=0.5
        precondition(guided.horizontalTrack.isEmpty,"a stale track must not survive a failed check")
        guided.endError=nil
        precondition(guided.horizontalTrack.count==track.count && guided.eyeSummary.hasPrefix("Not checked at the end"),"a run without a closing check keeps its track, with a label")
        precondition([-0.3,-0.1,0.1,0.3,0.5,0.68,0.9,1.1,1.3].map{Report.Side($0)}==[.outside,.edge,.left,.between,.middle,.between,.right,.edge,.outside],"words keep silent near a border")
        var jumpy=report
        jumpy.endError=0.04
        for i in jumpy.samples.indices {jumpy.samples[i].point=Point(x:(i<30 ? 0.2:0.8)+(i%2==0 ? 0.03:-0.03),y:0.5)}
        for i in 15...16 {jumpy.samples[i].point=Point(x:0.9,y:0.9)}
        jumpy.analyze()
        let still=(5..<27).compactMap{jumpy.smoothed(Double($0)/10)?.x}
        precondition(still.count==22 && still.max()!-still.min()!<0.061 && still.max()!<0.24,"one stray reading does not move the mark")
        precondition((jumpy.smoothed(2.85)?.x ?? 1)<0.3 && (jumpy.smoothed(3.1)?.x ?? 0)>0.7,"the mark follows a jump without delay")
        precondition(jumpy.side(at:1) == .left && jumpy.side(at:5) == .right && report.side(at:1)==nil,"the replay names the side, and stays silent without a passed opening check")
        precondition(jumpy.reviewCSV(FilmClock()).components(separatedBy:"\r\n")[1].hasSuffix(",Right"),"the moment list says where the eyes were: \(jumpy.reviewCSV(FilmClock()))")
        var leap=jumpy
        for (from,to,want) in [(-0.1,1.1,[Report.Side.edge]),(0.1,0.9,[.left,.right])] {
            leap.samples=(0..<240).map{var s=jumpy.samples[0];s=Sample(t:Double($0)/20,point:Point(x:$0<61 ? from:to,y:0.5),mouth:s.mouth,brow:s.brow,yaw:s.yaw,pitch:s.pitch);return s}
            leap.duration=12
            precondition(leap.gaze)
            for i in 55...66 {
                let said=leap.side(at:Double(i)/20)
                precondition(said.map(want.contains)==true,"a jump never passes through a place nobody looked at: \(said?.rawValue ?? "nothing") at \(Double(i)/20)")
            }
        }
        var thin=jumpy
        thin.samples=Array(jumpy.samples.prefix(jumpy.samples.count/2))
        for end in [0.04,nil] as [Double?] {
            thin.endError=end
            precondition(thin.eyeSummary=="Unknown · too few eye readings","the reason is the readings, not a check that passed: \(thin.eyeSummary)")
        }
        jumpy.endError=nil
        precondition(jumpy.reviewCSV(FilmClock()).contains("Right, not checked at the end") && report.reviewCSV(FilmClock()).contains(",Unknown"),"the list carries the limit with the position")
        jumpy.closingMissed=true
        precondition(jumpy.eyeSummary=="Unknown · closing check missed" && jumpy.horizontalTrack.isEmpty,"the review gives the right reason: \(jumpy.eyeSummary)")
        var sparse=report
        sparse.samples.removeAll{ $0.t>=3 && $0.t<3.9 }
        precondition(sparse.window(for:first).seconds.allSatisfy{$0.change==nil},"a sparse baseline cannot yield a measurement")
        run.seek(-4)
        precondition(run.elapsed==0)
        let added=run.markHere()!
        precondition(added==0 && run.report.moments.count==2 && run.notesDirty)
        precondition(run.markHere()==added && run.report.moments.count==2,"same timestamp selects the existing marker")
        let custom=run.report.window(for:run.report.moments[0])
        precondition(custom.start==0 && custom.end==4 && custom.seconds.allSatisfy{$0.change==nil})
        run.report.moments[0].note="=Cut, \"earlier\"\nSecond line"
        run.edited()
        run.seek(10.55)
        let tail=run.markHere()!
        precondition(tail==10.55 && run.report.window(for:run.report.moments.last!).end==11)
        run.save()
        let saved=try SessionStore(root:root).load(report.id)
        precondition(!run.notesDirty && saved.moments==run.report.moments && saved.moments[1]==first)
        let csv=saved.reviewCSV(FilmClock())
        precondition(csv.contains("00:00:10.550") && csv.contains("\"'=Cut, \"\"earlier\"\"\nSecond line\""))
        precondition(!csv.contains("redacted") && !csv.contains("Private cut") && !csv.contains("Synthetic"))
        let original=try JSONDecoder().decode(Report.self,from:Data(contentsOf:store.layout(report.id).report))
        precondition(original.moments==[first] && store.receipt(report.id)?.damaged.isEmpty==true)
        run.seek(100)
        precondition(run.elapsed==11)
        run.home()
        precondition(run.markHere()==nil)
        print("PASS timestamp-only review, evidence windows, clamped navigation, marker round trip, CSV and original seal")
    }
}
