import Foundation
import AVFoundation
import CoreAudio
import Accelerate

enum Source: String, CaseIterable, Identifiable {
    case tencent = "腾讯会议"
    case system = "所有系统声音"
    case none = "仅麦克风（多人）"
    var id: String { rawValue }
}

// A converter is used only from one of the two input queues.
final class PCMConverter {
    let converter: AVAudioConverter
    let target = AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
    init?(_ from: AVAudioFormat) {
        guard from.sampleRate > 0, from.channelCount > 0,
              let c = AVAudioConverter(from:from,to:target) else { return nil }
        converter = c
        converter.primeMethod = .none
    }
    func run(_ pcm:AVAudioPCMBuffer) -> [Float] {
        let n = AVAudioFrameCount(ceil(Double(pcm.frameLength)*16000/pcm.format.sampleRate))+64
        guard let out = AVAudioPCMBuffer(pcmFormat:target,frameCapacity:n) else {return []}
        var served = false
        var error:NSError?
        let result = converter.convert(to:out,error:&error) {_,status in
            if served {status.pointee = .noDataNow; return nil}
            served=true; status.pointee = .haveData; return pcm
        }
        guard result != .error, out.frameLength>0, let p=out.floatChannelData else {return []}
        return Array(UnsafeBufferPointer(start:p[0],count:Int(out.frameLength)))
    }
}

private func check(_ status:OSStatus,_ what:String) throws {
    if status != noErr {throw MeetingError("\(what)（\(status)）")}
}

private final class OutputTap {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var io: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label:"com.local.jianji.tap",qos:.userInitiated)
    private let ids = ["com.tencent.meeting","com.tencent.meeting.services.wmexternal","com.tencent.meeting.WemeetLauncher"]
    private func tencentProcesses() -> [AudioObjectID] {
        let sys = AudioObjectID(kAudioObjectSystemObject)
        var a = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyProcessObjectList,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
        var size:UInt32=0
        guard AudioObjectGetPropertyDataSize(sys,&a,0,nil,&size) == 0, size>0 else {return []}
        var objs = [AudioObjectID](repeating:0,count:Int(size)/4)
        guard AudioObjectGetPropertyData(sys,&a,0,nil,&size,&objs)==0 else {return []}
        return objs.filter { obj in
            var prop = AudioObjectPropertyAddress(mSelector:kAudioProcessPropertyBundleID,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
            var s:Unmanaged<CFString>?
            var n=UInt32(MemoryLayout.size(ofValue:s))
            guard AudioObjectGetPropertyData(obj,&prop,0,nil,&n,&s)==0, let id=s?.takeRetainedValue() as String? else {return false}
            return ids.contains(id) || id.hasPrefix("com.tencent.meeting.")
        }
    }
    func start(_ source:Source, _ onAudio:@escaping ([Float])->Void) throws {
        let desc:CATapDescription
        if source == .tencent {
            desc = CATapDescription(monoMixdownOfProcesses:tencentProcesses())
            desc.bundleIDs = ids
            desc.isProcessRestoreEnabled = true
            desc.isExclusive = false
        } else {
            guard source == .system else {return}
            desc=CATapDescription(monoGlobalTapButExcludeProcesses:[])
        }
        desc.name="简记 · "+source.rawValue
        desc.isPrivate=true
        desc.muteBehavior = .unmuted
        do {
            try check(AudioHardwareCreateProcessTap(desc,&tap),"无法连接\(source.rawValue)音频")
            var fmt = AudioStreamBasicDescription()
            var len=UInt32(MemoryLayout.size(ofValue:fmt))
            var addr=AudioObjectPropertyAddress(mSelector:kAudioTapPropertyFormat,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
            try check(AudioObjectGetPropertyData(tap,&addr,0,nil,&len,&fmt),"读取声音格式失败")
            guard fmt.mChannelsPerFrame>0, fmt.mBytesPerFrame>0, fmt.mSampleRate>0, let format=AVAudioFormat(streamDescription:&fmt),
                  let converter=PCMConverter(format) else {throw MeetingError("系统声音格式不可用")}
            let spec:[String:Any]=[
                kAudioAggregateDeviceNameKey:"简记 · 本地转写",
                kAudioAggregateDeviceUIDKey:"com.local.jianji."+UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey:true,
                kAudioAggregateDeviceTapAutoStartKey:true,
                kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:desc.uuid.uuidString,kAudioSubTapDriftCompensationKey:true]]
            ]
            try check(AudioHardwareCreateAggregateDevice(spec as CFDictionary,&device),"无法建立系统声音输入")
            let bytes=Int(fmt.mBytesPerFrame)
            try check(AudioDeviceCreateIOProcIDWithBlock(&io,device,queue) { _, input, _, _, _ in
                let list=UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating:input))
                guard let b=list.first, b.mDataByteSize>0, b.mData != nil,
                      let pcm=AVAudioPCMBuffer(pcmFormat:format,bufferListNoCopy:input,deallocator:nil) else {return}
                let frames=Int(b.mDataByteSize)/bytes
                if frames==0 || frames>pcm.frameCapacity {return}
                pcm.frameLength=AVAudioFrameCount(frames)
                let samples=converter.run(pcm)
                if !samples.isEmpty {onAudio(samples)}
            },"无法初始化系统声音")
            try check(AudioDeviceStart(device,io),"请在系统设置中允许系统音频录制")
        } catch {
            stop()
            throw error
        }
    }
    func stop() {
        if let io {
            AudioDeviceStop(device,io)
            AudioDeviceDestroyIOProcID(device,io)
            self.io=nil
        }
        if device != 0 {AudioHardwareDestroyAggregateDevice(device); device=0}
        if tap != 0 {AudioHardwareDestroyProcessTap(tap); tap=0}
    }
    deinit {stop()}
}

