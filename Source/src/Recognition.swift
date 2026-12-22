import Foundation
import Accelerate

struct MeetingError: LocalizedError {
    var errorDescription: String?
    init(_ s: String) { errorDescription = s }
}
struct Utterance: Identifiable, Codable, Hashable {
    var id = UUID()
    var time: Double
    var duration: Double
    var speaker: Int // 0 = microphone, positive = remote, -1 = insufficient speech
    var text: String
}
func clockText(_ seconds: Double) -> String {
    let n = max(0,Int(seconds))
    return String(format: "%02d:%02d:%02d", n/3600, n/60%60, n%60)
}
func nameFor(_ speaker: Int, _ names: [Int:String]) -> String {
    if let name = names[speaker], !name.isEmpty { return name }
    return speaker == 0 ? "我" : speaker < 0 ? "待辨认" : "发言人 \(speaker)"
}

private final class Voices {
    private let encoder: OpaquePointer
    private let dimension: Int
    private var centers = [[Float]]()
    private var counts = [Int]()
    init(_ root: URL) throws {
        var c = SherpaOnnxSpeakerEmbeddingExtractorConfig()
        c.num_threads = 2
        guard let h = root.appendingPathComponent("camp.onnx").path.withCString({ p in
            c.model = p
            return SherpaOnnxCreateSpeakerEmbeddingExtractor(&c)
        }) else { throw MeetingError("发言人模型无法加载") }
        encoder = h
        dimension = Int(SherpaOnnxSpeakerEmbeddingExtractorDim(h))
    }
    deinit { SherpaOnnxDestroySpeakerEmbeddingExtractor(encoder) }
    private func vector(_ audio:[Float]) -> [Float]? {
        guard audio.count >= 10000, let s = SherpaOnnxSpeakerEmbeddingExtractorCreateStream(encoder) else {return nil}
        defer { SherpaOnnxDestroyOnlineStream(s) }
        SherpaOnnxOnlineStreamAcceptWaveform(s,16000,audio,Int32(audio.count))
        SherpaOnnxOnlineStreamInputFinished(s)
        guard SherpaOnnxSpeakerEmbeddingExtractorIsReady(encoder,s) != 0,
              let p = SherpaOnnxSpeakerEmbeddingExtractorComputeEmbedding(encoder,s) else {return nil}
        defer { SherpaOnnxSpeakerEmbeddingExtractorDestroyEmbedding(p) }
        let v = Array(UnsafeBufferPointer(start:p,count:dimension))
        let norm = sqrt(vDSP.dot(v,v))
        return norm.isFinite && norm > 0 ? vDSP.divide(v,norm) : nil
    }
    func identify(_ samples:[Float]) -> Int {
        guard let v = vector(samples) else {return -1}
        let scores = centers.map { vDSP.dot($0,v) }
        let short = samples.count < 22500
        if ProcessInfo.processInfo.arguments.contains("--scores") {print("speaker",samples.count,scores)}
        if let idx = scores.indices.max(by:{scores[$0]<scores[$1]}), scores[idx] >= (short ? 0.31 : 0.40) {
            if !short && scores[idx] > 0.44 {
                let n = Float(min(8,counts[idx]))
                let sum = zip(centers[idx],v).map { $0*n+$1 }
                centers[idx] = vDSP.divide(sum,sqrt(vDSP.dot(sum,sum)))
                counts[idx] += 1
            }
            return idx+1
        }
        if short {return -1}
        centers.append(v); counts.append(1)
        return centers.count
    }
}
private final class Gate {
    let vad: OpaquePointer
    var received = 0, voiced = 0
    init(_ root:URL) throws {
        var c = SherpaOnnxVadModelConfig()
        c.sample_rate = 16000; c.num_threads = 1
        c.silero_vad.threshold = 0.46
        c.silero_vad.min_silence_duration = 0.49
        c.silero_vad.min_speech_duration = 0.21
        c.silero_vad.window_size = 512
        c.silero_vad.max_speech_duration = 11.0
        guard let h = root.appendingPathComponent("vad.onnx").path.withCString({ p in
            c.silero_vad.model = p
            return SherpaOnnxCreateVoiceActivityDetector(&c,60)
        }) else {throw MeetingError("语音检测模型无法加载")}
        vad = h
    }
    deinit {SherpaOnnxDestroyVoiceActivityDetector(vad)}
    func feed(_ frames:[Float], end: Double, flush: Bool = false, callback: ([Float],Double) -> Void) {
        if !frames.isEmpty {
            SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad,frames,Int32(frames.count))
            received += frames.count
        }
        if SherpaOnnxVoiceActivityDetectorDetected(vad) != 0 {voiced+=frames.count} else {voiced=0}
        if flush || voiced>192000 {SherpaOnnxVoiceActivityDetectorFlush(vad); voiced=0}
        while SherpaOnnxVoiceActivityDetectorEmpty(vad) == 0, let p = SherpaOnnxVoiceActivityDetectorFront(vad) {
            let seg = p.pointee
            let samples = Array(UnsafeBufferPointer(start:seg.samples,count:Int(seg.n)))
            let start = max(0,end-Double(received-Int(seg.start))/16000)
            SherpaOnnxDestroySpeechSegment(p)
            SherpaOnnxVoiceActivityDetectorPop(vad)
            if samples.count >= 3900 { callback(samples,start) }
        }
        if flush {SherpaOnnxVoiceActivityDetectorReset(vad); received=0;voiced=0}
    }
}

