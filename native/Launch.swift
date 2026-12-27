import Foundation
import AVFoundation

@main enum Launch {
    static func main() {
        #if os(macOS)
        if CommandLine.arguments.contains("--verify-package") {
            let done=DispatchSemaphore(value:0)
            var code:Int32=1
            Task { @MainActor in
                code=await PackageVerification.run()
                done.signal()
            }
            while done.wait(timeout:.now()) == .timedOut {RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
            exit(code)
        }
        #endif
        ReverseAngleApp.main()
    }
}

#if os(macOS)
enum PackageVerification {
    struct Failure:Error,CustomStringConvertible {let description:String}
    static func check(_ ok:Bool,_ what:String) throws {
        guard ok else{throw Failure(description:what)}
        print("ok  "+what)
    }
    @MainActor static func run() async -> Int32 {
        let scratch=FileManager.default.temporaryDirectory.appendingPathComponent("reverse-angle-verify-"+UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:scratch)}
        do {
            try await verify(scratch)
            print("PASS package verification")
            return 0
        } catch {
            print("FAIL \(error)")
            return 1
        }
    }
    @MainActor static func verify(_ scratch:URL) async throws {
        let bundle=Bundle.main
        let info=bundle.infoDictionary ?? [:]
        try check(bundle.bundleIdentifier=="com.moandthemonkeys.reverseangle.mac","bundle identifier is com.moandthemonkeys.reverseangle.mac")
        try check(bundle.bundleURL.pathExtension=="app","running from an .app bundle")
        for key in ["NSCameraUsageDescription","NSMicrophoneUsageDescription","NSFaceIDUsageDescription"] {
            try check(!((info[key] as? String) ?? "").isEmpty,"Info.plist carries \(key)")
        }
        try check(!((info["CFBundleShortVersionString"] as? String) ?? "").isEmpty && !((info["CFBundleVersion"] as? String) ?? "").isEmpty,"Info.plist carries version and build")

        guard let movie=bundle.url(forResource:"rehearsal",withExtension:"mp4") else{throw Failure(description:"rehearsal.mp4 bundled")}
        try check(movie.path.hasPrefix(bundle.resourceURL?.path ?? "\u{0}"),"rehearsal.mp4 resolves inside the bundle")
        let asset=AVURLAsset(url:movie)
        let length=try await asset.load(.duration).seconds
        let tracks=try await asset.loadTracks(withMediaType:.video)
        try check(length>1 && !tracks.isEmpty,"rehearsal movie has \(tracks.count) video track and \(Int(length)) seconds")
        let frames=AVAssetImageGenerator(asset:asset)
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = .zero
        let frame=try await frames.image(at:CMTime(seconds:length/2,preferredTimescale:600)).image
        try check(frame.width>0 && frame.height>0,"rehearsal movie decodes a \(frame.width)x\(frame.height) frame")

        let signature=try identity(movie)
        let copy=scratch.appendingPathComponent("source.mp4")
        try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:true)
        try FileManager.default.copyItem(at:movie,to:copy)
        try check(try identity(copy)==signature,"local source identity is stable across a copy")
        let altered=scratch.appendingPathComponent("altered.mp4")
        var bytes=try Data(contentsOf:movie)
        bytes[bytes.count/2] ^= 0xFF
        try bytes.write(to:altered)
        try check(try identity(altered) != signature,"local source identity detects a changed source")

        let player=AVPlayer(playerItem:AVPlayerItem(url:copy))
        player.isMuted=true
        player.volume=0
        let deadline=Date().addingTimeInterval(10)
        while player.currentItem?.status != .readyToPlay && Date()<deadline {try await Task.sleep(for:.milliseconds(50))}
        try check(player.currentItem?.status == .readyToPlay,"muted AVPlayer loads the source without a display")
        let target=CMTime(seconds:min(length-1,length/2),preferredTimescale:600)
        try check(await player.seek(to:target,toleranceBefore:.zero,toleranceAfter:.zero),"AVPlayer seek completes")
        try check(abs(player.currentTime().seconds-target.seconds)<0.1,"AVPlayer lands at \(String(format:"%.2f",target.seconds)) seconds")
        player.replaceCurrentItem(with:nil)

