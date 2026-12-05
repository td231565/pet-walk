#!/bin/zsh
set -e

PROJECT_DIR="${0:A:h}"
PETWALK_DEVICE_ID='E34770EE-2A3D-5CAF-811F-72A4339768EF'
PETWALK_BUILD_DIR='/private/tmp/pet-walk-device-build'

cd "$PROJECT_DIR"

print '正在檢查 Xcode 實機開發元件…'
xcodebuild -runFirstLaunch -checkForNewerComponents

print '正在建置 PetWalk…'
xcodebuild \
  -project "$PROJECT_DIR/PetWalk.xcodeproj" \
  -scheme PetWalk \
  -configuration Debug \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$PETWALK_BUILD_DIR" \
  -allowProvisioningUpdates build

print '正在安裝 PetWalk 到 iPhone…'
xcrun devicectl device install app --device "$PETWALK_DEVICE_ID" \
  "$PETWALK_BUILD_DIR/Build/Products/Debug-iphoneos/PetWalk.app"

print 'PetWalk 安裝完成。'
