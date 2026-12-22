import AVFoundation
import Foundation

func inspect(_ file:URL,_ expected:Double,checkTones:Bool=true) async throws {
    let asset=AVURLAsset(url:file)
    let duration=try await asset.load(.duration).seconds
    let v=try await asset.loadTracks(withMediaType:.video)
    let a=try await asset.loadTracks(withMediaType:.audio)
    guard let v=v.first,let a=a.first else {throw MeetingError("Missing audio/video")}
    let size=try await v.load(.naturalSize)
    let vt=try await v.load(.timeRange).duration.seconds,at=try await a.load(.timeRange).duration.seconds
    print(file.lastPathComponent, "duration",duration,"video",vt,size,"audio",at)
    guard abs(duration-expected)<0.2,abs(vt-at)<0.16 else {throw MeetingError("Out of sync")}
    let image=AVAssetImageGenerator(asset:asset)
    image.requestedTimeToleranceBefore=CMTime(seconds:1,preferredTimescale:600)
    let frame=try await image.image(at:CMTime(seconds:expected*0.8,preferredTimescale:600)).image
    guard frame.width>0 && frame.height>0 else {throw MeetingError("Video not decodable")}
    if !checkTones {return}
    let read=try AVAssetReader(asset:asset)
    let output=AVAssetReaderTrackOutput(track:a,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMIsFloatKey:true,AVLinearPCMBitDepthKey:32,AVLinearPCMIsNonInterleaved:false])
    read.add(output)
    guard read.startReading() else {throw MeetingError("Audio inaccessible")}
    var samples=[Float]()
    while let s=output.copyNextSampleBuffer(),let b=s.dataBuffer {
        let bytes=CMBlockBufferGetDataLength(b)
        var floats=[Float](repeating:0,count:bytes/4)
        guard CMBlockBufferCopyDataBytes(b,atOffset:0,dataLength:bytes,destination:&floats)==0 else {throw MeetingError("Audio copy failed")}
        samples.append(contentsOf:floats)
    }
    func strength(_ hz:Double,_ start:Int)->Double {
        var x=0.0,y=0.0
        for i in 0..<3200 {
            let k=Double(i)*2*Double.pi*hz/16000
            x+=Double(samples[start+i])*cos(k)
            y+=Double(samples[start+i])*sin(k)
        }
        return sqrt(x*x+y*y)/1600
    }
    guard samples.count>=30000 else {throw MeetingError("Short audio track")}
    let levels=[strength(440,5000),strength(880,5000),strength(440,22000),strength(880,22000)]
    print("440 / 880 Hz start and end",levels)
    guard levels[0]>0.12,levels[1]>0.12,levels[2]>0.12,levels[3]<0.03 else {throw MeetingError("Expected two inputs, then remote only")}
}

#if !WINDOW_CHECK
@main struct SyntheticMovie {
    static func main() async throws {
        let dest=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString+".mp4")
        let movie=try MovieEncoder(url:dest,width:640,height:360)
        let t0=100.0
        let stepAngle = 2.0 * Double.pi * 440.0 / 16000.0
        let remote=(0..<1600).map{Float(sin(Double($0)*stepAngle)*0.24)}
        let mic=(0..<1600).map{Float(sin(Double($0)*stepAngle*2.0)*0.23)}
        for step in 0..<80 {
            let t=t0+Double(step)/10
            if step<10 || step==40 {
                var px:CVPixelBuffer?
                CVPixelBufferCreate(kCFAllocatorDefault,640,360,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:] as NSDictionary] as CFDictionary,&px)
                let buf=px!
                CVPixelBufferLockBaseAddress(buf,[])
                let p=CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to:UInt32.self)
                p.initialize(repeating:0xff336611+UInt32(step*2),count:CVPixelBufferGetBytesPerRow(buf)*360/4)
                CVPixelBufferUnlockBaseAddress(buf,[])
                try movie.frame(buf,at:t)
            }
            try movie.mix(remote,mic:false,end:t+0.1)
            if step<10 {try movie.mix(mic,mic:true,end:t+0.1)}
            try movie.advance(to:t+0.1)
            try await Task.sleep(nanoseconds:18_000_000)
        }
        let result:URL=try await withCheckedThrowingContinuation {c in movie.finish(at:t0+8){c.resume(with:$0)}}
        try await inspect(result,8)
        print("MOVIE SELF-TEST OK")
    }
}
#endif
