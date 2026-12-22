import AVFoundation
import Foundation
func frame(_ w:Int,_ h:Int) throws -> CVPixelBuffer {
    var px:CVPixelBuffer?
    CVPixelBufferCreate(kCFAllocatorDefault,w,h,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:] as NSDictionary] as CFDictionary,&px)
    guard let b=px else {throw MeetingError("fixture failed")}
    CVPixelBufferLockBaseAddress(b,[])
    let p=CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to:UInt32.self)
    p.initialize(repeating:0xff337755,count:CVPixelBufferGetBytesPerRow(b)*h/4)
    CVPixelBufferUnlockBaseAddress(b,[])
    return b
}
func end(_ m:MovieEncoder,_ time:Double)async->Result<URL,Error>{
    await withCheckedContinuation { c in m.finish(at:time){c.resume(returning:$0)} }
}
@main struct Test {
    static func main() async throws {
        let dest=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dest,withIntermediateDirectories:true)
        let u=dest.appendingPathComponent("none.mp4")
        let empty=try MovieEncoder(url:u,width:640,height:360)
        let result=await end(empty,101)
        if case let .failure(e)=result {
            check("B19",e.localizedDescription.contains("未收到画面"),"无首帧即结束，结果 "+e.localizedDescription+"，留下文件="+String(FileManager.default.fileExists(atPath:u.path)))
        } else {check("B19",false,"无画面被报告为成功")}
        let s=try MovieEncoder(url:dest.appendingPathComponent("static.mp4"),width:1920,height:1080)
        let original=try frame(1920,1080)
        try s.frame(original,at:200)
        var mismatched=false
        do {try s.frame(try frame(640,360),at:200.07)} catch {mismatched=error.localizedDescription.contains("尺寸")}
        check("B20",mismatched,"帧尺寸变化可控报错=\(mismatched)")
        for j in 1...130 {
            try s.advance(to:200+Double(j)/10)
            try await Task.sleep(nanoseconds:20_000_000)
        }
        let saved=try await end(s,213).get()
        let v=AVURLAsset(url:saved)
        let t=try await v.load(.duration).seconds
        let img=try await AVAssetImageGenerator(asset:v).image(at:CMTime(seconds:12,preferredTimescale:600)).image
        check("B21",abs(t-13)<0.2 && img.width==1920 && img.height==1080,"单帧 1080p 静态、无音频输入，模拟时长 13 秒，实际 \(t) 秒，第 12 秒可解码 \(img.width)×\(img.height)")
    }
}
