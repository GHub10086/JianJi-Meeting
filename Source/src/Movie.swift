import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import AudioToolbox

// These timestamps share the uptime clock used by AudioCapture. All encoder state
// belongs to one serial queue; the audio callbacks only forward their buffers.
final class MovieEncoder {
    let url:URL
    let width:Int, height:Int
    private let writer:AVAssetWriter
    private let video:AVAssetWriterInput
    private let audio:AVAssetWriterInput
    private let pixels:AVAssetWriterInputPixelBufferAdaptor
    private let pcm:CMFormatDescription
    private let rate=16000
    private var ring=[Float](repeating:0,count:16000*6)
    private var written=0
    private var cursor=[Int?](repeating:nil,count:2)
    private var first:Double?
    private var lastVideo = -1.0
    private var held:CVPixelBuffer?
    private var finalizing=false
    var began:Double? { first }

    static func resolution(_ width:Double,_ height:Double) throws -> (Int,Int) {
        guard width.isFinite,height.isFinite,width>0,height>0 else {throw MeetingError("所选画面没有可用的尺寸。")}
        let scale=min(1,1920/max(width,height),1080/min(width,height))
        return (max(16,Int(width*scale/2)*2),max(16,Int(height*scale/2)*2))
    }

    init(url:URL,width:Int,height:Int) throws {
        self.url=url;self.width=width;self.height=height
        if let free=try? url.deletingLastPathComponent().resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity,free<128*1024*1024 {
            throw MeetingError("磁盘可用空间不足，请释放空间后重新录屏。")
        }
        writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
        let compression:[String:Any]=[
            AVVideoAverageBitRateKey:max(600_000,min(4_800_000,width*height*2)),
            AVVideoExpectedSourceFrameRateKey:24,
            AVVideoMaxKeyFrameIntervalKey:48,
            AVVideoAllowFrameReorderingKey:false,
            AVVideoProfileLevelKey:AVVideoProfileLevelH264HighAutoLevel
        ]
        video=AVAssetWriterInput(mediaType:.video,outputSettings:[
            AVVideoCodecKey:AVVideoCodecType.h264, AVVideoWidthKey:width, AVVideoHeightKey:height,
            AVVideoCompressionPropertiesKey:compression
        ])
        video.expectsMediaDataInRealTime=true
        pixels=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:video,sourcePixelBufferAttributes:nil)
        guard let fmt=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:16000,channels:1,interleaved:true) else {
            throw MeetingError("无法创建录屏声音格式。")
        }
        pcm=fmt.formatDescription
        audio=AVAssetWriterInput(mediaType:.audio,outputSettings:[
            AVFormatIDKey:kAudioFormatMPEG4AAC, AVNumberOfChannelsKey:1,
            AVSampleRateKey:16000, AVEncoderBitRateKey:48000
        ],sourceFormatHint:pcm)
        audio.expectsMediaDataInRealTime=true
        guard writer.canAdd(video) else {throw MeetingError("无法创建 H.264 视频轨。")}
        writer.add(video)
        guard writer.canAdd(audio) else {throw MeetingError("无法创建 AAC 音轨。")}
        writer.add(audio)
        writer.movieFragmentInterval=CMTime(seconds:5,preferredTimescale:600)
        guard writer.startWriting() else {throw writer.error ?? MeetingError("无法写入录屏文件。")}
        writer.startSession(atSourceTime:.zero)
    }
    private func checkWriting() throws {
        if writer.status != .writing {throw writer.error ?? MeetingError("录像写入中断，请检查磁盘空间。")}
    }
    @discardableResult func frame(_ buffer:CVPixelBuffer,at now:Double) throws -> Bool {
        guard !finalizing else {return false}
        try checkWriting()
        guard CVPixelBufferGetWidth(buffer)==width, CVPixelBufferGetHeight(buffer)==height else {
            throw MeetingError("画面尺寸发生变化，请重新选择录屏范围。")
        }
        let t=now-(first ?? now)
        guard t>lastVideo+0.001,video.isReadyForMoreMediaData else {return false}
        guard pixels.append(buffer,withPresentationTime:CMTime(seconds:t,preferredTimescale:60000)) else {
            throw writer.error ?? MeetingError("视频编码失败。")
        }
        if first==nil {first=now}
        lastVideo=t
        // Retain at most one screen surface. Static slides may produce no new frames.
        held=buffer
        return true
    }
    func mix(_ samples:[Float],mic:Bool,end:Double) throws {
        guard let first,!finalizing,!samples.isEmpty,end>first else {return}
        let channel=mic ? 1 : 0
        let estimate=Int(((end-first)*Double(rate)).rounded())-samples.count
        var start=estimate
        if let prev=cursor[channel],abs(prev-estimate)<1280 {start=prev}
        cursor[channel]=start+samples.count
        guard start+samples.count-written <= ring.count else {throw MeetingError("录屏声音写入过慢。")}
        for i in samples.indices where start+i>=written {
            ring[(start+i)%ring.count] += samples[i]
        }
    }
    private func pushAudio(until limit:Int,flush:Bool) throws {
        try checkWriting()
        guard limit-written<=ring.count else {throw MeetingError("录屏因音频编码超时而中止。")}
        while limit-written >= (flush ? 1 : 1024) && audio.isReadyForMoreMediaData {
            let count=min(1024,limit-written)
            var input=[Float](repeating:0,count:count)
            for j in 0..<count {
                let idx=(written+j)%ring.count
                input[j]=max(-1,min(1,ring[idx]));ring[idx]=0
            }
            let bytes=count*4
            var data:CMBlockBuffer?
            let status=CMBlockBufferCreateWithMemoryBlock(allocator:kCFAllocatorDefault,memoryBlock:nil,blockLength:bytes,blockAllocator:kCFAllocatorDefault,customBlockSource:nil,offsetToData:0,dataLength:bytes,flags:0,blockBufferOut:&data)
            guard status==noErr,let data else {throw MeetingError("录屏音频内存不足。")}
            let copied=input.withUnsafeBytes {raw in
                CMBlockBufferReplaceDataBytes(with:raw.baseAddress!,blockBuffer:data,offsetIntoDestination:0,dataLength:bytes)
            }
            var timing=CMSampleTimingInfo(duration:CMTime(value:1,timescale:16000),presentationTimeStamp:CMTime(value:Int64(written),timescale:16000),decodeTimeStamp:.invalid)
            var packet:CMSampleBuffer?
            var stride=4
            guard copied==noErr,CMSampleBufferCreateReady(allocator:kCFAllocatorDefault,dataBuffer:data,formatDescription:pcm,sampleCount:count,sampleTimingEntryCount:1,sampleTimingArray:&timing,sampleSizeEntryCount:1,sampleSizeArray:&stride,sampleBufferOut:&packet)==noErr,
                let packet,audio.append(packet) else {throw writer.error ?? MeetingError("录屏音轨编码失败。")}
            written+=count
        }
    }
    func advance(to now:Double) throws {
        guard let first,!finalizing else {return}
        if now-first-lastVideo>=0.75,let held {try frame(held,at:now)}
        try pushAudio(until:Int((now-first-0.32)*Double(rate)),flush:false)
    }
    func finish(at now:Double,completion:@escaping(Result<URL,Error>)->Void) {
        guard !finalizing else {return}
        guard let first,let last=held else {
            finalizing=true;writer.cancelWriting()
            completion(.failure(MeetingError("未收到画面，未生成录像。请保持所选窗口打开后重试。")));return
        }
        let length=max(now-first,lastVideo+1.0/24,0.10)
        var issue:Error?
        do {
            let count=Int(length*Double(rate))
            for _ in 0..<100 {
                try pushAudio(until:count,flush:true)
                if written==count {break}
                Thread.sleep(forTimeInterval:0.01)
            }
            if written<count {issue=MeetingError("视频已写入，末尾部分声音可能缺失。")}
            if length-lastVideo>0.08 {try frame(last,at:first+length-1.0/30)}
        } catch {issue=error}
        held=nil;finalizing=true
        guard writer.status == .writing else {completion(.failure(writer.error ?? issue ?? MeetingError("录屏写入失败。")));return}
        writer.endSession(atSourceTime:CMTime(seconds:length,preferredTimescale:60000))
        video.markAsFinished();audio.markAsFinished()
        let warning=issue
        writer.finishWriting { [self] in
            if writer.status == .completed && warning==nil {completion(.success(url))}
            else {completion(.failure(writer.error ?? warning ?? MeetingError("无法保存录像。")))}
        }
    }
}
