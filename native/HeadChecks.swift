import Foundation
import AVFoundation
import simd

// The whole head, both eyes and the film's place on the glass survive a session, and together they lead back to the light
// the viewer looked at, however the head is held. The viewer is invented.
@main enum HeadChecks {
    static let clip=URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("rehearsal.mp4")
    static func check(_ ok:Bool,_ label:String) {
        print((ok ? "ok  ":"BAD ")+label)
        precondition(ok,label)
    }
    // Degrees: yaw to the side, pitch up, roll towards a shoulder. Metres from the camera.
    struct Pose {var x=0.0,y=0.06,z = -0.58,yaw=0.0,pitch=0.0,roll=0.0}
    static func turn(_ p:Pose)->simd_quatf {
        func about(_ degrees:Double,_ axis:SIMD3<Float>)->simd_quatf {simd_quatf(angle:Float(degrees * .pi/180),axis:axis)}
        return about(p.yaw,[0,1,0])*about(-p.pitch,[1,0,0])*about(p.roll,[0,0,1])
    }
    static func matrix(_ q:simd_quatf,_ t:SIMD3<Float>)->simd_float4x4 {
        var m=simd_float4x4(q);m.columns.3=SIMD4(t,1);return m
    }
    // An invented viewer who holds the head like this and looks at this spot on the glass, as ARKit would hand it over.
    static func matrices(_ p:Pose,at spot:SIMD2<Double>)->(head:simd_float4x4,left:simd_float4x4,right:simd_float4x4) {
        let q=turn(p),head=matrix(q,[Float(p.x),Float(p.y),Float(p.z)])
        func eye(_ side:Float)->simd_float4x4 {
            let centre=SIMD3<Float>(side*0.0315,0.026,0.027)
            let world=head*SIMD4(centre,1),aim=simd_normalize(SIMD3(Float(spot.x),Float(spot.y),0)-SIMD3(world.x,world.y,world.z))
            return matrix(simd_quatf(from:[0,0,1],to:q.inverse.act(aim)),centre)
        }
        return (head,eye(1),eye(-1))
    }
    static func frame(_ p:Pose,at spot:SIMD2<Double>)->HeadFrame {
        let m=matrices(p,at:spot)
        return HeadFrame(head:m.head,left:m.left,right:m.right,target:[0.01,0.02,0.5],leftShapes:[0.1,0.2,0.3,0.4,0.5,0.6,0.7],
            rightShapes:[0.7,0.6,0.5,0.4,0.3,0.2,0.1],down:[0,-0.94,-0.34],lens:[1280,1280,720,540],light:420)
    }
    // The six numbers the app has always saved, worked out from ARKit's own matrices as the camera does.
    static func six(_ p:Pose,at spot:SIMD2<Double>)->[Double] {
        let m=matrices(p,at:spot),left=m.head*m.left,right=m.head*m.right
        let eye=(left.columns.3+right.columns.3)*0.5,ray=(left.columns.2+right.columns.2)*0.5,hit=eye-ray*(eye.z/ray.z)
        return [hit.x,hit.y,m.head.columns.2.x,m.head.columns.2.y,eye.x,eye.y].map(Double.init)
    }
    static func reading(_ p:Pose,at spot:SIMD2<Double>,clock:Double)->Reading {
        Reading(features:six(p,at:spot),depth:0.58,closed:false,mouth:0.1,brow:0.1,clock:clock,head:frame(p,at:spot))
    }
    // From a saved head alone: where a line of sight meets the glass.
    static func meets(_ h:HeadFrame,_ eye:HeadFrame.Eye)->SIMD2<Double> {
        let from=h.place+h.turn.act(eye.centre),ray=h.turn.act(eye.sight),hit=from-ray*(from.z/ray.z)
        return SIMD2(Double(hit.x),Double(hit.y))
    }
    static func roll(_ h:HeadFrame)->Double {
        let across=h.turn.act([1,0,0]),up=h.turn.act([0,1,0])
        return atan2(Double(across.y),Double(up.y))*180 / .pi
    }
    static let poses=[Pose(),Pose(x:-0.10,yaw:-18,pitch:6,roll:17),Pose(x:0.09,y:0.02,z:-0.71,yaw:20,pitch:-8,roll:-12),Pose(y:0.11,z:-0.46,pitch:14)]
    // A 12.9 inch iPad Pro on its side, camera at the viewer's left, a 16:9 film across the whole width.
    static func glass(clock:Double=1,window:CGRect=CGRect(x:0,y:0,width:1366,height:1024))->ScreenPlace {
        ScreenPlace(clock:clock,device:"Invented",screen:CGSize(width:1366,height:1024),window:window,film:rect(window.size,16.0/9),
            scale:2*0.0254/264,middle:SIMD2(0.1314,0))
    }

