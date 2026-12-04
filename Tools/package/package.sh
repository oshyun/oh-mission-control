#!/bin/bash
# 개인 배포용 .app 번들 패키징.
# 1. swift build -c release
# 2. .app 번들 조립 (Info.plist는 Tools/package/Resources)
# 3. ad-hoc 코드 서명 (개인 사용 — 공증 불필요)
# 4. dist/oh-mission-control.zip 생성
#
# 다른 Mac에서 권한(TCC)이 번호를 기억하려면 서명이 일관돼야 한다. 기본값으로
# 이 머신의 전용 키체인(oh-signing.keychain)에 설치된 "oshyun" 자체 서명 인증서(SHA-1 해시
# 지정 — System 키체인에 같은 이름의 옛 인증서가 있어도 정확히 새 인증서로 서명되게 한다)
# 를 사용한다. ~/.oh-mission-control/signing/identity-hash에 해시가 기록돼 있다.
set -euo pipefail

HASH_FILE="$HOME/.oh-mission-control/signing/identity-hash"
if [ -s "$HASH_FILE" ]; then
  IDENTITY="$(cat "$HASH_FILE")"
else
  IDENTITY="${1:-oshyun}"
fi
if ! security find-identity -v -p codesigning | grep -q "$IDENTITY"; then
  echo "signing identity '$IDENTITY' not found; falling back to ad-hoc."
  IDENTITY="-"
fi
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

# 버저닝: 저장소 루트의 VERSION 파일이 단일 출처(SSOT)다.
#   - CFBundleShortVersionString = VERSION 파일 내용 (예: 1.2.0)
#   - CFBundleVersion = 커밋 수
# VERSION 파일이 없거나 비어 있으면 실패 처리한다 — 조용히 0.0.0으로 패키징되는 사고를 막는다.
VERSION_FILE="$REPO/VERSION"
if [ ! -s "$VERSION_FILE" ]; then
  echo "VERSION file not found or empty: $VERSION_FILE" >&2
  exit 1
fi
VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
BUILD="$(git -C "$REPO" rev-list --count HEAD)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_DIR/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$APP_DIR/Contents/Info.plist"
echo "== version $VERSION (build $BUILD)"
if [ -f "$REPO/Tools/package/Resources/$APP_NAME.icns" ]; then
  cp "$REPO/Tools/package/Resources/$APP_NAME.icns" "$APP_DIR/Contents/Resources/"
fi

echo "== code sign"
if [ -n "$IDENTITY" ]; then
  codesign --force --sign "$IDENTITY" "$APP_DIR"
else
  codesign --force --sign - "$APP_DIR"
fi
codesign --verify --verbose=1 "$APP_DIR"

echo "== 배포물 구성 (앱 + 공개 인증서 + 설치 스크립트 → DMG)"
# 배포물에는 공개 인증서(.cer)와 설치 스크립트만 포함한다. 개인 키(.p12)는 절대 포함하지 않는다.
CERT_PEM="$HOME/.oh-mission-control/signing/osh_cert.pem"
if [ "$IDENTITY" != "-" ] && [ -f "$CERT_PEM" ]; then
  openssl x509 -in "$CERT_PEM" -out "$DIST_DIR/$APP_NAME-signing.cer"
  cp "$REPO/Tools/package/Resources/install.sh" "$DIST_DIR/install.sh"
  chmod +x "$DIST_DIR/install.sh"
fi
cd "$DIST_DIR"

# DMG: 배경 이미지 + Applications 드래그 바로가기가 있는 설치 창.
# 구성물: 앱 + Applications symlink + 인증서 + install.sh (+ 숨김 .background)
STAGING="$(mktemp -d)"
cp -R "$APP_DIR" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
# 인증서 기반 서명일 때만 공개 인증서·설치 스크립트를 동봉한다. ad-hoc 서명이면 앱만 담는다.
if [ "$IDENTITY" != "-" ] && [ -f "$DIST_DIR/$APP_NAME-signing.cer" ]; then
  cp "$DIST_DIR/$APP_NAME-signing.cer" "$DIST_DIR/install.sh" "$STAGING/"
fi
mkdir -p "$STAGING/.background"
cp "$REPO/Tools/package/Resources/dmg-background.png" "$STAGING/.background/"
rm -f "$APP_NAME.dmg"

# 1) 읽기-쓰기 임시 DMG 생성 (hdiutil이 출력 경로에 .dmg를 강제로 붙임)
RAW_DMG="$DIST_DIR/../$APP_NAME.dmg.tmp"
rm -f "$RAW_DMG"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING" -ov -format UDRW \
    "$RAW_DMG" >/dev/null
rm -rf "$STAGING"

# 2) 마운트해 Finder로 창 배경·아이콘 위치를 지정한 뒤 압축 포맷으로 변환
MOUNT_DIR="$(hdiutil attach "$RAW_DMG.dmg" -nobrowse | awk -F'\t' '/Volumes/{print $3}')"
osascript <<AS || echo "(DMG 스타일링 건너뜀: Finder 자동화 권한 미승인)"
tell application "Finder"
  tell disk "$APP_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {200, 120, 860, 540}
    set viewOptions to icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 96
    set background picture of viewOptions to file ".background:dmg-background.png"
    set position of item "oh-mission-control.app" of container window to {160, 240}
    set position of item "Applications" of container window to {500, 240}
    set position of item "oh-mission-control-signing.cer" of container window to {160, 430}
    set position of item "install.sh" of container window to {500, 430}
    update
    close
    open
    update without registering applications
  end tell
end tell
AS
hdiutil detach "$MOUNT_DIR" -quiet
rm -f "$APP_NAME.dmg"
hdiutil convert "$RAW_DMG.dmg" -format UDZO -o "$DIST_DIR/$APP_NAME" >/dev/null
rm -f "$RAW_DMG.dmg"
ls -la "$APP_NAME.dmg"
echo "Done: $APP_NAME.dmg (앱 + 공개인증서 + 설치스크립트)"
