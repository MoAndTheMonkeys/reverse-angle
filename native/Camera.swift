import Foundation
import AVFoundation
#if os(iOS)
import ARKit
import UIKit
#else
import Vision
#endif

final class CaptureWindow {
    private let lock=NSLock()
    private var start:Double?
    func begin(at time:Double=CMClockGetTime(CMClockGetHostTimeClock()).seconds) {
        lock.withLock {start=time}
    }
    func end(){lock.withLock {start=nil}}
    func accepts(_ time:Double)->Bool {
        lock.withLock {time.isFinite && start.map{time >= $0} == true}
    }
}

struct Reading {
    var features: [Double]
    var depth: Double
    var closed: Bool
    var mouth: Double
    var brow: Double
    var tracked = true
    var clock = ProcessInfo.processInfo.systemUptime
    var seat:HeadPlace?
    var head:HeadFrame?
    var lost:Lost?
    var sound:Bool {(features+[depth,mouth,brow,clock]).allSatisfy(\.isFinite) && seat?.sound != false}
    static func lost(_ why:Lost,head:HeadFrame?=nil,clock:Double=ProcessInfo.processInfo.systemUptime)->Reading {
        Reading(features:[],depth:0,closed:false,mouth:0,brow:0,tracked:false,clock:clock,head:head,lost:why)
    }
}