    static func saved() throws {
        for p in poses {
            let h=frame(p,at:[0.2,0.05]),back=HeadFrame(packed:h.packed)
            check(back==h && h.packed.count==176,"a head comes back exactly as it was measured")
        }
        check(HeadFrame(packed:Data(count:175))==nil,"a cut record is refused, not guessed")
        var longer=poses.map{frame($0,at:[0.2,0.05])}[1].packed
        longer.append(Data(count:8))
        check(HeadFrame(packed:longer)==frame(poses[1],at:[0.2,0.05]),"numbers added later do not disturb the ones before them")
        for p in poses.prefix(1)+[Pose(roll:17),Pose(roll:-12)] {
            check(abs(roll(frame(p,at:[0.2,0.05]))-p.roll)<0.01,"a head tilted \(p.roll) degrees is saved as tilted")
        }
        // The two eyes are averaged as plain vectors, which moves the meeting point by a hair when the head tilts.
        let apart=zip(six(Pose(roll:17),at:[0.2,0.05]).prefix(4),six(Pose(),at:[0.2,0.05]).prefix(4)).map{abs($0-$1)}.max()!
        check(apart<0.0005,String(format:"the six older numbers put face and gaze within %.2f mm of each other upright and tilted 17 degrees, so they cannot show a tilt",apart*1000))
    }
    static func finds() {
        let g=glass()
        check(simd_length(g.spot(Point(x:0.5,y:0.5))-SIMD2(0.1314,0))<1e-9,"the middle of the film is the middle of the glass")
        check(abs(g.spot(Point(x:1,y:0)).x-g.spot(Point(x:0,y:0)).x-0.2629)<0.0002 && abs(g.spot(Point(x:0,y:0)).y-0.0739)<0.0002,"the film measures 263 by 148 mm on this iPad")
        let half=glass(window:CGRect(x:683,y:0,width:683,height:1024)).spot(Point(x:0.5,y:0.5))
        check(abs(half.x-0.1314-0.0657)<0.0002 && abs(half.y)<1e-9,"a window on the right half moves the film with it")
        check(!glass(clock:9).moved(from:g) && glass(window:CGRect(x:10,y:0,width:1356,height:1024)).moved(from:g) && g.moved(from:nil),"only a real change counts as a change")
        var worst=0.0,apart=0.0
        for p in poses {
            for light in Calibration.path {
                let spot=g.spot(light),h=HeadFrame(packed:frame(p,at:spot).packed)!,old=six(p,at:spot)
                worst=max(worst,simd_length(meets(h,h.left)-spot),simd_length(meets(h,h.right)-spot))
                let both=meets(h,HeadFrame.Eye(centre:(h.left.centre+h.right.centre)/2,sight:(h.left.sight+h.right.sight)/2))
                apart=max(apart,simd_length(both-SIMD2(old[0],old[1])))
            }
        }
        check(worst<0.0001,String(format:"from the saved head, eyes and glass, each eye leads to its light within %.3f mm in all four postures",worst*1000))
        check(apart<0.00001,"and the older numbers can be worked out from the saved head, so old and new can be compared")
    }

