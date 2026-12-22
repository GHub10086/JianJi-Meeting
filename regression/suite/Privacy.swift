import Foundation
import AVFoundation
@main struct Test {
    @MainActor static func main() async throws {
        let standby=Session()
        FakePermission.permission = .notDetermined
        try await Task.sleep(nanoseconds:250_000_000)
        let app=try String(contentsOfFile:"source/Source/src/App.swift",encoding:.utf8)
        let delegate=app.components(separatedBy:"@main struct Main")[0]
        let launchSafe = !delegate.contains(".begin()") && !delegate.contains(".authorize()")
        let idle=standby.phase == .ready && !standby.active && standby.record==nil && standby.movie.state == .off && !standby.micReady && !standby.remoteReady
        check("N01",launchSafe && idle && AudioCapture.last==nil && AudioCapture.requested.isEmpty && FakePermission.respond==nil,"应用启动和重开无自动启动调用=\(launchSafe)，初始状态=\(standby.phase.rawValue)，音频请求 \(AudioCapture.requested.count) 次，未申请麦克风权限=\(FakePermission.respond==nil)")
        standby.changeInputs(to:.tencent,mic:false)
        standby.authorize();standby.stop()
        let prepared=standby.phase == .ready && standby.record==nil && AudioCapture.requested.isEmpty && FakePermission.respond==nil
        standby.begin();standby.begin()
        try await waitUntil{standby.phase == .live}
        let micOff = !standby.micReady && !standby.micEnabled && standby.remoteReady && FakePermission.respond==nil
        check("N02",prepared && micOff && AudioCapture.requested==["腾讯会议"] && standby.movie.state == .off,"预先关闭麦克风，手动开始前零请求=\(prepared)，连续点击后请求=\(AudioCapture.requested)，录屏=\(standby.movie.state)")
        try await finish(standby)
        FakePermission.permission = .authorized
        let preselected=Session()
        AudioCapture.requested=[]
        preselected.changeInputs(to:.system,mic:false)
        let waited=AudioCapture.requested.isEmpty && preselected.phase == .ready
        try await boot(preselected)
        let oneMeeting=AudioCapture.requested==["所有系统声音"]
        try await finish(preselected)
        AudioCapture.requested=[]
        try await boot(preselected)
        check("N03",waited && oneMeeting && AudioCapture.requested==["腾讯会议"],"会前明确选择全系统音源仍等手动启动=\(waited)，只用于第一场=\(oneMeeting)，第二场请求=\(AudioCapture.requested)")
        try await finish(preselected)
        AudioCapture.requested=[]
        let s=Session()
        try await boot(s)
        check("S05",s.phase == .live && s.movie.state == .off && AudioCapture.requested==["腾讯会议","mic"],"首次手动开始请求 "+AudioCapture.requested.joined(separator:",")+" 录屏=\(s.movie.state)")
        s.changeInputs(to:.system,mic:false)
        check("S06",s.phase == .live && !s.micReady && s.remoteReady,"关闭麦克风后 micReady=\(s.micReady), remoteReady=\(s.remoteReady)")
        try await finish(s)
        AudioCapture.requested=[]
        try await boot(s)
        check("S07",!AudioCapture.requested.contains("所有系统声音"),"同一进程点击新会议后，音频适配器收到 "+AudioCapture.requested.joined(separator:","))
        s.pause()
        check("S08",AudioCapture.last?.delivered == nil && !s.remoteReady && !s.micReady,"暂停后音频回调撤销=\(AudioCapture.last?.delivered == nil)，两路就绪状态=\(s.remoteReady)/\(s.micReady)")
        try await finish(s)
        let denied=Session();FakePermission.permission = .denied
        AudioCapture.requested=[]
        try await boot(denied)
        check("S09",denied.remoteReady && !denied.micReady && !AudioCapture.requested.contains("mic") && !denied.notice.isEmpty,"拒绝麦克风后仅请求 "+AudioCapture.requested.joined(separator:",")+"，提示 "+denied.notice)
        try await finish(denied)
        AudioCapture.failRemote=true
        let both=Session();try await boot(both)
        check("S10",both.phase == .paused && !both.remoteReady && !both.micReady && both.record == nil,"均未获准时 \(both.phase.rawValue)，未创建记录=\(both.record == nil)")
        try await finish(both)
        FakePermission.permission = .notDetermined
        AudioCapture.failRemote=false
        AudioCapture.requested=[]
        let cancel=Session();cancel.begin()
        try await waitUntil{FakePermission.respond != nil}
        try await finish(cancel)
        FakePermission.permission = .authorized
        FakePermission.respond?(true)
        try await Task.sleep(nanoseconds:160_000_000)
        check("S11",cancel.phase == .done && AudioCapture.requested.isEmpty,"取消后延迟授权，实际请求数 \(AudioCapture.requested.count)")
        var busCount=0
        let bus=MovieAudioBus()
        bus.push([1],true,0)
        bus.attach {_,_,_ in busCount+=1}
        bus.push([1],true,1)
        bus.attach(nil)
        bus.push([1],false,2)
        check("S12",busCount==1,"未开启、开启、关闭共输入三次，视频端收到 \(busCount) 次")
    }
}