#if os(iOS)
final class Sensor: NSObject, ARSessionDelegate, MediaCapturing {
    static var available: Bool {
        ARFaceTrackingConfiguration.isSupported && AVCaptureDevice.default(.builtInTrueDepthCamera, for:.video, position:.front) != nil
    }
    static let label="TrueDepth · ARKit"
    private let session=ARSession()
    var receive: ((Reading)->Void)?
    var failed: ((String)->Void)?
    private var last=0.0
    private var active=false
    private var lastOrientation:UIInterfaceOrientation?
    var rotated:(()->Void)?
    var glimpse:((CGImage)->Void)?
    // The camera sits on a short edge of iPad Pro models up to 2022 and on a long edge from 2024.
    nonisolated static func longEdge(_ model:String)->Bool {
        guard model.hasPrefix("iPad"),let major=Int(model.dropFirst(4).prefix{$0 != ","}) else{return false}
        return major>=16 && !["iPad16,1","iPad16,2"].contains(model)
    }
    // Middle of the screen from the camera, in metres and in the camera's own landscape axes. iPad Pro screens have 264 pixels per inch.
    private static let middle:SIMD2<Float>={
        let size=UIScreen.main.nativeBounds.size,long=Float(max(size.width,size.height))*pixel,short=Float(min(size.width,size.height))*pixel
        return longEdge(model) ? SIMD2(0,-short/2):SIMD2(long/2,0)
    }()
    private static let pixel:Float=0.0254/264
    private static let model:String={
        var info=utsname();uname(&info)
        return withUnsafeBytes(of:&info.machine){String(decoding:$0.prefix{$0 != 0},as:UTF8.self)}
    }()
    private var centre:SIMD2<Float>?
    // Where the film is on the glass, once the camera has shown which way the device is held.
    func screen(film aspect:Double,at clock:Double)->ScreenPlace? {
        guard let centre,let window=scene?.windows.first(where:\.isKeyWindow) else{return nil}
        let screen=window.screen,frame=window.convert(window.bounds,to:screen.coordinateSpace)
        return ScreenPlace(clock:clock,device:Self.model,screen:screen.bounds.size,window:frame,film:rect(frame.size,aspect),
            scale:Double(screen.nativeScale)*Double(Self.pixel),middle:SIMD2(Double(centre.x),Double(centre.y)))
    }
    private var scene:UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first{$0.activationState == .foregroundActive}
    }
    let tap=MediaTap()
    func start() {
        session.delegateQueue = .main
        session.delegate = self
        active=true;lastOrientation=nil;centre=nil
        let c=ARFaceTrackingConfiguration()
        c.maximumNumberOfTrackedFaces=1
        c.providesAudioData=tap.audio && routeMicrophone()
        session.run(c,options:[.resetTracking,.removeExistingAnchors])
    }
    private func routeMicrophone()->Bool {
        guard AVAudioApplication.shared.recordPermission == .granted else {tap.fail(.audio,"Microphone permission not granted.");return false}
        do {
            let audio=AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord,mode:.videoRecording,options:[.defaultToSpeaker,.allowBluetoothA2DP])
            try audio.setActive(true)
            return true
        } catch {tap.fail(.audio,"Cannot route the microphone: \(error.localizedDescription)");return false}
    }
    func session(_ session:ARSession,didOutputAudioSampleBuffer audioSampleBuffer:CMSampleBuffer){
        if active {tap.append(audioSampleBuffer,.audio)}
    }
    func stop(){ active=false; session.pause();session.delegate=nil }
    func session(_ session:ARSession,didFailWithError error:Error){if active {failed?(error.localizedDescription)}}
    func sessionWasInterrupted(_ session:ARSession){if active {failed?("Camera interrupted")}}
    func session(_ session:ARSession,didUpdate frame:ARFrame){
        guard active,frame.timestamp-last>0.029 else{return}
        last=frame.timestamp
        tap.append(pixels:frame.capturedImage,at:CMTime(seconds:frame.timestamp,preferredTimescale:1_000_000_000))
        guard let orientation=scene?.interfaceOrientation,orientation != .unknown else{receive?(.lost(.screen,clock:frame.timestamp));return}
        if let previous=lastOrientation, previous != orientation {rotated?()}
        lastOrientation=orientation
        let view=frame.camera.viewMatrix(for:orientation),axes=view*frame.camera.transform
        let turn=atan2(axes.columns.0.y,axes.columns.0.x),c=cos(turn),s=sin(turn)
        let centre=SIMD2(c*Self.middle.x-s*Self.middle.y,s*Self.middle.x+c*Self.middle.y)
        self.centre=centre
        if let glimpse {
            let up=SIMD2(centre.x,centre.y+Float(HeadPlace.rise)),place=SIMD2(c*up.x+s*up.y,-s*up.x+c*up.y)/Float(HeadPlace.distance)
            let lens=frame.camera.intrinsics,size=frame.camera.imageResolution
            let x=Double(lens.columns.2.x+lens.columns.0.x*place.x)/size.width,y=Double(lens.columns.2.y-lens.columns.1.y*place.y)/size.height
            let span=Double(lens.columns.0.x)*0.36/HeadPlace.distance/size.width
            // ARKit already mirrors the front camera's picture.
            if let image=Glimpse.draw(frame.capturedImage,centre:CGPoint(x:x,y:y),span:span,turn:Double(turn),mirrored:false) {glimpse(image)}
        }
        guard let a=frame.anchors.compactMap({$0 as? ARFaceAnchor}).first else {receive?(.lost(.face,clock:frame.timestamp));return}
        guard a.isTracked else {receive?(.lost(.tracking,clock:frame.timestamp));return}
        let m=view*a.transform
        func shapes(_ list:[ARFaceAnchor.BlendShapeLocation])->[Float] {list.map{a.blendShapes[$0]?.floatValue ?? .nan}}
        let lens=frame.camera.intrinsics,down=view*SIMD4<Float>(0,-1,0,0)
        let head=HeadFrame(head:m,left:a.leftEyeTransform,right:a.rightEyeTransform,target:a.lookAtPoint,
            leftShapes:shapes([.eyeBlinkLeft,.eyeLookDownLeft,.eyeLookInLeft,.eyeLookOutLeft,.eyeLookUpLeft,.eyeSquintLeft,.eyeWideLeft]),
            rightShapes:shapes([.eyeBlinkRight,.eyeLookDownRight,.eyeLookInRight,.eyeLookOutRight,.eyeLookUpRight,.eyeSquintRight,.eyeWideRight]),
            down:SIMD3(down.x,down.y,down.z),lens:SIMD4(lens.columns.0.x,lens.columns.1.y,lens.columns.2.x,lens.columns.2.y),
            light:frame.lightEstimate.map{Float($0.ambientIntensity)} ?? .nan)
        let left=m*a.leftEyeTransform, right=m*a.rightEyeTransform
        let eye=(left.columns.3+right.columns.3)*0.5
        let ray=(left.columns.2+right.columns.2)*0.5
        let normal=m.columns.2
        guard abs(ray.z)>0.15 else { receive?(.lost(.eyes,head:head,clock:frame.timestamp));return }
        let hit=eye-ray*(eye.z/ray.z)
        func pair(_ l:ARFaceAnchor.BlendShapeLocation,_ r:ARFaceAnchor.BlendShapeLocation)->Double{
            ((a.blendShapes[l]?.doubleValue ?? 0)+(a.blendShapes[r]?.doubleValue ?? 0))/2
        }
        let f=[hit.x,hit.y,normal.x,normal.y,eye.x,eye.y].map{Double($0)}
        receive?(Reading(features:f,depth:Double(abs(eye.z)),closed:pair(.eyeBlinkLeft,.eyeBlinkRight)>0.5,
          mouth:pair(.mouthSmileLeft,.mouthSmileRight),brow:pair(.browDownLeft,.browDownRight),clock:frame.timestamp,
          seat:.measured(eye:(Double(eye.x),Double(eye.y)),depth:Double(abs(eye.z)),normal:(Double(normal.x),Double(normal.y),Double(normal.z)),centre:(Double(centre.x),Double(centre.y))),head:head))
    }
}
#else
final class Sensor:NSObject,AVCaptureVideoDataOutputSampleBufferDelegate,AVCaptureAudioDataOutputSampleBufferDelegate,MediaCapturing {
    static var available: Bool { device != nil }
    static var device: AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera],mediaType:.video,position:.unspecified).devices.first
    }
    static let label="Built-in camera · Vision"
    private let window=CaptureWindow()
    private let queue=DispatchQueue(label:"reverse-angle.face")
    private let session=AVCaptureSession()
    private let listen=DispatchQueue(label:"reverse-angle.audio")
    private var camera:AVCaptureDeviceInput?
    private var microphone:(AVCaptureDeviceInput,AVCaptureAudioDataOutput)?
    let tap=MediaTap()
    var receive: ((Reading)->Void)?
    var failed: ((String)->Void)?
    var glimpse:((CGImage)->Void)? {
        get {look.withLock{shown}}
        set {look.withLock{shown=newValue}}
    }
    private let look=NSLock()
    private var shown:((CGImage)->Void)?
    private var last=0.0
    func start(){
        window.begin()
        let audio=tap.audio
        queue.async { [self] in
            session.beginConfiguration()
            do {
                if camera==nil {
                    guard let device=Sensor.device else {throw CameraError.unavailable}
                    let input=try AVCaptureDeviceInput(device:device)
                    let out=AVCaptureVideoDataOutput()
                    out.alwaysDiscardsLateVideoFrames=true
                    out.setSampleBufferDelegate(self,queue:queue)
                    guard session.canAddInput(input),session.canAddOutput(out) else {throw CameraError.unavailable}
                    session.sessionPreset = .hd1280x720
                    session.addInput(input);session.addOutput(out)
                    camera=input
                }
                hear(audio)
                session.commitConfiguration()
                session.startRunning()
            } catch {
                session.commitConfiguration()
                DispatchQueue.main.async {self.failed?("Cannot open the built-in camera. Check permissions or use playback only.")}
            }
        }
    }
    private func hear(_ on:Bool){
        if !on,let (input,output)=microphone {session.removeInput(input);session.removeOutput(output);microphone=nil}
        guard on,microphone==nil else{return}
        guard AVCaptureDevice.authorizationStatus(for:.audio) == .authorized,let device=AVCaptureDevice.default(for:.audio),
              let input=try? AVCaptureDeviceInput(device:device) else {tap.fail(.audio,"Microphone unavailable or not permitted.");return}
        let output=AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(self,queue:listen)
        guard session.canAddInput(input),session.canAddOutput(output) else {tap.fail(.audio,"Microphone cannot join the camera session.");return}
        session.addInput(input);session.addOutput(output)
        microphone=(input,output)
    }
    enum CameraError:Error {case unavailable}
    func stop(){window.end();queue.async { [self] in if session.isRunning {session.stopRunning()} }}
    func captureOutput(_ output:AVCaptureOutput,didDrop sample:CMSampleBuffer,from connection:AVCaptureConnection){
        guard window.accepts(CMSampleBufferGetPresentationTimeStamp(sample).seconds),output is AVCaptureVideoDataOutput else{return}
        tap.dropped(.video,at:CMSampleBufferGetPresentationTimeStamp(sample).seconds,reason:"capture dropped")
    }
    func captureOutput(_ output:AVCaptureOutput,didOutput sample:CMSampleBuffer,from connection:AVCaptureConnection){
        let pts=CMSampleBufferGetPresentationTimeStamp(sample).seconds
        guard window.accepts(pts) else{return}
        if output is AVCaptureAudioDataOutput {tap.append(sample,.audio);return}
        tap.append(sample,.video)
        let t=ProcessInfo.processInfo.systemUptime
        guard t-last>0.045 else{return}
        last=t
        let host=CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let stamp=pts.isFinite && abs(host-pts)<1 ? t-(host-pts):t
        let r=autoreleasepool{measure(sample,stamp)}
        if let glimpse,let buffer=CMSampleBufferGetImageBuffer(sample),
           let image=Glimpse.draw(buffer,centre:CGPoint(x:0.5,y:0.5),span:0.42,turn:0,mirrored:true) {
            DispatchQueue.main.async {if self.window.accepts(pts) {glimpse(image)}}
        }
        DispatchQueue.main.async {if self.window.accepts(pts) {self.receive?(r)}}
    }
    func measure(_ sample:CMSampleBuffer,_ t:Double)->Reading {
        // Landmarks alone report a yaw and pitch of zero. The rectangle request measures them.
        let find=VNDetectFaceRectanglesRequest(),req=VNDetectFaceLandmarksRequest()
        let image=VNImageRequestHandler(cmSampleBuffer:sample,orientation:.up)
        do {
            try image.perform([find])
            guard find.results?.count==1 else{return .lost(find.results?.isEmpty == false ? .faces:.face,clock:t)}
            req.inputFaceObservations=find.results
            try image.perform([req])
        }catch{return .lost(.tracking,clock:t)}
        guard let pose=find.results?.first,let yaw=pose.yaw?.doubleValue,let pitch=pose.pitch?.doubleValue,
              let a=req.results?.first,let lm=a.landmarks,
              let lip=lm.outerLips?.normalizedPoints,let le=lm.leftEye?.normalizedPoints,
              let re=lm.rightEye?.normalizedPoints, !le.isEmpty,!re.isEmpty,!lip.isEmpty else{return .lost(.tracking,clock:t)}
        func extent(_ points:[CGPoint])->CGRect {
            let xs=points.map(\.x), ys=points.map(\.y)
            return CGRect(x:xs.min()!,y:ys.min()!,width:xs.max()!-xs.min()!,height:ys.max()!-ys.min()!)
        }
        let l=extent(le), r=extent(re), mouth=extent(lip), box=a.boundingBox
        guard min(l.width,r.width)>0.01 else{return .lost(.eyes,clock:t)}
        let shut=(l.height/l.width+r.height/r.width)<0.27
        let lp=lm.leftPupil?.normalizedPoints.first, rp=lm.rightPupil?.normalizedPoints.first
        func offset(_ p:CGPoint?,_ eye:CGRect)->CGPoint{
            guard let p else{return .zero}
            return CGPoint(x:(p.x-eye.midX)/eye.width,y:(p.y-eye.midY)/eye.width)
        }
        let u=offset(lp,l),v=offset(rp,r)
        let f:[Double]=[Double((u.x+v.x)/2),Double((u.y+v.y)/2),yaw,pitch,
                        Double(box.midX),Double(box.midY)]
        let brow=lm.leftEyebrow?.normalizedPoints
        return Reading(features:f,depth:Double(box.width),closed:shut || lp==nil || rp==nil,
            mouth:Double(mouth.width),brow:Double((brow?.first?.y ?? l.midY)-l.midY),clock:t,
            seat:.boxed(midX:Double(box.midX),midY:Double(box.midY),width:Double(box.width),yaw:yaw,pitch:pitch))
    }
}
#endif

