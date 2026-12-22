#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
base="${1:-../简记会议-1.4.app}"
test -d "$base/Contents/Resources/Speech" || { echo '请将原版应用的路径作为首个参数传入。'; exit 1; }
out="build/简记会议.app"
if [ -e "$out" ]; then echo '已有构建结果，请先移动原构建。'; exit 1; fi
mkdir -p lib build
cp "$base"/Contents/Frameworks/*.dylib lib/
bash compile.sh
cp -cR "$base" "$out"
cp JianJi "$out/Contents/MacOS/"
cp src/Info.plist "$out/Contents/"
cp src/JianJi.icns "$out/Contents/Resources/"
codesign --force --sign - "$out"
codesign --verify --deep --strict "$out"
echo "已生成 $out"
