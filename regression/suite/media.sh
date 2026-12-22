#!/bin/bash
set -euo pipefail
mkdir -p bin tmp results cache
base=source/Source
python3 suite/Clock.py
swiftc -target arm64-apple-macos26.0 -module-cache-path cache "$base/checks/Stub.swift" "$base/src/Movie.swift" "$base/checks/MovieCheck.swift" -o bin/movie-check
swiftc -D WINDOW_CHECK -target arm64-apple-macos26.0 -module-cache-path cache "$base"/src/{ScreenRecorder,Movie}.swift "$base"/checks/{Stub,MovieCheck}.swift bin/WindowClockCheck.swift -o bin/window-check
swiftc -target arm64-apple-macos26.0 -module-cache-path cache "$base/checks/Stub.swift" "$base/src/Movie.swift" suite/check.swift suite/VideoEdge.swift -o bin/video-edge
swiftc -target arm64-apple-macos26.0 -module-cache-path cache "$base/checks/Stub.swift" "$base/src/Movie.swift" "$base/src/ScreenRecorder.swift" suite/check.swift suite/Visibility.swift -o bin/visibility
swiftc -target arm64-apple-macos26.0 -module-cache-path cache "$base/checks/Stub.swift" "$base/src/Movie.swift" "$base/src/ScreenRecorder.swift" suite/check.swift suite/Switch.swift -o bin/switch-test
