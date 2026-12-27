#if os(iOS)
import SwiftUI
import WebKit
import AVFoundation

@MainActor final class FrameRoom: NSObject, WKNavigationDelegate {
    let web: WKWebView
    let link: URL
    var asset=""
    var seconds=0.0
    var aspect=16.0/9
    var picture=CGRect.zero
    var clock=0.0
    var observed=0.0
    var playing=false
    var ready=false
    var locked=false
    var watching=false
    var busy=false
    var lastSeen=0.0
    var redirected=false
    var lastTick=0.0
    var failure:((String)->Void)?
    var changed:(()->Void)?
    var ended:(()->Void)?
    var timer:Timer?
    var now:Double {ProcessInfo.processInfo.systemUptime}
    static func allowed(_ u:URL)->Bool {
        guard u.scheme=="https",let h=u.host?.lowercased(),u.user==nil,u.password==nil,u.port==nil else {return false}
        return h=="f.io" || h=="frame.io" || h.hasSuffix(".frame.io")
    }
    init(_ url:URL) {
        link=url
        let c=WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.allowsInlineMediaPlayback=true
        c.allowsPictureInPictureMediaPlayback=false
        c.allowsAirPlayForMediaPlayback=false
        c.mediaTypesRequiringUserActionForPlayback=[]
        c.defaultWebpagePreferences.preferredContentMode = .desktop
        web=WKWebView(frame:.zero,configuration:c)
        super.init()
        web.navigationDelegate=self
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.load(URLRequest(url:url))
        timer=Timer.scheduledTimer(withTimeInterval:0.09,repeats:true){[weak self] _ in MainActor.assumeIsolated{self?.poll()}}
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void){
        if action.targetFrame?.isMainFrame != false {
            guard let u=action.request.url, Self.allowed(u), !locked else {decisionHandler(.cancel);return}
        }
        decisionHandler(.allow)
    }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){failure?("Frame.io closed. Saved available readings.")}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){
        if (error as NSError).code != NSURLErrorCancelled {failure?("Frame.io could not load. Check Wi-Fi.")}
    }
    func close(){
        timer?.invalidate();timer=nil
        web.navigationDelegate=nil
        web.pauseAllMediaPlayback()
        web.stopLoading()
        web.removeFromSuperview()
    }
    static let video = """
    const v=[...document.querySelectorAll('video')].filter(el=>el.getBoundingClientRect().width>300)
       .sort((a,b)=>b.getBoundingClientRect().width-a.getBoundingClientRect().width)[0];
    """
    static let inspect = """
    (() => {
      if(!location.pathname.includes('/view/'))return {folder:!!document.querySelector('[aria-label^="Select asset"]')};
    """ + video + """
      if(!v || !v.videoWidth || !isFinite(v.duration))return {};
      v.playsInline=true;
      const r=v.getBoundingClientRect();
      return {asset:location.pathname, t:v.currentTime, duration:v.duration, ratio:v.videoWidth/v.videoHeight,
        moving:!v.paused && !v.seeking && v.readyState>=2, ended:v.ended,
        x:r.x/innerWidth, y:r.y/innerHeight, w:r.width/innerWidth, h:r.height/innerHeight,
        rate:v.playbackRate};
    })()
    """
    func control(_ command:String) {
        let script="(()=>{"+Self.video+"if(!v)return;"+command+";return true})()"
        web.evaluateJavaScript(script,in:nil,in:.defaultClient){_ in}
    }
    func rewind(){control("v.pause();v.playbackRate=1;v.currentTime=0")}
    static let hideBadge = """
    const badge=document.querySelector('button[data-testid="overlay-play-button"]');
    if(badge && badge.style.display!=='none') badge.style.setProperty('display','none','important');
    """
    func play(){
        watching=true;lastSeen=now;lastTick=now
        control(Self.hideBadge+"v.muted=false;v.playbackRate=1;v.play().catch(()=>{})")
    }
    func pause(){control("v.pause()");playing=false}
    func poll(){
        if locked && now-lastSeen>15 {failure?("Frame.io player unavailable. Partial results saved.");return}
        guard !busy,let url=web.url,Self.allowed(url) else{return}
        busy=true
        let sent=now
        let script=watching ? Self.inspect.replacingOccurrences(of:"v.playsInline=true;",with:Self.hideBadge+"v.playsInline=true;") : Self.inspect
        web.evaluateJavaScript(script,in:nil,in:.defaultClient){ [weak self] response in
            guard let self else{return}
            self.busy=false
            guard case .success(let value)=response,let d=value as? [String:Any] else{return}
            if d["folder"] as? Bool==true && !self.redirected && self.link.path.contains("/view/") && !self.locked {
                self.redirected=true;self.web.load(URLRequest(url:self.link));return
            }
            guard let asset=d["asset"] as? String,let s=d["duration"] as? Double,s>1,
                  let t=d["t"] as? Double,let ratio=d["ratio"] as? Double,
                  let x=d["x"] as? Double,let y=d["y"] as? Double,let w=d["w"] as? Double,let h=d["h"] as? Double,w>0,h>0 else {
                self.playing=false
                if !self.locked && self.ready {self.ready=false;self.changed?()}
                return
            }
            if self.locked && (asset != self.asset || abs(s-self.seconds)>0.2 || abs(self.aspect-ratio)>0.03) {
                self.failure?("Frame.io changed cuts during the session."); return
            }
            self.lastSeen=self.now
            if !self.locked {
                self.asset=asset;self.seconds=s;self.aspect=ratio
                self.picture=CGRect(x:x,y:y,width:w,height:h)
                let was=self.ready
                self.ready = !self.link.path.contains("/view/") || self.link.path==asset
                if was != self.ready {self.changed?()}
            }
            let moving=d["moving"] as? Bool == true
            if self.locked && !self.watching && moving {self.rewind()}
            if self.watching && (t < self.clock-0.6 || (d["rate"] as? Double) != 1) {
                self.failure?("Playback position or speed changed. Captured a partial report.");return
            }
            if t>self.clock+0.001 { self.lastTick=self.now }
            self.observed=(sent+self.now)/2
            self.clock=t
            self.playing=moving && self.now-self.lastTick<0.35
            if self.watching && (d["ended"] as? Bool == true || (t>=s-0.15 && !moving)) {
                self.watching=false;self.ended?()
            }
        }
    }
    func mediaTime(_ stamp:Double)->Double? {
        guard watching,playing,now-observed<0.32,stamp-observed >= -0.3,stamp-observed < 0.3 else{return nil}
        return clock+stamp-observed
    }
}

