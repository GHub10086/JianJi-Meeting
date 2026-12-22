import SwiftUI
import AppKit

let jade = Color(red:0.02,green:0.41,blue:0.36)
let ink = Color(red:0.10,green:0.17,blue:0.21)
let quiet = Color(red:0.32,green:0.40,blue:0.44)
let mint = Color(red:0.90,green:0.965,blue:0.944)
let paper = Color(red:0.965,green:0.976,blue:0.976)
let rule = Color(red:0.86,green:0.90,blue:0.90)
let stopRed = Color(red:0.80,green:0.22,blue:0.19)
func colorFor(_ who:Int)->Color {
    if who < 0 {return quiet}
    return [jade,Color(red:0.22,green:0.35,blue:0.73),Color(red:0.65,green:0.33,blue:0.11),Color(red:0.52,green:0.29,blue:0.66),Color(red:0.67,green:0.23,blue:0.39)][who%5]
}
struct Mark: View {
    var body:some View {
        HStack(spacing:3) {
            ForEach([9,19,26,16,8],id:\.self){ h in
                Capsule().fill(Color.white).frame(width:3,height:CGFloat(h))
            }
        }.frame(width:43,height:43).background(jade,in:RoundedRectangle(cornerRadius:13))
    }
}
struct MeterView:View {
    var level:Float
    var active:Bool
    var body:some View {
        HStack(spacing:2) {
            ForEach(0..<12,id:\.self){ i in
                Capsule().fill(active && Float(i)<level*12 ? jade : rule)
                    .frame(width:3,height:CGFloat([7,11,15,10,16,19,11,15,9,13,9,6][i]))
            }
        }
    }
}
struct FlatButton:ButtonStyle {
    var fill:Color=paper
    var fg:Color=ink
    func makeBody(configuration:Configuration)->some View {
        configuration.label.font(.system(size:13,weight:.medium)).padding(.horizontal,16).frame(height:36)
            .foregroundStyle(fg).background(fill,in:RoundedRectangle(cornerRadius:10))
            .opacity(configuration.isPressed ? 0.68 : 1)
    }
}
struct EditSpeech:View {
    @ObservedObject var m:Session
    let line:Utterance
    @State var draft:String
    @State var who:Int
    @State var name:String
    @Environment(\.dismiss) var dismiss
    init(_ m:Session, line:Utterance) {
        self.m=m; self.line=line
        _draft=State(initialValue:line.text)
        _who=State(initialValue:line.speaker)
        _name=State(initialValue:m.names[line.speaker] ?? "")
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {Text("校对发言").font(.title2.bold()); Spacer();Text(clockText(line.time)).foregroundStyle(quiet).monospacedDigit()}
            if line.speaker>=0 {
                Text("统一改名　·　"+nameFor(line.speaker,m.displayNames)).fontWeight(.medium)
                TextField("留空使用默认称呼",text:$name).textFieldStyle(.roundedBorder)
                Text("同一编号会统一改名，重名时自动附加编号。").font(.caption).foregroundStyle(quiet)
            }
            Picker("本段发言人",selection:$who) {
                let choices=Array(Set((m.record?.speakers ?? [])+[0,-1])).sorted()
                ForEach(choices,id:\.self) { i in Text(nameFor(i,m.displayNames)).tag(i) }
                Text("新发言人 \(m.nextSpeaker)").tag(-2)
            }
            TextEditor(text:$draft).font(.system(size:15)).frame(height:108).padding(6)
                .background(.white,in:RoundedRectangle(cornerRadius:8))
            HStack {
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("保存更正"){
                    m.edit(id:line.id,text:draft,speaker:who,name:name,original:line.speaker)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width:450).tint(jade)
    }
}
struct SpeechRow:View {
    var line:Utterance
    var name:String
    var edit:()->Void
    var body:some View {
        HStack(alignment:.top,spacing:12) {
            let accent=colorFor(line.speaker)
            Text(line.speaker==0 ? "我" : line.speaker<0 ? "?" : String(line.speaker))
                .font(.system(size:13,weight:.semibold,design:.rounded)).foregroundStyle(accent)
                .frame(width:32,height:32).background(accent.opacity(0.095),in:Circle())
            VStack(alignment:.leading,spacing:6) {
                HStack(spacing:10) {
                    Button(name,action:edit).buttonStyle(.plain).font(.system(size:14,weight:.semibold)).foregroundStyle(accent)
                    Text(clockText(line.time)).font(.system(size:12,design:.monospaced)).foregroundStyle(quiet)
                    Spacer()
                    Button(action:edit) {Image(systemName:"pencil").font(.system(size:13)).foregroundStyle(quiet).padding(3)}
                        .help("更正文字、改名或调整发言人").buttonStyle(.plain)
                }
                Text(line.text).font(.system(size:15)).lineSpacing(5).foregroundStyle(ink)
                    .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            }
        }.padding(.vertical,10)
    }
}
struct NoteDisplay:View {
    let text:String
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            let rows=text.components(separatedBy:"\n").filter{!$0.isEmpty}
            ForEach(Array(rows.enumerated()),id:\.offset){ i,t in
                let head=t.hasPrefix("#")
                let plain=t.trimmingCharacters(in:CharacterSet(charactersIn:"# ")).replacingOccurrences(of:"**",with:"")
                if head {
                    Text(plain).foregroundStyle(jade).font(.system(size:14,weight:.semibold))
                        .padding(.top,i==0 ? 0 : 10)
                } else {
                    HStack(alignment:.firstTextBaseline,spacing:8) {
                        if plain.hasPrefix("- ") || plain.hasPrefix("* ") {Text("•").foregroundStyle(jade)}
                        Text(plain.hasPrefix("- ") || plain.hasPrefix("* ") ? String(plain.dropFirst(2)) : plain)
                            .font(.system(size:14)).lineSpacing(5).foregroundStyle(ink)
                    }.fixedSize(horizontal:false,vertical:true)
                }
            }
        }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
    }
}
struct EchoReview:View {
    @ObservedObject var m:Session
    @Environment(\.dismiss) private var dismiss
    private func row(_ line:Utterance,kept:Bool)->some View {
        let current = kept ? (m.lines.first(where:{$0.id==line.id}) ?? line) : line
        return HStack(alignment:.top,spacing:10) {
            Text(kept ? "保留" : "已合并").font(.system(size:12,weight:.medium))
                .foregroundStyle(kept ? jade:quiet).frame(width:48,alignment:.leading)
            Text(nameFor(current.speaker,m.displayNames)).font(.system(size:13,weight:.medium))
                .frame(width:94,alignment:.leading)
            Text(current.text).font(.system(size:14)).lineSpacing(4)
                .frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
        }.fixedSize(horizontal:false,vertical:true)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("回声合并记录").font(.title2.bold())
                Spacer()
                Button("完成") {dismiss()}.keyboardShortcut(.defaultAction)
            }
            Text("同一句话被麦克风和会议音频同时收录时，简记会尝试保留原声。还原后两路文字都将保留，纪要会随之更新。")
                .font(.system(size:13)).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
            Text("离开本场会议前可还原，未还原的副本不会写入文字稿。").font(.system(size:12)).foregroundStyle(quiet)
            Divider()
            ScrollView {
                LazyVStack(alignment:.leading,spacing:16) {
                    ForEach(m.echoes.reversed()) { group in
                        VStack(alignment:.leading,spacing:12) {
                            HStack {
                                Text(clockText(group.kept.first?.time ?? 0)).monospacedDigit()
                                Text("·  两路相差约 "+String(abs(group.lagMS))+" 毫秒").foregroundStyle(quiet)
                                Spacer()
                                Button("还原这组") {
                                    m.restoreEcho(group.id)
                                    if m.echoes.isEmpty {dismiss()}
                                }.disabled(!m.canUpdate)
                            }.font(.system(size:12))
                            ForEach(group.kept) {row($0,kept:true)}
                            ForEach(group.hidden) {row($0,kept:false)}
                        }.padding(15).background(paper,in:RoundedRectangle(cornerRadius:12))
                    }
                }
            }
        }.padding(22).frame(width:640,height:470).foregroundStyle(ink).tint(jade).background(.white)
    }
}
struct MeetingView:View {
    @ObservedObject var m:Session
    @ObservedObject var movie:ScreenRecorder
    init(m:Session) {self.m=m;self.movie=m.movie}
    @State private var editing:Utterance?
    @State private var following=true
    @State private var confirmSystem=false
    @State private var reviewingEchoes=false
    @State private var copied=""
    @State private var showingTargets=false
    private var statusColor:Color { m.phase == .live ? stopRed : m.phase == .done ? jade : quiet }
    private func selectVideo(screen:Bool,replacing:Bool) {
        showingTargets=false
        DispatchQueue.main.async {
            guard m.phase == .live, let folder=m.record?.folder else {return}
            if replacing {movie.chooseReplacement(screen:screen)}
            else {movie.choose(screen:screen,folder:folder)}
        }
    }
    private func videoChoice(_ name:String,_ detail:String,screen:Bool,replacing:Bool) -> some View {
        Button {selectVideo(screen:screen,replacing:replacing)} label:{
            HStack(spacing:12) {
                Image(systemName:screen ? "display" : "macwindow").font(.system(size:18))
                    .frame(width:35,height:35).foregroundStyle(jade).background(mint,in:RoundedRectangle(cornerRadius:9))
                VStack(alignment:.leading,spacing:4) {
                    Text(name).font(.system(size:14,weight:.semibold)).foregroundStyle(ink)
                    Text(detail).font(.system(size:12)).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(quiet)
            }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
            .background(paper,in:RoundedRectangle(cornerRadius:11))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func targetButton(replacing:Bool) -> some View {
        Button {showingTargets=true} label:{
            HStack(spacing:6) {
                Image(systemName:replacing ? "arrow.left.arrow.right" : "rectangle.dashed.badge.record")
                Text(replacing ? "切换画面" : "录屏")
                Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold))
            }
        }.buttonStyle(FlatButton(fill:mint,fg:jade)).fixedSize()
        .disabled(replacing && !movie.canSwitch)
        .popover(isPresented:$showingTargets,arrowEdge:.bottom) {
            VStack(alignment:.leading,spacing:12) {
                Text(replacing ? "切换录制画面" : "选择录制画面").font(.system(size:17,weight:.semibold))
                Text("自己在腾讯会议里共享时，请选择正在演示的窗口或屏幕。只选腾讯会议窗口，录不到其他应用的画面。")
                    .font(.system(size:13)).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
                videoChoice("单个窗口…","选择 PPT 放映、浏览器或会议窗口。",screen:false,replacing:replacing)
                videoChoice("整个屏幕…","选择共享的显示器。通知和其他窗口也会入镜。",screen:true,replacing:replacing)
                Text(replacing ? "确认后继续写入同一段视频。取消会保留原画面。" : "视频包含简记当前收听的声音。")
                    .font(.system(size:12)).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
            }.padding(18).frame(width:348).foregroundStyle(ink).background(Color.white)
        }
    }
    private var targetHint:String {
        if movie.change == .selecting {return "请选择要录制的画面。确认之前继续录制原画面。"}
        if movie.change == .applying {return "正在切换画面…"}
        if movie.meetingWindow {return "你在共享屏幕？请切换到实际演示的窗口或屏幕。"}
        if movie.target=="整屏" {return "这块屏幕上可见的通知和其他窗口也会入镜。"}
        return "更换共享内容后，请在这里同步切换。"
    }
    @ViewBuilder private var recordingControl:some View {
        switch movie.state {
        case .off:
            if m.phase == .live,m.record != nil {targetButton(replacing:false)}
        case .picking,.starting:
            Button { movie.stop() } label:{
                Label("取消录屏",systemImage:"xmark")
            }.buttonStyle(FlatButton(fill:mint,fg:jade))
        case .recording:
            Button {movie.stop()} label:{
                Label("停止录屏",systemImage:"stop.circle.fill")
            }.buttonStyle(FlatButton(fill:stopRed,fg:.white))
            .help("只停止并保存视频，文字转写继续")
        case .saving:
            HStack(spacing:8) { ProgressView().controlSize(.small);Text("保存视频…").foregroundStyle(quiet).font(.system(size:12)) }
        case .paused:
            Button {movie.stop()} label:{Label("结束录屏",systemImage:"stop.circle")}.buttonStyle(FlatButton(fill:paper,fg:stopRed))
                .help("保留已录片段，继续会议时仅收音")
        }
    }
    @ViewBuilder private var captureStatus:some View {
        switch movie.state {
        case .off:
            if !movie.files.isEmpty {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting(movie.files)
                } label:{
                    Label("已保存 \(movie.files.count) 段录像",systemImage:"film")
                }.buttonStyle(.plain).foregroundStyle(jade).help("在访达中显示本场录像")
            } else {
                Label(m.phase == .ready ? "未收音 · 未录屏" : "本地处理 · 未录屏",systemImage:"lock").foregroundStyle(quiet)
            }
        case .recording:
            TimelineView(.periodic(from:.now,by:1)) { _ in
                let t=ProcessInfo.processInfo.systemUptime-(movie.began ?? 0)
                HStack(spacing:6) {
                    Image(systemName:"record.circle.fill")
                    Text(movie.imagePaused ? "画面暂停" : movie.target+"录制中")
                    Text(clockText(t)).monospacedDigit()
                    Text("· 含声音")
                }.foregroundStyle(stopRed)
            }
        case .picking:Text("请在系统中选择录屏范围").foregroundStyle(quiet)
        case .starting:Text("正在连接画面…").foregroundStyle(quiet)
        case .saving:Text("正在保存 MP4…").foregroundStyle(quiet)
        case .paused:Text("录屏已暂停 · 继续后另存一段").foregroundStyle(quiet)
        }
    }
    private var mainHeader:some View {
        HStack(spacing:14) {
            Mark()
            VStack(alignment:.leading,spacing:3) {
                Text("简记").font(.system(size:21,weight:.bold))
                Text("本地会议助手").font(.system(size:12)).foregroundStyle(quiet)
            }
            Spacer()
            HStack(spacing:9) {
                Circle().fill(statusColor).frame(width:8,height:8)
                Text(m.phase.rawValue).foregroundStyle(statusColor).font(.system(size:13,weight:.medium))
                Text(clockText(m.elapsed)).monospacedDigit().font(.system(size:21,weight:.medium,design:.rounded))
            }.padding(.trailing,10)
            recordingControl
            if m.phase == .ready {
                Button {m.begin()} label:{Label("开始会议",systemImage:"play.fill")}
                    .buttonStyle(FlatButton(fill:jade,fg:.white))
                    .help("按当前音源开始收音和转写，录屏需另行开启")
            } else if m.running {
                Button { m.phase == .live ? m.pause() : m.authorize() } label:{
                    Label(m.phase == .live ? "暂停" : "继续",systemImage:m.phase == .live ? "pause.fill" : "play.fill")
                }.buttonStyle(FlatButton())
                Button {m.stop()} label:{Label("结束并整理",systemImage:"stop.fill")}.buttonStyle(FlatButton(fill:ink,fg:.white))
            } else if m.phase == .loading {
                Button("取消"){m.stop()}.buttonStyle(FlatButton())
            } else if m.phase == .finalizing {ProgressView().controlSize(.small)}
            else {
                Button {m.begin()} label:{Label(m.phase == .done ? "新会议" : "重新尝试",systemImage:"plus")}.buttonStyle(FlatButton(fill:jade,fg:.white))
                    .disabled(!m.canBegin)
                    .help(m.summarizing ? "请等待校对后的纪要完成" : !m.diskError.isEmpty ? "请重试保存或另存当前会议" : "开始新会议")
            }
        }.padding(.horizontal,26).padding(.vertical,16).background(Color.white)
    }
    private var inputStrip:some View {
        HStack(spacing:13){
            Image(systemName:"speaker.wave.2").foregroundStyle(jade)
            Picker("远端音频",selection:Binding(get:{m.source},set:{v in
                if v == .system {confirmSystem=true}
                else {m.changeInputs(to:v,mic:m.micEnabled)}
            })){
                ForEach(Source.allCases){s in Text(s.rawValue).tag(s)}
            }.labelsHidden().frame(width:162).disabled(!m.canConfigure)
            MeterView(level:m.levels[1],active:m.remoteReady)
            Divider().frame(height:22).padding(.horizontal,6)
            Toggle(m.phase == .ready ? "开始后收录麦克风" : "我的麦克风",isOn:Binding(get:{m.micEnabled},set:{m.changeInputs(to:m.source,mic:$0)}))
                .toggleStyle(.switch).controlSize(.small).disabled(!m.canConfigure || m.source == .none)
            MeterView(level:m.levels[0],active:m.micReady)
            Spacer()
            captureStatus.font(.system(size:12))
        }.padding(.vertical,13).padding(.horizontal,26).background(paper)
    }
    private func copy(_ text:String, _ key:String) {
        NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string)
        copied=key
        DispatchQueue.main.asyncAfter(deadline:.now()+1.5){if copied==key {copied=""}}
    }
    private var transcript:some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Text("会议文字稿").font(.system(size:17,weight:.semibold))
                if !m.lines.isEmpty {Text("\(m.lines.count) 段").foregroundStyle(quiet).font(.system(size:12))}
                Spacer()
                if !m.echoes.isEmpty {
                    Button("已合并 \(m.echoes.count) 组回声") {reviewingEchoes=true}
                        .buttonStyle(.plain).foregroundStyle(jade).font(.system(size:12,weight:.medium))
                        .help("查看本场的重复发言，必要时可还原")
                }
                if m.running {
                    Toggle("跟随",isOn:$following).toggleStyle(.checkbox).font(.system(size:12)).foregroundStyle(quiet)
                }
                Button(copied=="t" ? "已复制" : "复制") {copy(m.record?.transcript ?? "","t")}.disabled(m.lines.isEmpty)
            }.padding(.horizontal,24).frame(height:58)
            Divider()
            if m.lines.isEmpty {
                VStack(spacing:15) {
                    Spacer()
                    HStack(spacing:5) {
                        ForEach(0..<19,id:\.self){ i in
                            let h=CGFloat([9,18,14,32,51,28,18,38,58,73,43,26,40,52,34,19,24,15,7][i])
                            Capsule().fill(jade.opacity(0.32+0.58*sin(Double(i)*0.175))).frame(width:4,height:h)
                        }
                    }
                    Text(emptyTitle).font(.system(size:18,weight:.semibold)).padding(.top,10)
                    Text(emptyDetail).font(.system(size:13)).foregroundStyle(quiet).multilineTextAlignment(.center).lineSpacing(5)
                    Spacer()
                }.padding(.horizontal,18).frame(maxWidth:.infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:2) {
                            let visibleNames=m.displayNames
                            ForEach(m.lines) { u in
                                SpeechRow(line:u,name:nameFor(u.speaker,visibleNames)) {if m.canUpdate {m.protectEdit(u.id);editing=u}}
                            }
                            Color.clear.frame(height:1).id("end")
                        }.padding(.horizontal,23).padding(.vertical,10)
                    }.onChange(of:m.lines.count,initial:true){_,_ in if following { proxy.scrollTo("end",anchor:.bottom) }}
                     .onChange(of:following){_,v in if v {proxy.scrollTo("end",anchor:.bottom)}}
                }
            }
        }.background(.white)
    }
    private var emptyTitle:String {
        switch m.phase {
        case .ready:return "准备开始会议"
        case .loading:return m.preparing
        case .done:return "没有检测到发言"
        case .paused:return "收听已暂停"
        case .finalizing:return "正在处理最后一段声音"
        case .trouble:return "无法启动转写"
        case .live:return "等待第一段发言"
        }
    }
    private var emptyDetail:String {
        if m.phase == .ready {return "先选择音源，再点右上角的“开始会议”。\n需要记录画面时，开始后再点“录屏”。"}
        if m.phase == .loading {return "首次使用时，请在系统提示中允许录制所需的声音。"}
        if m.phase == .paused {return "暂停期间不会采集声音。"}
        if m.phase == .trouble {return "请检查权限和应用文件。"}
        if m.phase == .done {return movie.files.isEmpty ? "可以检查输入来源和系统权限，再开始一场新会议。" : "没有检测到发言。点击“打开记录文件夹”查看录像。"}
        return "说话停顿后，转写会显示在这里。\n建议佩戴耳机，减少外放回声。"
    }
    private var noteText:String {
        if let n=m.notes {return n.text}
        return Minutes.extract(m.lines,names:m.displayNames,recent:true).text
    }
    private var notes:some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Image(systemName:"text.alignleft").foregroundStyle(jade)
                Text("会议纪要").font(.system(size:17,weight:.semibold))
                Spacer()
                if m.summarizing { ProgressView().controlSize(.small) }
                else {
                    Button {m.summarize()} label:{Image(systemName:"arrow.clockwise")}.help("更新纪要").disabled(m.lines.isEmpty || !m.canUpdate)
                }
                Button(copied=="n" ? "已复制" : "复制"){copy(noteText,"n")}.disabled(m.lines.isEmpty)
            }.padding(.horizontal,20).frame(height:58)
            Divider()
            if m.lines.isEmpty {
                VStack(alignment:.leading,spacing:24) {
                    Text(m.phase == .ready ? "会议开始后，纪要会在这里更新。" : "边听边整理，结束后汇总全场。").foregroundStyle(quiet).font(.system(size:13))
                    ForEach(["会议要点","已定事项","待办事项","待确认"],id:\.self) { title in
                        HStack(spacing:12) {
                            Image(systemName:["会议要点":"list.bullet","已定事项":"checkmark.seal","待办事项":"checklist","待确认":"questionmark.circle"][title]!)
                                .foregroundStyle(jade).frame(width:29,height:29).background(mint,in:RoundedRectangle(cornerRadius:8))
                            Text(title).font(.system(size:14,weight:.medium))
                        }
                    }
                    Spacer()
                }.padding(22).frame(maxWidth:.infinity,alignment:.leading)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:17) {
                        Text(noteStatus).font(.system(size:12)).foregroundStyle(quiet)
                        NoteDisplay(text:noteText)
                    }.padding(21)
                }
            }
        }.background(Color(red:0.983,green:0.99,blue:0.988))
    }
    private var noteStatus:String {
        if m.phase == .finalizing {return "正在汇总全场发言，请稍候…"}
        if m.phase == .done && m.summarizing {return "正在更新纪要，完成后将替换上次结果…"}
        if m.notes?.generated==true {
            return m.phase == .done ? "本地 AI 整理 · 请核对人名、数字和期限" : "近期小结 · 更新至 "+clockText(m.lastSummary)
        }
        return m.phase == .done ? "AI 未完成，已保留分类摘录" : "发言摘录 · 本地 AI 将定期汇总"
    }
    private var savedCaption:String {
        guard m.savedElsewhere else {return "已保存文字稿和会议纪要"}
        return movie.files.isEmpty ? "已另存文字稿和纪要" : "已另存文字稿和纪要，录像仍在原位置"
    }
    private var foot:some View {
        HStack(spacing:10) {
            Image(systemName:m.saved ? "checkmark.circle" : "info.circle").foregroundStyle(jade)
            Text(m.phase == .ready ? "尚未收音或录屏。开始前请先告知参会人并取得同意。" : m.phase == .done && m.saved ? savedCaption : m.phase == .finalizing || m.phase == .done ? "声音采集已停止" : m.source == .none ? "多人模式会按声音区分麦克风中的说话人。请先告知参会人。" : (m.micEnabled ? "麦克风独立收音，腾讯会议静音时仍会转写。请先告知参会人。" : "仅收听所选的电脑声音。请先告知参会人。"))
                .font(.system(size:12)).foregroundStyle(quiet)
            Spacer()
            Button {m.reveal()} label:{Label("打开记录文件夹",systemImage:"folder")}
        }.padding(.horizontal,24).frame(height:49).background(paper)
    }
    var body:some View {
        VStack(spacing:0) {
            mainHeader
            inputStrip
            if movie.state == .recording {
                HStack(spacing:12) {
                    Image(systemName:movie.target=="整屏" ? "display" : "macwindow").foregroundStyle(jade)
                    Text("当前画面 · "+movie.targetName).font(.system(size:13,weight:.semibold))
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth:237,alignment:.leading)
                    Text(targetHint).font(.system(size:12)).foregroundStyle(quiet).lineLimit(2)
                    Spacer(minLength:0)
                    targetButton(replacing:true)
                }.padding(.horizontal,26).padding(.vertical,7).background(Color.white)
            }
            if !movie.issue.isEmpty {
                HStack(spacing:10) {
                    Image(systemName:"exclamationmark.triangle")
                    Text(movie.issue).font(.system(size:12)).lineLimit(3)
                    Spacer()
                    Button("关闭提示") {movie.issue=""}
                }.padding(.horizontal,23).padding(.vertical,9).foregroundStyle(Color.brown).background(Color.yellow.opacity(0.12))
            }
            if !m.notice.isEmpty || !m.diskError.isEmpty || m.silentRemote {
                HStack(spacing:10){
                    Image(systemName:"exclamationmark.triangle")
                    Text(!m.diskError.isEmpty ? m.diskError : !m.notice.isEmpty ? m.notice : "暂未收到远端声音。如对方正在说话，请检查录音权限，或切换至“所有系统声音”。")
                        .font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    if !m.diskError.isEmpty {
                        Button("重试保存") {m.persist()}.disabled(m.phase == .finalizing || (m.phase == .done && m.summarizing))
                        if m.phase == .done {
                            Button("另存…") {m.chooseSaveFolder()}.disabled(m.summarizing)
                        }
                    } else {
                        Button("隐私设置") { NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy")!) }
                    }
                }.padding(.horizontal,23).padding(.vertical,9).foregroundStyle(Color.brown).background(Color.yellow.opacity(0.12))
            }
            Divider()
            GeometryReader { g in
                HStack(spacing:0) {
                    transcript.frame(width:g.size.width*0.58)
                    Divider()
                    notes
                }
            }
            Divider()
            foot
        }.background(.white).foregroundStyle(ink).tint(jade).preferredColorScheme(.light)
        .onChange(of:movie.state) {_,_ in showingTargets=false}
        .onChange(of:m.phase) {_,_ in showingTargets=false}
        .sheet(isPresented:$reviewingEchoes){EchoReview(m:m)}
        .sheet(item:$editing){ u in EditSpeech(m,line:u)}
        .alert("收听所有系统声音？",isPresented:$confirmSystem) {
            Button("取消",role:.cancel){}
            Button("切换音源"){m.changeInputs(to:.system,mic:m.micEnabled)}
        } message:{Text("其他应用播放的通话、媒体和通知也可能进入文字稿。仅本场有效，新会议会切回腾讯会议。")}
        .frame(minWidth:890,minHeight:540)
    }
}
