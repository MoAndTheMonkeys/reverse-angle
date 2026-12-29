import Foundation
import AVFoundation

@main enum FlowChecks {
    @MainActor static func main() async throws {
        let clip=URL(fileURLWithPath:CommandLine.arguments[1])
        let scratch=FileManager.default.temporaryDirectory.appendingPathComponent("flow-"+UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:scratch)}
        let store=SessionStore(root:scratch)
        let run=Screening(store:store)
        run.consent=true
        run.diagnosticTest=true
        run.source=clip
        run.report=Report(id:UUID(),title:clip.lastPathComponent,camera:"Synthetic")
        run.report.signature=try identity(clip)
        run.duration=24
        run.player.isMuted=true
        run.player.replaceCurrentItem(with:AVPlayerItem(url:clip))
        try run.record()
        run.phase = .opening
        func reading(_ p:Point, at clock:Double, smile:Double=0.1)->Reading {
            Reading(features:[p.x*0.3,p.y*0.2,0,0,0,0],depth:0.6,closed:false,mouth:smile,brow:0.1,clock:clock)
        }
        func lights(_ start:Int) {
            run.started=run.now-Double(13-start)*Calibration.step-0.05
            for n in start..<13 {
                for i in 0..<9 {
                    let clock=run.started+(Double(n-start)+0.5+Double(i)*0.045)*Calibration.step
                    run.read(reading(Calibration.path[n],at:clock))
                }
            }
            run.update()
        }
        lights(0)
        precondition(run.phase == .film && (run.report.startError ?? 1)<0.03)
        let deadline=run.now+40
        var paused=false, prompted=false
        while run.player.currentTime().seconds<23.95 && run.now<deadline {
            try await Task.sleep(for:.milliseconds(30))
            run.update()
            if run.elapsed>4 && !paused {
                run.toggle()
                let n=run.readings.count
                try await Task.sleep(for:.milliseconds(250))
                run.read(reading(Point(x:0.9,y:0.1),at:run.now))
                precondition(n==run.readings.count)
                run.toggle()
                paused=true
            }
            if let issue=run.issue {
                precondition(issue == .tracking && run.paused && !prompted && run.elapsed>=13.8)
                let time=run.elapsed
                try await Task.sleep(for:.milliseconds(350))
                precondition(abs(run.player.currentTime().seconds-time)<0.15)
                run.resumeTest()
                prompted=true
            }
            if run.elapsed>=9 && !prompted {run.read(.lost(.face))}
            else {
                let x=run.elapsed<6 ? 1.15:0.3
                run.read(reading(Point(x:x,y:0.5),at:run.now,smile:run.elapsed>=19 ? 0.7:0.1))
            }
        }
        precondition(run.elapsed>23.8 && paused && prompted)
        run.endMovie()
        precondition(run.phase == .closing)
        run.started=run.now-7
        run.update()
        precondition(run.issue == .closing && run.phase == .closing)
        run.retryCheck()
        lights(9)
        precondition(run.phase == .review && run.report.gaze)
        precondition(run.report.off>5 && run.report.on>10)
        precondition(run.report.at(9.5)?.point==nil && run.report.unknown>0.8)
        precondition(run.report.moments.count==1)
        run.seek(4);run.seek(14)
        try await Task.sleep(for:.milliseconds(700))
        precondition(abs(run.player.currentTime().seconds-14)<0.15)
        run.seek(6,resume:true,until:6.5)
        try await Task.sleep(for:.milliseconds(1500))
        precondition(run.paused && abs(run.player.currentTime().seconds-6.5)<0.15,"excerpt stops at its out point")
        run.seek(3,resume:true,until:3.5)
        run.seek(14)
        try await Task.sleep(for:.milliseconds(600))
        precondition(run.paused && abs(run.player.currentTime().seconds-14)<0.15,"seeking cancels an excerpt")
        let data=try Export(run.report).bytes
        let decoder=JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let result=try decoder.decode(Report.self,from:data)
        // Every reading must survive the export. The loop reads as fast as the machine allows: about 600 times on a fast Mac, 300 on a small virtual one.
        precondition(result.id==run.report.id && result.complete && result.samples.count==run.report.samples.count && result.samples.count>200,"\(result.samples.count) of \(run.report.samples.count) readings exported")
        precondition(!run.diagnosticTest && result.unknown>4.7 && result.info.contains("Eye tracking paused"))
        let wait=run.now+10
        while run.receipt=="Saving" && run.now<wait {try await Task.sleep(for:.milliseconds(50))}
        precondition(run.receipt.hasPrefix("Saved and verified"))
        let saved=try store.load(run.report.id)
        precondition(saved.samples.count==result.samples.count && saved.gaze && run.history.map(\.id)==[saved.id])
        let back=store.layout(saved.id).read()
        let raw=back.entries.filter{if case .reading=$0 {return true};return false}.count
        let anchors=back.entries.filter{if case .anchor=$0 {return true};return false}.count
        precondition(back.damaged.isEmpty && back.chunks>5 && raw>=saved.samples.count && anchors>=20)
        print("PASS rehearsal, manual pause, tracking pause and resume, closing retry, replay seek, JSON round trip and verified session",result.samples.count,result.unknown,back.chunks,raw,anchors)
        run.stop()
    }
}
