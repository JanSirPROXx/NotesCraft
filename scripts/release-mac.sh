#!/bin/sh
# Archives the Mac build (Mac Catalyst) and uploads it to App Store Connect, to the same app record as the
# iPhone and iPad build (one bundle ID, universal purchase).
# Usage: scripts/release-mac.sh [build-number]   (defaults to a timestamp)
set -eu
cd "$(dirname "$0")/.."
[ -f Config/Local.xcconfig ] || { echo "Missing Config/Local.xcconfig (see Config/Local.xcconfig.example)" >&2; exit 1; }
build="${1:-$(date +%y%m%d%H%M)}"
swift test
xcodebuild -project NoteCraft.xcodeproj -scheme NoteCraft-iPad \
  -destination 'generic/platform=macOS,variant=Mac Catalyst' \
  -configuration Release -archivePath build/NoteCraft-mac.xcarchive \
  CURRENT_PROJECT_VERSION="$build" -allowProvisioningUpdates archive
xcodebuild -exportArchive -archivePath build/NoteCraft-mac.xcarchive \
  -exportOptionsPlist scripts/ExportOptions.plist -allowProvisioningUpdates
