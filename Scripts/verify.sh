#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
trap 'zsh Scripts/unregister_builds.sh .build/xcode; python3 -I Scripts/forget_test_settings.py' EXIT

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"

swift test --scratch-path .build/swiftpm \
  --cache-path .build/swiftpm-cache \
  --config-path .build/swiftpm-config \
  --security-path .build/swiftpm-security --disable-sandbox

xcodebuild -project NatureAtlasStudio.xcodeproj \
  -scheme NatureAtlasStudio -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/xcode \
  -clonedSourcePackagesDirPath .build/SourcePackages \
  CODE_SIGNING_ALLOWED=NO test
