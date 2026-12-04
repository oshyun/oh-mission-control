# 개발 환경 셋업 가이드 (다른 Mac에서 이어서 작업하기)

이 문서는 실제로 다른 맥 환경에서 재구성하며 얻은 경험을 담는다. 새 맥에서 이 저장소를
이어서 작업할 때 아래 순서대로 세팅하면 된다.

## 1. 빌드

### 전제

- Xcode Command Line Tools (macOS 27.2 SDK 기준 검증). Xcode 전체가 아니어도 된다.
- **매크로 플러그인을 먼저 빌드해야 한다** — Package.swift가
  `.build/macros-plugin`의 SwiftUI 매크로 dylib를 `-external-plugin-path`로 참조하고,
  CommandLineTools 환경의 SwiftUI는 @State/@Binding을 매크로로 선언하는데 플러그인을
  포함하지 않기 때문이다.

```bash
Tools/macros-plugin/build.sh   # .build/macros-plugin에 플러그인 dylib 생성 (최초 1회)
swift build                    # 이후 일반 빌드
swift build -c release         # 패키징용 릴리스 빌드
```

절대 경로 하드코딩은 없다(#filePath 기준) — 어느 체크아웃 경로든 빌드된다.

### 컴파일 함정

- 큰 이니셜라이저(특히 CGEventMask를 `|`로 이어붙인 표현식)는 컴파일러 타입체크
  타임아웃이 난다. 이런 표현식은 배열+reduce로 분해하는 게 안전하다
  (InputEventMonitor.swift의 maskedEventTypes 패턴 참고).
- os.Logger 메시지에 OSLogMessage와 String을 `+`로 이을 수 없다 — 한 줄 인터폴레이션으로 쓴다.

### git identity

`git config user.name/email`을 설정하지 않으면 커밋마다 호스트명 기반 자동 identity가
붙는다. 새 맥에서 바로 설정할 것:

```bash
git config --global user.name "oshyun"
git config --global user.email "<이메일>"
```

## 2. 코드 서명 (oshyun 인증서)

TCC 접근성 권한이 CDHash(ad-hoc)가 아닌 Designated Requirement에 묶이려면
인증서 서명이 필수다. ad-hoc으로 배포하면 앱 교체 때마다 접근성 권한이 초기화된다.

인증서 원본은 개인 보관소(signing-vault, Works Drive)에 있다: `oshyun-codesign.p12`
(비밀번호는 저장소에 없음 — 본인이 안다), `oshyun-cert-public.pem`, `identity-hash.txt`
(SHA-1 `24876E3D11BF4BEA50BECE892CBA1518FFF7391A`, CN=oshyun, 만료 2040-12-31).

새 맥 복구 절차:

```bash
# 1) p12 import (비밀번호 입력)
security import oshyun-codesign.p12 -T /usr/bin/codesign
# 2) 코드 서명 신뢰 등록 (안 되면 Keychain Access에서 수동 신뢰)
security add-trusted-cert -p codeSign oshyun-cert-public.pem
# 3) 확인 — "1 valid identities found" + oshyun
security find-identity -v -p codesigning
# 4) package.sh가 읽는 위치에 준비
mkdir -p ~/.oh-mission-control/signing
cp oshyun-cert-public.pem ~/.oh-mission-control/signing/osh_cert.pem
cp identity-hash.txt ~/.oh-mission-control/signing/identity-hash
```

인증서가 없으면 package.sh가 ad-hoc으로 폴백한다(빌드는 되지만 배포용 아님).
복수 identity가 보여도 같은 해시면 무해하다.

## 3. 패키징 · 배포

```bash
echo "1.1.0" > VERSION      # VERSION 파일 = CFBundleShortVersionString
./Tools/package/package.sh  # 빌드 → .app 조립 → 서명 → DMG (build 번호 = 커밋 수)
```

- 버전은 저장소 루트의 `VERSION` 파일이 단일 출처(SSOT)다. package.sh가 이 파일을
  읽어 Info.plist에 주입하며, 파일이 없거나 비어 있으면 실패한다.
- 산출물: `dist/oh-mission-control.dmg` (앱 + 공개 인증서 + install.sh)
- 설치: DMG 열기 → install.sh 또는 직접 /Applications 복사.
  최초 1회 접근성 권한(시스템 설정 → 손쉬운 사용) 필요. oshyun 서명이면
  이후 업데이트 때 권한이 유지된다.

### 알려진 문제

- package.sh의 DMG 스타일링 단계(Finder scripting)가 마운트 실패로 건너뛰어질 수 있다.
  이 경우 임시 이미지(`oh-mission-control.dmg.tmp.dmg`)가 남으므로 detach 후
  `hdiutil convert -format UDZO`로 직접 압축하면 된다. 배경 스타일링이 없어도
  기능에는 지장 없다.

## 4. TCC / 권한 함정

- 이 앱의 전역 키보드 단축키는 CGEvent tap 기반이다. 접근성 권한이 없으면
  tapCreate가 실패하는데(로그만 남고 조용히 포기), 오버레이는 SkyLight 경로로
  동작해 **단축키만 죽은 것처럼 보인다.**
- **Secure Event Input**: 어떤 프로세스든 비밀번호 입력 보호 모드를 켜면
  macOS는 다른 모든 앱의 CGEvent tap에 keyDown을 전달하지 않는다.
  loginwindow(잠금 해제 후), 터미널(sudo/ssh 프롬프트), VPN 클라이언트(BIG-IP Edge 등)가
  자주 점유한다. 이 상태를 감시·표시하는 SecureInputMonitor가 내장돼 있다.
  - 점유자 확인: `ioreg -l -w 0 | grep kCGSSessionSecureInputPID`
  - 설정창 Permissions 섹션의 "Secure Event Input" 행에서 점유자 목록이 보인다.
- 앱을 합성 키보드 이벤트(CGEvent post)로 쏘는 프로세스는 WindowServer에서
  Secure Input 점유자로 표시될 수 있다 — 자기 단축키를 죽이는 자폭 경로이므로 주의.

## 5. 로그 디버깅

```bash
# 앱 자체 로그 (subsystem: app.ohyun.oh-mission-control, category별로 확인)
log show --last 10m --predicate 'subsystem == "app.ohyun.oh-mission-control"' --info
log stream --level info --predicate 'process == "oh-mission-control"'
```

주요 카테고리: Core, InputEventMonitor, MissionControlMonitor, SecureInputMonitor.

## 6. WIP 기록 규칙

세션을 이어가는 작업 기록은 `docs/wip/`에 둔다(gitignore 대상).
작업 하나당 파일 하나. 형식은 이전 작업 파일을 참고.
단, 이 디렉터리는 커밋하지 않는다 — 로컬 전용 메모다.

## 7. 빌드/배포 요약 (치트시트)

```bash
# 개발
Tools/macros-plugin/build.sh && swift build
# 버전 올린 후 배포 패키지 (VERSION 파일 편집)
echo "1.2.1" > VERSION
./Tools/package/package.sh
# 설치 후 확인
codesign -d -r- /Applications/oh-mission-control.app   # certificate leaf = H"24876..." 확인
```