struct CaptureInputs:Equatable {
    var measure=false,video=false,audio=false
    var camera:Bool {measure || video}
    var media:Bool {video || audio}
    var any:Bool {camera || audio}
}

final class MediaSession:NSObject,AVCaptureVideoDataOutputSampleBufferDelegate,AVCaptureAudioDataOutputSampleBufferDelegate,MediaCapturing {
    static var cameraDevice:AVCaptureDevice? {
        #if os(iOS)
        AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.front)
        #else
        Sensor.device
        #endif
    }
    static var cameraAvailable:Bool {cameraDevice != nil}
    let tap=MediaTap()
    private let session=AVCaptureSession()
    private let queue=DispatchQueue(label:"reverse-angle.media")
    private let listen=DispatchQueue(label:"reverse-angle.media.audio")
    private let window=CaptureWindow()
    func start(video:Bool,audio:Bool){
        guard video || audio else{return}
        window.begin()
        let routed=audio && routeMicrophone()
        queue.async { [self] in
            session.beginConfiguration()
            session.inputs.forEach{session.removeInput($0)}
            session.outputs.forEach{session.removeOutput($0)}
            if video {attachCamera()}
            if routed {attachMicrophone()}
            session.commitConfiguration()
            if !session.inputs.isEmpty {session.startRunning()}
        }
    }
    private func routeMicrophone()->Bool {
        #if os(iOS)
        guard AVAudioApplication.shared.recordPermission == .granted else {tap.fail(.audio,"Microphone permission not granted.");return false}
        do {
            let audio=AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord,mode:.videoRecording,options:[.defaultToSpeaker,.allowBluetoothA2DP])
            try audio.setActive(true)
            return true
        } catch {tap.fail(.audio,"Cannot route the microphone: \(error.localizedDescription)");return false}
        #else
        return true
        #endif
    }
    private func attachCamera(){
        guard AVCaptureDevice.authorizationStatus(for:.video) == .authorized,let device=Self.cameraDevice,
              let input=try? AVCaptureDeviceInput(device:device) else {tap.fail(.video,"Camera unavailable or not permitted.");return}
        let output=AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames=true
        output.setSampleBufferDelegate(self,queue:queue)
        guard session.canAddInput(input),session.canAddOutput(output) else {tap.fail(.video,"Camera cannot start.");return}
        if session.canSetSessionPreset(.hd1280x720) {session.sessionPreset = .hd1280x720}
        session.addInput(input);session.addOutput(output)
    }
    private func attachMicrophone(){
        guard AVCaptureDevice.authorizationStatus(for:.audio) == .authorized,let device=AVCaptureDevice.default(for:.audio),
              let input=try? AVCaptureDeviceInput(device:device) else {tap.fail(.audio,"Microphone unavailable or not permitted.");return}
        let output=AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(self,queue:listen)
        guard session.canAddInput(input),session.canAddOutput(output) else {tap.fail(.audio,"Microphone cannot start.");return}
        session.addInput(input);session.addOutput(output)
    }
    func stop(){window.end();queue.async { [self] in if session.isRunning {session.stopRunning()} }}
    func captureOutput(_ output:AVCaptureOutput,didDrop sample:CMSampleBuffer,from connection:AVCaptureConnection){
        guard window.accepts(CMSampleBufferGetPresentationTimeStamp(sample).seconds),output is AVCaptureVideoDataOutput else{return}
        tap.dropped(.video,at:CMSampleBufferGetPresentationTimeStamp(sample).seconds,reason:"capture dropped")
    }
    func captureOutput(_ output:AVCaptureOutput,didOutput sample:CMSampleBuffer,from connection:AVCaptureConnection){
        guard window.accepts(CMSampleBufferGetPresentationTimeStamp(sample).seconds) else{return}
        tap.append(sample,output is AVCaptureAudioDataOutput ? .audio:.video)
    }
}
