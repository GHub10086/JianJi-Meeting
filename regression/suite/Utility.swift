import Foundation
func check(_ id:String,_ ok:Bool,_ evidence:String){
    print("\(id)\t\(ok ? "PASS" : "FAIL")\t\(evidence.replacingOccurrences(of:"\n",with:" / "))")
}
@MainActor func waitUntil(_ f:@escaping ()->Bool) async throws {
    for _ in 0..<800 {
        if f() {return}
        try await Task.sleep(nanoseconds:20_000_000)
    }
    throw MeetingError("Timed out")
}
@MainActor func boot(_ s:Session) async throws {s.begin();try await waitUntil{s.phase != .loading}}
@MainActor func finish(_ s:Session) async throws {s.stop();try await waitUntil{s.phase == .done}}
func sample(_ id:Int=1,_ text:String="今天决定周五提交测试报告。",at:Double=1.2) -> Utterance {
    Utterance(time:at,duration:1,speaker:id,text:text)
}
