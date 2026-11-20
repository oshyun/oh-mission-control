#!/bin/bash
# oh-mission-control 설치 스크립트 (배포 대상 Mac에서 실행).
# 1. 서명 인증서(공개 인증서만 포함 — 개인 키 없음)를 코드 서명 신뢰로 등록
# 2. 앱을 /Applications로 복사
# 3. quarantine 속성 제거 (미공증 개인 배포이므로)
#
# 사용: sudo bash install.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="oh-mission-control"
CERT_FILE="$SCRIPT_DIR/$APP_NAME-signing.cer"
APP_SOURCE="$SCRIPT_DIR/$APP_NAME.app"

if [ "$(id -u)" -ne 0 ]; then
  echo "sudo로 실행해야 합니다: sudo bash install.sh"
  exit 1
fi

echo "== 1/3. 서명 인증서를 코드 서명 신뢰로 등록"
security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$CERT_FILE"

echo "== 2/3. $APP_NAME.app을 /Applications로 복사"
rm -rf "/Applications/$APP_NAME.app"
cp -R "$APP_SOURCE" /Applications/

echo "== 3/3. quarantine 속성 제거"
xattr -rd com.apple.quarantine "/Applications/$APP_NAME.app" 2>/dev/null || true

echo "설치 완료. 앱을 실행하고 접근성 권한을 승인하세요."
echo "이후 같은 인증서로 서명된 업데이트는 권한 재승인 없이 교체할 수 있습니다."
