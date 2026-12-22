import Foundation
import AppKit
import ScreenCaptureKit
import AVFoundation

// Supply only windows owned by this process at the system picker callback boundary.
@MainActor final class SwitchCheck:NSObject,NSApplicationDelegate {
    let movie=ScreenRecorder()
    let dest=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true).appendingPathComponent(UUID().uuidString)
    var panels=[NSWindow]()
    func applicationDidFinishLaunching(_ notification:Notification) {
        Task { @MainActor in
            do {try await run();print("SWITCH TEST OK");exit(0)}
            catch {print("SWITCH TEST ERROR",error.localizedDescription,movie.issue);exit(1)}
        }
    }
    func wait(_ condition:()->Bool) async throws {
        for _ in 0..<250 {
            if condition() {return}
            try await Task.sleep(nanoseconds:20_000_000)
        }
        throw MeetingError("Timed out")
    }
    func run() async throws {
        try FileManager.default.createDirectory(at:dest,withIntermediateDirectories:true)
        for n in 0...1 {
            let w=NSWindow(contentRect:NSRect(x:36+n*356,y:80,width:340+n*120,height:228+n*24),styleMask:[.borderless],backing:.buffered,defer:false)
            w.isRestorable=false;w.isReleasedWhenClosed=false
            w.title=n==0 ? "简记 · 会议测试画面" : "简记 · 演示测试画面"
            w.backgroundColor=n==0 ? .systemRed : .systemBlue
            let label=NSTextField(labelWithString:w.title)
            label.frame=NSRect(x:20,y:22,width:300,height:40);label.textColor = .white
            label.font = .systemFont(ofSize:20,weight:.medium)
            w.contentView?.addSubview(label)
            panels.append(w);w.orderFrontRegardless()
        }
        try await Task.sleep(nanoseconds:410_000_000)
        let list=try await SCShareableContent.currentProcess
        let filters=try panels.map {panel -> SCContentFilter in
            guard let w=list.windows.first(where:{$0.windowID==CGWindowID(panel.windowNumber) && $0.owningApplication?.processID==getpid()}) else {
                throw MeetingError("Not our own window")
            }
            return SCContentFilter(desktopIndependentWindow:w)
        }
        let picker=SCContentSharingPicker.shared
        movie.record(filters[0],folder:dest)
        try await wait {movie.state == .recording}
        let start=movie.began!
        let tone=(0..<800).map{Float(0.27*sin(Double($0)*2*Double.pi*440/16000))}
        var index=0
        func feed(_ count:Int) async throws {
            for _ in 0..<count {
                index+=1
                let t=start+Double(index)/20
                let delay=max(0,t-ProcessInfo.processInfo.systemUptime)
                try await Task.sleep(nanoseconds:UInt64(delay*1e9))
                movie.bus.push(tone,false,t)
            }
        }
        try await feed(12)
        guard let stream=movie.prepareChange(screen:false) else {throw MeetingError("No live stream")}
        let duplicate=movie.prepareChange(screen:true)
        movie.contentSharingPicker(picker,didCancelFor:stream)
        try await wait {movie.canSwitch}
        let cancelled=movie.state == .recording && movie.began==start && duplicate==nil
        check("N04",cancelled,"取消选择后保留原录制起点，重复请求被拦截=\(cancelled)")
        guard movie.prepareChange(screen:true) != nil else {throw MeetingError("Cannot simulate range mismatch")}
        movie.contentSharingPicker(picker,didUpdateWith:filters[1],for:stream)
        try await wait {movie.canSwitch}
        let rejected=movie.issue.contains("范围") && movie.began==start
        check("N05",rejected,"只提供测试窗口，整屏请求拒绝了不匹配的选择=\(rejected)")
        movie.issue=""
        try await feed(16)
        for n in [1,0] {
            guard let live=movie.prepareChange(screen:false) else {throw MeetingError("Cannot open new selection")}
            movie.contentSharingPicker(picker,didUpdateWith:filters[n],for:live)
            try await feed(32)
            guard movie.canSwitch,movie.issue.isEmpty,movie.began==start else {throw MeetingError("Filter update failed")}
        }
        let single=movie.files.isEmpty && movie.began==start
        guard movie.prepareChange(screen:false) != nil else {throw MeetingError("Expected stream before finish")}
        await withCheckedContinuation { c in movie.finishMeeting{c.resume()} }
        movie.contentSharingPicker(picker,didUpdateWith:filters[1],for:stream)
        try await Task.sleep(nanoseconds:160_000_000)
        panels.forEach{$0.orderOut(nil)}
        check("N06",single && movie.files.count==1 && movie.change == .none && movie.state == .off,"结束后忽略迟到的选择结果，生成 \(movie.files.count) 份 MP4")
        guard let file=movie.files.first else {throw MeetingError("Missing movie")}
        let asset=AVURLAsset(url:file)
        let video=try await asset.loadTracks(withMediaType:.video)[0]
        let audio=try await asset.loadTracks(withMediaType:.audio)[0]
        let reader=try AVAssetReader(asset:asset)
        let vo=AVAssetReaderTrackOutput(track:video,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        let ao=AVAssetReaderTrackOutput(track:audio,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMIsFloatKey:true,AVLinearPCMBitDepthKey:32,AVLinearPCMIsNonInterleaved:false])
        reader.add(vo);reader.add(ao)
        guard reader.startReading() else {throw MeetingError("Cannot decode")}
        var colors=[[Int]](repeating:[],count:3)
        while let sm=vo.copyNextSampleBuffer(),let p=sm.imageBuffer {
            let t=sm.presentationTimeStamp.seconds
            let zone=t<1.4 ? 0 : t<3 ? 1 : 2
            if t<[0.4,1.95,3.55][zone] {continue}
            CVPixelBufferLockBaseAddress(p,.readOnly)
            let addr=CVPixelBufferGetBaseAddress(p)!.assumingMemoryBound(to:UInt8.self)
            let mid=CVPixelBufferGetBytesPerRow(p)*(CVPixelBufferGetHeight(p)/2)+CVPixelBufferGetWidth(p)/2*4
            colors[zone].append(Int(addr[mid+2])-Int(addr[mid]))
            CVPixelBufferUnlockBaseAddress(p,.readOnly)
        }
        var peaks=[Float](repeating:0,count:9)
        while let sm=ao.copyNextSampleBuffer(),let b=sm.dataBuffer {
            let t=sm.presentationTimeStamp.seconds
            let bytes=CMBlockBufferGetDataLength(b)
            var data=[Float](repeating:0,count:bytes/4)
            guard CMBlockBufferCopyDataBytes(b,atOffset:0,dataLength:bytes,destination:&data)==0 else {throw MeetingError("Audio copy failed")}
            let which=min(8,max(0,Int(t*2)))
            peaks[which]=max(peaks[which],data.max() ?? 0)
        }
        let values=colors.map{$0.reduce(0,+)/max(1,$0.count)}
        check("N07",values[0]>70 && values[1] < -70 && values[2]>70,"MP4 逐帧抽样，会议 → 演示 → 会议的红蓝通道差均值 \(values)")
        let vd=try await video.load(.timeRange).duration.seconds
        let ad=try await audio.load(.timeRange).duration.seconds
        check("N08",abs(vd-ad)<0.16 && vd>4.3 && peaks.allSatisfy{$0>0.17},"画轨 \(vd) 秒、音轨 \(ad) 秒，9 段音频的最低峰值 \(peaks.min()!)")
    }
}
@main struct SwitchTest {
    @MainActor static func main() {
        let app=NSApplication.shared,delegate=SwitchCheck()
        app.setActivationPolicy(.accessory);app.delegate=delegate
        withExtendedLifetime(delegate){app.run()}
    }
}
