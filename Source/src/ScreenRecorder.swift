import Foundation
import ScreenCaptureKit
import AVFoundation
import Combine

// Only audio already enabled in the meeting can enter a movie. ScreenCaptureKit
// never opens a second audio input, even when a whole display is selected.
final class MovieAudioBus {
    private let lock=NSLock()
    private var destination: (([Float],Bool,Double)->Void)?
    func attach(_ block: (([Float],Bool,Double)->Void)?) {lock.withLock {destination=block}}
    func push(_ samples:[Float],_ mic:Bool,_ end:Double) {
        let send=lock.withLock {destination}
        send?(samples,mic,end)
    }
}

final class MovieClip:NSObject,SCStreamOutput,SCStreamDelegate {
    private let queue=DispatchQueue(label:"local.jianji.movie",qos:.userInitiated)
    fileprivate var stream:SCStream?
    private let settings=SCStreamConfiguration()
    private var mediaSource:ObjectIdentifier? // changed on the media queue
    private var firstFrameOfReplacement:(()->Void)?
    private var changing=false
    private var generation=0
    private var pulse:DispatchSourceTimer?
    private let writer:MovieEncoder
    private var closed=false // media queue
    private var didStart=false
    private var stopping=false // main thread
    private var streamStopped=false
    private var outcome:Result<URL,Error>?
    private let bus:MovieAudioBus
    var started:((Double)->Void)?
    // The media queue owns the status. An idle slide is not a suspension.
    private var suspended=false
    var suspensionChanged:((Bool)->Void)?
    var interrupted:((String)->Void)?
    var ended:((Result<URL,Error>)->Void)?