final class AudioCapture {
    private let tap=OutputTap()
    private var engine:AVAudioEngine?
    private var observer:NSObjectProtocol?
    private var proc: (([Float],Bool,Double)->Void)?
    private let lock=NSLock()
    var change:(()->Void)?
    var delivered:(([Float],Bool,Double)->Void)? {
        get { lock.withLock {proc} }
        set { lock.withLock {proc=newValue} }
    }
    private func send(_ data:[Float],_ mic:Bool){
        let now=ProcessInfo.processInfo.systemUptime
        lock.withLock {proc?(data,mic,now)}
    }
    func system(_ source:Source) throws {
        try tap.start(source) {[weak self] frames in self?.send(frames,false)}
    }
    func microphone() throws {
        let live=AVAudioEngine()
        let node=live.inputNode
        let format=node.outputFormat(forBus:0)
        guard let converter=PCMConverter(format) else {throw MeetingError("未检测到可用麦克风")}
        if #available(macOS 27.0, *) {
            try node.installAudioTap(onBus:0,bufferSize:2048,format:format) {[weak self] b,_ in
                let frames=converter.run(AVAudioPCMBuffer(copying:b))
                if !frames.isEmpty {self?.send(frames,true)}
            }
        } else {
            node.installTap(onBus:0,bufferSize:2048,format:format) {[weak self] b,_ in
                let frames=converter.run(b)
                if !frames.isEmpty {self?.send(frames,true)}
            }
        }
        live.prepare()
        do {try live.start()} catch {node.removeTap(onBus:0);throw error}
        engine=live
        observer=NotificationCenter.default.addObserver(forName:.AVAudioEngineConfigurationChange,object:live,queue:.main) { [weak self] _ in
            self?.change?()
        }
    }
    func stop() {
        delivered=nil
        if let observer {NotificationCenter.default.removeObserver(observer);self.observer=nil}
        if let engine {engine.inputNode.removeTap(onBus:0);engine.stop();self.engine=nil}
        tap.stop()
    }
    deinit {stop()}
}
