import Cocoa
import AVFoundation
func smooth(_ x:Double)->Double {let u=min(1,max(0,x));return u*u*(3-2*u)}
final class Voice:NSView {
    let colors=[0x6BB1AD,0xA7BCBD,0xEDECDB,0xE5A9A9,0xE6748E].map { c in
        NSColor(srgbRed:Double(c>>16)/255,green:Double((c>>8)&255)/255,blue:Double(c&255)/255,alpha:1)
    }
    var now:Double {ProcessInfo.processInfo.systemUptime}
    var wake = -100.0, close = -100.0, volume=0.0
    var timer:Timer?, fast=false
    var origin=NSPoint.zero, down=NSPoint.zero, moved=false
    let defaultSound=NSSound(contentsOf:Bundle.main.url(forResource:"lumi",withExtension:"aiff")!,byReference:false)
    var sound:NSSound?
    let cueURL=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/QwenDictation/Lumi.wav")
    var listener:Listener!
    func animate(_ active:Bool) {
        timer?.invalidate();fast=active
        let t=Timer(timeInterval:active ? 1/60.0 : 1/24.0,repeats:true){[weak self] _ in
            guard let self=self else {return};self.needsDisplay=true
            if self.fast && self.pending==0 && self.now>self.close+0.55 {self.animate(false)}
        };RunLoop.main.add(t,forMode:.common);timer=t
    }
    var heard=false
    func acknowledgeStop(){
        let url=cueURL.deletingLastPathComponent().appendingPathComponent("Lumi-stop.wav")
        let source=FileManager.default.fileExists(atPath:url.path) ? url : Bundle.main.url(forResource:"Lumi-stop",withExtension:"wav")
        guard let source=source,let cue=NSSound(contentsOf:source,byReference:false),cue.duration>0,cue.duration<=0.65 else{return}
        sound?.stop();sound=cue;cue.volume=0.52;cue.play()
    }
    func respond(){
        sound?.stop()
        heard=false;bend=0;wake=now;close=Double.infinity;animate(true)
        sound=defaultSound
        if FileManager.default.fileExists(atPath:cueURL.path),let custom=NSSound(contentsOf:cueURL,byReference:false),custom.duration>0,custom.duration<=0.65 {sound=custom}
        sound?.volume=0.6;sound?.play()}
    var pending=0, bend=0.0, lastDraw=0.0
    override func draw(_ rect:NSRect){
        NSColor.clear.setFill();rect.fill(using:.copy)
        let t=now, step=min(0.15,t-lastDraw);lastDraw=t
        if heard {bend=min(1,bend+step/0.58)}
        paint(t,t-wake,t-close,volume)
    }
    func paint(_ t:Double,_ a:Double,_ end:Double,_ power:Double){
        let pulse=0.5+0.5*sin(t*1.72),cx=bounds.midX
        let open=smooth((a-0.18)/0.34)*(1-smooth(end/0.42))
        let hop=a<0.34 ? 8*sin(.pi*min(1,a/0.34)) : 0
        let cy=bounds.midY+hop+2.1*sin(t*2.1)*(1-open)
        if open<1 {
            let r=(9.6+3.4*pulse)*(1-0.72*open),alpha=1-open
            let shape=NSBezierPath(ovalIn:NSMakeRect(cx-r,cy-r,2*r,2*r))
            let rose=NSColor(srgbRed:0.97,green:0.51,blue:0.71,alpha:1)
            let blue=NSColor(srgbRed:0.30,green:0.69,blue:0.84,alpha:1)
            let lilac=NSColor(srgbRed:0.64,green:0.56,blue:0.98,alpha:1)
            NSGradient(colors:[blue.withAlphaComponent(0.25*alpha),NSColor.white.withAlphaComponent(0.025*alpha),rose.withAlphaComponent(0.28*alpha)])!.draw(in:shape,angle:CGFloat(t*65))
            let tint=[blue,colors[0],NSColor.white,lilac,rose,colors[2],blue]
            for i in 0..<60 {
                let phase=Double(i)*6/60,idx=Int(phase),angle=Double(i)*6+t*64
                let arc=NSBezierPath();arc.appendArc(withCenter:NSPoint(x:cx,y:cy),radius:r,startAngle:angle,endAngle:angle+6.7)
                arc.lineWidth=1.25+0.38*sin(phase*2+t);tint[idx].blended(withFraction:phase-Double(idx),of:tint[idx+1])!.withAlphaComponent(alpha*0.95).setStroke();arc.stroke()
            }
            let shine=NSBezierPath();shine.appendArc(withCenter:NSPoint(x:cx,y:cy),radius:r-2,startAngle:103+10*sin(t*2),endAngle:155+10*sin(t*2));shine.lineCapStyle = .round; shine.lineWidth=1.45;NSColor.white.withAlphaComponent(alpha).setStroke();shine.stroke()
            if listener != nil && !listener.running {NSColor.secondaryLabelColor.setFill();for dx in [-2.0,1.0]{NSBezierPath(roundedRect:NSMakeRect(cx+dx,cy-3,1.7,6),xRadius:0.8,yRadius:0.8).fill()}}
        }
        if open<0.01{return}
        let f=smooth(bend)
        for i in 0..<13 {
            let x=Double(i-6),d=abs(x),u=2.6*a+3.8*min(a,0.55)-x*0.72
            let beat=exp(-pow((a-0.46-d*0.035)/0.16,2))
            let wave=0.52+0.48*sin(u+1.6*sin(1.4*a+1.9*min(a,0.55)+x*0.46))
            let energy=min(1,beat*0.8+power*(0.2+0.8*wave)*(0.79+0.21*cos(x*0.5+a*2)))
            let glint=pow(0.5+0.5*cos(x*0.42-t*2.1),3)
            let w=2.4,h=w+open*((1-f)*(1.6+energy*16)+f*(1+glint*2.7+energy*5.5)),warm=min(3.99,0.22+0.39*wave+energy*4.4+f*glint*3.4)
            let k=Int(warm);let color=colors[k].blended(withFraction:warm-Double(k),of:colors[k+1])!
            let angle=x*0.421*f, radius=4.4/max(0.00001,0.421*f)
            let dx=f<0.0001 ? x*4.4 : radius*sin(angle)
            let dy=radius*(1-cos(angle))-10.45*f
            NSGraphicsContext.saveGraphicsState();let tr=NSAffineTransform();tr.translateX(by:cx+dx*open,yBy:cy+dy*open);tr.rotate(byRadians:angle);tr.concat()
            let r=NSMakeRect(-w/2,-h/2,w,h)
            color.withAlphaComponent(open*(0.83+0.17*wave)).setFill();NSBezierPath(roundedRect:r,xRadius:w/2,yRadius:w/2).fill();NSGraphicsContext.restoreGraphicsState()
        }
    }
    override func hitTest(_ point:NSPoint)->NSView? {return super.hitTest(point)}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func mouseDown(with event:NSEvent){down=NSEvent.mouseLocation;origin=window!.frame.origin;moved=false}
    override func mouseDragged(with event:NSEvent){let p=NSEvent.mouseLocation,dx=p.x-down.x,dy=p.y-down.y;if hypot(dx,dy)>3 {moved=true;window?.setFrameOrigin(NSPoint(x:origin.x+dx,y:origin.y+dy))}}
    override func mouseUp(with event:NSEvent){if !moved {listener.click()}else{window?.saveFrame(usingName:"Lumi")}}
    override func rightMouseDown(with event:NSEvent){
        let m=NSMenu();m.addItem(withTitle:listener.status,action:nil,keyEquivalent:"")
        func add(_ title:String,_ sel:Selector){m.addItem(withTitle:title,action:sel,keyEquivalent:"").target=listener}
        add(listener.running ? "暂停监听" : "开启语音唤醒",#selector(Listener.toggle))
        if !AXIsProcessTrusted(){add("允许输入到光标…",#selector(Listener.access))}
        if listener.awaiting {add("取消自动补写",#selector(Listener.cancelPick))}
        if !listener.text.isEmpty {add("粘贴上次听写到当前窗口",#selector(Listener.pasteLast));add("复制上次听写",#selector(Listener.copyLast))}
        add("退出 Lumi",#selector(Listener.quit));NSMenu.popUpContextMenu(m,with:event,for:self)
    }
}
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
let frame=NSRect(x:0,y:0,width:74,height:54)
let panel=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
panel.level = .floating; panel.isOpaque=false; panel.backgroundColor = .clear; panel.hasShadow=false; panel.hidesOnDeactivate=false
panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
let v=Voice(frame:frame);panel.contentView=v
if !panel.setFrameUsingName("Lumi") || !NSScreen.screens.contains(where:{$0.visibleFrame.contains(NSPoint(x:panel.frame.midX,y:panel.frame.midY))}) {
    let s=NSScreen.main!.visibleFrame; panel.setFrameOrigin(NSPoint(x:s.midX-37,y:s.minY+22))
}
if CommandLine.arguments.contains("--preview") {
    let pic=NSImage(size:NSSize(width:380,height:80));pic.lockFocus()
    NSColor(srgbRed:0.99,green:0.98,blue:0.97,alpha:1).setFill();NSRect(x:0,y:0,width:380,height:80).fill()
    for (j,a) in [0.0,0.17,0.49,2.61].enumerated(){NSGraphicsContext.saveGraphicsState();let tr=NSAffineTransform();tr.translateX(by:CGFloat(j*94+12),yBy:13);tr.concat();v.bend=j==3 ? 1 : 0;v.paint(4,a,-1,0.96);NSGraphicsContext.restoreGraphicsState()}
    pic.unlockFocus();try! NSBitmapImageRep(data:pic.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Lumi.png"))
} else { v.listener=Listener(v);panel.orderFrontRegardless();v.animate(false);signal(SIGPIPE,SIG_IGN);v.listener.toggle();app.run() }
