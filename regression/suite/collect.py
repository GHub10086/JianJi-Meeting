from pathlib import Path
import csv,re,sys,collections
root=Path("results")
alltests={}
for filename in ['EchoCheck.tsv','switch.log','Additional.tsv','Security.tsv','Privacy.tsv','Logic.tsv','Boundary.tsv','Recovery.tsv','video-edge.log','visibility.log']:
    for line in (root/filename).read_text().splitlines():
        if re.match('^[SLBRND][0-9][0-9]\\t',line):
            id_,state,desc=line.split('\t',2)
            assert id_ not in alltests
            alltests[id_]=(state,desc)
for id_,file,word in [('L16','movie.log','MOVIE SELF-TEST OK'),('L17','window.log','WINDOW TEST OK')]:
    data=(root/file).read_text()
    times=re.findall(r'duration ([0-9.]+) video ([0-9.]+) .*? audio ([0-9.]+)',data)
    if word in data and times:
        desc='；'.join(f'总长 {s}s，画轨 {v}s，音轨 {a}s' for s,v,a in times)
        desc+='。实际解码和两路音调检测通过。'
        alltests[id_]=('PASS',desc)
    else:alltests[id_]=('FAIL','请检查原始媒体日志')
labels=[
'成品签名和组件写权限|三个模型文件的构建哈希|正常退出后的文件与目录权限|临时提示文件权限与正常清理|首次手动开始的默认音源及录屏状态|关闭麦克风后的采集状态|新会议的系统声音授权范围|暂停后停止投递声音|麦克风被拒时降级|两路均不可用时安全暂停|取消后不因迟到授权启动|录屏开关隔离音频输入|摘要进程异常结束后的临时文件',
'两位远端交替及本机发言分组|转写时间戳顺序|发布日期、交付日及预算词识别|指定语句的关键词保真|统一改名及文字校对|单段改归属|继续时保留上下文|会议草稿与最终保存|摘要组件缺失时回退摘录|新旧会议的文本和别名隔离|手动新增与自动识别的编号隔离|二级标题下负责人校验|粗体标题下负责人校验|本地千问对三段定稿的要点覆盖|模拟音频设备切换后暂停|8 秒双音混合及中途静音|真实测试窗口录屏、暂停、恢复与结束',
'空会议重复结束|20 秒静音与重复冲刷|100 毫秒极短输入|末尾无静音与识别器重置|跨分钟、小时与 100 小时显示|缺少语音模型文件|空白校对拦截|长别名、换行及表情|2400 段文字稿一次保存|单段超长会中小结|不能写入时显示错误并保留内存|保存失败后点新会议|会后修改与退出等待状态|连续 12 次暂停与恢复|横屏、竖屏、奇数和很小尺寸|零、负数与非有限尺寸|降级摘录的否定语义|两位同名人员的导出区分|首帧前结束录屏|帧尺寸突变|静态画面 13 秒无音频输入|原视频同名时避免覆盖|窗口被完全遮挡|窗口最小化停帧提醒|窗口还原后画面恢复|移动目录再开新会的恢复保护|恢复目录后再结束|纪要单独失败时保留文字稿']
labels.append('跨会议收音和静音状态|连续保存失败后恢复并重试|另存失败后再次另存|连续校对与延迟退出|同名和自动后缀重合|中文序号与粗体表格校验|编号待办和缺失列|反对语义与肯定语义|超长发言与表情保留|全场摘要分段无损重组|转写候选保护规则|成品关键词及首字保真|人工分组后两位反复发言|新发言人按保存时分配编号|前台、遮挡、最小化、还原时的实时提示|结束后保留录像异常提示和音频')
labels.append('打开应用待机且不采集|先关麦再手动启动和重复点击|会前设置音源与下一场隔离|取消切换和重复点击|拒绝范围不符的切换|结束后迟到选择不触发录制|双向切换后解码视频核对三段画面|两次切换全程音轨与画轨')
labels.append('外放进入麦克风|本机发言延迟回传|两位同时说不同内容|保存文字稿和摘要去重|还原与防重复还原|相同语句稍后再说|同一音源主动重复|长短句与同音字差异|多段边界不一致|单字应答的回声|两位同时说同一短句|否定和时间冲突|额外发言保护|暂停或修改后的分隔|同步信号的强弱判断|无声音证据不删除|噪声、增益、低通、分块与计时偏差|下一场无残留')
rows=[]
for i,group in enumerate(labels):
    for j,title in enumerate(group.split('|'),start=1):
        id_='SLBRND'[i]+f'{j:02}'
        state,desc=alltests[id_]
        rows.append([id_,['安全和隐私','核心逻辑','边界条件','补充回归','手动启动与画面切换','双路回声'][i],title,state,desc])
assert len(rows)==len(alltests)
with (root/'cases.csv').open('w',encoding='utf-8-sig',newline='') as out:
    w=csv.writer(out);w.writerow(['编号','类别','验证项','断言','本次观测']);w.writerows(rows)
for group in ['安全和隐私','核心逻辑','边界条件','补充回归','手动启动与画面切换','双路回声','总计']:
    g=[r for r in rows if r[1]==group or group=='总计']
    print(group,len(g),collections.Counter(r[3] for r in g),[r[0] for r in g if r[3]=='FAIL'])
