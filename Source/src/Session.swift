import SwiftUI
import AppKit
import AVFoundation
import Accelerate

enum Phase: String {
    case ready="未开始", loading="正在准备", live="正在收听", paused="已暂停", finalizing="正在整理", done="已结束", trouble="需要检查"
}

final class Meter {
    private let lock=NSLock()
    private var rms:[Float]=[0,0]
    func take(_ frames:[Float],_ mic:Bool) {
        let v = vDSP.rootMeanSquare(frames)
        lock.withLock {let i=mic ? 0 : 1; rms[i]=max(rms[i],v)}
    }
    func read()->[Float] {
        lock.withLock {let result=rms; rms=[0,0]; return result}
    }
}

final class Session: ObservableObject {
    @Published var phase=Phase.ready
    @Published var elapsed=0.0
    @Published var record:Record?
    @Published var notes:Minutes?
    @Published var notice=""
    @Published var diskError=""
    @Published var remoteReady=false
    @Published var micReady=false
    @Published var micEnabled=true
    @Published var source=Source.tencent
    @Published var levels:[Float]=[0,0]
    @Published var summarizing=false
    @Published var lastSummary=0.0
    @Published var silentRemote=false
    @Published var preparing="载入本地语音模型…"
    @Published var saved=false
    @Published private(set) var savedElsewhere=false
    let movie=ScreenRecorder()
    var finished:(()->Void)?
    private var capture:AudioCapture?
    private let work=DispatchQueue(label:"com.local.jianji.asr",qos:.userInitiated)
    private let ai=DispatchQueue(label:"com.local.jianji.notes",qos:.utility)
    private var recognizer:Recognition?
    private var tick:Timer?
    private var meter=Meter()
    private var origin=0.0, latestRemote=0.0, lastRun = -100.0
    private var revision=0
    // Keep ASR cluster IDs independent of the editable, meeting-local speaker numbers.
    private var speakerMap=[Int:Int]()
    private var maxSpeaker=0
    private var summarySources=Set<UUID>()
    private var echoFilter=EchoFilter()
    @Published private(set) var echoes=[EchoGroup]()
    private var lastCount=0
    private var ticket=UUID()
    private var dataRoot:URL {Bundle.main.resourceURL!.appendingPathComponent("Speech")}
    var lines:[Utterance] {record?.lines ?? []}
    var names:[Int:String] {record?.names ?? [:]}
    var displayNames:[Int:String] {record?.labels ?? [:]}
    var nextSpeaker:Int {max(maxSpeaker,record?.speakers.max() ?? 0, names.keys.max() ?? 0)+1}
    var canBegin:Bool {diskError.isEmpty && !summarizing && (phase == .ready || phase == .done || phase == .trouble)}
    var canConfigure:Bool {phase == .ready || running}
    var running:Bool {phase == .live || phase == .paused}
    var active:Bool {running || phase == .loading || phase == .finalizing || summarizing}
    var canUpdate:Bool {phase == .live || phase == .paused || phase == .done}
    private var now:Double { ProcessInfo.processInfo.systemUptime }
    func begin(){
        guard capture==nil, canBegin else {return}
        // All-system capture is a one-meeting opt-in. Do not re-enable a muted mic.
        if phase != .ready && source == .system {source = .tencent}
        speakerMap.removeAll();maxSpeaker=0;echoFilter=EchoFilter();echoes=[];summarySources=[]
        ticket=UUID()
        movie.reset()
        let token=ticket, root=dataRoot
        phase = .loading; preparing="载入本地语音模型…"
        elapsed=0; notice=""; diskError=""; saved=false; savedElsewhere=false; record=nil
        lastRun = -100; lastCount=0; revision=0; lastSummary=0
        notes=nil; summarizing=false; silentRemote=false
        work.async { [self] in
            do {
                let engine=try Recognition(root)
                engine.measuredOutput = { [weak self] item,trace,epoch in DispatchQueue.main.async { [weak self] in
                    guard let self, self.ticket==token else {return}
                    self.add(item,trace:trace,epoch:epoch)
                }}
                DispatchQueue.main.async {
                    guard self.ticket==token, self.phase == .loading else {return}
                    self.recognizer=engine
                    self.authorize()
                }
            } catch {DispatchQueue.main.async {if self.ticket==token {self.fail(error)}}}
        }
    }
    private func fail(_ error:Error) {
        phase = .trouble; notice=error.localizedDescription
    }
    func authorize() {
        guard recognizer != nil,phase == .loading || phase == .paused else {return}
        phase = .loading
        preparing="等待系统授权…"
        let token=ticket
        if micEnabled && AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for:.audio) { _ in DispatchQueue.main.async {
                if self.phase == .loading && self.ticket==token {self.connect()}
            }}
        } else {connect()}
    }
    private func connect(){
        guard let recognizer else {return}
        let input=AudioCapture()
        var problems=[String]()
        micReady=false; remoteReady=false
        if source != .none {
            do {try input.system(source); remoteReady=true}
            catch {problems.append(error.localizedDescription)}
        }
        if micEnabled {
            if AVCaptureDevice.authorizationStatus(for:.audio) == .authorized {
                do {try input.microphone(); micReady=true} catch {problems.append(error.localizedDescription)}
            } else {problems.append("麦克风未授权，无法记录你的声音。")}
        }
        notice=problems.joined(separator:"  ")
        guard micReady || remoteReady else {
            input.stop(); movie.pause();phase = .paused
            if notice.isEmpty {notice="请选择至少一路音频。"}
            return
        }
        if record==nil {
            do {record=try Record.create()} catch {
                do {
                    record=try Record.create(base:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("简记会议"))
                    notice+=" 文稿目录不可写，已改存应用支持目录。"
                } catch {input.stop();fail(error);return}
            }
        }
        capture=input
        origin=now-elapsed; latestRemote=elapsed; silentRemote=false
        let start=origin, queue=work, meter=Meter(), solo=(source == .none)
        self.meter=meter
        let movieBus=movie.bus
        input.delivered = { frames,mic,stamp in
            meter.take(frames,mic)
            movieBus.push(frames,mic,stamp)
            queue.async {recognizer.accept(frames,mic:mic && !solo,end:stamp-start)}
        }
        input.change = { [weak self,weak input] in
            guard let self, self.phase == .live, let input, self.capture===input else {return}
            self.pause()
            self.notice="音频设备发生变化，已暂停。确认设备后点“继续”。"
        }
        phase = .live
        movie.resume()
        tick=Timer.scheduledTimer(withTimeInterval:0.16,repeats:true) { [weak self] _ in self?.refresh() }
    }
    private func refresh(){
        guard phase == .live else {return}
        let dt=now-origin
        if Int(dt) != Int(elapsed) {elapsed=dt}
        let reading=meter.read()
        levels=zip(reading,levels).map {max($1*0.54,min(1,sqrt($0)*3.1))}
        if reading[1]>0.0003 {latestRemote=dt}
        let warn=remoteReady && dt-latestRemote>18
        if silentRemote != warn {silentRemote=warn}
        if !summarizing && lines.count>lastCount && (lines.count>=3 || dt>35) && dt-lastRun>75 {summarize()}
    }
    private func closeInputs() {
        tick?.invalidate();tick=nil
        if phase == .live {elapsed=now-origin}
        capture?.stop();capture=nil
        remoteReady=false;micReady=false;levels=[0,0];silentRemote=false
    }
    func pause(keepVideo:Bool=false){
        guard phase == .live else {return}
        if !keepVideo {movie.pause()}
        closeInputs()
        phase = .paused
        if let recognizer {work.async {recognizer.finish()}}
    }
    func changeInputs(to selection:Source,mic:Bool) {
        guard canConfigure else {return}
        let restart=phase == .live
        if restart {pause(keepVideo:true)}
        source=selection
        micEnabled=selection == .none || mic
        if restart {authorize()}
    }
    func stop() {
        guard phase != .ready && phase != .finalizing && phase != .done else {return}
        closeInputs();phase = .finalizing;notice=""
        let last=recognizer
        recognizer=nil
        let drain=DispatchGroup()
        drain.enter()
        movie.finishMeeting {drain.leave()}
        drain.enter()
        work.async {
            last?.finish()
            DispatchQueue.main.async {drain.leave()}
        }
        drain.notify(queue:.main) {
            self.persist()
            if self.lines.isEmpty {self.complete(nil)}
            else {self.summarize(final:true)}
        }
    }
    private func add(_ raw:Utterance,trace:SpeechContour,epoch:Int) {
        guard record != nil else {return}
        var item=raw
        if raw.speaker>0 {
            if let mapped=speakerMap[raw.speaker] {item.speaker=mapped}
            else {
                maxSpeaker=nextSpeaker
                speakerMap[raw.speaker]=maxSpeaker
                item.speaker=maxSpeaker
            }
        }
        let i=lines.lastIndex(where:{$0.time<=item.time}).map{$0+1} ?? 0
        record?.lines.insert(item,at:i)
        if let group=echoFilter.ingest(item,trace:trace,epoch:epoch) {
            let hidden=Set(group.hidden.map(\.id))
            record?.lines.removeAll{hidden.contains($0.id)}
            echoes.append(group)
            // A pending draft may already contain both copies.
            if !summarySources.isDisjoint(with:hidden) {
                revision+=1;notes=nil;lastCount=0;lastRun = -100
            }
        }
        persist()
    }
    func restoreEcho(_ id:UUID) {
        guard canUpdate,let i=echoes.firstIndex(where:{$0.id==id}),record != nil else {return}
        let group=echoes.remove(at:i)
        for line in group.hidden {
            let place=lines.lastIndex(where:{$0.time<=line.time}).map{$0+1} ?? 0
            record?.lines.insert(line,at:place)
        }
        revision+=1;lastCount=0;lastRun = -100
        if phase == .done {summarize()} else {notes=nil}
        persist()
    }
    func protectEdit(_ id:UUID) {echoFilter.exclude(id)}
    func edit(id:UUID,text:String,speaker:Int,name:String,original:Int) {
        guard let index=lines.firstIndex(where:{$0.id==id}),canUpdate else {return}
        let clean=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty else {return}
        // -2 means "new" until Save, including when another speaker arrived with the sheet open.
        let destination = speaker == -2 ? nextSpeaker : speaker
        guard destination >= -1 else {return}
        echoFilter.exclude(id)
        maxSpeaker=max(maxSpeaker,destination)
        record?.lines[index].speaker=destination; record?.lines[index].text=clean
        if original>=0 {
            let cleanName=name.components(separatedBy:.newlines).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
            record?.names[original]=cleanName.isEmpty ? nil : String(cleanName.prefix(22))
        }
        lastCount=0;lastRun = -100
        revision+=1
        if phase == .done {summarize()} else {notes=nil}
        persist()
    }
    func persist(){
        guard record != nil && !lines.isEmpty else {return}
        record?.duration=elapsed
        do {
            if phase == .done && summarizing {
                // Keep the last complete minutes until the latest revision is ready.
                try record?.saveTranscript()
                saved=false
            } else {
                try record?.save(notes,final:phase == .done)
                saved=true
            }
            diskError=""
        } catch { saved=false;diskError="保存失败，请复制文字稿。"+error.localizedDescription }
    }
    func saveElsewhere(_ parent:URL) {
        guard phase == .done, !summarizing, let old=record, !old.lines.isEmpty else {return}
        do {
            let fresh=try Record.create(base:parent)
            var copy=old
            copy.folder=fresh.folder
            try copy.save(notes,final:true)
            record=copy
            saved=true; diskError=""
            savedElsewhere=true
        } catch {saved=false;diskError="另存失败，请重试或复制文字稿。"+error.localizedDescription}
    }
    func chooseSaveFolder() {
        let panel=NSOpenPanel()
        panel.canChooseFiles=false;panel.canChooseDirectories=true
        panel.allowsMultipleSelection=false;panel.canCreateDirectories=true
        panel.prompt="另存到这里"
        panel.message="会在所选位置新建文件夹，保存本场文字稿和纪要。已录视频保留在原位置。"
        if panel.runModal() == .OK, let url=panel.url {saveElsewhere(url)}
    }
    func summarize(final:Bool=false){
        guard var snapshot=record,!snapshot.lines.isEmpty else {return}
        if !final && summarizing {return}
        summarizing=true;lastRun=elapsed;lastCount=lines.count
        let token=ticket,rev=revision,at=elapsed
        if !final && phase != .done {
            snapshot.names=snapshot.labels
            snapshot.lines = snapshot.recentLines()
        }
        summarySources=Set(snapshot.lines.map(\.id))
        let frozen=snapshot
        ai.async {
            let result=Summarizer.local.make(frozen)
            DispatchQueue.main.async {
                guard self.ticket==token else {return}
                if final { self.complete(result);return }
                if self.phase == .finalizing {return}
                self.summarizing=false
                if rev != self.revision {
                    if self.phase == .done {self.summarize()}
                    return
                }
                self.notes=result;self.lastSummary=at;self.persist()
                if self.phase == .done {self.finished?()}
            }
        }
    }
    private func complete(_ result:Minutes?){
        echoFilter=EchoFilter()
        phase = .done; summarizing=false; notes=result; lastSummary=elapsed
        persist()
        if lines.isEmpty, let dir=record?.folder,
           let files=try? FileManager.default.contentsOfDirectory(atPath:dir.path),files.isEmpty {
            try? FileManager.default.removeItem(at:dir);record=nil
        }
        finished?()
    }
    func reveal() {
        let url=record?.folder ?? Record.home
        if FileManager.default.fileExists(atPath:url.path) {NSWorkspace.shared.open(url)}
        else {NSWorkspace.shared.open(url.deletingLastPathComponent())}
    }
}
