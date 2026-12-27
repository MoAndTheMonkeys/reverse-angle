import Foundation

@main enum OperatorChecks {
    @MainActor static func main() async throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let store=SessionStore(root:root)
        let senderKeys=DeviceKeys.generate()
        let book=root.appendingPathComponent("sender.book")
        var sender=try Enrollment(role:.sender,keys:senderKeys,book:book)
        let studio=try Enrollment(role:.studio,keys:.generate(),book:root.appendingPathComponent("studio.book"))
        let card=try studio.export(to:root)
        try sender.confirm(sender.inspect(card),code:studio.code)
        try sender.bind(study:"test",destination:studio.id)
        let pairing=PairingDesk(.sender,load:{try Enrollment(role:.sender,keys:senderKeys,book:book)})
        let desk=TransferDesk(pairing:pairing,courier:DeliveryCourier(store:store))
        let run=Screening(store:store)
        run.studyCode="test"
        let view=OperatorView(run:run,desk:desk,close:{})
        for mask in 0..<8 {
            run.consent=mask&1 != 0
            run.recordAudio=mask&2 != 0
            run.recordVideo=mask&4 != 0
            let inputs=run.inputs
            let required=StorageBudget.required(seconds:nil,inputs:inputs)
            if mask==0 {precondition(required==0)}
            if inputs.video {precondition(required>10_000_000_000)}
            if inputs.audio && !inputs.video {precondition(required>1_000_000_000)}
            precondition(view.estimate==required,"Operator estimate differs from start for input mask \(mask)")
        }
        precondition(pairing.enrollment==nil,"Opening the guest app must not access operator keys")
        view.preparePairing()
        precondition(pairing.studio(for:"test")?.id==studio.id,"Paired studio unavailable after restart")
        precondition(pairing.studio(for:"other")==nil)
        precondition(desk.approval==nil,"Folder permission must not persist")
        let report=Report(id:UUID(),title:"Test",camera:"Synthetic")
        let recorder=try store.open(Manifest(id:report.id,video:true,camera:true,header:report))
        let folder=recorder.folder
        let missing=SessionHealth.read(folder)
        precondition(missing.warnings.contains("Video missing"))
        var media=MediaManifest(state:.sealed,streams:[.video],clock:.now())
        media.gaps=[.init(stream:.video,from:20,to:21,samples:3,reason:"encoder busy")]
        media.segments=[.init(stream:.video,index:0,file:"test.mov",first:0,last:10,samples:117,dropped:3,status:.sealed,bytes:120)]
        try media.write(folder)
        let dropped=SessionHealth.read(folder)
        precondition(dropped.droppedFrames==3 && dropped.gaps==1 && dropped.videoFrames==117)
        precondition(!dropped.warnings.isEmpty && !dropped.verified)
        let idle=Screening(store:nil)
        await Preflight.start(idle,lengthOf:{_ in idle.recordVideo=true;return 24})
        precondition(idle.phase == .home && idle.status.contains("changed"),"preflight rejects a different choice before permissions")
        let studioModel=Studio(file:root.appendingPathComponent("catalog.json"))
        let film=URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("rehearsal.mp4")
        studioModel.open(film)
        precondition(studioModel.master != nil && studioModel.player.currentItem != nil)
        studioModel.close()
        studioModel.close()
        precondition(studioModel.master == nil && studioModel.player.currentItem == nil && studioModel.matching == nil)
        print("OPERATOR_OK")
    }
}
