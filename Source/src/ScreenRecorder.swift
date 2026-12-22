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
    private var stream:SCStream?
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
    private let singleWindow:Bool
    var suspensionChanged:((Bool)->Void)?
    var interrupted:((String)->Void)?
    var ended:((Result<URL,Error>)->Void)?

    init(filter:SCContentFilter,url:URL,bus:MovieAudioBus) throws {
        singleWindow=filter.style == .window
        let size=filter.contentRect.size
        let scale=max(1,Double(filter.pointPixelScale))
        let (width,height)=try MovieEncoder.resolution(size.width*scale,size.height*scale)
        let settings=SCStreamConfiguration()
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
        guard type == .screen,!closed,sample.isValid else {return}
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
            try writer.frame(buffer,at:stamp)
            notifySuspension(false)
            if wasEmpty,let first=writer.began {
                DispatchQueue.main.async { [weak self] in
                    guard let self,!self.stopping else {return}
                    self.didStart=true;self.started?(first)
                }
            }
        } catch {fail(error)}
    }
    private func notifySuspension(_ value:Bool) {
        guard singleWindow,suspended != value else {return}
        suspended=value
        DispatchQueue.main.async { [weak self] in
            guard let self,!self.stopping else {return}
            self.suspensionChanged?(value)
        }
    }
    func stream(_ stream:SCStream,didStopWithError error:Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self else {return}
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
    @Published private(set) var target=""
    @Published private(set) var files=[URL]()
    @Published private(set) var began:Double?
    @Published var issue=""
    @Published private(set) var imagePaused=false
    private var sawSuspension=false
    private var pauseMessage="窗口画面已暂停，声音仍在录制。请还原最小化的窗口。"
    private var restoredMessage="窗口画面已恢复。暂停期间录像保留了最后一帧，请回看确认。"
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
        state = .off;files=[];target="";issue="";directory=nil;number=0
        selected=nil;pendingResume=false;ending=false;began=nil
    }
    func choose(screen:Bool,folder:URL) {
        guard state == .off,!ending else {return}
        issue=""
        if #available(macOS 27,*),!picker.isAvailable {issue="系统暂时无法提供录屏，请检查隐私与安全性设置。";return}
        requestedScreen=screen;directory=folder
        var setup=SCContentSharingPickerConfiguration()
        setup.allowedPickerModes = screen ? [.singleDisplay] : [.singleWindow]
        setup.allowsChangingSelectedContent=false
        picker.defaultConfiguration=setup
        picker.maximumStreamCount=1
        picker.add(self);observing=true
        picker.isActive=true
        state = .picking
        picker.present(using:screen ? .display : .window)
    }
    private func deactivate() {
        if observing {picker.remove(self);picker.isActive=false;observing=false}
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didCancelFor stream:SCStream?) {
        DispatchQueue.main.async { [weak self] in
            if self?.state == .picking {self?.stop()}
        }
    }
    func contentSharingPickerStartDidFailWithError(_ error:Error) {
        DispatchQueue.main.async { [weak self] in
            guard self?.state == .picking else {return}
            self?.issue="无法打开录屏选择器。"+error.localizedDescription
            self?.stop()
        }
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didUpdateWith filter:SCContentFilter,for stream:SCStream?) {
        DispatchQueue.main.async { [weak self] in
            guard let self,self.state == .picking,stream==nil,let folder=self.directory else {return}
            guard filter.style == (self.requestedScreen ? .display : .window) else {
                self.issue="未能确认选择范围，请重新选择。";self.stop();return
            }
            self.record(filter,folder:folder)
        }
    }
    // Only called with the filter returned by Apple's picker or a self-test window.
    func record(_ filter:SCContentFilter,folder:URL) {
        guard clip==nil,!ending else {return}
        imagePaused=false
        if selected == nil {sawSuspension=false;issue=""}
        selected=filter;directory=folder;pendingResume=false;began=nil
        target = filter.style == .display ? "整屏" : "窗口"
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