    @MainActor static func screening(_ store:SessionStore) throws -> Screening {
        let run=Screening(store:store)
        run.consent=true;run.source=clip;run.duration=24;run.player.isMuted=true
        run.report=Report(id:UUID(),title:clip.lastPathComponent,camera:"Synthetic")
        run.report.signature=try identity(clip);run.report.aspect=16.0/9
        return run
    }
    @MainActor static func lights(_ run:Screening) {
        run.phase = .opening
        for n in 0..<13 {
            run.started=run.now-Double(n)*Calibration.step-0.05
            for i in 0..<9 {run.read(reading(poses[n%2],at:glass().spot(Calibration.path[n]),clock:run.started+(Double(n)+0.5+Double(i)*0.045)*Calibration.step))}
            run.update()
        }
    }
    static func journal(_ store:SessionStore,_ id:UUID)->(heads:[HeadFrame],lost:[String],lights:[Light],screens:[ScreenPlace],damaged:[String]) {
        let back=store.layout(id).read()
        var heads=[HeadFrame](),lost=[String](),lights=[Light](),screens=[ScreenPlace]()
        for entry in back.entries {
            switch entry {
            case .reading(let r):
                if let head=r.head.flatMap(HeadFrame.init(packed:)) {heads.append(head)}
                if let why=r.lost {lost.append(why)}
            case .light(let l): lights.append(l)
            case .screen(let s): screens.append(s)
            case .anchor,.event,.sample: break
            }
        }
        return (heads,lost,lights,screens,back.damaged)
    }
    @MainActor static func session(_ root:URL) async throws {
        let store=SessionStore(root:root),run=try screening(store)
        var shift=0.0
        run.screenPlace={aspect,clock in
            precondition(abs(aspect-16.0/9)<1e-9,"the film's own shape decides its place")
            return glass(clock:clock,window:CGRect(x:shift,y:0,width:1366-shift,height:1024))
        }
        try run.record()
        let begun=run.now
        lights(run)
        for why in [Lost.face,.tracking,.screen,.faces] {run.read(.lost(why,clock:run.now))}
        run.read(.lost(.eyes,head:frame(poses[1],at:[0.2,0.05]),clock:run.now))
        let lit=run.now
        run.player.replaceCurrentItem(with:AVPlayerItem(url:clip))
        run.play()
        shift=100
        try await settle(run,"the film plays for two seconds"){run.elapsed>2}
        run.finish()
        try await settle(run,"the session is sealed"){run.receipt.hasPrefix("Saved")}
        let back=journal(SessionStore(root:root),run.report.id)
        check(back.lights.map(\.index)==Array(0..<13) && zip(back.lights,Calibration.path).allSatisfy{$0.x==$1.x && $0.y==$1.y},"every light is saved with its place")
        check(back.lights.allSatisfy{$0.clock>=begun-0.06 && $0.clock<=lit},"and with the time it appeared")
        check(back.screens.count==2,"a picture that stays put is saved once, and once more when it moves")
        check(back.damaged.isEmpty && back.heads.count==13*9+1,"\(back.heads.count) heads come back from a sealed session")
        check(back.heads[9]==frame(poses[1],at:glass().spot(Calibration.path[1])),"and they are the heads that went in")
        check(back.lost==["face","tracking","screen","faces","eyes"],"a missing reading says why: \(back.lost.joined(separator:", "))")
        check(back.heads.last==frame(poses[1],at:[0.2,0.05]),"when only the eyes are lost, the head stays")
        let folder=store.layout(run.report.id).folder,report=try String(contentsOf:folder.appendingPathComponent("report.json"),encoding:.utf8)
        check(!report.contains(back.heads[0].packed.base64EncodedString().prefix(24)) && !report.contains("Invented"),"the report that can be exported holds no head and no screen")
    }
    @MainActor static func settle(_ run:Screening,_ what:String,_ done:()->Bool) async throws {
        let deadline=run.now+20
        while !done() && run.now<deadline {run.update();try await Task.sleep(for:.milliseconds(30))}
        check(done(),what)
    }
    @MainActor static func killed(_ root:URL) throws {
        let store=SessionStore(root:root),run=try screening(store)
        run.screenPlace={_,clock in glass(clock:clock)}
        try run.record()
        lights(run)
        run.recorder?.flush()
        let relaunch=SessionStore(root:root)
        relaunch.prepare()
        let back=journal(relaunch,run.report.id)
        check(back.heads.count==13*9 && back.lights.count==13 && back.screens.count==1 && back.damaged.isEmpty,"a killed app keeps the heads, lights and screen it had written")
    }
    static func older() throws {
        let line=#"{"reading":{"_0":{"tracked":true,"mouth":0.1,"closed":false,"depth":0.58,"features":[0.012,-0.034,0.05,0.12,0.013,0.061],"brow":0.1,"clock":100}}}"#
        guard case .reading(let r)=try JSONDecoder().decode(Entry.self,from:Data(line.utf8)) else{preconditionFailure("an old reading opens")}
        check(r.head==nil && r.lost==nil && r.features.count==6 && r.clock==100,"a reading from an older session opens, and its head is unknown")
    }
    static func size() throws {
        var bytes=0
        for i in 0..<30 {
            let t=Double(i)/30+45_427.987154207,p=poses[i%4],r=reading(p,at:glass().spot(Calibration.path[i%13]),clock:t)
            bytes+=try JSONEncoder().encode(Entry.reading(Raw(r))).count+1
            bytes+=try JSONEncoder().encode(Entry.sample(Sample(t:t,point:Point(x:r.features[0],y:r.features[1]),mouth:0.014603465795516968,brow:0.26650798320770264,yaw:r.features[2],pitch:r.features[3]))).count+1
        }
        check(Double(bytes)<StorageBudget.measurementRate,"a second of measurements takes \(bytes) bytes and the storage check counts on \(Int(StorageBudget.measurementRate))")
    }

    @MainActor static func main() async throws {
        setvbuf(stdout,nil,_IONBF,0)
        let scratch=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        try saved()
        finds()
        try older()
        try size()
        try killed(scratch.appendingPathComponent("killed"))
        try await session(scratch.appendingPathComponent("session"))
        print("HEAD_OK")
    }
}
