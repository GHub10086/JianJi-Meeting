import Foundation

// Amplitude contours at 10 ms resolution, not speech samples. Both features
// are gain-compressed so a quieter, filtered speaker echo can still match.
struct SpeechContour {
    struct Point {
        var level:Float=0
        var edge:Float=0
    }
    let points:[Point]
    init(_ audio:[Float]) {
        var frames=[Point]()
        frames.reserveCapacity(audio.count/160)
        for start in stride(from:0,to:audio.count-159,by:160) {
            var p:Float=0,q:Float=0,prev=audio[start]
            for i in start..<(start+160) {
                let x=audio[i],d=x-prev
                p+=x*x;q+=d*d;prev=x
            }
            frames.append(Point(level:sqrt(sqrt(p/160)),edge:sqrt(sqrt(q/160))))
        }
        points=frames
    }
}

struct EchoGroup:Identifiable {
    let id=UUID()
    let kept:[Utterance]
    let hidden:[Utterance]
    let lagMS:Int
}

// Match across physical sources only. No changes to the microphone, the
// process tap, the MP4 audio mix, or same-source repetitions.
struct EchoFilter {
    private struct Turn {
        let line:Utterance
        let trace:SpeechContour
        var end:Double {line.time+line.duration}
    }
    private var recent=[Turn]()
    private var epoch=0
    mutating func exclude(_ id:UUID) {recent.removeAll{$0.line.id==id}}
    mutating func ingest(_ line:Utterance,trace:SpeechContour,epoch:Int) -> EchoGroup? {
        if self.epoch != epoch {recent.removeAll();self.epoch=epoch}
        let turn=Turn(line:line,trace:trace)
        recent.removeAll{$0.end < turn.end-36}
        recent.append(turn)
        if recent.count>90 {recent.removeFirst(recent.count-90)}
        let mic=recent.filter{$0.line.speaker==0}.sorted{$0.line.time<$1.line.time}
        let far=recent.filter{$0.line.speaker != 0}.sorted{$0.line.time<$1.line.time}
        guard !mic.isEmpty,!far.isEmpty else {return nil}
        let isMic=line.speaker==0
        let added=isMic ? mic : far, other=isMic ? far : mic
        guard let last=added.last,last.line.id==line.id else {return nil}
        // Different VAD boundaries may turn one phrase into several shorter turns.
        // Compare only nearby consecutive groups ending at the new observation.
        for i in stride(from:added.count-1,through:max(0,added.count-8),by:-1) {
            let a=added[i...]
            if last.end-added[i].line.time>28 {break}
            if i+1<added.count && added[i+1].line.time-added[i].end>1.25 {break}
            for j in other.indices.reversed() where abs(other[j].end-last.end)<1.25 {
                for k in stride(from:j,through:max(0,j-7),by:-1) {
                    if k<j && other[k+1].line.time-other[k].end>1.25 {break}
                    if other[k].line.time<added[i].line.time-1.25 {break}
                    if abs(other[k].line.time-added[i].line.time)>1.25 {continue}
                    let b=other[k...j]
                    if let match=Self.match(mic:isMic ? a:b,far:isMic ? b:a) {
                        let used=Set((match.kept+match.hidden).map(\.id))
                        recent.removeAll{used.contains($0.line.id)}
                        return match
                    }
                }
            }
        }
        return nil
    }

