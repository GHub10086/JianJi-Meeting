from pathlib import Path
import shutil
src=Path('source/Source/src')
out=Path('isolated')
out.mkdir(exist_ok=True)
for f in ['ScreenRecorder','Movie','Echo','Summarize','Recognition','Archive','Session']:
    data=(src/(f+'.swift')).read_text()
    if f=='Session':
        assert data.count('AVCaptureDevice.')==3
        data=data.replace('AVCaptureDevice.','FakePermission.')
        data=data.replace('Bundle.main.resourceURL!.appendingPathComponent("Speech")','URL(fileURLWithPath:ProcessInfo.processInfo.environment["QA_APP"]!).appendingPathComponent("Contents/Resources/Speech")')
        data=data.replace('FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("简记会议")','Record.home')
        assert 'applicationSupportDirectory' not in data
    if f=='Archive':
        data=data.replace('FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/简记会议",isDirectory:true)','URL(fileURLWithPath:ProcessInfo.processInfo.environment["QA_ARTIFACTS"]!,isDirectory:true)')
        assert 'homeDirectoryForCurrentUser' not in data
    (out/(f+'.swift')).write_text(data)
