import Cocoa
import AVFoundation
import Carbon.HIToolbox
final class Listener:NSObject {
    weak var view:Voice?
    var audio=AVAudioEngine(), process:Process?, running=false, text=""; var status="Lumi · 点击开启唤醒" { didSet {view?.toolTip=status} }
    var retries=0, ready=false, activity:NSObjectProtocol?
    func click(){
        if !running {toggle();return}
        if ready,let p=process,p.isRunning {kill(p.processIdentifier,SIGUSR1)}
    }
    var target:pid_t=0, field:AXUIElement?
    let stream=DispatchQueue(label:"Lumi.stream")
    init(_ view:Voice){super.init();self.view=view;view.toolTip=status}
    @objc func toggle(){
        retries=0
        if running {stop();return}
        AVCaptureDevice.requestAccess(for:.audio){ok in DispatchQueue.main.async {
            guard ok else {self.status="请允许 Lumi 使用麦克风";NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!);return}
            if !self.running {self.start()}
        }}
    }
    @objc func quit(){stop();NSApp.terminate(nil)}
    @objc func copyLast(){if !text.isEmpty {let b=NSPasteboard.general;b.clearContents();b.setString(text,forType:.string)}}
    func stop(){
        clearPasteWindow();dictating=false;stopPicking()
        permissionTimer?.invalidate();retry?.invalidate();waiting.removeAll();trusted=nil;dismissHint()
        if running {audio.stop();audio.inputNode.removeTap(onBus:0)}
        if let token=activity {ProcessInfo.processInfo.endActivity(token);activity=nil}
        ready=false;view?.pending=0;running=false;if process?.isRunning == true {process?.terminate()};process=nil;view?.close=view?.now ?? 0;view?.volume=0;status="Lumi · 已暂停，点击恢复"
    }
    func start(){
        let p=Process(),input=Pipe(),output=Pipe(),node=audio.inputNode,fmt=node.outputFormat(forBus:0)
        guard fmt.sampleRate>0,fmt.channelCount>0 else {status="没有可用的麦克风";return}
        p.executableURL=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/QwenDictation/python")
        p.arguments=["-ESB",Bundle.main.path(forResource:"engine",ofType:"py")!,String(fmt.sampleRate)];p.standardInput=input;p.standardOutput=output
        p.terminationHandler={_ in DispatchQueue.main.async {if self.process === p {self.stop();self.status="唤醒引擎已退出，点击重试"
                if self.retries<2 {self.retries+=1;self.start()}}}}
        do {
            try p.run();process=p;running=true;status="正在启动…"
            DispatchQueue.global().async {
                var buf=Data();let h=output.fileHandleForReading
                while true {let d=h.availableData;if d.isEmpty {break};buf.append(d)
                    while let i=buf.firstIndex(of:10){let line=buf[..<i];buf.removeSubrange(...i)
                        if let parts=try? JSONDecoder().decode([String].self,from:line),parts.count==2 {DispatchQueue.main.async{if self.process === p {self.receive(parts[0],parts[1])}}}
                    }
                }
            }
            let gate=DispatchSemaphore(value:10)
            node.installTap(onBus:0,bufferSize:1024,format:fmt){buffer,_ in
                guard let ptr=buffer.floatChannelData?[0],gate.wait(timeout:.now()) == .success else {return}
                let data=Data(bytes:ptr,count:Int(buffer.frameLength)*4)
                self.stream.async {
                    defer {gate.signal()};try? input.fileHandleForWriting.write(contentsOf:data)
                    let peak=data.withUnsafeBytes{$0.bindMemory(to:Float.self).reduce(Float(0)){max($0,abs($1))}}
                    DispatchQueue.main.async {if let v=self.view {v.volume=max(v.volume*0.8,min(1,sqrt(Double(peak)*7)))}}
                }
            }
            try audio.start()
            activity=ProcessInfo.processInfo.beginActivity(options:[.userInitiatedAllowingIdleSystemSleep],reason:"Lumi 本地语音唤醒")
        }catch{stop();status="无法启动麦克风或唤醒引擎"}
    }
    func attr(_ el:AXUIElement,_ key:String)->CFTypeRef? {
        var obj:CFTypeRef?; AXUIElementCopyAttributeValue(el,key as CFString,&obj);return obj
    }
    var trusted:Bool?, busy=false, deadline=Date.distantPast
    var hint:NSPanel?, permissionTimer:Timer?, retry:Timer?
    func log(_ s:String){FileHandle.standardOutput.write(Data((s+"\n").utf8))}
    func show(_ title:String, permission:Bool=false){
        status=title;hint?.orderOut(nil)
        guard let window=view?.window, let screen=window.screen else{return}
        let button=NSButton(title:title,target:self,action:permission ? #selector(access) : #selector(dismissHint))
        button.font = .systemFont(ofSize:12,weight:.medium);button.sizeToFit()
        let w=button.frame.width+12, h=34.0, bounds=screen.visibleFrame
        let x=max(bounds.minX,min(bounds.maxX-w,window.frame.midX-w/2))
        let y=window.frame.maxY+h<bounds.maxY ? window.frame.maxY : window.frame.minY-h
        let box=NSPanel(contentRect:NSMakeRect(x,y,w,h),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        box.isOpaque=false;box.backgroundColor = .clear;box.level = .floating;box.hidesOnDeactivate=false
        box.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary];box.contentView=button;hint=box;box.orderFrontRegardless()
        if !permission {DispatchQueue.main.asyncAfter(deadline:.now()+5){box.orderOut(nil)}}
    }
    @objc func dismissHint(){hint?.orderOut(nil)}
    @objc func access(){
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    func checkTrust(){
        let ok=AXIsProcessTrusted();guard trusted != ok else{return};trusted=ok
        log("Accessibility: \(ok)")
        if !ok {show("点此打开辅助功能 · 添加并开启 Lumi",permission:true)}
        else {dismissHint();status="说 Lumi 或 Hey Lumi 唤醒";if !waiting.isEmpty {show("已授权 · 请回到原输入框");deadline=Date().addingTimeInterval(15);drain()}}
    }
    func focused()->AXUIElement? {
        guard AXIsProcessTrusted(),target>0,NSWorkspace.shared.frontmostApplication?.processIdentifier==target else{return nil}
        let app=AXUIElementCreateApplication(target), system=AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(app,0.25);AXUIElementSetMessagingTimeout(system,0.25)
        for source in [system,app] {
            if let obj=attr(source,kAXFocusedUIElementAttribute),let el=editor(obj){return el}
        }
        return nil
    }
    func editor(_ obj:CFTypeRef)->AXUIElement? {
        guard CFGetTypeID(obj)==AXUIElementGetTypeID() else{return nil}
        let el=obj as! AXUIElement
        var pid:pid_t=0;guard AXUIElementGetPid(el,&pid) == .success,pid==target else{return nil}
        let role=attr(el,kAXRoleAttribute) as? String ?? ""
        let sub=attr(el,kAXSubroleAttribute) as? String ?? ""
        guard !["secure","password"].contains(where:{(role+sub).localizedCaseInsensitiveContains($0)}),attr(el,kAXEnabledAttribute) as? Bool != false else{return nil}
        var writable=DarwinBoolean(false)
        let canInsert=AXUIElementIsAttributeSettable(el,kAXSelectedTextAttribute as CFString,&writable) == .success && writable.boolValue
        let editable=canInsert || attr(el,"AXEditable") as? Bool == true || (role=="AXGroup" && attr(el,kAXSelectedTextRangeAttribute) != nil)
        guard editable || ["AXTextField","AXTextArea","AXComboBox","AXSearchField"].contains(role) else{return nil}
        return el
    }
    func bind(){
        guard target>0,AXIsProcessTrusted() else{return}
        let app=AXUIElementCreateApplication(target);AXUIElementSetMessagingTimeout(app,0.25)
        AXUIElementSetAttributeValue(app,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        AXUIElementSetAttributeValue(app,"AXEnhancedUserInterface" as CFString,kCFBooleanTrue)
        // Do not lock the transient element visible during wake-up.
        field=nil
    }
    // Opaque editors cannot safely revise drafts. Use their own Paste command once per final phrase.
    var pasteWindow:AXUIElement?, focusGuard:Any?
    func clearPasteWindow(){
        pasteWindow=nil
        if let o=focusGuard {NSEvent.removeMonitor(o);focusGuard=nil}
    }
    func frontWindow(_ pid:pid_t)->AXUIElement? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier==pid else{return nil}
        let app=AXUIElementCreateApplication(pid);AXUIElementSetMessagingTimeout(app,0.18)
        if let obj=attr(app,kAXFocusedUIElementAttribute),CFGetTypeID(obj)==AXUIElementGetTypeID(){
            let e=obj as! AXUIElement
            let role=(attr(e,kAXRoleAttribute) as? String ?? "")+(attr(e,kAXSubroleAttribute) as? String ?? "")
            if role.lowercased().contains("secure") || role.lowercased().contains("password") || (selection(e)?.length ?? 0)>0 {return nil}
        }
        guard let obj=attr(app,kAXFocusedWindowAttribute),CFGetTypeID(obj)==AXUIElementGetTypeID() else{return nil}
        return (obj as! AXUIElement)
    }
    func pasteItem(_ pid:pid_t)->AXUIElement? {
        let app=AXUIElementCreateApplication(pid);AXUIElementSetMessagingTimeout(app,0.15)
        guard let bar=attr(app,kAXMenuBarAttribute) else{return nil}
        func children(_ o:CFTypeRef)->[AXUIElement] {
            guard CFGetTypeID(o)==AXUIElementGetTypeID() else{return []}
            return attr(o as! AXUIElement,kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        for edit in children(bar) where ["编辑","編輯","Edit"].contains(attr(edit,kAXTitleAttribute) as? String ?? "") {
            for menu in children(edit) {for item in children(menu) {
                if attr(item,kAXIdentifierAttribute) as? String == "paste:" || ["粘贴","貼上","Paste"].contains(attr(item,kAXTitleAttribute) as? String ?? ""){return item}
            }}
        };return nil
    }
    func bindWeChat()->Bool {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier=="com.tencent.xinWeChat",
              let w=frontWindow(target),pasteItem(target) != nil else{return false}
        clearPasteWindow();pasteWindow=w;stopPicking();dismissHint();status="微信 · 定稿后粘贴";log("WeChat: final paste mode")
        focusGuard=NSEvent.addGlobalMonitorForEvents(matching:.leftMouseDown){[weak self] _ in
            guard let self=self,self.pasteWindow != nil else{return}
            self.clearPasteWindow();self.field=nil
            guard self.dictating || !self.waiting.isEmpty else{return}
            self.startPicking()
            if !self.dictating {self.finishPickingLater()}
        };return true
    }
    var dictating=false
    func pasteOnce(_ value:String,_ pid:pid_t,_ win:AXUIElement,manual:Bool){
        let part=waiting.first
        func valid()->Bool {
            guard let current=self.frontWindow(pid),CFEqual(current,win) else{return false}
            return manual || (self.pasteWindow === win && self.waiting.first === part)
        }
        func missed(){
            if !manual {self.log("Paste unavailable; waiting for click");self.clearPasteWindow();self.startPicking();if !self.dictating {self.finishPickingLater()}}
            self.show("请点输入框 · 右键可粘贴上次听写")
        }
        guard valid(),let restore=stagePaste(value,NSPasteboard.general,validate:valid) else{missed();return}
        let item=pasteItem(pid)
        guard valid() else{restore();missed();return}
        if let item=item,attr(item,kAXEnabledAttribute) as? Bool == true,valid() {
            guard AXUIElementPerformAction(item,kAXPressAction as CFString) == .success else{restore();missed();return}
        } else if manual,let down=CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:true),let up=CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:false) {
            for event in [down,up] {event.flags = .maskCommand;event.postToPid(pid)}
        } else {restore();missed();return}
        if !manual {waiting.removeFirst();if !dictating && waiting.isEmpty {clearPasteWindow()}}
        busy=true;log("Paste requested; no replay");dismissHint()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.38){restore();self.busy=false;self.drain()}
    }
    @objc func pasteLast(){
        guard !busy,!dictating,!text.isEmpty,let pid=NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let win=frontWindow(pid) else{show("请结束听写并点入输入框");return}
        cancelPick();clearPasteWindow();pasteOnce(text,pid,win,manual:true)
    }
    var clickObserver:Any?, expiry:Timer?, awaiting=false, cancelled=false, generation=0, clickSerial=0
    func stopPicking(){
        if let observer=clickObserver {NSEvent.removeMonitor(observer)}
        clickObserver=nil;expiry?.invalidate();expiry=nil;awaiting=false;generation+=1
    }
    @objc func cancelPick(){
        stopPicking();cancelled=true;waiting.removeAll();dismissHint();status="右键可复制上次听写"
    }
    func startPicking(){
        stopPicking();awaiting=true
        let token=generation
        clickObserver=NSEvent.addGlobalMonitorForEvents(matching:.leftMouseUp){[weak self] event in
            guard let self=self,self.generation==token,let point=event.cgEvent?.location else{return}
            self.clickSerial+=1
            self.pick(point,token,self.clickSerial,0)
        }
    }
    func pick(_ point:CGPoint,_ token:Int,_ serial:Int,_ attempt:Int){
        guard awaiting,generation==token,serial==clickSerial,AXIsProcessTrusted(),
              let app=NSWorkspace.shared.frontmostApplication,app.processIdentifier != ProcessInfo.processInfo.processIdentifier else{return}
        if target != app.processIdentifier {target=app.processIdentifier;bind()}
        if let el=focused(),containsClick(el,point),(selection(el)?.length ?? 0)==0 {
            field=el;stopPicking();dismissHint();misses=0;deadline=Date().addingTimeInterval(8)
            status="Lumi · 已定位输入框";log("Bound after click");drain();return
        }
        if attempt==2, focused()==nil,bindWeChat(){deadline=Date().addingTimeInterval(8);drain();return}
        if attempt<5 {DispatchQueue.main.asyncAfter(deadline:.now()+0.09){[weak self] in self?.pick(point,token,serial,attempt+1)}}
    }
    func containsClick(_ el:AXUIElement,_ p:CGPoint)->Bool {
        var hit:AXUIElement?
        AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(p.x),Float(p.y),&hit)
        for _ in 0..<8 {
            guard let node=hit else{break}
            if CFEqual(node,el){return true}
            guard let parent=attr(node,kAXParentAttribute),CFGetTypeID(parent)==AXUIElementGetTypeID() else{break}
            hit=(parent as! AXUIElement)
        }
        var origin=CGPoint.zero,size=CGSize.zero
        guard let o=attr(el,kAXPositionAttribute),let z=attr(el,kAXSizeAttribute),
              CFGetTypeID(o)==AXValueGetTypeID(),CFGetTypeID(z)==AXValueGetTypeID(),
              AXValueGetValue(o as! AXValue,.cgPoint,&origin),AXValueGetValue(z as! AXValue,.cgSize,&size) else{return false}
        return CGRect(origin:origin,size:size).contains(p)
    }
    func finishPickingLater(){
        guard awaiting else{return}
        if waiting.isEmpty {stopPicking();return}
        show("已暂存 · 60 秒内点输入框补写")
        expiry=Timer.scheduledTimer(withTimeInterval:60,repeats:false){[weak self] _ in self?.cancelPick()}
    }
    final class Phrase {
        var current="",sent="",final=false,anchor:Int?,failures=0,blocked=false,retryValue=""
    }
    var waiting=[Phrase](), committed=""
    func selection(_ el:AXUIElement)->CFRange? {
        guard let raw=attr(el,kAXSelectedTextRangeAttribute),CFGetTypeID(raw)==AXValueGetTypeID() else{return nil}
        var r=CFRange();guard AXValueGetValue(raw as! AXValue,.cfRange,&r),r.location>=0 else{return nil};return r
    }
    func rangeValue(_ start:Int,_ count:Int)->AXValue {
        var r=CFRange(location:start,length:count);return AXValueCreate(.cfRange,&r)!
    }
    func read(_ el:AXUIElement,_ start:Int,_ count:Int)->String? {
        var obj:CFTypeRef?
        AXUIElementCopyParameterizedAttributeValue(el,kAXStringForRangeParameterizedAttribute as CFString,rangeValue(start,count),&obj)
        return obj as? String
    }
    var previous="",previousEnd:Int?,windowRef:CFTypeRef?,misses=0
    func remember(_ el:AXUIElement,_ part:Phrase,_ value:String){
        previous=value;previousEnd=part.anchor.map{$0+value.utf16.count}
        windowRef=attr(el,kAXWindowAttribute);part.sent=value
    }
    func sameEditor(_ el:AXUIElement)->Bool {
        guard let bound=field,!CFEqual(bound,el) else{return true}
        // Electron can replace its AX node after paste. Rebind only at the
        // verified end of our own last insertion in the original window.
        guard let win=windowRef,let current=attr(el,kAXWindowAttribute),CFEqual(win,current),
              let end=previousEnd,let c=selection(el),end>=previous.utf16.count,!previous.isEmpty else{return false}
        let start=end-previous.utf16.count
        return matchesDraft(previous,start,c,read(el,start,previous.utf16.count))
    }
    func drain(){
        retry?.invalidate()
        guard !busy,!awaiting,!cancelled,AXIsProcessTrusted(),!IsSecureEventInputEnabled() else{return}
        while let first=waiting.first,first.final && (first.blocked || first.current==first.sent) {waiting.removeFirst()}
        guard let part=waiting.first,!part.blocked,part.current != part.sent,part.final || part.current != part.retryValue else{return}
        guard Date()<deadline else{part.blocked=true;misses=0;show("请回到原输入框 · 右键可复制本次听写");log("Delivery timeout");return}
        if let win=pasteWindow {
            if part.final {pasteOnce(part.current,target,win,manual:false)}
            return
        }
        let candidate=focused()
        guard let el=candidate,sameEditor(el) else{
            if misses==0 {log(NSWorkspace.shared.frontmostApplication?.processIdentifier != target ? "Application changed" : (candidate==nil ? "No editable focus" : "Editor changed"))}
            misses+=1
            if misses==5 {show("请点回原输入框 · 正在重试")}
            retry=Timer.scheduledTimer(withTimeInterval:0.12,repeats:false){[weak self] _ in self?.drain()};return
        }
        if misses>0 {dismissHint();misses=0}
        field=el
        let caret=selection(el),old=part.sent,value=part.current
        if old.isEmpty,let c=caret {part.anchor=c.location}
        if old.isEmpty && !part.final {
            // Editors without verifiable selection support get one final paste.
            var writable=DarwinBoolean(false)
            guard let c=caret,c.length==0,
                  AXUIElementIsAttributeSettable(el,kAXSelectedTextRangeAttribute as CFString,&writable) == .success,writable.boolValue,
                  read(el,c.location,0)=="" else {log("Buffered draft");return}
            part.anchor=c.location
        }
        let edit=TailEdit(old,value)
        let start=(part.anchor ?? 0)+edit.prefix
        let end=start+edit.remove
        func active()->Bool { self.waiting.first === part && self.focused().map{CFEqual($0,el)} == true }
        func unchanged()->Bool {
            guard !old.isEmpty else{return true}
            guard let a=part.anchor else{return false}
            return self.read(el,a,old.utf16.count)?.utf16.elementsEqual(old.utf16)==true
        }
        func selected()->Bool {
            guard active(),let c=self.selection(el) else{return false}
            return c.location==start && c.length==edit.remove && unchanged()
        }
        func releaseSelection(){
            if edit.remove>0 && selected(){
                AXUIElementSetAttributeValue(el,kAXSelectedTextRangeAttribute as CFString,self.rangeValue(end,0))
            }
        }
        func failed(_ why:String){
            releaseSelection();self.busy=false
            guard self.waiting.first === part else{self.drain();return}
            part.failures+=1;self.log("Retry: "+why)
            if part.failures>=3 {
                if !part.final && active() && unchanged() && !old.isEmpty {
                    part.retryValue=part.current;part.failures=0
                } else {part.blocked=true;self.show(old.isEmpty ? "未能输入 · 右键可复制听写" : "本句未能更新 · 右键可复制完整听写")}
            }
            self.retry=Timer.scheduledTimer(withTimeInterval:0.14,repeats:false){[weak self] _ in self?.drain()}
        }
        func accepted(){
            if self.waiting.first === part {
                part.failures=0;self.remember(el,part,value);self.log(old.isEmpty ? "Inserted" : "Revised tail")
            }
            self.busy=false;self.drain()
        }
        func verify(_ attempt:Int){
            guard self.waiting.first === part else{self.busy=false;self.drain();return}
            guard let a=part.anchor else{accepted();return}
            if active(),let c=self.selection(el),matchesDraft(value,a,c,self.read(el,a,value.utf16.count)) {accepted();return}
            if attempt<6 {DispatchQueue.main.asyncAfter(deadline:.now()+0.055){verify(attempt+1)};return}
            // Never send an ambiguous paste twice. Only retry a confirmed unchanged draft.
            if !old.isEmpty && active() && unchanged(),let c=self.selection(el),
               (c.location==end && c.length==0 || selected()) {failed("unchanged after paste");return}
            releaseSelection();part.blocked=true;self.busy=false;self.log("Unverified insertion; no replay");self.show("无法确认本句 · 右键可复制完整听写");self.drain()
        }
        func readyToWrite()->Bool {
            guard active() else{return false}
            if !old.isEmpty {return selected()}
            if let initial=caret,let c=self.selection(el){return initial.length==0 && c.length==0 && initial.location==c.location}
            return caret==nil && part.final
        }
        func write(){
            guard readyToWrite() else{failed("focus or selection");return}
            let electron=NSWorkspace.shared.frontmostApplication?.bundleURL?.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
            let web=electron.map{FileManager.default.fileExists(atPath:$0.path)} == true || self.attr(el,"AXDOMIdentifier") != nil
            var writable=DarwinBoolean(false)
            if (!web || edit.insert.isEmpty),AXUIElementIsAttributeSettable(el,kAXSelectedTextAttribute as CFString,&writable) == .success,writable.boolValue,
               AXUIElementSetAttributeValue(el,kAXSelectedTextAttribute as CFString,edit.insert as CFString) == .success {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.04){verify(0)};return
            }
            guard !edit.insert.isEmpty else{failed("empty correction");return}
            if let down=CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:true),
               let up=CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:false),
               let restore=stagePaste(edit.insert,NSPasteboard.general,validate:readyToWrite) {
                guard readyToWrite() else{restore();failed("selection moved");return}
                for event in [down,up] {event.flags = .maskCommand;event.postToPid(self.target)}
                DispatchQueue.main.asyncAfter(deadline:.now()+0.24){restore();verify(0)}
                return
            }
            // A clipboard owner can offer private, invalid or promised formats.
            // Leave those untouched. Never replay input after any event has gone out.
            guard readyToWrite(),let events=unicodeEvents(edit.insert) else{failed("direct input unavailable");return}
            self.log("Direct Unicode input")
            for pair in events {
                guard active() else{break}
                pair.0.postToPid(self.target);pair.1.postToPid(self.target)
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.12){verify(0)}
        }
        func awaitSelection(_ attempt:Int){
            if selected(){write();return}
            guard attempt<8,active() else{failed("selection timeout");return}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.032){awaitSelection(attempt+1)}
        }
        busy=true
        if old.isEmpty {write();return}
        guard active(),unchanged(),let c=selection(el),c.location==end,c.length==0 else{failed("draft moved");return}
        if edit.remove==0 {write();return}
        guard AXUIElementSetAttributeValue(el,kAXSelectedTextRangeAttribute as CFString,rangeValue(start,edit.remove)) == .success else{failed("selection unavailable");return}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.035){awaitSelection(0)}
    }
    func receive(_ kind:String,_ value:String){
        switch kind {
        case "ready":
            ready=true;checkTrust()
            permissionTimer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self] _ in self?.checkTrust()}
        case "wake":
            clearPasteWindow();dictating=true;stopPicking();cancelled=false;previous="";previousEnd=nil;windowRef=nil;misses=0
            view?.respond();retry?.invalidate();waiting.removeAll();committed="";text="";target=NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0;field=nil;checkTrust()
            if trusted==true {dismissHint();status="Lumi · 正在听写";bind();field=focused()}
            if (field==nil && !(trusted==true && bindWeChat())) || (field.flatMap{selection($0)}?.length ?? 0)>0 {field=nil;startPicking()}
        case "speech":view?.heard=true
        case "decoding":view?.heard=true;view?.pending += 1
        case "decoded":if let v=view {v.pending=max(0,v.pending-1)}
        case "idle":if value=="explicit" {view?.acknowledgeStop()}
        case "seal":
            if let last=waiting.last,!last.final {last.final=true;committed=text;drain()}
        case "draft","text":
            if awaiting && waiting.isEmpty && trusted==true {show("正在听写 · 点输入框即可补写")}
            if waiting.last?.final != false {waiting.append(Phrase())}
            let part=waiting.last!;part.current=value;part.final=kind=="text"
            text=committed+value;if part.final {committed=text}
            if misses==0 {deadline=Date().addingTimeInterval(5)};checkTrust();drain()
        case "end":dictating=false;if waiting.isEmpty {clearPasteWindow()};finishPickingLater();view?.close=view?.now ?? 0;if waiting.isEmpty && trusted==true {status="说 Lumi 或 Hey Lumi 唤醒"}
        case "error":show("本地转写失败")
        default:break
        }
    }
}

