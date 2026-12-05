#!/usr/bin/env bash
set -euo pipefail

SKIP_BUILD=0
for arg in "$@"; do
  if [[ "$arg" == "--skip-build" ]]; then
    SKIP_BUILD=1
  fi
done

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo ">>> Building ZhiMing iOS (Unsigned Release IPA)..."
  flutter build ios --release --no-codesign
fi

APP_PATH="$REPO_ROOT/build/ios/iphoneos/Runner.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Error: iOS Runner.app not found at $APP_PATH" >&2
  exit 1
fi

DIST_DIR="$REPO_ROOT/dist"
mkdir -p "$DIST_DIR"

TMP_STAGE="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP_STAGE"
}
trap cleanup EXIT

mkdir -p "$TMP_STAGE/Payload"
cp -R "$APP_PATH" "$TMP_STAGE/Payload/Runner.app"

IPA_OUT="$DIST_DIR/ZhiMing-iOS.ipa"
rm -f "$IPA_OUT"
(
  cd "$TMP_STAGE"
  zip -qry "$IPA_OUT" Payload
)

IPA_SIZE="$(du -h "$IPA_OUT" | cut -f1)"
echo ">>> iOS Unsigned IPA: $IPA_OUT ($IPA_SIZE)"