    private static func normalized(_ group:ArraySlice<Turn>)->[Character] {
        let text=group.map{$0.line.text}.joined().precomposedStringWithCompatibilityMapping.lowercased()
        return text.filter{$0.isLetter || $0.isNumber}.map{$0}
    }
    private static func similar(_ a:[Character],_ b:[Character])->Bool {
        let count=max(a.count,b.count)
        guard min(a.count,b.count)>0,count<=480 else {return false}
        if a==b {return true}
        if count<6 {return false}
        let limit=max(1,count/5)
        guard abs(a.count-b.count)<=limit else {return false}
        // Protect different answers and conflicting commitments even if most
        // of a long sentence is identical.
        let polarity=Set("不没未无否别勿")
        guard a.filter({polarity.contains($0)})==b.filter({polarity.contains($0)}) else {return false}
        var prev=Array(0...b.count),row=prev
        for i in a.indices {
            row[0]=i+1
            for j in b.indices {
                row[j+1]=min(prev[j+1]+1,row[j]+1,prev[j]+(a[i]==b[j] ? 0:1))
            }
            swap(&row,&prev)
        }
        return prev[b.count]<=limit
    }
    private static func timeline(_ items:ArraySlice<Turn>,from t:Double)->[SpeechContour.Point] {
        var result=[SpeechContour.Point]()
        for item in items {
            let offset=Int(((item.line.time-t)*100).rounded())
            if offset>result.count {result+=Array(repeating:SpeechContour.Point(),count:offset-result.count)}
            result+=item.trace.points.dropFirst(max(0,result.count-offset))
        }
        return result
    }
    private static func match(mic:ArraySlice<Turn>,far:ArraySlice<Turn>)->EchoGroup? {
        let a=normalized(mic),b=normalized(far)
        guard similar(a,b),let m=mic.first,let f=far.first,let me=mic.last,let fe=far.last else {return nil}
        let base=min(m.line.time,f.line.time)
        let x=timeline(mic,from:base),y=timeline(far,from:base)
        let short=min(a.count,b.count)<6
        let offset=m.line.time-f.line.time
        var best = -1.0, lag=0
        let floor=short ? 0.91 : (a==b ? 0.63 : 0.69)
        for delta in -75...75 {
            let seconds=Double(delta)/100
            if abs(offset-seconds)>0.47 || abs(me.end-fe.end-seconds)>0.53 {continue}
            let i=max(delta,0),j=max(-delta,0)
            let count=min(x.count-i,y.count-j)
            if count<22 {continue}
            var sx=0.0,sy=0.0,xx=0.0,yy=0.0,xy=0.0
            var ux=0.0,uy=0.0,vx=0.0,vy=0.0,uv=0.0
            for p in 0..<count {
                let l=x[i+p],r=y[j+p]
                let u=Double(l.level),v=Double(r.level)
                let c=Double(l.edge),d=Double(r.edge)
                sx+=u;sy+=v;xx+=u*u;yy+=v*v;xy+=u*v
                ux+=c;uy+=d;vx+=c*c;vy+=d*d;uv+=c*d
            }
            let n=Double(count)
            func correlation(_ u:Double,_ v:Double,_ uu:Double,_ vv:Double,_ dot:Double) -> Double {
                let left=uu-u*u/n, right=vv-v*v/n
                guard left>1e-6,right>1e-6 else {return 0}
                return (dot-u*v/n)/sqrt(left*right)
            }
            let score=0.5*(correlation(sx,sy,xx,yy,xy)+correlation(ux,uy,vx,vy,uv))
            if score>best {best=score;lag=delta}
        }
        guard best>=floor else {return nil}
        if short && abs(lag)>38 {return nil}
        // Extra spoken amounts are significant. Only accept differing numeric
        // transcriptions with strong agreement on the signal itself.
        if a.filter({$0.isNumber}) != b.filter({$0.isNumber}) && best<0.88 {return nil}
        func power(_ z:[SpeechContour.Point])->Double {
            z.reduce(0.0){total,p in let e=Double(p.level*p.level);return total+e*e}
        }
        // Positive lag means the room microphone heard the loudspeaker later.
        // For a near-tie, prefer the stronger source; borrowed clocks can jitter.
        let local=abs(lag)<=3 ? power(x)>=power(y)*0.95 : lag<0
        let keep=(local ? mic:far).map(\.line)
        let hide=(local ? far:mic).map(\.line)
        return EchoGroup(kept:keep,hidden:hide,lagMS:lag*10)
    }
}
