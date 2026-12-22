import Foundation
import AVFoundation
@main struct Test {
    @MainActor static func main() async throws {
        let app=URL(fileURLWithPath:ProcessInfo.processInfo.environment["QA_APP"]!)
        let input=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("source/Source/samples")
        func speech(_ n:Int)throws->[Float] {
            let f=try AVAudioFile(forReading:input.appendingPathComponent("voice\(n).aiff.wav"))
            let pcm=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(f.length))!
            try f.read(into:pcm)
            guard pcm.format.sampleRate == 16000 else {throw MeetingError("Expected 16 kHz")}
            return Array(UnsafeBufferPointer(start:pcm.floatChannelData![0],count:Int(pcm.frameLength)))+[Float](repeating:0,count:14900)
        }
        let s=Session()
        try await boot(s)
        var offset=0
        let origin=ProcessInfo.processInfo.systemUptime
        func feed(_ n:Int,mic:Bool=false) throws {
            let a=try speech(n)
            for i in stride(from:0,to:a.count,by:512) {
                let part=Array(a[i..<min(i+512,a.count)])
                offset+=part.count
                AudioCapture.last?.delivered?(part,mic,origin+Double(offset)/16000)
            }
        }
        try feed(1);try feed(2);try feed(3);try feed(4);try feed(1,mic:true)
        s.pause()
        try await waitUntil{s.lines.count>=5}
        check("L01",s.lines.map(\.speaker)==[1,2,1,2,0],"分组="+String(describing:s.lines.map(\.speaker)))
        let starts=s.lines.map(\.time)
        check("L02",starts==starts.sorted() && Set(starts).count==5,"时间戳="+starts.map{clockText($0)}.joined(separator:","))
        check("L03",s.lines[0].text.contains("下周三") && s.lines[1].text.contains("星期五") && s.lines[2].text.contains("宣传预算"),"保留发布日期、交付日、待确认事项")
        check("L04",s.lines[3].text.contains("预算") && s.lines[3].text.contains("大家"),"输入含“确认预算之后再告诉大家”，实际="+s.lines[3].text)
        let line=s.lines[1]
        s.edit(id:line.id,text:"我负责测试。",speaker:2,name:"小王",original:2)
        check("L05",s.names[2]=="小王" && s.lines[1].text=="我负责测试。" && s.record!.transcript.components(separatedBy:"小王").count==3,"统一改名，含“小王”的段数="+String(s.record!.transcript.components(separatedBy:"小王").count-1))
        let edited=s.lines[2]
        s.edit(id:edited.id,text:edited.text,speaker:2,name:"",original:1)
        check("L06",s.lines[0].speaker==1 && s.lines[2].speaker==2,"更改一段归属后编号="+String(describing:s.lines.map(\.speaker)))
        s.authorize()
        check("L07",s.phase == .live && s.lines.count==5 && s.micReady && s.remoteReady,"继续时保留发言 \(s.lines.count) 段，两路状态 \(s.micReady)/\(s.remoteReady)")
        let saved=s.record!.folder
        let md=saved.appendingPathComponent("会议纪要.md")
        let tmp=try String(contentsOf:md,encoding:.utf8)
        try await finish(s)
        let text=try String(contentsOf:saved.appendingPathComponent("会议文字稿.txt"),encoding:.utf8)
        let end=try String(contentsOf:md,encoding:.utf8)
        check("L08",s.phase == .done && s.saved && tmp.contains("会中草稿") && !end.contains("会中草稿") && text.contains("我负责测试。"),"在会草稿改为终稿、文字更正已保存，文件数=\((try? FileManager.default.contentsOfDirectory(atPath:saved.path).count) ?? 0)")
        check("L09",s.notes?.generated==false && end.contains("根据发言原文提取") && end.contains("小王"),"独立测试程序无捆绑模型时，保存标明来源的摘录")
        try await boot(s)
        check("L10",s.record?.folder != saved && s.lines.isEmpty && s.names.isEmpty && s.movie.files.isEmpty,"新会议目录、文字及别名隔离，保留原目录=\(FileManager.default.fileExists(atPath:saved.path))")
        try feed(1);try feed(3)
        try await waitUntil{s.lines.count==2}
        let moved=s.lines[1]
        let newID=(s.record!.speakers.max() ?? 0)+1
        s.edit(id:moved.id,text:moved.text,speaker:newID,name:"",original:1)
        s.edit(id:moved.id,text:moved.text,speaker:newID,name:"手工人员",original:newID)
        try feed(2)
        try await waitUntil{s.lines.count==3}
        let latest=s.lines[2]
        check("L11",latest.speaker != newID,"将第二段手工分配为编号 \(newID)，随后不同声音首次出现却被分配为 \(latest.speaker)，显示 "+nameFor(latest.speaker,s.names))
        let reserved=s.nextSpeaker
        try feed(4);try feed(1)
        try await waitUntil{s.lines.count==5}
        let ids=s.lines.map(\.speaker)
        check("R13",ids==[1,2,3,3,1],"重新交替发言时的分组="+String(describing:ids))
        let last=s.lines[4]
        s.edit(id:last.id,text:last.text,speaker:-2,name:"",original:1)
        check("R14",reserved==4 && s.lines[4].speaker==4 && s.nextSpeaker==5 && s.names[2]=="手工人员","再次手动新建编号 \(s.lines[4].speaker)，下一个空闲编号 \(s.nextSpeaker)")
        try await finish(s)
        var rec=try Record.create()
        rec.lines=[sample(1),sample(2,"宣传预算还没有确定。",at:3)]
        let filtered=Summarizer.validate("## 待办事项\n- 旁人｜交付报告｜周五\n- 发言人 1｜整理材料｜周四",record:rec).text
        check("L12",filtered.contains("待确认｜交付报告") && filtered.contains("发言人 1｜整理材料"),filtered)
        let plain=Summarizer.validate("**待办事项**\n- 旁人｜交付报告｜周五",record:rec).text
        check("L13",!plain.contains("旁人｜"),"粗体标题下的结果="+plain)
        let actual=Summarizer(runner:app.appendingPathComponent("Contents/Helpers/llama-completion"),model:app.appendingPathComponent("Contents/Resources/qwen.gguf"))
        rec.lines=[sample(1,"我们决定下周三发布新版本。"),sample(2,"我负责准备测试报告，星期五之前发到群里。",at:8),sample(1,"宣传预算还没有确定，需要下一次会议再讨论。",at:16)]
        let ai=actual.make(rec)
        check("L14",ai.generated && ai.text.contains("下周三") && ai.text.contains("测试报告") && ai.text.contains("宣传预算") && ai.text.contains("待确认"),"真实本地摘要："+ai.text)
        let s2=Session();try await boot(s2)
        AudioCapture.last?.change?()
        check("L15",s2.phase == .paused && !s2.micReady && !s2.remoteReady && s2.notice.contains("设备"),"模拟麦克风设备变化后 "+s2.phase.rawValue+"，"+s2.notice)
        try await finish(s2)
    }
}
