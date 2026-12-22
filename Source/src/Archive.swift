import Foundation

struct Minutes {
    var text: String
    var generated:Bool
    static func extract(_ lines:[Utterance], names:[Int:String], recent:Bool=false) -> Minutes {
        var groups = [[String]](repeating:[],count:4)
        let objections=["不同意","不赞成","不支持","不能同意","无法同意","并非同意","没同意","未同意","没有同意",
                        "反对","否决","不予通过","不通过","没有通过","未通过","没通过","不应通过","未决定","没决定",
                        "没有决定","不能决定","未敲定","没有敲定","不确定","没确定","没有确定","未确定","暂不",
                        "先不","不要","不打算","不建议","未达成","没有达成","有异议","拒绝","不能通过"]
        let rules = [["待定","还没","没有确定","不确定","再讨论","待确认","待解决","没定","争议","怎么办","是否","尚未","风险","还需要","？","?"],["决定","同意","最终","通过","敲定","定了","确定为","一致","确认了","达成","结论","定在","取消"],["负责","跟进","提交","安排","完成","交付","截止","之前","我会","我来","麻烦","请你","需要","要做","尽快","发给","准备"]]
        for line in lines {
            let compact=line.text.filter{!$0.isWhitespace}
            let index = objections.contains(where:compact.contains) ? 0 : rules.firstIndex(where:{rule in rule.contains(where:{line.text.contains($0)})}) ?? 3
            let excerpt = "[\(clockText(line.time))] \(nameFor(line.speaker,names))　\(line.text)"
            groups[index].append(excerpt)
        }
        var sections=[String]()
        for i in [1,2,0,3] where !groups[i].isEmpty {
            let title=["待确认线索","决策线索","行动线索","讨论摘录"][i]
            let keep = recent ? 4 : (i==3 ? 12 : groups[i].count)
            sections.append("## "+title+"\n"+groups[i].suffix(keep).map{"- "+$0}.joined(separator:"\n"))
        }
        return Minutes(text: sections.joined(separator:"\n\n"),generated:false)
    }
}
struct Record {
    var folder:URL
    let started:Date
    var lines=[Utterance]()
    var names=[Int:String]()
    var duration:Double=0
    var title:String { "会议记录 · "+started.formatted(.dateTime.year().month(.twoDigits).day().hour().minute().locale(Locale(identifier:"zh_CN"))) }
    // Compute labels once per export so the transcript, fallback and owner check agree.
    var labels:[Int:String] {
        let ids=speakers
        var result=names
        let groups=Dictionary(grouping:ids,by:{nameFor($0,names)})
        var taken=Set(groups.keys)
        for id in ids {
            let base=nameFor(id,names)
            guard (groups[base]?.count ?? 0)>1 else {continue}
            var label=base+"（"+(id < 0 ? "待辨认" : "发言人 "+String(id))+"）"
            while taken.contains(label) {label += "·"}
            taken.insert(label)
            result[id]=label
        }
        return result
    }
    var transcript:String {
        let names=labels
        return lines.map{"[\(clockText($0.time))]  \(nameFor($0.speaker,names))　\($0.text)"}.joined(separator:"\n")
    }
    // Keep the tail of an oversized turn. Never cut a Unicode character in half.
    func recentLines(limit:Int=8100) -> [Utterance] {
        var result=[Utterance](), budget=limit
        let display=labels
        for var line in lines.reversed() {
            budget-=nameFor(line.speaker,display).utf8.count+32
            if budget<=0 {break}
            if line.text.utf8.count>budget {
                var start=line.text.endIndex
                for c in line.text.reversed() {
                    let size=c.utf8.count
                    if size>budget {break}
                    budget-=size
                    start=line.text.index(before:start)
                }
                if start != line.text.endIndex {
                    line.text="…"+String(line.text[start...])
                    result.append(line)
                } else if result.isEmpty {result.append(line)}
                break
            }
            result.append(line)
            budget-=line.text.utf8.count
        }
        return result.reversed()
    }
    var speakers:[Int] {Array(Set(lines.map(\.speaker))).sorted()}
    static var home: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/简记会议",isDirectory:true) }
    static func create(base:URL=home) throws -> Record {
        let df=DateFormatter()
        df.locale=Locale(identifier:"en_US_POSIX"); df.dateFormat="yyyy-MM-dd HH.mm.ss"
        let now=Date()
        let folder=base.appendingPathComponent(df.string(from:now)+" · "+String(UUID().uuidString.prefix(4)))
        try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        // Never reuse an existing meeting folder, even in the same second.
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        return Record(folder:folder,started:now)
    }
    func saveTranscript() throws {
        guard !lines.isEmpty else {return}
        let meta = title+"\n时长 "+clockText(duration)+"　·　"+String(lines.count)+" 段发言\n"
        let txt = meta+"\n"+transcript+"\n"
        try txt.write(to:folder.appendingPathComponent("会议文字稿.txt"),atomically:true,encoding:.utf8)
    }
    func save(_ minutes:Minutes?, final:Bool=false) throws {
        guard !lines.isEmpty else {return}
        try saveTranscript()
        let meta = title+"\n时长 "+clockText(duration)+"　·　"+String(lines.count)+" 段发言\n"
        let m = minutes ?? Minutes.extract(lines,names:labels)
        let status = m.generated ? "本地 AI 整理，请核对人名、金额和日期。" : "根据发言原文提取，分类和归属请核对。"
        let md="# "+meta+"\n> "+(final ? "" : "会中草稿 · ")+status+"\n\n"+m.text+"\n"
        try md.write(to:folder.appendingPathComponent("会议纪要.md"),atomically:true,encoding:.utf8)
    }
}
