#!/bin/bash
# Generate fictional meeting audio locally. No microphone, network or speaker playback.
set -euo pipefail
dest="${1:-Source/samples}"
mkdir -p "$dest"
voice_b=$(say -v '?' | awk '/^Eddy .*zh_CN/ { sub(/[[:space:]]+zh_CN.*/, ""); if (!found++) print }')
voice_b="${VOICE_B:-$voice_b}"
[[ -n "$voice_b" ]] || { echo '需要中文 Eddy 声音或指定 VOICE_B。' >&2; exit 1; }
sample() {
    local file="$dest/voice$1.aiff.wav"
    if [[ -e "$file" || -e "$dest/voice$1.aiff" ]]; then echo "文件已存在，请使用空目录 $dest" >&2; exit 1; fi
    say -v "$2" -o "$dest/voice$1.aiff" "$3"
    afconvert -f WAVE -d LEI16@16000 -c 1 "$dest/voice$1.aiff" "$file"
    [[ $(stat -f %z "$file") -gt 100000 ]] || { echo "合成语音失败，请检查系统声音。" >&2; exit 1; }
}
sample 1 "${VOICE_A:-Tingting}" '大家好，今天我们讨论一下产品的上线计划。我们决定下周三发布第一个版本。'
sample 2 "$voice_b" '我是小王，我负责准备测试报告，星期五之前发到工作群里。'
sample 3 "${VOICE_A:-Tingting}" '好的，关于宣传预算的问题，我们还没有确定，需要下一次会议再讨论。'
sample 4 "$voice_b" '没问题，我会提前和财务部门联系，确认预算之后再告诉大家。'
