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

echo "== zip (앱 + 공개 인증서 + 설치 스크립트)"
# 배포물에는 공개 인증서(.cer)와 설치 스크립트만 포함한다. 개인 키(.p12)는 절대 포함하지 않는다.
CERT_PEM="$HOME/.oh-mission-control/signing/osh_cert.pem"
if [ "$IDENTITY" != "-" ] && [ -f "$CERT_PEM" ]; then
  openssl x509 -in "$CERT_PEM" -out "$DIST_DIR/$APP_NAME-signing.cer"
  cp "$REPO/Tools/package/Resources/install.sh" "$DIST_DIR/install.sh"
  chmod +x "$DIST_DIR/install.sh"
fi
cd "$DIST_DIR"
rm -f "$APP_NAME.zip"
zip -qry "$APP_NAME.zip" "$APP_NAME.app"
if [ -f "$APP_NAME-signing.cer" ]; then
  zip -q "$APP_NAME.zip" "$APP_NAME-signing.cer" install.sh
fi

# DMG: zip과 동일한 구성물(앱 + 공개 인증서 + 설치 스크립트)만 담는다.
# dist 폴더 전체를 소스로 쓰면 zip이 중복 포함되므로 스테이징 폴더를 만든다.
STAGING="$(mktemp -d)"
cp -R "$APP_DIR" "$STAGING/"
cp "$DIST_DIR/$APP_NAME-signing.cer" "$DIST_DIR/install.sh" "$STAGING/"
rm -f "$APP_NAME.dmg"
# hdiutil이 출력 경로에 .dmg를 강제로 붙이므로 임시 이름으로 만든 뒤 이동한다.
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING" -ov -format UDZO \
    "$DIST_DIR/../$APP_NAME.dmg.tmp" >/dev/null
mv "$DIST_DIR/../$APP_NAME.dmg.tmp.dmg" "$DIST_DIR/$APP_NAME.dmg"
rm -rf "$STAGING"
ls -la "$APP_NAME.zip" "$APP_NAME.dmg"
echo "Done: $APP_NAME.zip / $APP_NAME.dmg (앱 + 공개인증서 + 설치스크립트)"
