#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=${1:-/tmp/caffeine-helper-build}
xcodebuild -project src/Caffeine.xcodeproj -scheme Caffeine -configuration Release \
  -derivedDataPath "$build" CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  CODE_SIGN_ENTITLEMENTS= ONLY_ACTIVE_ARCH=YES ARCHS="$(uname -m)" build
app="$build/Build/Products/Release/Caffeine.app"
resources="$app/Contents/Resources"
clang -Wall -Wextra -Werror -O2 helper/lid-helper.c -o "$resources/CaffeineLidHelper"
cp helper/com.grantjenks.caffeine-lid-preview.plist "$resources/CaffeineLidHelper.plist"
/usr/libexec/PlistBuddy -c "Set :ProgramArguments:1 $(id -u)" "$resources/CaffeineLidHelper.plist"
codesign --force --sign - "$resources/CaffeineLidHelper"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
