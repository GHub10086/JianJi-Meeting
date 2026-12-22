import Foundation
@main struct Recovery {
    @MainActor static func main() async throws {
        let fm=FileManager.default
        let s=Session()
        try await boot(s)
        let dir=s.record!.folder
        let moved=dir.appendingPathExtension("moved")
        s.record?.lines=[sample(1,"初始段落")]
        s.persist()
        try fm.moveItem(at:dir,to:moved)
        s.record?.lines.append(sample(2,"文件夹移动后新增的段落",at:10))
        s.persist()
        try await finish(s)
        let failed = !s.saved && !s.diskError.isEmpty && s.lines.count==2
        let old=try String(contentsOf:moved.appendingPathComponent("会议文字稿.txt"),encoding:.utf8)
        try await boot(s)
        let lost=failed && s.lines.isEmpty && !old.contains("新增的段落") && s.diskError.isEmpty
        check("B26",!lost,"会中移动测试目录后结束，再开启新会议，原磁盘稿只保留早期段落=\(!old.contains("新增的段落"))，新内容从内存消失且错误清空=\(lost)")
        try await finish(s)
        let z=Session();try await boot(z)
        let path=z.record!.folder
        let new=path.appendingPathExtension("aside")
        try fm.moveItem(at:path,to:new)
        z.record?.lines=[sample(1,"保留重试内容")]
        z.persist()
        let caught = !z.diskError.isEmpty
        try fm.moveItem(at:new,to:path)
        try await finish(z)
        let restored=try String(contentsOf:path.appendingPathComponent("会议文字稿.txt"),encoding:.utf8)
        check("B27",caught && z.diskError.isEmpty && z.saved && restored.contains("保留重试内容"),"先恢复原目录再结束，可重新写入=\(z.saved)")
        let r=Session();try await boot(r)
        let u=r.record!.folder
        try fm.createDirectory(at:u.appendingPathComponent("会议纪要.md"),withIntermediateDirectories:false)
        r.record?.lines=[sample(1,"只写入第一份文档")]
        r.persist()
        let first=fm.fileExists(atPath:u.appendingPathComponent("会议文字稿.txt").path)
        check("B28",first && !r.diskError.isEmpty && !r.saved,"只有纪要写入失败时，文字稿存在=\(first)，显示保存失败=\(!r.diskError.isEmpty)，未误报全部成功=\(!r.saved)")
        try await finish(r)
    }
}
