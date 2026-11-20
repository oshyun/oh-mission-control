#!/bin/bash
# oh-mission-control 설치 스크립트 (배포 대상 Mac에서 실행, sudo 불필요).
#
# 인증서 등록은 사용자가 직접 한다(Keychain Access GUI):
#   1. oh-mission-control-signing.cer 더블클릭 → login 키체인에 추가
#   2. Keychain Access에서 해당 인증서 열기 → 신뢰 → "코드 서명"을 "항상 신뢰"로 설정
# 스크립트는 신뢰 등록 여부를 확인하고, 등록돼 있으면 앱 설치만 진행한다.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="oh-mission-control"
CERT_FILE="$SCRIPT_DIR/$APP_NAME-signing.cer"
APP_SOURCE="$SCRIPT_DIR/$APP_NAME.app"
APP_DEST="/Applications/$APP_NAME.app"

echo "== 1/2. 서명 인증서 신뢰 등록 확인"
if security verify-cert -p codeSign -c "$CERT_FILE" >/dev/null 2>&1; then
  echo "   이미 신뢰로 등록돼 있다."
else
  echo "   인증서가 아직 신뢰로 등록되지 않았다. 아래 절차로 직접 등록해 주세요:"
  echo "     1) 열리는 Keychain Access 창에서 인증서를 'login' 키체인에 추가"
  echo "     2) 추가된 인증서를 더블클릭 → '신뢰' 펼침 →"
  echo "        '이 인증서를 사용할 때'를 '항상 신뢰'로 변경 (코드 서명이 켜진다)"
  echo "     3) 이 스크립트를 다시 실행"
  open "$CERT_FILE"
  exit 1
fi

echo "== 2/2. 앱 설치"
rm -rf "$APP_DEST"
if ! cp -R "$APP_SOURCE" /Applications/ 2>/dev/null; then
  echo "   /Applications 쓰기 권한이 없다. Finder에서 $APP_NAME.app을 /Applications로 드래그하세요."
  open "$SCRIPT_DIR"
  exit 1
fi
xattr -rd com.apple.quarantine "$APP_DEST" 2>/dev/null || true

echo "설치 완료. 앱을 실행하고 접근성 권한을 승인하세요."
echo "이후 같은 인증서로 서명된 업데이트는 권한 재승인 없이 교체할 수 있습니다."
