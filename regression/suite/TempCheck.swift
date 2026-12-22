import Foundation
struct Utterance {var time:Double=0;var speaker:Int=1;var text:String="星期五前提交测试报告。"}
func nameFor(_ speaker:Int,_ names:[Int:String])->String {return "发言人 1"}
func clockText(_ seconds:Double)->String {return "00:00:00"}
struct MeetingError:LocalizedError {
    var errorDescription:String?
    init(_ message:String){errorDescription=message}
}
@main struct Test {
    static func main() throws {
        let args=CommandLine.arguments
        if args.count>2 && args[1]=="-m" {
            // A substitute child confirms receipt without saving any part of the prompt.
            let marker=URL(fileURLWithPath:args[2])
            let parent=getppid()
            let data=FileHandle.standardInput.readDataToEndOfFile()
            guard args.contains("/dev/stdin"), !args.joined().contains("测试报告"),
                  String(decoding:data,as:UTF8.self).contains("星期五前提交测试报告。") else {exit(4)}
            try Data([1]).write(to:marker)
            if marker.deletingLastPathComponent().lastPathComponent=="interrupted" {
                for _ in 0..<600 {
                    if getppid() != parent {exit(0)}
                    usleep(20000)
                }
            }
            print("## 会议要点\n本次会议明确了报告的提交计划。")
            return
        }
        let temp=URL(fileURLWithPath:ProcessInfo.processInfo.environment["QA_TEMP_TEST_DIR"]!)
        var rec=Record(folder:temp,started:Date())
        rec.lines=[Utterance()]
        let engine=Summarizer(runner:URL(fileURLWithPath:args[0]),model:temp.appendingPathComponent("received"))
        let result=engine.make(rec)
        if !result.generated {exit(3)}
        print("Local pipe delivery complete")
    }
}
