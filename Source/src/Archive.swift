import Foundation

struct Minutes {
    var text: String
    var generated:Bool
    static func extract(_ lines:[Utterance], names:[Int:String], recent:Bool=false) -> Minutes {
        var groups = [[String]](repeating:[],count:4)
        let rules = [["待定","还没","没有确定","不确定","再讨论","待确认","待解决","没定","争议","怎么办","是否","尚未","风险","还需要","？","?"],["决定","同意","最终","通过","敲定","定了","确定为","一致","确认了","达成","结论","定在","取消"],["负责","跟进","提交","安排","完成","交付","截止","之前","我会","我来","麻烦","请你","需要","要做","尽快","发给","准备"]]
        for line in lines {
            let index = rules.firstIndex(where:{rule in rule.contains(where:{line.text.contains($0)})}) ?? 3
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
    let folder:URL
    let started:Date
    var lines=[Utterance]()
    var names=[Int:String]()
    var duration:Double=0
    var title:String { "会议记录 · "+started.formatted(.dateTime.year().month(.twoDigits).day().hour().minute().locale(Locale(identifier:"zh_CN"))) }
    var transcript:String { lines.map{"[\(clockText($0.time))]  \(nameFor($0.speaker,names))　\($0.text)"}.joined(separator:"\n") }
    var speakers:[Int] {Array(Set(lines.map(\.speaker))).sorted()}
    static var home: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/简记会议",isDirectory:true) }
    static func create(base:URL=home) throws -> Record {
        let df=DateFormatter()
        df.locale=Locale(identifier:"en_US_POSIX"); df.dateFormat="yyyy-MM-dd HH.mm.ss"
        let now=Date()
        let folder=base.appendingPathComponent(df.string(from:now)+" · "+String(UUID().uuidString.prefix(4)))
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        return Record(folder:folder,started:now)
    }
    func save(_ minutes:Minutes?, final:Bool=false) throws {
        guard !lines.isEmpty else {return}
        let meta = title+"\n时长 "+clockText(duration)+"　·　"+String(lines.count)+" 段发言\n"
        let txt = meta+"\n"+transcript+"\n"
        try txt.write(to:folder.appendingPathComponent("会议文字稿.txt"),atomically:true,encoding:.utf8)
        let m = minutes ?? Minutes.extract(lines,names:names)
        let status = m.generated ? "本地 AI 整理，请核对人名、金额和日期。" : "根据发言原文提取，分类和归属请核对。"
        let md="# "+meta+"\n> "+(final ? "" : "会中草稿 · ")+status+"\n\n"+m.text+"\n"
        try md.write(to:folder.appendingPathComponent("会议纪要.md"),atomically:true,encoding:.utf8)
    }
}