struct FrameSurface:UIViewRepresentable {
    let room:FrameRoom
    let crop:Bool
    final class Container:UIView {
        weak var page:WKWebView?
        var picture:CGRect?
        override func layoutSubviews(){
            super.layoutSubviews()
            guard let page, bounds.width>0, bounds.height>0 else{return}
            let size=bounds.size
            page.bounds=CGRect(origin:.zero,size:size)
            if let r=picture,r.width>0,r.height>0 {
                let scale=min(1/r.width,1/r.height)
                page.transform=CGAffineTransform(scaleX:scale,y:scale)
                page.center=CGPoint(x:bounds.midX+(0.5-r.midX)*size.width*scale,y:bounds.midY+(0.5-r.midY)*size.height*scale)
                let mask=CAShapeLayer()
                mask.path=CGPath(rect:CGRect(x:bounds.midX-r.width*size.width*scale/2,
                    y:bounds.midY-r.height*size.height*scale/2,width:r.width*size.width*scale,height:r.height*size.height*scale),transform:nil)
                layer.mask=mask
            }else{page.transform = .identity;page.center=CGPoint(x:bounds.midX,y:bounds.midY);layer.mask=nil}
        }
    }
    func makeUIView(context:Context)->Container{
        let v=Container()
        v.clipsToBounds=true
        v.page=room.web
        v.addSubview(room.web)
        return v
    }
    func updateUIView(_ v:Container,context:Context){
        let r=crop ? room.picture:nil
        if v.picture != r {v.picture=r;v.setNeedsLayout()}
        v.isUserInteractionEnabled = !crop
    }
}
#endif
