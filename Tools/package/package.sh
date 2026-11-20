#!/bin/bash
# 개인 배포용 .app 번들 패키징.
# 1. swift build -c release
# 2. .app 번들 조립 (Info.plist는 Tools/package/Resources)
# 3. ad-hoc 코드 서명 (개인 사용 — 공증 불필요)
# 4. dist/oh-mission-control.zip 생성
#
# 다른 Mac에서 권한(TCC)이 번호를 기억하려면 서명이 일관돼야 한다. 기본값으로
# 이 머신의 전용 키체인(oh-signing.keychain)에 설치된 "ohyun Personal Signing" 자체 서명
# 인증서를 사용한다. 인자로 다른 identity(Apple Development 등)를 지정할 수도 있다.
set -euo pipefail

IDENTITY="${1:-ohyun Personal Signing}"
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
CERT_PEM="$HOME/.oh-mission-control/signing/oh_sign_cert.pem"
if [ "$IDENTITY" = "ohyun Personal Signing" ] && [ -f "$CERT_PEM" ]; then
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

# DMG: 같은 구성물을 담은 디스크 이미지. 출력을 dist 밖에 두고 이동해 자기 자신을
# 담는 재귀를 피한다.
rm -f "$APP_NAME.dmg"
# hdiutil이 출력 경로에 .dmg를 강제로 붙이므로 임시 이름으로 만든 뒤 이동한다.
hdiutil create -volname "$APP_NAME" -srcfolder "$DIST_DIR" -ov -format UDZO \
    "$DIST_DIR/../$APP_NAME.dmg.tmp" >/dev/null
mv "$DIST_DIR/../$APP_NAME.dmg.tmp.dmg" "$DIST_DIR/$APP_NAME.dmg"
ls -la "$APP_NAME.zip" "$APP_NAME.dmg"
echo "Done: $APP_NAME.zip / $APP_NAME.dmg (앱 + 공개인증서 + 설치스크립트)"