        let root=scratch.appendingPathComponent("store")
        let store=SessionStore(root:root)
        let run=Screening(store:store)
        try check(run.history.isEmpty && store.ids().isEmpty,"first use starts with no history")
        let declined=Screening(store:store)
        declined.source=copy
        declined.report=Report(id:UUID(),title:copy.lastPathComponent,camera:"Off")
        declined.duration=10
        declined.player.isMuted=true
        try declined.record()
        declined.phase = .film
        declined.elapsed=10
        declined.endMovie()
        try check(declined.phase == .done && declined.receipt.isEmpty && !declined.saving,"declined guest ends with no save claim")
        try check(store.ids().isEmpty && SessionStore(root:root).reports().isEmpty,"declined guest leaves no session folder, journal or history")
        declined.player.replaceCurrentItem(with:nil)
        run.consent=true
        run.source=copy
        run.report=Report(id:UUID(),title:copy.lastPathComponent,camera:"Off")
        run.report.signature=signature
        run.duration=10
        run.player.isMuted=true
        run.studyCode="VERIFY";run.cutCode="C";run.siteCode="L";run.participantCode="P"
        try run.record()
        let id=run.report.id
        run.phase = .film
        run.elapsed=10
        run.endMovie()
        try check(run.phase == .done,"guest film end finishes the session")
        let sealDeadline=Date().addingTimeInterval(20)
        while !run.receipt.hasPrefix("Saved and verified") && Date()<sealDeadline {try await Task.sleep(for:.milliseconds(50))}
        try check(run.receipt.hasPrefix("Saved and verified"),"guest end auto-seals and verifies (\(run.receipt))")
        let layout=store.layout(id)
        try check(try layout.load().stage == .complete,"manifest stage is complete")
        let reopened=SessionStore(root:root)
        guard let receipt=reopened.layout(id).stored() else{throw Failure(description:"receipt reopens from disk")}
        try check(receipt.damaged.isEmpty,"reopened receipt reports no damage")
        let saved=try reopened.load(id)
        try check(saved.id==id && saved.signature==signature && saved.complete,"reopened report keeps id, source identity and completion")
        try check(reopened.reports().map(\.id)==[id],"reopened history lists exactly the verified session")
        run.player.replaceCurrentItem(with:nil)
        try await studio(scratch.appendingPathComponent("studio"))
    }
    @MainActor static func settle(_ seconds:Double,until done:()->Bool) async throws {
        let deadline=Date().addingTimeInterval(seconds)
        while !done() && Date()<deadline {try await Task.sleep(for:.milliseconds(50))}
    }
    @MainActor static func studio(_ scratch:URL) async throws {
        let room=SampleRoom(home:scratch)
        room.enter()
        try await settle(90){room.studio != nil || room.problem != nil}
        guard let sample=room.studio else{throw Failure(description:"the sample study opens: \(room.problem ?? "timed out")")}
        await sample.settled()
        try await settle(60){sample.scenes.table != nil && !sample.testing && sample.duration>0}
        try check(sample.summary?.sessions==28 && sample.damage.isEmpty,"the sample study opens with 28 invented viewers of its full cut")
        let moments=sample.reactions?.moments ?? []
        try check(moments.contains{$0.sentence.hasPrefix("28 of 28 viewers changed mouth position")},"the studio finds \(moments.count) moments viewers moved together")
        try check(sample.scenes.shots?.starts.count==SampleStudy.shotStarts.count && sample.scenes.scenes.title(at:Double(moments[0].start))=="The joke","the studio finds \(sample.scenes.shots?.starts.count ?? 0) shots and names the scene of the first moment")
        room.leave()

        let folder=scratch.appendingPathComponent("kept"),film=scratch.appendingPathComponent("Sample film.mp4")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let file=try SampleStudy.library(in:folder,film:film).file
        for round in 0..<2 {
            let studio=Studio(file:file)
            await studio.settled()
            studio.open(film)
            try await settle(20){studio.timing != nil && studio.duration>0}
            if round==0 {
                studio.use(FilmClock(rate:FrameRate(24),starting:"01:00:00:00",drop:false))
                studio.seek(58)
                try check(studio.note("Hold before the next line",.keep),"a note saves at \(studio.clock.code(at:58))")
            } else {
                try check(studio.notes.map(\.text)==["Hold before the next line"] && studio.clock.code(at:58)=="01:00:58:00","the note and the film's timecode survive reopening")
                for target in EditTarget.allCases {try check(studio.export(target,moments:false).first?.text.contains("Hold before the next line")==true,"the note exports for \(target.rawValue)")}
            }
            studio.close()
        }
    }
}
#endif