// Restore all ordinary clipboard representations, but never overwrite a newer copy.
func stagePaste(_ value:String,_ board:NSPasteboard,validate:()->Bool)->(()->Void)? {
    let initial=board.changeCount
    var saved=[NSPasteboardItem](),bytes=0
    let items=board.pasteboardItems ?? []
    guard !items.isEmpty || (board.types ?? []).isEmpty else{return nil}
    for item in items {
        if item.types.contains(where:{!portableType($0.rawValue)}) {return nil}
    }
    for item in items {
        let copy=NSPasteboardItem()
        for type in item.types {
            guard !type.rawValue.contains("Concealed"),let data=item.data(forType:type) else{return nil}
            bytes+=data.count;guard bytes<=32*1024*1024,copy.setData(data,forType:type) else{return nil}
        }
        saved.append(copy)
    }
    guard validate(),initial==board.changeCount else{return nil}
    board.clearContents();let ok=board.setString(value,forType:.string);let stamp=board.changeCount
    let restore:()->Void={if board.changeCount==stamp {board.clearContents();if !saved.isEmpty {board.writeObjects(saved)}}}
    if !ok {restore();return nil};return restore
}

func matchesDraft(_ old:String,_ start:Int,_ selection:CFRange,_ actual:String?)->Bool {
    selection.length==0 && selection.location==start+old.utf16.count && actual?.utf16.elementsEqual(old.utf16)==true
}

