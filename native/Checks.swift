import Foundation
import AVFoundation
@main enum Checks {
    @MainActor static func main() throws {
        func eye(_ p:Point,_ distance:Double=0.6)->Reading {
            Reading(features:[p.x*0.3,p.y*0.2,0,0,0,0],depth:distance,closed:false,mouth:0.1,brow:0.1)
        }
        var cal=Calibration()
        precondition(cal.hold(at:3.97,closing:false))
        precondition(!cal.hold(at:3.1,closing:false))
        precondition(cal.hold(at:0.96,closing:true))
        for (i,p) in Calibration.path.enumerated(){for _ in 0..<6 {cal.collect(eye(p),i)}}
        precondition(!cal.hold(at:3.97,closing:false) && !cal.hold(at:0.96,closing:true))
        for height in [480.0,576,720,900] {
            for target in Calibration.path {
                let y=height*target.y
                if Calibration.showsInstruction(targetY:y,height:height) {
                    precondition(y+34<height-86,"target overlaps the instruction")
                }
            }
        }
        cal.fit()
        precondition(cal.check(aspect:16/9)!<0.03)
        precondition(cal.estimate(eye(Calibration.path[0],0.9))==nil)
        var flat=Calibration()
        for i in 0..<13 {for _ in 0..<8 {flat.collect(eye(Calibration.path[0]),i)}}
        flat.fit()
        precondition((flat.check(aspect:16/9) ?? 1)>0.12)
        flat.groups[11]=[]
        precondition(flat.check(aspect:16/9)==nil)
        var horizontal=Calibration()
        for (i,p) in Calibration.path.enumerated(){
            for _ in 0..<6 {horizontal.collect(eye(Point(x:p.x,y:0.5)),i)}
        }
        horizontal.fit()
        precondition((horizontal.check(aspect:2.39) ?? 1)>0.12)
        var report=Report(id:UUID(),title:"Synthetic",camera:"TrueDepth")
        report.duration=12;report.complete=true;report.startError=0.03;report.endError=0.04
        for i in 0..<360 {
            report.samples.append(Sample(t:Double(i)/30,point:Point(x:0.3,y:0.5),mouth:i>=180 ? 0.55:0.1,brow:0,yaw:0,pitch:0))
        }
        report.analyze()
        precondition(report.gaze && report.on>11.99 && report.moments.count==1)
        precondition(report.at(6)?.mouth==0.55)
        report.endError=0.4;report.analyze()
        precondition(!report.gaze && report.unknown==12)
        precondition(report.samples.allSatisfy{$0.point==nil})
        if CommandLine.arguments.contains("--long") {
            let start=Date()
            var long=Report(id:UUID(),title:"Two hour fixture",camera:"Synthetic")
            long.duration=7200
            long.complete=true
            long.startError=0.02
            long.endError=0.05
            for i in 0..<216000 {
                long.samples.append(Sample(t:Double(i)/30,point:Point(x:0.2,y:0.6),
                    mouth:i%900<35 ? 0.7:0.1,brow:0.3,yaw:0.04,pitch:0.01))
            }
            long.analyze()
            let data=try Export(long).bytes
            let decoder=JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let restored=try decoder.decode(Report.self,from:data)
            precondition(restored.samples.count==216000 && restored.moments.count==5 && restored.gaze)
            precondition(restored.at(7199.99)?.point?.x==0.2)
            print("PASS two hours",data.count,"bytes",Date().timeIntervalSince(start),"seconds")
        } else if CommandLine.arguments.count>1 {
            let url=URL(fileURLWithPath:CommandLine.arguments[1])
            let video=AVURLAsset(url:url)
            let track=video.tracks(withMediaType:.video).first!
            let reader=try AVAssetReader(asset:video)
            let out=AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
            reader.add(out)
            precondition(reader.startReading())
            let sensor=Sensor()
            let r=sensor.measure(out.copyNextSampleBuffer()!,0)
            print("Vision face",r.tracked,"eye features available",!r.closed)
            precondition(r.tracked && !r.closed && r.features.count==6)
            precondition(r.features[2] != 0 || r.features[3] != 0,"the camera measures head yaw and pitch")
        }
        let bytes=try Export(report).bytes
        precondition(bytes.count>0)
        let pilot=Screening(store:nil)
        pilot.fixture=true
        pilot.consent=true
        pilot.report=Report(id:UUID(),title:"Check",camera:"Test")
        pilot.phase = .opening
        pilot.started=pilot.now-20
        pilot.update()
        func seat(){
            precondition(pilot.phase == .placing && pilot.started==0 && pilot.progress==0)
            pilot.warmup=pilot.now-Screening.placingSeconds-1
            pilot.update()
            precondition(pilot.phase == .opening)
        }
        precondition(pilot.retried)
        seat()
        pilot.read(.lost(.face))
        precondition(pilot.started==0)
        pilot.read(eye(Calibration.path[0]))
        precondition(pilot.started>0)
        pilot.geometryChanged()
        precondition(pilot.calibration.groups[0].isEmpty)
        seat()
        pilot.warmup=pilot.now-7
        pilot.update()
        precondition(pilot.phase == .film && pilot.report.invalidated)
        pilot.geometryChanged()
        precondition(pilot.report.info.contains("No stable face") && pilot.report.info.contains("geometry"))
        pilot.phase = .closing
        pilot.started=0
        pilot.warmup=pilot.now-7
        pilot.update()
        precondition(pilot.phase == .review && !pilot.report.gaze && pilot.report.info.contains(Screening.unchecked))
        print("PASS warm-up, retry, orientation reset, failure reasons, no-face timeout")
        let test=Screening(store:nil)
        test.fixture=true
        test.report=Report(id:UUID(),title:"Live checks",camera:"Test")
        test.phase = .opening
        test.consent=true
        precondition(!test.diagnosticTest)
        test.diagnosticTest=true
        test.warmup=test.now-7
        test.update()
        precondition(test.issue == .opening && !test.report.invalidated)
        test.read(eye(Calibration.path[0]))
        precondition(test.started==0)
        test.retryCheck()
        precondition(test.phase == .opening && test.issue==nil && test.progress==0)
        test.phase = .film
        test.checkTracking(at:4.99)
        precondition(test.issue==nil)
        test.elapsed=5
        test.checkTracking(at:test.elapsed)
        precondition(test.issue == .tracking && test.paused)
        test.resumeTest()
        test.checkTracking(at:6)
        precondition(test.issue==nil)
        let gaps=Screening(store:nil)
        gaps.fixture=true
        gaps.consent=true
        gaps.diagnosticTest=true
        gaps.report=Report(id:UUID(),title:"Short gaps",camera:"Test")
        gaps.duration=10
        gaps.phase = .film
        gaps.checkTracking(at:3.2)
        precondition(gaps.issue == .coverage && gaps.paused)
        gaps.resumeTest()
        gaps.checkTracking(at:5.5)
        precondition(gaps.issue==nil && gaps.report.invalidated)
        gaps.stop()
        test.endMovie()
        test.started=test.now-7
        test.update()
        precondition(test.issue == .closing && test.report.complete)
        test.retryCheck()
        precondition(test.phase == .closing && test.started==0 && test.issue==nil)
        test.geometryChanged()
        precondition(test.issue == .geometry && test.report.invalidated)
        test.home()
        precondition(!test.diagnosticTest && test.issue==nil)
        test.phase = .film
        test.checkTracking(at:20)
        precondition(test.issue==nil)
        print("PASS personal test prompts, retry, geometry, guest reset")
        print("PASS held-out calibration, drift, pose bounds, statistics, moment, replay and export")
    }
}
