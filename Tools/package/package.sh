#!/bin/bash
# 개인 배포용 .app 번들 패키징.
# 1. swift build -c release
# 2. .app 번들 조립 (Info.plist는 Tools/package/Resources)
# 3. ad-hoc 코드 서명 (개인 사용 — 공증 불필요)
# 4. dist/oh-mission-control.zip 생성
#
# 다른 Mac에서 권한(TCC)이 번호를 기억하려면 서명이 일관돼야 한다. ad-hoc("Sign to Run Locally")
# 은 머신마다 다르게 서명되므로, 여러 대에 배포할 때는 Apple Development 서명이 있으면 사용:
#   bash Tools/package/package.sh "Apple Development: YOUR NAME (XXXXXXXXXX)"
# 인자가 없으면 ad-hoc 서명한다.
set -euo pipefail

IDENTITY="${1:-}"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
APP_NAME="oh-mission-control"
BUNDLE_ID="app.ohyun.oh-mission-control"
DIST_DIR="$REPO/dist"
APP_DIR="$DIST_DIR/$APP_NAME.app"

cd "$REPO"
echo "== swift build -c release"
swift build -c release
BINARY="$REPO/.build/release/$APP_NAME"
[ -x "$BINARY" ] || { echo "release binary not found: $BINARY"; exit 1; }

echo "== assemble $APP_NAME.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BINARY" "$APP_DIR/Contents/MacOS/$APP_NAME"
cp "$REPO/Tools/package/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"

echo "== code sign"
if [ -n "$IDENTITY" ]; then
  codesign --force --sign "$IDENTITY" "$APP_DIR"
else
  codesign --force --sign - "$APP_DIR"
fi
codesign --verify --verbose=1 "$APP_DIR"

echo "== zip"
cd "$DIST_DIR"
rm -f "$APP_NAME.zip"
zip -qry "$APP_NAME.zip" "$APP_NAME.app"
ls -la "$APP_NAME.zip" "$APP_DIR/Contents/MacOS/$APP_NAME"
echo "Done: $APP_NAME.zip"