// Only speech-sized buffers and in-session speaker centroids live in memory.
final class Recognition {
    private let recognizer: OpaquePointer
    private let voices: Voices
    private let gates: [Gate]
    private var lastEnd = [0.0,0.0]
    private var segmentation: OpaquePointer?
    var output: (Utterance) -> Void = {_ in}
    init(_ root:URL) throws {
        for file in ["camp.onnx","vad.onnx","model.int8.onnx","tokens.txt"] where !FileManager.default.fileExists(atPath:root.appendingPathComponent(file).path) {
            throw MeetingError("缺少本地模型文件 \(file)，请检查应用是否完整。")
        }
        voices = try Voices(root)
        gates = try [Gate(root),Gate(root)]
        var c = SherpaOnnxOfflineRecognizerConfig()
        c.feat_config.sample_rate = 16000
        c.feat_config.feature_dim = 80
        c.model_config.num_threads = 4
        c.model_config.sense_voice.use_itn = 1
        let h = root.appendingPathComponent("model.int8.onnx").path.withCString { model in
            root.appendingPathComponent("tokens.txt").path.withCString { tokens in
                "auto".withCString { lang in
                    "greedy_search".withCString { mode in
                        c.model_config.tokens = tokens; c.model_config.sense_voice.model = model
                        c.model_config.sense_voice.language = lang; c.decoding_method = mode
                        return SherpaOnnxCreateOfflineRecognizer(&c)
                    }
                }
            }
        }
        guard let h else {throw MeetingError("无法初始化离线转写")}
        recognizer = h
        let seg = root.appendingPathComponent("segment.onnx").path
        if FileManager.default.fileExists(atPath:seg) {
            var d = SherpaOnnxOfflineSpeakerDiarizationConfig()
            d.segmentation.num_threads=2; d.embedding.num_threads=2
            d.clustering.num_clusters = -1; d.clustering.threshold = 0.53
            d.min_duration_on = 0.35; d.min_duration_off = 0.28
            segmentation = seg.withCString { p in
                root.appendingPathComponent("camp.onnx").path.withCString { e in
                    d.segmentation.pyannote.model = p; d.embedding.model = e
                    return SherpaOnnxCreateOfflineSpeakerDiarization(&d)
                }
            }
        }
    }
    deinit {
        SherpaOnnxDestroyOfflineRecognizer(recognizer)
        if let h = segmentation {SherpaOnnxDestroyOfflineSpeakerDiarization(h)}
    }
    private func segments(_ audio: [Float]) -> [Range<Int>] {
        let full = [0..<audio.count]
        guard audio.count > 48000, let seg = segmentation,
            let r = SherpaOnnxOfflineSpeakerDiarizationProcess(seg,audio,Int32(audio.count)) else { return full }
        defer {SherpaOnnxOfflineSpeakerDiarizationDestroyResult(r)}
        let n = Int(SherpaOnnxOfflineSpeakerDiarizationResultGetNumSegments(r))
        guard n>1, let p = SherpaOnnxOfflineSpeakerDiarizationResultSortByStartTime(r) else {return full}
        defer {SherpaOnnxOfflineSpeakerDiarizationDestroySegment(p)}
        var cuts = [0]
        for i in 1..<n where p[i].speaker != p[i-1].speaker {
            let split = Int((p[i-1].end+p[i].start)*8000)
            if split-cuts.last! > 14000 && audio.count-split > 14000 && p[i].end-p[i].start > 0.65 {
                cuts.append(split)
            }
        }
        cuts.append(audio.count)
        return zip(cuts,cuts.dropFirst()).map { $0..<$1 }
    }
    private func decode(_ audio:[Float]) -> String {
        guard let stream = SherpaOnnxCreateOfflineStream(recognizer) else {return ""}
        defer {SherpaOnnxDestroyOfflineStream(stream)}
        SherpaOnnxAcceptWaveformOffline(stream,16000,audio,Int32(audio.count))
        SherpaOnnxDecodeOfflineStream(recognizer,stream)
        guard let p = SherpaOnnxGetOfflineStreamResult(stream) else {return ""}
        defer {SherpaOnnxDestroyOfflineRecognizerResult(p)}
        return String(cString:p.pointee.text).replacingOccurrences(of:"<\\|[^>]*\\|>",with:"",options:.regularExpression).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    func accept(_ samples:[Float], mic: Bool, end: Double, flush: Bool = false) {
        let idx = mic ? 0 : 1
        if !samples.isEmpty {lastEnd[idx]=end}
        gates[idx].feed(samples,end:lastEnd[idx],flush:flush) { audio,start in
            let parts = mic ? [0..<audio.count] : self.segments(audio)
            for range in parts {
                let part = Array(audio[range])
                let text = self.decode(part)
                if !text.isEmpty {
                    let who = mic ? 0 : self.voices.identify(part)
                    output(Utterance(time:start+Double(range.lowerBound)/16000, duration:Double(range.count)/16000,speaker:who,text:text))
                }
            }
        }
    }
    func finish() {
        for mic in [true,false] { accept(Array(repeating:0,count:11264),mic:mic,end:lastEnd[mic ? 0 : 1]+0.704,flush:true) }
    }
}