    init(filter:SCContentFilter,url:URL,bus:MovieAudioBus) throws {
        let size=filter.contentRect.size
        let scale=max(1,Double(filter.pointPixelScale))
        let (width,height)=try MovieEncoder.resolution(size.width*scale,size.height*scale)
        settings.width=width;settings.height=height
        settings.minimumFrameInterval=CMTime(value:1,timescale:24)
        settings.queueDepth=5
        settings.capturesAudio=false;settings.captureMicrophone=false
        settings.pixelFormat=kCVPixelFormatType_32BGRA
        settings.showsCursor=true;settings.scalesToFit=true
        settings.preservesAspectRatio=true
        settings.ignoreShadowsSingleWindow=true
        settings.includeChildWindows=false
        settings.shouldBeOpaque=true
        settings.streamName="简记会议 · 录屏"
        self.bus=bus
        writer=try MovieEncoder(url:url,width:width,height:height)
        super.init()
        let live=SCStream(filter:filter,configuration:settings,delegate:self)
        do {try live.addStreamOutput(self,type:.screen,sampleHandlerQueue:queue)}
        catch {writer.finish(at:ProcessInfo.processInfo.systemUptime){_ in};throw error}
        stream=live
        mediaSource=ObjectIdentifier(live)
    }
    // A filter update alone need not deliver a new surface when switching
    // back to a static slide. Start a fresh screen stream for each choice.
    // The encoder, its timeline and the audio bus remain connected throughout.
    func replace(_ filter:SCContentFilter,onReady:@escaping ()->Void) {
        guard let old=stream,!stopping,!changing else {return}
        changing=true;generation+=1
        let request=generation
        queue.sync {mediaSource=nil}
        old.stopCapture { [weak self, weak old] error in
            DispatchQueue.main.async { [weak self, weak old] in
                guard let self,let old,self.stream === old,!self.stopping else {return}
                if let error {self.interrupted?("无法完成画面切换。"+error.localizedDescription);return}
                try? old.removeStreamOutput(self,type:.screen)
                let fresh=SCStream(filter:filter,configuration:self.settings,delegate:self)
                do {try fresh.addStreamOutput(self,type:.screen,sampleHandlerQueue:self.queue)}
                catch {self.interrupted?("无法连接新画面。"+error.localizedDescription);return}
                self.stream=fresh
                self.queue.sync {
                    self.mediaSource=ObjectIdentifier(fresh)
                    self.firstFrameOfReplacement=onReady
                }
                fresh.startCapture { [weak self, weak fresh] error in
                    DispatchQueue.main.async { [weak self, weak fresh] in
                        guard let fresh else {return}
                        guard let self,self.stream === fresh,!self.stopping else {
                            if error==nil {fresh.stopCapture(completionHandler:nil)}
                            return
                        }
                        if let error {self.interrupted?("新画面未能启动，请重新选择录屏。"+error.localizedDescription)}
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+8) { [weak self] in
            guard let self,!self.stopping,self.changing,self.generation==request else {return}
            self.interrupted?("切换后未收到新画面，已停止录屏。请保持演示窗口展开后重试。")
        }
    }
    func start(){
        guard let stream else {return}
        bus.attach { [weak self] audio,mic,end in
            guard let self else {return}
            self.queue.async { [weak self] in
                guard let self,!self.closed else {return}
                do {try self.writer.mix(audio,mic:mic,end:end)} catch {self.fail(error)}
            }
        }
        let timer=DispatchSource.makeTimerSource(queue:queue)
        timer.schedule(deadline:.now()+0.16,repeating:0.16)
        timer.setEventHandler { [weak self] in
            guard let self,!self.closed else {return}
            do {try self.writer.advance(to:ProcessInfo.processInfo.systemUptime)} catch {self.fail(error)}
        }
        pulse=timer;timer.resume()
        stream.startCapture { [weak self] error in
            DispatchQueue.main.async { [weak self] in
                guard let self else {return}
                if self.stopping {
                    if error==nil {self.stream?.stopCapture(completionHandler:nil)}
                    return
                }
                if let error {self.interrupted?(error.localizedDescription)}
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+12) { [weak self] in
            guard let self,!self.stopping,!self.didStart else {return}
            self.interrupted?("未收到画面，请检查录屏权限和窗口状态。")
        }
    }
    private func fail(_ error:Error) {
        guard !closed else {return}
        closed=true
        DispatchQueue.main.async { [weak self] in
            guard let self,!self.stopping else {return}
            self.interrupted?(error.localizedDescription)
        }
    }
    func stream(_ stream:SCStream,didOutputSampleBuffer sample:CMSampleBuffer,of type:SCStreamOutputType) {
        guard type == .screen,!closed,mediaSource==ObjectIdentifier(stream),sample.isValid else {return}
        // ScreenCaptureKit sends a suspended sample without an image buffer.
        let details=CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]]
        if let code=details?.first?[.status] as? Int,code != SCFrameStatus.complete.rawValue {
            if code == SCFrameStatus.suspended.rawValue || code == SCFrameStatus.blank.rawValue {
                notifySuspension(true)
            }
            return
        }
        guard let buffer=sample.imageBuffer else {return}
        let stamp=ProcessInfo.processInfo.systemUptime
        do {
            let wasEmpty=writer.began==nil
            guard try writer.frame(buffer,at:stamp) else {return}
            notifySuspension(false)
            if let ready=firstFrameOfReplacement {
                firstFrameOfReplacement=nil
                DispatchQueue.main.async { [weak self] in
                    guard let self,!self.stopping else {return}
                    self.changing=false
                    ready()
                }
            }
            if wasEmpty,let first=writer.began {
                DispatchQueue.main.async { [weak self] in
                    guard let self,!self.stopping else {return}
                    self.didStart=true;self.started?(first)
                }
            }
        } catch {fail(error)}
    }
    private func notifySuspension(_ value:Bool) {
        guard suspended != value else {return}
        suspended=value
        DispatchQueue.main.async { [weak self] in
            guard let self,!self.stopping else {return}
            self.suspensionChanged?(value)
        }
    }
    func stream(_ stream:SCStream,didStopWithError error:Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self,self.stream === stream else {return}
            self.streamStopped=true
            if !self.stopping {self.interrupted?("画面采集已停止。"+error.localizedDescription)}
            self.deliver()
        }
    }
    func finish(){
        guard !stopping else {return}
        stopping=true
        let stopTime=ProcessInfo.processInfo.systemUptime
        bus.attach(nil)
        pulse?.cancel();pulse=nil
        queue.async { [self] in
            closed=true
            writer.finish(at:stopTime){ [weak self] result in
                DispatchQueue.main.async { [weak self] in self?.outcome=result;self?.deliver() }
            }
        }
        if let stream,!streamStopped {
            stream.stopCapture { [weak self] _ in DispatchQueue.main.async { [weak self] in
                self?.streamStopped=true;self?.deliver()
            }}
        } else {streamStopped=true}
        DispatchQueue.main.asyncAfter(deadline:.now()+4){ [weak self] in
            guard let self,!self.streamStopped else {return}
            self.streamStopped=true;self.deliver()
        }
    }
    private func deliver() {
        guard streamStopped,let outcome,let ended else {return}
        self.ended=nil
        try? stream?.removeStreamOutput(self,type:.screen)
        stream=nil
        ended(outcome)
    }
}

enum MoviePhase {case off,picking,starting,recording,saving,paused}

final class ScreenRecorder:NSObject,ObservableObject,SCContentSharingPickerObserver {
    @Published private(set) var state=MoviePhase.off
    enum SwitchState {case none, selecting, applying}
    @Published private(set) var change=SwitchState.none
    @Published private(set) var target=""
    @Published private(set) var targetName=""
    @Published private(set) var meetingWindow=false
    var canSwitch:Bool {state == .recording && change == .none && !ending && clip?.stream != nil}
    @Published private(set) var files=[URL]()
    @Published private(set) var began:Double?
    @Published var issue=""
    @Published private(set) var imagePaused=false
    private var sawSuspension=false
    private let pauseMessage="画面已暂停，声音仍在录制。请还原窗口，或用“切换画面”选择正在共享的内容。"
    private let restoredMessage="画面已恢复。暂停期间录像保留了最后一帧，请回看确认。"
    let bus=MovieAudioBus()
    private var clip:MovieClip?
    private var selected:SCContentFilter?
    private var directory:URL?
    private var pendingResume=false
    private var ending=false
    private var number=0
    private var finishedBlocks=[()->Void]()
    private var requestedScreen=false
    private var observing=false
    private var picker:SCContentSharingPicker {SCContentSharingPicker.shared}

