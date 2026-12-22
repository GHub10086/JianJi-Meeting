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
        window=NSWindow(contentRect:panel.frame,styleMask:[.titled,.miniaturizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.isRestorable=false
        window.title="简记 · 窗口状态测试"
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
        let occupied=dest.appendingPathComponent("会议录屏-01.mp4")
        try Data("existing".utf8).write(to:occupied)
        recorder.record(filter,folder:dest)
        let remote=(0..<800).map {Float(sin(Double($0)*0.17278759594743862)*0.25)}
        try await waitFor(.recording)
        let cover=NSWindow(contentRect:window.frame.insetBy(dx:-6,dy:-6),styleMask:[.borderless],backing:.buffered,defer:false)
        cover.isReleasedWhenClosed=false;cover.isRestorable=false
        cover.backgroundColor=NSColor.black
        let coverTitle=NSTextField(labelWithString:"简记 · 遮挡测试")
        coverTitle.frame=NSRect(x:10,y:103,width:396,height:40);coverTitle.alignment = .center
        coverTitle.textColor = .white;coverTitle.font = .systemFont(ofSize:19,weight:.medium)
        cover.contentView?.addSubview(coverTitle)
        let startTime=recorder.began!
        var phases=[Double]()
        var suspended=[Bool](),messages=[String]()
        for phase in 0..<4 {
            if phase==1 {cover.orderFrontRegardless()}
            if phase==2 {cover.orderOut(nil);window.miniaturize(nil)}
            if phase==3 {window.deminiaturize(nil);window.orderFrontRegardless()}
            phases.append(ProcessInfo.processInfo.systemUptime-startTime)
            for tick in 0..<44 {
                if tick%4==0 {
                    let val:CGFloat=tick%8==0 ? 0.82:0.12
                    panel.layer?.backgroundColor=NSColor(srgbRed:val,green:0.42,blue:1-val,alpha:1).cgColor
                    title.stringValue="简记 · 测试 \(phase) / \(tick)"
                    panel.needsDisplay=true
                    panel.displayIfNeeded()
                }
                if tick==25 {
                    suspended.append(recorder.imagePaused)
                    messages.append(recorder.issue)
                    print("phase",phase, "minimized",window.isMiniaturized,"visible",window.occlusionState.contains(.visible))
                    if (phase==2) != window.isMiniaturized {throw MeetingError("Wrong window state")}
                }
                try await Task.sleep(nanoseconds:50_000_000)
                recorder.bus.push(remote,false,ProcessInfo.processInfo.systemUptime)
            }
        }
        phases.append(ProcessInfo.processInfo.systemUptime-startTime)
        await withCheckedContinuation { c in recorder.finishMeeting {c.resume()} }
        window.orderOut(nil);cover.orderOut(nil)
        guard let url=recorder.files.first else {throw MeetingError("No recorded file")}
        print(dest.path,phases)
        let asset=AVURLAsset(url:url)
        let video=try await asset.loadTracks(withMediaType:.video)[0]
        let audio=try await asset.loadTracks(withMediaType:.audio)[0]
        print("tracks",try await video.load(.timeRange).duration.seconds,try await audio.load(.timeRange).duration.seconds)
        let reader=try AVAssetReader(asset:asset)
        let vo=AVAssetReaderTrackOutput(track:video,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        let ao=AVAssetReaderTrackOutput(track:audio,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMIsFloatKey:true,AVLinearPCMBitDepthKey:32,AVLinearPCMIsNonInterleaved:false])
        reader.add(vo);reader.add(ao)
        guard reader.startReading() else {throw MeetingError("cannot decode")}
        var colors=[[Int]](repeating:[],count:4)
        while let sm=vo.copyNextSampleBuffer(), let pixel=sm.imageBuffer {
            let t=sm.presentationTimeStamp.seconds
            CVPixelBufferLockBaseAddress(pixel,.readOnly)
            let base=CVPixelBufferGetBaseAddress(pixel)!.assumingMemoryBound(to:UInt8.self)
            let red=Int(base[CVPixelBufferGetBytesPerRow(pixel)*CVPixelBufferGetHeight(pixel)/4+120*4+2])
            CVPixelBufferUnlockBaseAddress(pixel,.readOnly)
            for i in 0..<4 where t>phases[i]+0.65 && t<phases[i+1]-0.1 {colors[i].append(red)}
        }
        var peak=[Float](repeating:0,count:4)
        while let sm=ao.copyNextSampleBuffer(),let b=sm.dataBuffer {
            let t=sm.presentationTimeStamp.seconds
            let bytes=CMBlockBufferGetDataLength(b)
            var floats=[Float](repeating:0,count:bytes/4)
            guard CMBlockBufferCopyDataBytes(b,atOffset:0,dataLength:bytes,destination:&floats)==0 else {throw MeetingError("Audio copy failed")}
            for i in 0..<4 where t>phases[i]+0.65 && t<phases[i+1]-0.1 {peak[i]=max(peak[i],floats.max() ?? 0)}
        }
        let spans=colors.map {($0.max() ?? 0)-($0.min() ?? 0)}
        let exists=try String(contentsOf:occupied,encoding:.utf8)
        check("B22",exists=="existing" && url.lastPathComponent=="会议录屏-02.mp4","预置同名文件后另存为 "+url.lastPathComponent+"，原内容="+exists)
        check("B23",spans[1]>60 && spans[0]>60 && peak[1]>0.17,"前台和完全遮挡时红色分量变化幅度 \(spans[0])/\(spans[1])，遮挡时音频峰值 \(peak[1])")
        check("B24",spans[2]>60 || !recorder.issue.isEmpty,"最小化时颜色变化幅度 \(spans[2])，音频峰值 \(peak[2])，录屏问题提示为空=\(recorder.issue.isEmpty)")
        check("R15",suspended==[false,false,true,false] && messages[0].isEmpty && messages[1].isEmpty && messages[2].contains("暂停") && messages[3].contains("已恢复") && !recorder.imagePaused,"四阶段实时停帧状态="+String(describing:suspended)+"，恢复后提示="+messages[3])
        check("R16",peak[2]>0.17 && !recorder.issue.isEmpty && recorder.issue.contains("曾暂停") && recorder.files.count==1,"录屏结束保留停帧记录，音频峰值 \(peak[2])，生成 \(recorder.files.count) 段")
        check("B25",spans[3]>60 && peak[3]>0.17,"恢复后颜色变化幅度 \(spans[3])，音频峰值 \(peak[3])")
    }
}
@main struct WindowTest {
    @MainActor static func main() {
        let app=NSApplication.shared,delegate=WindowCheck()
        app.setActivationPolicy(.accessory);app.delegate=delegate
        withExtendedLifetime(delegate){app.run()}
    }
}
