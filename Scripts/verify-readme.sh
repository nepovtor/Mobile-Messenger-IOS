#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

cd "$ROOT_DIR"
make verify-harness
make contract-check
Scripts/verify-production-security.sh

cd "$ROOT_DIR/server"
npm run lint
npm run build
npm run test

cd "$ROOT_DIR"
xcodebuild \
  -project MobileMessengerIOS.xcodeproj \
  -scheme MobileMessengerIOS \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO \
  build

make test-ios SIMULATOR_ID="${SIMULATOR_ID:-}"
