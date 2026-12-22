import Foundation
import AVFoundation
@main struct EchoTest {
    @MainActor static func main() async throws {
        func voice(_ index:Int)throws->[Float] {
            let url=URL(fileURLWithPath:"source/Source/samples/voice\(index).aiff.wav")
            let f=try AVAudioFile(forReading:url)
            let pcm=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(f.length))!
            try f.read(into:pcm)
            return Array(UnsafeBufferPointer(start:pcm.floatChannelData![0],count:Int(pcm.frameLength)))
        }
        func silence(_ n:Int) -> [Float] {Array(repeating:0,count:n)}
        func room(_ samples:[Float], gain:Float=0.29) -> [Float] {
            var x=silence(samples.count)
            for i in samples.indices {
                x[i]=gain*samples[i]+0.0003*sin(Float(i)*0.047)
                if i>0 {x[i]+=gain*0.4*samples[i-1]}
                if i>71 {x[i]-=gain*0.33*samples[i-71]}
                if i>261 {x[i]+=gain*0.27*samples[i-261]}
            }
            return x
        }
        let a=try voice(1),b=try voice(2)
        let s=Session()
        func run(_ remote:[Float],_ mic:[Float],micFirst:Bool=false) async throws -> [Utterance] {
            try await boot(s)
            let n=max(remote.count,mic.count)+16000
            let l=remote+silence(n-remote.count),r=mic+silence(n-mic.count)
            let origin=ProcessInfo.processInfo.systemUptime
            for i in stride(from:0,to:n,by:512) {
                let j=min(i+512,n), stamp=origin+Double(j)/16000
                for local in [micFirst,!micFirst] {
                    AudioCapture.last?.delivered?(Array((local ? r:l)[i..<j]),local,stamp)
                }
            }
            try await finish(s)
            return s.lines
        }
        func describe(_ lines:[Utterance])->String {
            lines.map{"\(clockText($0.time)) "+nameFor($0.speaker,[:])+" "+$0.text}.joined(separator:" / ")
        }
        let first=try await run(a,silence(1920)+room(a))
        check("D01",first.count==1 && first[0].speaker>0 && first[0].text.contains("下周三"),"模拟外放延迟 120 ms，"+describe(first))
        func read(_ name:String) throws -> String {
            try String(contentsOf:s.record!.folder.appendingPathComponent(name),encoding:.utf8)
        }
        let cleanText=try read("会议文字稿.txt")
        let cleanNotes=try read("会议纪要.md")
        let unique=cleanText.components(separatedBy:"下周三").count==2 && cleanNotes.components(separatedBy:"下周三").count==2
        check("D04",unique && s.echoes.count==1,"保存后的文字稿和摘录中各出现一次测试关键词=\(unique)，可复核 \(s.echoes.count) 组")
        if let id=s.echoes.first?.id {
            s.restoreEcho(id);s.restoreEcho(id)
            try await waitUntil{!s.summarizing}
        }
        let restoredText=try read("会议文字稿.txt")
        let restoredNotes=try read("会议纪要.md")
        check("D05",s.lines.count==2 && s.echoes.isEmpty && restoredText.components(separatedBy:"下周三").count==3 && restoredNotes.components(separatedBy:"下周三").count==3 && s.saved,"还原后两份记录均更新，重复还原后共有 \(s.lines.count) 行")
        let second=try await run(silence(3840)+room(b,gain:0.68),b,micFirst:true)
        check("D02",second.count==1 && second[0].speaker==0 && second[0].text.contains("小王"),"本机声音 240 ms 后回传，"+describe(second))
        let both=try await run(a,b,micFirst:true)
        check("D03",both.count==2 && both.contains{$0.speaker==0 && $0.text.contains("小王")} && both.contains{$0.speaker>0 && $0.text.contains("下周三")},"两人同时说不同内容，"+describe(both))
        let repeatLater=try await run(a,silence(a.count+16000)+a)
        check("D06",repeatLater.count==2 && s.echoes.isEmpty,"同样录音相隔数秒，保留 \(repeatLater.count) 段")
        let localOnly=try await run([],b+silence(16000)+b)
        check("D07",localOnly.count==2 && localOnly.allSatisfy{$0.speaker==0},"同一路重复两次，保留 \(localOnly.count) 段")
        // For exact, controlled boundaries, feed the resolver turns directly.
        func heard(_ t:Double,_ id:Int,_ said:String,_ samples:[Float]) -> (Utterance,SpeechContour) {
            (Utterance(time:t,duration:Double(samples.count)/16000,speaker:id,text:said),SpeechContour(samples))
        }
        func merge(_ items:[(Utterance,SpeechContour)]) -> EchoGroup? {
            var filter=EchoFilter()
            for (u,c) in items {
                if let group=filter.ingest(u,trace:c,epoch:0){return group}
            }
            return nil
        }
        let original=Array(a[16000..<96000])
        let echo=room(original)
        let farA=heard(8,1,"我们需要先整理材料，",Array(original.prefix(32000)))
        let farB=heard(10,2,"整理好之后给大家确认。",Array(original.dropFirst(32000)))
        let long=heard(8.12,0,"我们需要先整里材料。整理好之后给大家确认！",echo)
        let split1=merge([long,farA,farB])
        let split2=merge([farA,farB,long])
        check("D08",split1?.kept.map(\.speaker)==[1,2] && split2?.kept.map(\.speaker)==[1,2] && split1?.hidden.count==1,"一长对两短、错一个同音字，两种先后次序都保留原来两位发言人=\(split1 != nil && split2 != nil)")
        let localA=heard(8.12,0,"我们需要先整理材料",Array(echo.prefix(48000)))
        let localB=heard(11.12,0,"整理好之后给大家确认",Array(echo.dropFirst(48000)))
        let split3=merge([farA,localA,farB,localB])
        check("D09",split3?.hidden.count==2 && split3?.kept.count==2,"两路各两句，断点相差一秒，合并后剩余 \(split3?.kept.count ?? 0) 段")
        let cut=Array(a[18000..<29200])
        let yes=heard(24,1,"对。",cut)
        let yesEcho=heard(24.09,0,"对",room(cut))
        let yesOther=heard(24.09,0,"对！",Array(b[12000..<23200]))
        check("D10",merge([yes,yesEcho])?.kept.first?.speaker==1,"短句内容相同，声音轮廓匹配，保留原声")
        check("D11",merge([yes,yesOther])==nil,"两个人同时说“对”，不同声音轮廓均保留")
        let mic=heard(1,0,"这周五我们确认可以上线",original)
        let no=heard(1.2,1,"这周五我们确认不可以上线",echo)
        let later=heard(3,1,"这周五我们确认可以上线",echo)
        check("D12",merge([mic,no])==nil && merge([mic,later])==nil,"否定语义不同或起点相差两秒，不合并")
        let mixed=heard(8.12,0,"我们需要先整理材料，整理好之后给大家确认。另外这周必须完成验收。",echo)
        check("D13",merge([farA,farB,mixed])==nil,"相似开头后接独有信息，保留新增发言")
        var f=EchoFilter()
        _=f.ingest(yes.0,trace:yes.1,epoch:0)
        let paused=f.ingest(yesEcho.0,trace:yesEcho.1,epoch:1)
        f=EchoFilter()
        _=f.ingest(yes.0,trace:yes.1,epoch:0)
        f.exclude(yes.0.id)
        let revised=f.ingest(yesEcho.0,trace:yesEcho.1,epoch:0)
        check("D14",paused==nil && revised==nil,"跨暂停或已手工校对的发言不自动合并")
        let quiet=heard(10,1,"测试完全同步且有音量差异",echo)
        let same=heard(10,0,"测试完全同步且有音量差异",original)
        check("D15",merge([quiet,same])?.kept.first?.speaker==0,"两路同步时，保留较强的原始麦克风声音")
        let empty=heard(4,0,"我们开始开会吧。",silence(16000))
        let emptyFar=heard(4,1,"我们开始开会吧。",silence(16000))
        check("D16",merge([empty,emptyFar])==nil,"无有效声音证据时，相同时刻相同文本也不直接删除")
        // Different input rates at the callback boundary and an off-grid echo.
        try await boot(s)
        let testStart=ProcessInfo.processInfo.systemUptime
        let originalAudio=b+silence(17000)
        var near=silence(1360),prev:Float=0,seed:UInt32=745
        for (i,x) in room(b,gain:0.22).enumerated() {
            prev=0.55*prev+0.45*x
            seed=1664525 &* seed &+ 1013904223
            let noise=(Float(seed)/Float(UInt32.max)-0.5)*0.001
            near.append(prev*(1.0+0.22*sin(Float(i)/6000))+noise)
        }
        near+=silence(17000)
        var mpos=0,rpos=0
        while rpos<originalAudio.count || mpos<near.count {
            let toMic=min(mpos+683,near.count),toFar=min(rpos+171,originalAudio.count)
            let local=rpos==originalAudio.count || (mpos<near.count && toMic<=toFar)
            let end=local ? toMic:toFar
            let block=local ? Array(near[mpos..<end]) : Array(originalAudio[rpos..<end])
            let jitter=0.003*sin(Double(end)*0.003)
            AudioCapture.last?.delivered?(block,local,testStart+Double(end)/16000+jitter)
            if local {mpos=end} else {rpos=end}
        }
        try await finish(s)
        check("D17",s.lines.count==1 && s.echoes.count==1 && s.lines[0].speaker>0,"85 ms 延迟，低通、噪声、增益变化、3 ms 计时抖动，683 和 171 采样点输入，合并 \(s.echoes.count) 组，"+describe(s.lines))
        let firstEpoch=s.echoes.first?.id
        let secondMic=silence(11520)+b
        let isolated=try await run([],secondMic)
        check("D18",isolated.count==1 && isolated.first?.speaker==0 && s.echoes.isEmpty && firstEpoch != nil,"下一场只有麦克风发言，合并历史清空，保留 \(isolated.count) 段")
    }
}
