#!/bin/bash
set -e
cd "$(dirname "$0")"
mkdir -p cache
swiftc -target arm64-apple-macos26.0 -module-cache-path cache -O -import-objc-header src/c-api.h -Llib -lsherpa-onnx-c-api -Xlinker -rpath -Xlinker @executable_path/../Frameworks src/*.swift -o JianJi
