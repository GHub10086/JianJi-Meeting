#!/bin/bash
# All generated recordings use our own test pattern, never system or microphone input.
set -euo pipefail
cd "$(dirname "$0")"
app="${1:-../build/简记会议.app}"
test -x "$app/Contents/MacOS/JianJi" || { echo '请先从仓库根目录运行 python3 scripts/build.py。'; exit 2; }
export QA_APP="$(cd "$app" && pwd)"
run="run-$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$run"/{tmp,results,bin,source,cache}
cp -R suite "$run/"
mkdir -p "$run/source/Source"
cp -R ../Source/src ../Source/checks "$run/source/Source/"
bash ../scripts/samples.sh "$run/source/Source/samples"
cd "$run"
shasum -a 256 "$QA_APP/Contents/MacOS/JianJi" > results/build.sha256
echo "安全与隐私"
python3 suite/Security.py | tee results/Security.tsv
bash suite/unit.sh Privacy
echo "核心流程"
bash suite/unit.sh Logic
bash suite/media.sh
bin/movie-check "$PWD/tmp" > results/movie.log 2>&1
bin/window-check "$PWD/tmp" > results/window.log 2>&1
echo "边界条件"
bash suite/unit.sh Boundary
bash suite/unit.sh Recovery
bin/video-edge "$PWD/tmp" > results/video-edge.log 2>&1
bin/visibility "$PWD/tmp" > results/visibility.log 2>&1
echo "补充回归"
bash suite/unit.sh Additional
echo "画面切换"
bin/switch-test "$PWD/tmp" > results/switch.log 2>&1
echo "双路回声"
bash suite/unit.sh EchoCheck
python3 suite/collect.py
echo "本次明细位于 $PWD/results/cases.csv"
if grep -q ',FAIL,' results/cases.csv; then exit 1; fi
