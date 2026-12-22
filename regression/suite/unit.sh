#!/bin/bash
set -euo pipefail
export QA_APP="${QA_APP:-$(cd ../../build/简记会议.app && pwd)}"
export QA_ARTIFACTS="$PWD/tmp/$1-$(uuidgen)"
mkdir -p "$QA_ARTIFACTS" bin results cache
python3 suite/prepare.py
swiftc -O -target arm64-apple-macos26.0 -module-cache-path cache -import-objc-header source/Source/src/c-api.h -L"$QA_APP/Contents/Frameworks" -lsherpa-onnx-c-api -Xlinker -rpath -Xlinker "$QA_APP/Contents/Frameworks" isolated/*.swift suite/Devices.swift suite/Utility.swift "suite/$1.swift" -o "bin/$1"
TMPDIR="$QA_ARTIFACTS/" "bin/$1" --cpu | tee "results/$1.tsv"
