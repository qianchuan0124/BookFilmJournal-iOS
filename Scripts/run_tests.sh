#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DESTINATION="${SIMULATOR_DESTINATION:-platform=iOS Simulator,name=iPhone 18 Pro}"

cd "$ROOT_DIR"
xcodebuild test \
  -project BookFilmJournal-iOS.xcodeproj \
  -scheme BookFilmJournal-iOS \
  -destination "$DESTINATION" \
  -derivedDataPath /tmp/BookFilmJournal-iOS-derived
