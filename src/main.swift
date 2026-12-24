import Cocoa
import WebKit
let arguments=CommandLine.arguments
let checking=arguments.contains("--check-ui")
let probe=arguments.contains("--probe")
let env=ProcessInfo.processInfo.environment
let custom=env["CODEX_HOME"].flatMap{$0.isEmpty ? nil:URL(fileURLWithPath:$0)}
if probe {
    let frame=Monitor(custom:custom).scan(Live.detect())
    print("Antigravity",frame.ag,"process checks",frame.available,"sessions",frame.sessions.count,"logs",frame.sessions.filter{$0.hasLog}.count,"states",Dictionary(grouping:frame.sessions,by:{$0.state}).mapValues{$0.count})
    exit(0)
}
class Controller:NSObject,NSApplicationDelegate,WKScriptMessageHandler,NSWindowDelegate,WKNavigationDelegate {
    var window:NSWindow!
    var web:WKWebView!
    var status:NSStatusItem!
    var timer:Timer?
    let monitor=Monitor(custom:custom)
    let queue=DispatchQueue(label:"local.codex.observer",qos:.utility)
    var busy=false, ready=false, pins=false
    var oldFrame=NSRect.zero
    var links=[String:[String:URL]]()
    var previous=Data()
    func applicationDidFinishLaunching(_ notification:Notification) {
        let menu=NSMenu()
        let root=NSMenuItem()
        menu.addItem(root)
        let appMenu=NSMenu()
        appMenu.addItem(withTitle:"显示会话面板",action:#selector(show),keyEquivalent:"0").target=self
        appMenu.addItem(withTitle:"刷新",action:#selector(refresh),keyEquivalent:"r").target=self
        appMenu.addItem(withTitle:"隐藏观察窗",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(withTitle:"退出 Codex 观察窗",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        root.submenu=appMenu
        let edit=NSMenuItem()
        menu.addItem(edit)
        edit.submenu=NSMenu(title:"编辑")
        for (title,sel,key) in [("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.submenu?.addItem(withTitle:title,action:Selector(sel),keyEquivalent:key)
        }
        let win=NSMenuItem()
        menu.addItem(win)
        win.submenu=NSMenu(title:"窗口")
        win.submenu?.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        win.submenu?.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        NSApp.mainMenu=menu
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:1050,height:720),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title="Codex 观察窗"
        window.isReleasedWhenClosed=false
        window.minSize=NSSize(width:365,height:475)
        window.setFrame(window.frame.constrained(to:NSScreen.main?.visibleFrame),display:false)
        window.center()
        window.delegate=self
        if !checking {window.setFrameAutosaveName("ObserverMainV1")}
        let config=WKWebViewConfiguration()
        config.websiteDataStore=WKWebsiteDataStore.nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically=false
        config.userContentController.add(self,name:"bridge")
        web=WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate=self
        window.contentView=web
        if !checking {
            status=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
            if let b=status.button {
                b.image=NSImage(systemSymbolName:"waveform.path.ecg.rectangle",accessibilityDescription:"Codex 观察窗")
                b.imagePosition = .imageLeading
                b.target=self;b.action = #selector(show)
                b.toolTip="打开 Codex 观察窗"
            }
        }
        guard let url=Bundle.main.url(forResource:"dashboard",withExtension:"html"),let html=try? String(contentsOf:url,encoding:.utf8) else {fatalError("Missing dashboard")}
        web.loadHTMLString(html,baseURL:nil)
        if checking {
            window.setContentSize(NSSize(width:1050,height:720));window.center()
            DispatchQueue.main.asyncAfter(deadline:.now()+15){exit(2)}
        }
        show()
    }
    @objc func show() {
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
        refresh()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {show();return true}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {ready=false;webView.reload()}
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        ready=true;previous=Data()
        timer?.invalidate()
        if !checking {timer=Timer.scheduledTimer(timeInterval:2,target:self,selector:#selector(refresh),userInfo:nil,repeats:true)}
        refresh()
    }
    @objc func refresh() {
        guard ready && !busy else {return}
        busy=true
        queue.async { [self] in
            var frame=monitor.scan(Live.detect())
            let links=monitor.links
            let now=frame.time
            frame.time=0
            let canDetect=frame.available
            let count=frame.sessions.filter{$0.state=="live"}.count+frame.pending
            let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
            guard let data=try? encoder.encode(frame) else {DispatchQueue.main.async{self.busy=false};return}
            DispatchQueue.main.async { [self] in
                self.links=links
                status?.button?.title=canDetect ? " \(count)" : " ?"
                status?.button?.toolTip="Antigravity · \(count) 个 Codex 进程或会话活跃"
                let script = data==previous ? "tick(\(now))" : "update("+String(decoding:data,as:UTF8.self)+",\(now))"
                web.evaluateJavaScript(script) { [self] _,error in
                    busy=false
                    if error==nil {previous=data}
                    if checking {
                        if let e=error {print(e);exit(3)}
                        verify()
                    }
                }
            }
        }
    }
    func verify() {
        web.evaluateJavaScript("smokeTest()") { [self] result,err in
            if let e=err {print(e);exit(4)}
            print("UI test",result ?? "nil")
            guard let ok=result as? Bool,ok else {exit(5)}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.45){ [self] in
                web.takeSnapshot(with:nil){ image,error in
                    guard let raw=image?.tiffRepresentation,let data=NSBitmapImageRep(data:raw)?.representation(using:.png,properties:[:]) else {exit(6)}
                    try? data.write(to:URL(fileURLWithPath:arguments.last!))
                    exit(0)
                }
            }
        }
    }
    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage) {
        guard message.frameInfo.isMainFrame,let a=message.body as? [String:String],let action=a["action"] else {return}
        switch action {
        case "pin":
            pins.toggle();window.level=pins ? .floating : .normal
        case "compact":
            if window.styleMask.contains(.fullScreen) {return}
            if window.frame.width>680 {
                oldFrame=window.frame
                var f=window.frame;f.origin.x=f.maxX-394;f.size.width=394
                window.setFrame(f,display:true,animate:true)
            } else {
                var f=oldFrame
                if f.width<681 {f=window.frame;f.origin.x=f.maxX-1050;f.size.width=1050}
                window.setFrame(f.constrained(to:window.screen?.visibleFrame),display:true,animate:true)
            }
        case "refresh":previous=Data();refresh()
        case "copy":
            if let s=a["text"] {NSPasteboard.general.clearContents();NSPasteboard.general.setString(s,forType:.string)}
        case "reveal":
            if let id=a["id"],let kind=a["kind"],let file=links[id]?[kind] {
                NSWorkspace.shared.activateFileViewerSelecting([file])
            }
        default:break
        }
    }
}
extension NSRect {
    func constrained(to visible:NSRect?) -> NSRect {
        guard let v=visible else {return self}
        var r=self
        r.size.width=min(width,v.width);r.size.height=min(height,v.height)
        r.origin.x=max(v.minX,min(minX,v.maxX-r.width));r.origin.y=max(v.minY,min(minY,v.maxY-r.height))
        return r
    }
}
let app=NSApplication.shared
let delegate=Controller()
app.delegate=delegate
app.setActivationPolicy(.regular)
app.run()
