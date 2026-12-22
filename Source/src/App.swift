import SwiftUI
import AppKit
import AVFoundation

@MainActor final class Delegate:NSObject,NSApplicationDelegate,NSWindowDelegate {
    private let meeting=Session()
    private var window:NSWindow!
    private var quitting=false
    func applicationDidFinishLaunching(_ notification:Notification) {
        let menu=NSMenu()
        let main=menu.addItem(withTitle:"简记会议",action:nil,keyEquivalent:"")
        let app=NSMenu()
        app.addItem(withTitle:"关于简记会议",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"隐藏简记会议",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"退出简记会议",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        main.submenu=app
        let edit=menu.addItem(withTitle:"编辑",action:nil,keyEquivalent:"")
        let em=NSMenu(title:"编辑")
        for (title,key,selector) in [("撤销","z","undo:"),("剪切","x","cut:"),("复制","c","copy:"),("粘贴","v","paste:"),("全选","a","selectAll:")]{
            em.addItem(withTitle:title,action:NSSelectorFromString(selector),keyEquivalent:key)
        }
        edit.submenu=em
        let win=menu.addItem(withTitle:"窗口",action:nil,keyEquivalent:"")
        let wm=NSMenu(title:"窗口")
        wm.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        wm.addItem(withTitle:"关闭并结束会议",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        win.submenu=wm;NSApp.mainMenu=menu
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:1040,height:676),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title="简记会议"
        window.appearance=NSAppearance(named:.aqua)
        window.isReleasedWhenClosed=false;window.isRestorable=false
        window.contentView=NSHostingView(rootView:MeetingView(m:meeting))
        window.setContentSize(NSSize(width:1040,height:676))
        window.contentMinSize=NSSize(width:890,height:540)
        window.center();window.delegate=self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        meeting.finished = { [weak self] in
            if self?.quitting==true {
                if self?.meeting.diskError.isEmpty==false {
                    self?.quitting=false; NSApp.reply(toApplicationShouldTerminate:false)
                } else {NSApp.reply(toApplicationShouldTerminate:true)}
            }
        }
        // Opening or reopening a window never starts a meeting.
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {
        NSApp.terminate(nil)
        return false
    }
    func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows flag:Bool)->Bool {
        window.deminiaturize(nil);window.makeKeyAndOrderFront(nil);return true
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if meeting.active {
            if !quitting {
                quitting=true
                if meeting.phase != .done {
                    DispatchQueue.main.async { [weak self] in self?.meeting.stop() }
                }
            }
            return .terminateLater
        }
        if !meeting.diskError.isEmpty {
            let a=NSAlert();a.messageText="文字稿或纪要尚未保存，仍要退出吗？"
            a.informativeText="退出会丢失未保存的更改。取消后可重试、另存或复制文字稿。"
            a.addButton(withTitle:"取消");a.addButton(withTitle:"放弃未保存的更改并退出")
            return a.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
        }
        return .terminateNow
    }
}

@main struct Main {
    // The self-test never initializes a microphone or a process tap.
    @MainActor static func test(_ path:String) throws {
        let root=URL(fileURLWithPath:path)
        let speech=try Recognition(Bundle.main.resourceURL!.appendingPathComponent("Speech"))
        var rec=try Record.create(base:root)
        speech.output={v in rec.lines.append(v)}
        var frames=0
        for i in [1,2,3,4,1] {
            let f=try AVAudioFile(forReading:root.appendingPathComponent("voice\(i).aiff.wav"))
            let pcm=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(f.length))!
            try f.read(into:pcm)
            let audio=PCMConverter(f.processingFormat)!.run(pcm)+[Float](repeating:0,count:12500)
            let mic=rec.lines.count>=4
            for j in stride(from:0,to:audio.count,by:171) {
                let a=Array(audio[j..<min(j+171,audio.count)])
                frames+=a.count
                speech.accept(a,mic:mic,end:Double(frames)/16000)
            }
        }
        speech.finish()
        rec.duration=Double(frames)/16000
        print(rec.transcript)
        guard rec.lines.map(\.speaker)==[1,2,1,2,0] else {throw MeetingError("测试分组不匹配")}
        let sanity=Summarizer.validate("## 待办事项\n- 陌生人｜提交｜明天\n- 发言人 1｜准备｜今天",record:rec)
        guard sanity.text.contains("待确认｜提交"),sanity.text.contains("发言人 1｜准备") else {throw MeetingError("任务负责人检查未通过")}
        let notes=Summarizer.local.make(rec)
        print(notes.text)
        try rec.save(notes,final:true)
        guard notes.generated else {throw MeetingError("未能加载本地语言模型")}
        if CommandLine.arguments.contains("--preview") {
            _=NSApplication.shared
            let session=Session()
            func snapshot(_ name:String) throws {
                let view=NSHostingView(rootView:MeetingView(m:session).frame(width:1040,height:676))
                view.frame=NSRect(x:0,y:0,width:1040,height:676)
                view.layoutSubtreeIfNeeded()
                if let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) {
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    try bitmap.representation(using:.png,properties:[:])?.write(to:root.appendingPathComponent(name))
                }
            }
            try snapshot("ready.png")
            session.record=rec; session.elapsed=rec.duration; session.phase = .live
            session.micReady=true; session.remoteReady=true;session.saved=true
            session.notes=notes;session.lastSummary=rec.duration
            session.levels=[0.32,0.72]
            try snapshot("preview.png")
        }
    }
    @MainActor static func main() {
        let a=CommandLine.arguments
        if a.contains("--self-test") {
            guard let i=a.firstIndex(of:"--self-test"),i+1<a.count else {exit(2)}
            do {try test(a[i+1]);print("SELF-TEST OK");exit(0)}
            catch {print(error.localizedDescription);exit(1)}
        }
        let app=NSApplication.shared, delegate=Delegate()
        app.setActivationPolicy(.regular);app.delegate=delegate
        withExtendedLifetime(delegate){app.run()}
    }
}
