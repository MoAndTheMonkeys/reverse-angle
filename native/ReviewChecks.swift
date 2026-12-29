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
        precondition(run.report.eyeSummary.contains("closing"))
        precondition(report.horizontalTrack.isEmpty)
        var guided=report
        guided.endError=0.04
        for i in guided.samples.indices {
            guided.samples[i].point=i==20 ? nil:Point(x:i<50 ? 0.2:0.9,y:0.5)
        }
        guided.samples[35].point=Point(x:-0.3,y:0.4)
        guided.analyze()
        let track=guided.horizontalTrack
        precondition(track[10]==0.2 && track[60]==nil && track[105]==nil && track[210]==0.9)
        guided.endError=0.5
        precondition(guided.horizontalTrack.isEmpty,"a stale track must not survive a failed check")
        guided.endError=nil
        precondition(guided.horizontalTrack.count==track.count && guided.eyeSummary.hasPrefix("Not checked at the end"),"a run without a closing check keeps its track, with a label")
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
