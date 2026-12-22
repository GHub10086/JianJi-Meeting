from pathlib import Path
import os,sys,subprocess,time,stat,hashlib,plistlib,uuid,shutil
root=Path.cwd()
app=Path(os.getenv('QA_APP',root.parents[1]/'build/简记会议.app')).resolve()/'Contents'
base=root/'tmp'/('privacy-'+str(uuid.uuid4()))
base.mkdir(parents=True);(root/'results').mkdir(exist_ok=True)
def check(k,ok,detail): print(k,'PASS' if ok else 'FAIL',detail,sep='\t',flush=True)
def mode(p):return oct(p.stat().st_mode&0o777)
def sha(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for b in iter(lambda:f.read(1048576),b''):h.update(b)
    return h.hexdigest()
m=plistlib.loads((app/'Info.plist').read_bytes())
verify=subprocess.run(['codesign','--verify','--deep','--strict',str(app.parent)])
bad=[p for p in app.rglob('*') if p.stat().st_mode&0o022]
check('S01',not bad and verify.returncode==0,'版本 '+m['CFBundleShortVersionString']+'；签名检查退出码 '+str(verify.returncode)+'；组或其他用户可写组件 '+str(len(bad)))
expected={'qwen.gguf':'061b54daade076b5d3362dac252678d17da8c68f07560be70818cace6590cb1a','camp.onnx':'53cab20ba8f2eb2f6e2d89ecc18e88ef3222169b61b4419cbc13666744a4574b','vad.onnx':'9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6'}
ok=[n for n,h in expected.items() if sha(app/'Resources'/('' if n=='qwen.gguf' else 'Speech')/n)==h]
check('S02',len(ok)==3,'与构建时记录的 SHA-256 一致 '+', '.join(ok))
samples=base/'samples';samples.mkdir()
for f in Path('source/Source/samples').glob('voice*.wav'):shutil.copy(f,samples)
cmd=[str(app/'MacOS/JianJi'),'--self-test',str(samples),'--cpu']
with open('results/normal.log','w') as f:
    proc=subprocess.run(cmd,stdout=f,stderr=f,env=dict(os.environ,TMPDIR=str(base)+'/'),timeout=150)
dirs=[x for x in samples.iterdir() if x.is_dir()]
x=dirs[0];files=sorted([f.name for f in x.iterdir()])
check('S03',proc.returncode==0 and mode(x)=='0o700' and files==sorted(['会议文字稿.txt','会议纪要.md']),f'正常退出 {proc.returncode}，会议目录 {mode(x)}，文件 {files}')
# S04/S13 retain the clean-exit and interruption acceptance criteria. The
# child probe signals actual delivery over stdin without persisting the prompt.
sc=Path("source/Source/src")
summ=(sc/'Summarize.swift').read_text()
noTemp='"/dev/stdin"' in summ and 'prompt.write' not in summ and 'temporaryDirectory' not in summ
subprocess.run(['swiftc','-module-cache-path','cache','suite/TempCheck.swift',str(sc/'Archive.swift'),str(sc/'Summarize.swift'),'-o',str(base/'probe')],check=True)
for name in ['cleanup','interrupted']:
    tmp=base/name;tmp.mkdir(mode=0o700)
    marker=tmp/'received'
    with open('results/'+name+'.log','w') as f:
        proc=subprocess.Popen([str(base/'probe'),'--cpu'],stdout=f,stderr=f,env=dict(os.environ,QA_TEMP_TEST_DIR=str(tmp),TMPDIR=str(tmp)+'/'))
        seen=set();started=time.monotonic();stopped=False
        while proc.poll() is None:
            seen.update(p.name for p in tmp.rglob('*') if p!=marker)
            if name=='interrupted' and marker.exists() and not stopped:
                proc.terminate();stopped=True
            time.sleep(.01)
            if time.monotonic()-started>45:proc.terminate();break
        code=proc.wait()
        if stopped:time.sleep(3)
        remaining=[p for p in tmp.rglob('*') if p!=marker]
        received=marker.is_file() and marker.read_bytes()==b"\x01"
        good=received and noTemp and not remaining and not seen and mode(tmp)=="0o700"
        desc=f'管道收到测试原文={received}，正文未进入启动参数，临时输入数 {len(seen)}，剩余 {len(remaining)}，退出码 {code}'
        if name=='cleanup':
            check("S04",good and code==0,desc)
        else:
            check("S13",good and stopped and code==-15,"仅中止接收确认后的测试父进程，"+desc)
