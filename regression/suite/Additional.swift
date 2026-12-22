import Foundation
@main struct Additional {
    @MainActor static func main() async throws {
        let fm=FileManager.default
        func text(_ folder:URL,_ file:String) throws ->String {
            try String(contentsOf:folder.appendingPathComponent(file),encoding:.utf8)
        }
        let txt="会议文字稿.txt",md="会议纪要.md"
        let s=Session()
        try await boot(s)
        s.changeInputs(to:.system,mic:false)
        s.pause()
        AudioCapture.requested=[]
        s.authorize()
        let inMeeting=AudioCapture.requested==["所有系统声音"]
        try await finish(s)
        AudioCapture.requested=[]
        try await boot(s)
        check("R01",inMeeting && !s.micEnabled && !s.micReady && s.source == .tencent && AudioCapture.requested==["腾讯会议"],"同场恢复范围保留=\(inMeeting)，新场请求=\(AudioCapture.requested)，麦克风=\(s.micEnabled)")
        let old=s.record!.folder
        let moved=old.appendingPathExtension("away")
        s.record?.lines=[sample(1,"缓冲里的最后一句")]
        try fm.moveItem(at:old,to:moved)
        try await finish(s)
        let held=s.record!.lines
        for _ in 0..<4 {s.begin();s.persist()}
        let blocked = s.phase == .done && s.lines==held && !s.saved && !s.diskError.isEmpty && !s.canBegin
        try fm.moveItem(at:moved,to:old)
        s.persist()
        let recovered=try text(old,txt).contains("最后一句") && text(old,md).contains("最后一句")
        check("R02",blocked && recovered && s.canBegin && s.saved,"连续 4 次请求未清空=\(blocked)，恢复路径后重试两份文件完整=\(recovered)，允许新建=\(s.canBegin)")
        let invalid=Record.home.appendingPathComponent("not-a-directory")
        try Data("existing".utf8).write(to:invalid)
        let broken=Session();broken.phase = .paused
        broken.record=Record(folder:invalid,started:Date(),lines:[sample(1,"应当保留这段文字")])
        try await finish(broken)
        broken.saveElsewhere(invalid)
        let stillProtected=broken.lines.count==1 && !broken.diskError.isEmpty && !broken.canBegin
        broken.saveElsewhere(Record.home.appendingPathComponent("restored"))
        let dir=broken.record!.folder
        let intact=try text(dir,txt).contains("应当保留这段文字") && text(dir,md).contains("应当保留这段文字")
        let unmodified=try Data(contentsOf:invalid)==Data("existing".utf8)
        check("R03",stillProtected && intact && broken.saved && broken.canBegin && unmodified,"首次另存失败继续保护=\(stillProtected)，再另存两份文件成功=\(intact)，原有文件完整=\(unmodified)")
        let prior=Minutes(text:"上次成功的报告",generated:true)
        let e=Session();e.phase = .done
        var r=try Record.create();r.lines=[sample()]
        e.record=r;e.notes=prior
        try r.save(prior,final:true)
        var completions=0
        e.finished={completions+=1}
        for n in 1...3 {
            e.edit(id:r.lines[0].id,text:"第\(n)次修订，周五前提交。",speaker:1,name:"",original:1)
        }
        e.begin()
        e.stop()
        let inFlight=try e.active && !e.canBegin && e.summarizing && text(r.folder,md).contains("上次成功的报告") && text(r.folder,txt).contains("第3次修订")
        try await waitUntil{!e.summarizing}
        let latest=try text(r.folder,md)
        check("R04",inFlight && completions==1 && !e.active && e.saved && e.canBegin && latest.contains("第3次修订") && !latest.contains("第1次修订"),"校对时保留旧纪要并拦住新建=\(inFlight)，退出完成通知 \(completions) 次，最后一版已保存=\(latest.contains("第3次修订"))")
        var record=try Record.create()
        record.lines=[sample(1,"第一个"),sample(2,"第二个"),sample(3,"第三个"),sample(0,"本机")]
        record.names=[1:"小王",2:"小王",3:"小王（发言人 1）",0:"我"]
        let labels=record.labels
        let exported=record.transcript
        let all=record.speakers.map{nameFor($0,labels)}
        let fallback=Minutes.extract(record.lines,names:labels)
        check("R05",Set(all).count==4 && all.allSatisfy{exported.contains($0) && fallback.text.contains($0)},"昵称与自动后缀重合的 4 人得到 \(Set(all).count) 个不同标签")
        let table=Summarizer.validate("**三、待办事项：**\n|负责人|任务|日期|\n|:---|:---|:---|\n|外人|上线|明天|\n|\(all[1])|提交|今天|\n| |准备|周六|\n**待确认**\n- 周一能否出发",record:record).text
        check("R06",!table.contains("外人") && table.contains("待确认｜上线") && table.contains("待确认｜准备") && table.contains(all[1]+"｜提交") && table.contains("- 周一能否出发") && !table.contains("---"),table)
        let numbered=Summarizer.validate("### 行动项\n1. 陌生人 | 跟进 | 周五\n2. 我 | 通知 | 周二\n3. 没有分隔符",record:record).text
        check("R07",numbered.contains("待确认｜跟进") && numbered.contains("我｜通知") && numbered.contains("待核对") && !numbered.contains("陌生人"),numbered)
        let opposed=["我不同意通过","我不 同 意","并未达成一致","不能同意实施","提案未通过","没有决定发布时间","没有确定为本周","项目仍有异议"]
        let incorrect=opposed.filter{Minutes.extract([sample(1,$0)],names:[:]).text.contains("决策线索")}
        let yes=Minutes.extract([sample(1,"我们一致同意发布")],names:[:]).text
        check("R08",incorrect.isEmpty && yes.contains("决策线索"),"8 条异议或未决意见被错分 \(incorrect.count) 条，肯定句保留=\(yes.contains("决策线索"))")
        let long=String(repeating:"工期需复核。🎙️",count:1450)+"最后一句是明天跟进。"
        record.lines=[sample(1,long)]
        let recent=record.recentLines()
        let sections=Summarizer.sections(record)
        let merged=sections.map{String($0.split(separator:"　",maxSplits:1).last!.dropLast())}.joined()
        check("R09",recent.count==1 && recent[0].text.hasSuffix("最后一句是明天跟进。") && recent[0].text.utf8.count<=8100 && !recent[0].text.contains("�"),"超长段落含表情，近期小结保留末句，截取后 \(recent.first?.text.utf8.count ?? 0) 字节")
        check("R10",sections.count>2 && sections.allSatisfy{$0.hasPrefix("[00:00:01]  小王") && $0.utf8.count<=8600} && merged==long,"分成 \(sections.count) 段，均保留发言人，去除段首信息后完整还原=\(merged==long)")
        let blockedEdits=[("我们计划周三一起出发前往会场","我们计划周五一起出发前往会场"),("我不同意团队本周就上线","我也同意团队本周就上线"),("今天将合同支付给合作方","今天将合同交给合作方"),("客户金额为3500元下周发票","客户金额为4500元下周发票"),("今天就要给项目组开会","今天要给项目组开会"),("今天就要给项目组开会","")]
        let refused=blockedEdits.filter{!Recognition.compatible($0.0,$0.1)}.count
        check("R11",refused==blockedEdits.count,"涉及日期、否定、交易、金额、纯删除或空结果的候选被拒绝 \(refused)/\(blockedEdits.count)")
        let normal=try String(contentsOfFile:"results/normal.log",encoding:.utf8)
        let turns=normal.components(separatedBy:"\n").filter{$0.hasPrefix("[00:")}
        check("R12",turns.count==5 && turns[0].contains("大家好") && turns[3].contains("确认预算之后再告诉大家") && turns[4].contains("大家好") && normal.contains("SELF-TEST OK"),"成品自测的 171 采样点分块，开头及关键词 \(turns.filter{$0.contains("大家好") || $0.contains("确认预算之后再告诉大家")}.count)/3")
    }
}