struct TailEdit {
    let prefix:Int,remove:Int,insert:String
    init(_ old:String,_ next:String){
        var shared=0
        for (a,b) in zip(old,next) {
            guard String(a).utf16.elementsEqual(String(b).utf16) else{break}
            shared+=1
        }
        prefix=old.prefix(shared).utf16.count
        remove=old.utf16.count-prefix
        insert=String(next.dropFirst(shared))
    }
}

func portableType(_ name:String)->Bool {
    !name.contains("Concealed") && !name.contains("Transient") && !name.contains("com.trolltech.anymime") && !name.contains(where:{$0.isWhitespace})
}
func unicodeEvents(_ text:String)->[(CGEvent,CGEvent)]? {
    var chunks=[[UniChar]](),buffer=[UniChar]()
    for ch in text {
        let units=Array(String(ch).utf16)
        guard units.count<=16 else{return nil}
        if buffer.count+units.count>16 {chunks.append(buffer);buffer=[]}
        buffer+=units
    }
    if !buffer.isEmpty {chunks.append(buffer)}
    var events=[(CGEvent,CGEvent)]()
    for chunk in chunks {
        guard let down=CGEvent(keyboardEventSource:nil,virtualKey:0,keyDown:true),
              let up=CGEvent(keyboardEventSource:nil,virtualKey:0,keyDown:false) else{return nil}
        down.flags=[];up.flags=[]
        down.keyboardSetUnicodeString(stringLength:chunk.count,unicodeString:chunk)
        up.keyboardSetUnicodeString(stringLength:chunk.count,unicodeString:chunk)
        events.append((down,up))
    }
    return events.isEmpty ? nil : events
}
