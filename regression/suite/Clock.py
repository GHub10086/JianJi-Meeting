from pathlib import Path
p=Path('source/Source/checks/WindowCheck.swift')
s=p.read_text()
# 800 samples at 16 kHz cover exactly 50 ms. Use this sample clock even if a GUI tick is late.
old='''                try await Task.sleep(nanoseconds:49_000_000)
                let now=ProcessInfo.processInfo.systemUptime'''
new='''                let now=origin+Double(i+1)/20.0
                let delay=max(0.0,now-ProcessInfo.processInfo.systemUptime)
                try await Task.sleep(nanoseconds:UInt64(delay*1e9))'''
assert old in s and '            for i in 0..<46 {' in s
s=s.replace('            for i in 0..<46 {','            let origin=ProcessInfo.processInfo.systemUptime\n            for i in 0..<46 {').replace(old,new)
Path('bin/WindowClockCheck.swift').write_text(s)
