import Foundation
import AVFoundation
@main struct Test {
    @MainActor static func main() async throws {
        let fm=FileManager.default
        let app=URL(fileURLWithPath:ProcessInfo.processInfo.environment["QA_APP"]!)
        let s=Session()
        try await boot(s)
        let url=s.record!.folder
        s.stop();s.stop();try await waitUntil{s.phase == .done}
        check("B01",s.lines.isEmpty && !fm.fileExists(atPath:url.path),"空会议重复结束，未留下空会议文件夹="+String(!fm.fileExists(atPath:url.path)))
        let silence=try Recognition(app.appendingPathComponent("Contents/Resources/Speech"))
        var lines=[Utterance]();silence.output={lines.append($0)}
        for i in 1...400 {silence.accept([Float](repeating:0,count:800),mic:false,end:Double(i)/20)}
        silence.finish();silence.finish()
        check("B02",lines.isEmpty,"20 秒静音后两次冲刷输出 \(lines.count) 段")
        let f=try AVAudioFile(forReading:URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent("source/Source/samples/voice1.aiff.wav"))
        let pcm=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(f.length))!
        try f.read(into:pcm)
        let raw=Array(UnsafeBufferPointer(start:pcm.floatChannelData![0],count:Int(pcm.frameLength)))
        silence.accept(Array(raw.prefix(1600)),mic:false,end:20.1);silence.finish()
        check("B03",lines.isEmpty,"100 毫秒样本未被强行归属，输出 \(lines.count) 段")
        lines=[]
        for pass in 0..<2 {
            for i in stride(from:0,to:raw.count,by:237) {
                let end=min(raw.count,i+237)
                silence.accept(Array(raw[i..<end]),mic:false,end:Double(30+pass*15)+Double(end)/16000)
            }
            silence.finish()
        }
        check("B04",lines.count==2 && abs(lines[0].time-30)<0.7 && abs(lines[1].time-45)<0.7 && lines[0].speaker==lines[1].speaker,"两次无尾静音的句子，期望 30/45 秒起；实际 "+lines.map{String(format:"%.3f",$0.time)}.joined(separator:"/"))
        let expected=["00:00:00","00:00:59","00:01:00","00:59:59","01:00:00","24:00:00","100:00:00"]
        let actual=[-0.2,59.999,60,3599,3600,86400,360000].map(clockText)
        check("B05",expected==actual,"跨分钟、小时和 100 小时 "+actual.joined(separator:","))
        var absent=false
        do {_ = try Recognition(Record.home.appendingPathComponent("no-such-models"))} catch {absent=error.localizedDescription.contains("缺少")}
        check("B06",absent,"缺失模型目录返回可理解的错误=\(absent)")
        let test=Session();test.phase = .paused
        var r=try Record.create();r.lines=[sample()];test.record=r
        test.edit(id:r.lines[0].id,text:"   \n\t",speaker:2,name:"  ",original:1)
        check("B07",test.lines[0]==r.lines[0],"空白校对保留原发言=\(test.lines[0]==r.lines[0])")
        let full=String(repeating:"张",count:23)+"🎙"
        test.edit(id:r.lines[0].id,text:"第一行\n第二行 🎤",speaker:1,name:full,original:1)
        let txt=try String(contentsOf:r.folder.appendingPathComponent("会议文字稿.txt"),encoding:.utf8)
        check("B08",test.names[1]==String(full.prefix(22)) && txt.contains("第一行\n第二行 🎤"),"长别名保留 \(test.names[1]?.count ?? 0) 字，换行和 emoji 可回读")
        var long=try Record.create()
        long.lines=(0..<2400).map{sample(1+$0%8,"第\($0)段发言。需要确认第\($0)条交付内容，跟进项目落实。",at:Double($0*3))}
        long.duration=7200
        let before=Date();try long.save(nil,final:true)
        let elapsed=Date().timeIntervalSince(before)
        let all=try String(contentsOf:long.folder.appendingPathComponent("会议文字稿.txt"),encoding:.utf8)
        let count=all.components(separatedBy:"段发言。").count-1
        check("B09",count==2400 && all.contains("第2399段发言。") && all.contains("02:00:00"),"模拟 2 小时、8 人、\(count) 段，单次写入和摘录 \(Int(elapsed*1000)) ms")
        let huge=Session();huge.phase = .paused
        var one=try Record.create()
        one.lines=[sample(1,String(repeating:"合同条款待确认。",count:660))]
        huge.record=one;huge.summarize()
        try await waitUntil{!huge.summarizing}
        let note=huge.notes?.text ?? ""
        check("B10",!note.isEmpty && !note.contains("没有可总结"),"最后一段 \(one.lines[0].text.utf8.count) 字节，会中小结："+String(note.prefix(36)))
        let err=Session();err.phase = .paused
        let invalid=Record.home.appendingPathComponent("fixture-is-a-file")
        try Data("fixture".utf8).write(to:invalid)
        var bad=Record(folder:invalid,started:Date())
        bad.lines=[sample(1,"本段尚未写入文件")];err.record=bad
        try await finish(err)
        check("B11",!err.saved && !err.diskError.isEmpty && !err.lines.isEmpty,"模拟路径不可写，出现错误=\(!err.diskError.isEmpty)，原话仍在内存 \(err.lines.count) 段")
        let old=err.lines.count
        try await boot(err)
        check("B12",!err.diskError.isEmpty || err.lines.count>0,"保存失败后直接开始新会议，内存发言 \(old)→\(err.lines.count)，仍显示失败=\(!err.diskError.isEmpty)")
        try await finish(err)
        let endSession=Session();endSession.phase = .done
        var saved=try Record.create()
        saved.lines=[sample()];endSession.record=saved
        try saved.save(Minutes(text:"原 AI 纪要",generated:true),final:true)
        endSession.edit(id:saved.lines[0].id,text:"本周五交付。",speaker:1,name:"",original:1)
        let savedMD=try String(contentsOf:saved.folder.appendingPathComponent("会议纪要.md"),encoding:.utf8)
        check("B13",!endSession.summarizing || endSession.active,"会后校对后正在重新总结=\(endSession.summarizing)，退出等待标志=\(endSession.active)，已经改写原 AI 纪要=\(!savedMD.contains("原 AI 纪要"))")
        try await waitUntil{!endSession.summarizing}
        let rapid=Session()
        try await boot(rapid)
        let same=rapid.record!.folder
        for _ in 0..<12 {rapid.pause();rapid.authorize()}
        check("B14",rapid.phase == .live && rapid.record?.folder == same && rapid.movie.state == .off,"12 次快速暂停恢复后，状态 \(rapid.phase.rawValue)，目录未变=\(rapid.record?.folder==same)")
        try await finish(rapid)
        let sizes=[(3840.0,2160.0),(2160.0,3840.0),(1919.0,1079.0),(5.0,9.0)]
        let dims=try sizes.map{try MovieEncoder.resolution($0.0,$0.1)}
        check("B15",dims.allSatisfy{min($0.0,$0.1)>=16 && max($0.0,$0.1)<=1920 && $0.0%2==0 && $0.1%2==0} && dims[0]==(1920,1080) && dims[1]==(1080,1920),"横屏、竖屏、奇数、小尺寸："+String(describing:dims))
        let invalids=[(0.0,700.0),(-3.0,5.0),(Double.nan,9.0),(8.0,Double.infinity)]
        let rejected=invalids.filter{(try? MovieEncoder.resolution($0.0,$0.1))==nil}.count
        check("B16",rejected==4,"拒绝无效尺寸 \(rejected)/4")
        let fallback=Minutes.extract([sample(1,"我不同意周五直接上线。")],names:[:])
        check("B17",!fallback.text.contains("决策线索"),"降级摘录处理否定语句："+fallback.text)
        let repeatName=Session();repeatName.phase = .paused
        var names=try Record.create();names.lines=[sample(1,"第一人"),sample(2,"第二人",at:2)]
        repeatName.record=names
        for v in names.lines {repeatName.edit(id:v.id,text:v.text,speaker:v.speaker,name:"同名",original:v.speaker)}
        let output=repeatName.record!.transcript
        check("B18",Set(repeatName.names.values).count==2 || output.contains("发言人"),"不同编号改成同一名字后文字稿："+output)
    }
}