    func reset() {
        guard clip==nil else {return}
        deactivate()
        imagePaused=false;sawSuspension=false
        state = .off;change = .none;files=[];target="";targetName="";meetingWindow=false;issue="";directory=nil;number=0
        selected=nil;pendingResume=false;ending=false;began=nil
    }
    func choose(screen:Bool,folder:URL) {
        guard state == .off,!ending else {return}
        issue=""
        if #available(macOS 27,*),!picker.isAvailable {issue="系统暂时无法提供录屏，请检查隐私与安全性设置。";return}
        requestedScreen=screen;directory=folder
        picker.defaultConfiguration=configuration(screen:screen)
        picker.maximumStreamCount=1
        picker.add(self);observing=true
        picker.isActive=true
        state = .picking
        picker.present(using:screen ? .display : .window)
    }
    private func configuration(screen:Bool) -> SCContentSharingPickerConfiguration {
        var setup=SCContentSharingPickerConfiguration()
        setup.allowedPickerModes = screen ? [.singleDisplay] : [.singleWindow]
        setup.allowsChangingSelectedContent=true
        return setup
    }
    // Only an explicit action in the recording UI opens a replacement request.
    // The picker edits the active selection. We retain the same MP4 encoder.
    func prepareChange(screen:Bool) -> SCStream? {
        guard canSwitch,let stream=clip?.stream else {return nil}
        requestedScreen=screen
        change = .selecting
        return stream
    }
    func chooseReplacement(screen:Bool) {
        guard let stream=prepareChange(screen:screen) else {return}
        picker.setConfiguration(configuration(screen:screen),for:stream)
        picker.present(for:stream,using:screen ? .display : .window)
    }
    private func deactivate() {
        change = .none
        if observing {picker.remove(self);picker.isActive=false;observing=false}
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didCancelFor stream:SCStream?) {
        DispatchQueue.main.async { [weak self] in
            guard let self else {return}
            if self.state == .picking && stream==nil {self.stop()}
            else if self.change == .selecting && (stream==nil || stream === self.clip?.stream) {
                self.change = .none
            }
        }
    }
    func contentSharingPickerStartDidFailWithError(_ error:Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self,self.state == .picking || self.change == .selecting else {return}
            self.issue="无法打开录屏选择器。"+error.localizedDescription
            if self.state == .picking {self.stop()} else {self.change = .none}
        }
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didUpdateWith filter:SCContentFilter,for stream:SCStream?) {
        DispatchQueue.main.async { [weak self] in
            guard let self,!self.ending,let folder=self.directory else {return}
            let matches=filter.style == (self.requestedScreen ? .display : .window)
            if self.state == .picking,stream==nil {
                guard matches else {
                    self.issue="未能确认选择范围，请重新选择。";self.stop();return
                }
                self.record(filter,folder:folder)
                return
            }
            guard self.state == .recording,self.change == .selecting,
                  let live=self.clip,let stream,stream === live.stream else {return}
            guard matches else {
                self.change = .none
                self.issue="选择范围与请求不符，正在继续录制原画面。"
                return
            }
            self.change = .applying
            live.replace(filter) { [weak self,weak live] in
                guard let self,let live,self.clip === live,
                      self.change == .applying,self.state == .recording,!self.ending else {return}
                self.change = .none
                self.selected=filter
                self.describe(filter)
                if !self.imagePaused && self.issue != self.restoredMessage {self.issue=""}
            }
        }
    }
    private func describe(_ filter:SCContentFilter) {
        target = filter.style == .display ? "整屏" : "窗口"
        let app=filter.style == .window ? filter.includedWindows.first?.owningApplication : nil
        let id=app?.bundleIdentifier ?? ""
        let name=app?.applicationName ?? ""
        meetingWindow = id == "com.tencent.meeting" || id.hasPrefix("com.tencent.meeting.") || name.contains("腾讯会议") || name=="VooV Meeting"
        targetName=filter.style == .display ? "整块屏幕" : (name.isEmpty ? "所选窗口" : String(name.prefix(25))+" 窗口")
    }
    // Only called with the filter returned by Apple's picker or a self-test window.
    func record(_ filter:SCContentFilter,folder:URL) {
        guard clip==nil,!ending else {return}
        imagePaused=false
        if selected == nil {sawSuspension=false;issue=""}
        selected=filter;directory=folder;pendingResume=false;began=nil
        describe(filter)
        state = .starting
        var file:URL
        repeat {
            number+=1
            file=folder.appendingPathComponent(String(format:"会议录屏-%02d.mp4",number))
        } while FileManager.default.fileExists(atPath:file.path)
        do {
            let live=try MovieClip(filter:filter,url:file,bus:bus)
            clip=live
            live.started = { [weak self] first in
                self?.began=first;self?.state = .recording
            }
            live.suspensionChanged = { [weak self,weak live] paused in
                guard let self, self.clip === live else {return}
                self.imagePaused=paused
                if paused {self.sawSuspension=true}
                self.issue=paused ? self.pauseMessage : self.restoredMessage
            }
            live.interrupted = { [weak self] reason in
                self?.issue=reason;self?.stop()
            }
            live.ended = { [weak self] result in self?.didFinish(result) }
            live.start()
        } catch {didFinish(.failure(error))}
    }
    func pause() {
        // A half-applied filter must never be reused when resuming.
        if change == .applying {selected=nil}
        change = .none
        pendingResume=false
        if state == .picking {stop();return}
        if state == .starting || state == .recording {
            if state == .starting {selected=nil}
            state = .saving
            clip?.finish()
        }
    }
    func resume() {
        guard let filter=selected,let folder=directory,!ending else {return}
        if state == .paused {record(filter,folder:folder)}
        else if state == .saving {pendingResume=true}
    }
    func stop() {
        change = .none
        selected=nil;pendingResume=false
        if let clip {
            state = .saving;clip.finish()
        } else {
            state = .off;began=nil;deactivate()
        }
    }
    func finishMeeting(_ completion:@escaping()->Void) {
        ending=true
        if clip==nil {stop();completion()}
        else {finishedBlocks.append(completion);stop()}
    }
    private func didFinish(_ result:Result<URL,Error>) {
        clip=nil;began=nil
        if imagePaused && issue==pauseMessage {issue=""}
        imagePaused=false
        switch result {
        case .success(let url):
            files.append(url)
            if sawSuspension && (issue.isEmpty || issue==restoredMessage) {
                issue="本场录屏曾暂停更新画面，相关片段可能只有声音变化。"
            }
        case .failure(let error):
            if issue.isEmpty || issue==restoredMessage {issue="录屏未完成。"+error.localizedDescription}
            selected=nil;pendingResume=false
        }
        if selected != nil && !ending {
            state = .paused
            if pendingResume {resume()}
        } else {
            state = .off;deactivate()
        }
        let blocks=finishedBlocks;finishedBlocks=[]
        for callback in blocks {callback()}
    }
}
