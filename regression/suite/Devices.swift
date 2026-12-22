import Foundation
import AVFoundation
enum Source:String,CaseIterable,Identifiable {
    case tencent="腾讯会议", system="所有系统声音", none="仅麦克风（多人）"
    var id:String {rawValue}
}
enum FakePermission {
    static var permission:AVAuthorizationStatus = .authorized
    static var respond:((Bool)->Void)?
    static func authorizationStatus(for:AVMediaType)->AVAuthorizationStatus {permission}
    static func requestAccess(for:AVMediaType,completionHandler:@escaping (Bool)->Void){respond=completionHandler}
}
final class AudioCapture {
    static var requested:[String]=[]
    static var failRemote=false
    static var last:AudioCapture?
    var change:(()->Void)?
    var delivered:(([Float],Bool,Double)->Void)?
    init(){Self.last=self}
    func system(_ source:Source) throws {
        Self.requested.append(source.rawValue)
        if Self.failRemote {throw MeetingError("模拟系统声音未获授权")}
    }
    func microphone() throws {Self.requested.append("mic")}
    func stop(){delivered=nil}
}
