#!/bin/sh
# Builds the app for this Mac. Usage: ./build.sh [run]
cd "$(dirname "$0")" && xcodegen -q &&
xcodebuild -project T3ForPlasmaCodes.xcodeproj -scheme T3ForPlasmaCodes -configuration Release -derivedDataPath build -destination "platform=macOS,arch=$(uname -m)" -quiet build || exit 1
[ "$1" = run ] && open build/Build/Products/Release/*.app
exit 0
