import Foundation
import AppKit
import ScreenCaptureKit
import AVFoundation

@MainActor final class WindowCheck:NSObject,NSApplicationDelegate {
    let recorder=ScreenRecorder()
    var window:NSWindow!
    let panel=NSView(frame:NSRect(x:0,y:0,width:416,height:234))
    let title=NSTextField(labelWithString:"简记  ·  录屏自测")
    let dest=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true).appendingPathComponent(UUID().uuidString)
    func applicationDidFinishLaunching(_ notification:Notification) {
        Task { @MainActor in
            do {try await run(); print("WINDOW TEST OK");exit(0)}
            catch {print("WINDOW TEST ERROR",error.localizedDescription,recorder.issue);exit(1)}
        }
    }
    func waitFor(_ phase:MoviePhase) async throws {
        for _ in 0..<160 {
            if recorder.state==phase {return}
            if !recorder.issue.isEmpty {throw MeetingError(recorder.issue)}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        throw MeetingError("Timeout")
    }
    func run() async throws {
        try FileManager.default.createDirectory(at:dest,withIntermediateDirectories:true)
        window=NSWindow(contentRect:panel.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.isRestorable=false
        window.title="简记 · 测试图"
        panel.wantsLayer=true
        panel.layer?.backgroundColor=NSColor.systemTeal.cgColor
        title.frame=NSRect(x:10,y:93,width:396,height:40)
        title.alignment = .center;title.textColor = .white; title.font = .systemFont(ofSize:23,weight:.semibold)
        panel.addSubview(title);window.contentView=panel
        window.setFrameOrigin(NSPoint(x:35,y:50));window.orderFrontRegardless()
        try await Task.sleep(nanoseconds:400_000_000)
        let content=try await SCShareableContent.currentProcess
        guard let w=content.windows.first(where:{$0.windowID==CGWindowID(self.window.windowNumber) && $0.owningApplication?.processID==getpid()}) else {
            throw MeetingError("Unable to acquire isolated self-owned window")
        }
        let filter=SCContentFilter(desktopIndependentWindow:w)
        recorder.record(filter,folder:dest)
        let remote=(0..<800).map {Float(sin(Double($0)*0.17278759594743862)*0.25)}
        let mic=(0..<800).map {Float(sin(Double($0)*0.34557519189487724)*0.25)}
        var durations=[Double]()
        for n in 1...2 {
            try await waitFor(.recording)
            for i in 0..<46 {
                if i<24 {title.stringValue="简记  ·  测试片段 \(n)  /  \(i+1)"}
                try await Task.sleep(nanoseconds:49_000_000)
                let now=ProcessInfo.processInfo.systemUptime
                recorder.bus.push(remote,false,now)
                if i<20 {recorder.bus.push(mic,true,now)}
            }
            durations.append(ProcessInfo.processInfo.systemUptime-recorder.began!)
            if n==1 {
                recorder.pause()
                try await waitFor(.paused)
                title.stringValue="已暂停"
                try await Task.sleep(nanoseconds:300_000_000)
                recorder.resume()
            } else {
                await withCheckedContinuation { c in recorder.finishMeeting {c.resume()} }
            }
        }
        window.orderOut(nil)
        guard recorder.files.count==2,recorder.state == .off else {throw MeetingError("Missing segment")}
        for j in 0...1 {try await inspect(recorder.files[j],durations[j])}
        print(dest.path)
    }
}
@main struct WindowTest {
    @MainActor static func main() {
        let app=NSApplication.shared,delegate=WindowCheck()
        app.setActivationPolicy(.accessory);app.delegate=delegate
        withExtendedLifetime(delegate){app.run()}
    }
}
