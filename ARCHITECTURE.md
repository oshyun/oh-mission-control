# oh-mission-control — 모듈 계약서 (구현 SSOT)

DESIGN.md(전체 파이프라인·함정 29개)와 함께 읽는다.
각 모듈은 이 문서의 시그니처를 벗어나지 않는다. 시그니처를 바꿔야 하면 이 문서를 먼저 고친다.

## 공유 타입 (이미 구현됨 — 수정 금지, 참조만)

- `Sources/oh-mission-control/Shared/WindowAction.swift` — `WindowAction`, `OverlayTheme`
- `Sources/oh-mission-control/Shared/SettingsDefaults.swift` — UserDefaults 키·기본값 SSOT
- `Sources/oh-mission-control/Shared/OverlaySizing.swift` — 오버레이 치수 SSOT
- `Sources/oh-mission-control/Shared/KeyboardKey.swift` — keyCode 매핑 (화살표 포함)
- `Sources/oh-mission-control/Shared/PrivateAPIs.swift` — 비공개 심볼 선언 SSOT (`CoreDockSendNotification`, `kAXFullScreenAttribute`, `_AXUIElementGetWindow`, `CGSMainConnectionID`, SkyLight dlopen 심볼 5종: SLSSetWindowTransform / SLSRequestNotificationsForWindows / SLSRegisterConnectionNotifyProc / CGSMoveWindowsToManagedSpace / CGSCopySpaces)
- `Sources/oh-mission-control/Shared/WindowInfo.swift` — `WindowInfo`, `MissionControlState`

## Core (파이프라인 총괄 싱글턴) — 외부 표면

```swift
final class Core: ObservableObject {
    static let shared: Core
    func start()                       // 오버레이 윈도우 사전 생성 + 모니터/입력 연결
    func stop()

    // MissionControlMonitor가 상태 변화를 보고한다 (중복 억제는 모니터 쪽 책임)
    func missionControlStateDidChange(_ state: MissionControlState)

    // InputEventMonitor 핸들러는 Core가 start()에서 등록한다 (뷰/모니터가 Core를 호출하는 유일한 지점)
    //   InputEventMonitor.setKeyHandler { (CGEventFlags, CGKeyCode) -> Bool }   // false 반환 = 소비
    //   InputEventMonitor.setMouseDownHandler { (CGPoint, CGMouseButton) -> Bool }
    //   InputEventMonitor.setMouseUpHandler { (CGPoint, CGMouseButton, Bool) -> Bool }
    //   InputEventMonitor.setMoveHandler { (CGPoint) -> Void }
    //   InputEventMonitor.setClickHandler { (CGPoint, CGMouseButton, Bool) -> Void }

    // 뷰가 구독하는 상태
    @Published var isOverlayShown: Bool
    @Published var hoveredWindow: WindowInfo?
    @Published var overlayRect: CGRect?          // CG 좌표, margin 포함 히트 rect
    @Published var overlaySizing: OverlaySizing?
    @Published var selectedWindowIndex: Int?     // 방향키 탐색 커서 (windows 배열 인덱스)
    var windows: [WindowInfo]                    // fetchWindows 결과 (읽기 전용 접근자)

    // 클릭 히트테스트 → 액션
    func handleOverlayClick(at location: CGPoint)
    func performWindowAction(window: WindowInfo, action: WindowAction)
}
```

## 모듈별 파일 소유 (각 구현 에이전트는 자기 파일만 작성)

| 파일 | 책임 | 계약 요점 |
|---|---|---|
| `Shared/` | 완료됨 | 수정 금지 |
| `main.swift` | 단일 인스턴스 + NSApplicationMain | DESIGN.md Phase 0. bundleId `app.ohyun.oh-mission-control`(+`.debug`) |
| `AppDelegate.swift` | 권한 프롬프트, statusItem, reopen | Phase 1. `AXIsProcessTrustedWithOptions` 프롬프트 + 1초 폴링 재시작 핸드셰이크는 Core가 |
| `MissionControlMonitor.swift` | 3중 MC 감지 | Phase 3. 콜백: `Core.shared.missionControlStateDidChange(newState)` (중복 억제는 모니터 책임) |
| `InputEventMonitor.swift` | CGEvent tap + NSEvent move | Phase 6. 위 Core 계약의 핸들러 시그니처 그대로 |
| `AXUIElement.swift` (Extensions/) | AX 래퍼 | attribute/cgWindowId/windows/press. `performWindowAction`이 쓰는 최소 인터페이스 |
| `OverlayWindowPositioner.swift` | SLSSetWindowTransform/setFrame 폴백 | Phase 5.3. `static func setFrame(_ newFrame: CGRect, for window: NSWindow, cgOrigin: CGPoint) -> Bool` |
| `Core.swift` | 파이프라인 총괄 | 위 표면 그대로 + Phase 2/4/5/7/8 + 신규: 방향키 탐색, ⌃⌘F 전체화면, Space 이동 |
| `OverlayView.swift` (Views/) | 신규 오버레이 디자인 | Core @Published 구독해 렌더만. 버튼 렌더 순서 quit→close→minimize→zoom 고정 |
| `SettingsView.swift` + `SettingsViewManager.swift` | 설정 | 17+3키 SSOT 바인딩. manager는 560×600 NSWindowController, windowWillClose → controller=nil |
| `LaunchAtLoginManager.swift` | 로그인 실행 | SMAppService(macOS 13+) |

## 신규 확장 동작 (참조 레포에 없음)

1. **⌃⌘F 전체화면**: hover/선택 창의 AX 창에 `kAXFullScreenAttribute`(AXFullScreen) `true` 설정. 실패 시 로깅만. `shortcutFullscreen`(기본 true) 토글 대상.
2. **방향키 탐색**: `arrowKeyNavigation`(기본 true) + MC 활성 중 ←/→/↑/↓로 `selectedWindowIndex` 이동. 초기 진입은 마우스 위치 기준 창에서 시작, 방향키엔 "현재 선택 창 중심에서 해당 방향으로 가장 가까운 창" 탐색. 선택 창은 오버레이 뷰에서 하이라이트. Enter/단축키/마우스 액션의 대상: hover 창 우선, 없으면 선택 창.
3. **Space 이동**: `performWindowAction(.moveToPreviousSpace / .moveToNextSpace)` — `CGSCopySpaces`로 전체 스페이스, 현재 스페이스 인덱스에서 ±1 찾아 `CGSMoveWindowsToManagedSpace(CGSMainConnectionID(), [cgWindowID], targetSpaceID)`. 실패 시 로깅 후 무시.
4. **마우스 단축키에도 확장 액션 할당 가능**: rightClickAction/middleClickAction은 WindowAction 전체에서 선택.

## 빌드

`swift build` 통과가 유일한 게이트. 경고 다수는 허용하나 컴파일 에러는 0이어야 한다.
macOS 27 전용 분기는 `if #available(macOS 27.0, *)` 또는 `ProcessInfo.processInfo.isOperatingSystemAtLeast`로.
