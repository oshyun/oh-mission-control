# oh-mission-control — 통합 재구현 설계도

Mission Control이 열렸을 때 마우스 아래 창 위에 액션 버튼 오버레이(Quit/Close/Minimize/Zoom)를 띄우는 메뉴바 상주 macOS 앱. 내부 개인용으로 비공개 API 사용을 전제한다.

---

## 1. 전체 파이프라인 (시간 순서)

### Phase 0 — 프로세스 기동 (main.swift)
1. `NSRunningApplication.runningApplications(withBundleIdentifier:)`를 자기 bundle id(+`.debug`)로 flatMap해 기존 인스턴스 수집(자기 PID 제외).
2. 각 인스턴스에 `terminate()` → 최대 1.5초간 0.05초 폴링으로 `isTerminated` 대기 → 실패 시 `forceTerminate()` → 0.5초 대기.
3. `MainActor.assumeIsolated { ... }` 안에서 `AppDelegate(openSettingsOnLaunch: !existingApps.isEmpty)` 생성 → `NSApplication.shared.delegate = appDelegate` → `withExtendedLifetime(appDelegate) { _ = NSApplicationMain(...) }`. **delegate는 weak이므로 withExtendedLifetime 필수.**
4. 교체 기동된 새 인스턴스는 `openSettingsOnLaunch=true`로 설정창 표시.

### Phase 1 — AppDelegate 기동
1. `applicationDidFinishLaunching`:
   - `AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt: true])`로 접근성 권한 시스템 프롬프트 트리거.
   - `Core.start()`, `observeUserDefaults()`, `setupStatusItem()`.
   - `openSettingsOnLaunch`면 `SettingsViewManager.shared.showSettings()`.
2. 메뉴바 상태항목: `NSStatusBar.system.statusItem(withLength: .squareLength)`, 심볼 `"rectangle.3.group.fill"`, 비활성 버전 항목 + Settings(⌘,) + Quit(⌘q). `UserDefaults.didChangeNotification`으로 `showMenuBarIcon` 키 → `statusItem?.isVisible` 실시간 토글.
3. `applicationShouldHandleReopen` → `showSettings()` 후 `false` 반환.
4. `applicationWillTerminate` → 옵저버 제거 + `Core.stop()`.

### Phase 2 — Core.start() (준비 단계)
1. **오버레이 윈도우 사전 생성 (`prepareOverlayWindow`)** — Mission Control 진입 *전에* 띄워둬야 한다(macOS 27+는 MC 시작 후 새 윈도우가 MC에 편입 안 됨):
   - 모든 `NSScreen.frame`의 union이 데스크톱 프레임(origin 사용).
   - `NSWindow(styleMask: [.borderless])`, `level = .screenSaver`, `collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]`, clear bg, `isOpaque=false`, `hasShadow=false`, `animationBehavior=.none`, **`ignoresMouseEvents=true`**, `isReleasedWhenClosed=false`.
   - 초기 크기: macOS 27+면 `OverlaySizing(scale: 1.5)`의 4버튼 크기 + margin×2, 아니면 1×1.
   - contentView(wantsLayer, clear) 위에 `NSHostingView(rootView: OverlayView())`를 `isHidden=true`로 addSubview → `orderFrontRegardless()`.
2. **AX 권한 감시**: `AXIsProcessTrusted()`를 1초 간격 Timer로 폴링. `false→true` 전환 시 `restartApp()`: `open -n <bundlePath>` 실행 후 `terminate(nil)` → 새 인스턴스가 Phase 0에서 이전 프로세스 정리 + 설정창 표시.
3. `MissionControlMonitor.start()`, 스페이스 전환 옵저버(`NSWorkspace.activeSpaceDidChangeNotification`) 등록.

### Phase 3 — Mission Control 감지 (MissionControlMonitor)
3중 구조:
- **(A) AX 경로 (macOS ≤26 주 경로)**: Dock PID(`com.apple.dock`) → `AXUIElementCreateApplication` + `AXObserverCreate` → `AXExposeShowAllWindows / ShowFrontWindows / ShowDesktop / Exit` 4종 등록 → `CFRunLoopAddSource(main, AXObserverGetRunLoopSource, .commonModes)`. macOS 27+에선 Dock이 AXExpose*를 게시하지 않음.
- **(B) SkyLight 경로 (macOS 27+ 주 경로, authoritative)**: `dlopen(SkyLight)` → `SLSRegisterConnectionNotifyProc` + `SLSRequestNotificationsForWindows` + `CGSMainConnectionID()`. 이벤트 804(destroy)/811(created)/815(orderedIn)/816(orderedOut) 등록. 콜백(C 함수 포인터, 알림 스레드)은 아무것도 하지 말고 메인 큐로 넘기기만 → 0.15초 DispatchWorkItem debounce 후 재판정. 상태 판정은 `CGWindowListCopyWindowInfo(.optionOnScreenOnly)`에서 owner=="WindowManager" 창의 layer: **19=expose shield(+14 spaces bar 있으면 showAllWindows, 없으면 showFrontWindows), 18=showDesktop, 없으면 inactive**. Screen Recording 권한 불필요.
- **(C) 폴링 폴백**: (B) 실패 또는 구독 시드 실패 시 0.25초 Timer 폴링.
- 상태는 `currentState != newState`일 때만 핸들러 호출(중복 억제). macOS 27+에서 AX 알림이 와도 authoritative가 아니면 `windowServerSurfacesChanged()`로 실제 서피스와 재조정(빠른 닫음→재오픈 시 AX 순서 뒤엪음 방지).

### Phase 4 — MC 진입 → 오버레이 표시 사이클
1. 핸들러에서 `state.isActive`면 `showOverlay()`:
   - `windowFetchTimer` = updateDuration(기본 0.1초) 반복 Timer → `refreshOverlayAfterWindowFetch`.
   - `InputEventMonitor.start()` (CGEvent tap + move 모니터).
2. 매 tick `fetchWindows()`: `CGWindowListCopyWindowInfo(.optionOnScreenOnly)` → **layer==0만, owner != "Dock"/"WindowManager"** 필터. 변경 감지는 `NSArray isEqual(to:)`.
3. **안정화 판정**: `windowFrameSnapshot()`([CGWindowID: CGRect], MC 서피스 보일 때만)이 이전과 동일하고 비어있지 않으면 framesAreStable — **연속 2회 동일해야** 표시(MC 축소 애니메이션 중 클릭/오배치 방지). 불안정하면 오버레이 숨김.
4. 안정 시 마우스 위치(`CGEvent(source: nil)?.location`)로 `updateOverlay`.

### Phase 5 — 호버 감지 & 오버레이 배치 (updateOverlay(at:))
1. 마우스 CG 좌표가 어떤 창의 `kCGWindowBounds` CGRect에 contains 되는지 순회. 이미 `overlayRect.contains(location)`이면 재배치 스킵(창 위 고정). `isMouseEventActive`(눌린 버튼 있음)면 갱신 스킵.
2. 찾으면: `OverlaySizing(scale:)` + 활성 버튼 수로 오버레이 크기 계산. 좌표 변환: `convertedY = screenHeight - y - windowHeight`(CG 좌상단 → AppKit 좌하단).
3. 위치 적용: **macOS 27+면 `OverlayWindowPositioner.setFrame(newFrame, for: window, cgOrigin:)`** — `NSWindow.setFrame`이 MC 애니메이션을 유발하므로 SkyLight `SLSSetWindowTransform(connection, CGWindowID(window.windowNumber), CGAffineTransform(translationX: -cgOrigin.x, y: -cgOrigin.y))`으로 **역 변환**을 적용해 presentation만 이동. 실패 시 `setFrame(display:false, animate:false)` 폴백. 성공 시 contentView는 `NSRect(x: 0, y: window.frame.height - frame.height, …)`로 상단 정렬.
4. 히트테스트용 `overlayRect`(CG 좌표) = `(x+margin, y+margin, overlayWidth, sizing.height)`. `hoveredWindow` = 창 정보 딕셔너리. 못 찾으면 nil + 콘텐츠 `isHidden=true`.

### Phase 6 — 입력 처리 (InputEventMonitor)
- **CGEvent tap**: `.cghidEventTap`, `.headInsertEventTap`, `.defaultTap`, 마스크 = 마우스 down/up/dragged 3종씩 + keyDown(mouseMoved 제외 — NSEvent 글로벌 모니터로 별도 관찰, 스로틀 `mouseUpdateDuration`).
- 콜백: `tapDisabledByTimeout/UserInput` → `tapEnable(enable: true)` 재활성화. keyDown → `handleKey`가 false면 **nil 반환(이벤트 소비)**. 마우스 down에서 핸들러가 true면 `consumedMouseButtons`에 추가, 이후 up/drag까지 nil 반환.
- **Core.handleMouseDown**: 오버레이 rect 안 && 좌클릭 → 소비 + `overlayContentView.isHidden=true`(드래그 중 재등장 방지), hoveredWindow는 up까지 유지(우/중클릭 액션용).
- **handleMouseClick**: up에서 wasConsumed && `overlayRect.contains` → `handleOverlayClick`. 오버레이 밖 좌클릭(비소비) → `hideOverlay(keepInputMonitoring: true)`. 우/중클릭(rightClickAction/middleClickAction, 기본 .none)은 hoveredWindow에 액션.
- **키**: Return/keypadEnter(수식어 없음) + `shortcutActivateWindow` → hover 창 활성화(오버레이 숨긴 뒤 `CGEventSource(stateID: .hidSystemState)`로 커서 위치에 leftMouseDown/Up post — 클릭 시뮬레이션). ⌘Q/W/M/F는 각각 shortcut 설정이 true일 때만 액션 + 소비. 키 코드: return=36, keypadEnter=76, q=12, w=13, m=46, f=3.
- **stop() 시 주의**: 소비된 press의 release가 남으면 tap을 즉시 끄지 않고 `consumedMouseButtons.isEmpty`가 될 때 main.async 지연 종료.

### Phase 7 — 오버레이 클릭 → 창 액션 (handleOverlayClick)
- `localX = location.x - rect.minX`, `currentX = sizing.horizontalPadding`부터 활성 버튼 순서(**Quit → Close → Minimize → Zoom**, 렌더 순서와 반드시 일치)로 `[currentX, currentX+buttonSize]` 구간 판정 후 `currentX += buttonStride`.
- 액션 수행 (`performWindowAction`):
  - **quit**: `NSRunningApplication(processIdentifier: pid).terminate()` (AX 미사용 — 확인 대화상자 회피).
  - **minimize/zoom/close**: `AXUIElementCreateApplication(pid)` → `app.windows()`(kAXWindowsAttribute) → 각 AX 창에 `_AXUIElementGetWindow`(비공개 @_silgen_name)로 CGWindowID 획득 → `kCGWindowNumber` 매칭 → `attribute(kAXMinimize/Zoom/CloseButtonAttribute)` → `performAction(kAXPressAction)`.
  - **zoom 순서 필수**: `CoreDockSendNotification("com.apple.expose.awake", 0)`(MC 깨우기) → `hideOverlay(keepInputMonitoring: true)` → AX press.

### Phase 8 — 해제/재진입
- MC 종료 상태(AXExposeExit 또는 WindowManager 서피스 소멸) → `hideOverlay(keepInputMonitoring: true)`: 상태 초기화 + 시각 요소 숨김, 입력 감시 유지(빠른 재사용). 완전 해제 시에만 Timer 무효화 + `InputEventMonitor.stop()`.
- 스페이스 전환: 오버레이가 떠 있으면 `recreateOverlay()` = hide(keepInputMonitoring: true) + showOverlay()로 목록 재수집.

---

## 2. 컴포넌트 간 데이터 흐름

```
main.swift ──▶ AppDelegate ──▶ Core.start()
                                  │
     ┌────────────────────────────┼──────────────────────────────┐
     ▼                            ▼                              ▼
MissionControlMonitor        CGWindowList(fetchWindows)    InputEventMonitor
 (상태 콜백 setHandler)        (0.1s 폴링, [String:Any])      (CGEventTap + NSEvent move)
     │                            │                              │
     │ state.isActive             │ windowFrameSnapshot          │ click/move/key 콜백
     ▼                            ▼  (연속 2회 동일 = 안정)        ▼
Core.showOverlay() ───────▶ Core.updateOverlay(at:) ◀──── Core 핸들러
                                  │                          (InputEventMonitor.set*Handler로 연결)
                                   │ hoveredWindow, overlayRect
                                   ▼
                    OverlayWindowPositioner (macOS 27: SLSSetWindowTransform)
                                   │
                                   ▼
              overlay NSWindow (.screenSaver, ignoresMouseEvents)
                    └─ NSHostingView(OverlayView) — @Published 구독해 렌더만 담당
                                   │
                            클릭 히트테스트(handleOverlayClick)
                                   ▼
                     performWindowAction ── AXUIElement 확장
                       (quit: NSRunningApplication.terminate)
```

- **데이터 흐름 단방향**: 입력 이벤트 → Core 상태(`hoveredWindow`, `overlayRect`, `isOverlayShown/Hovered` @Published) → 오버레이 뷰는 구독해 읽기만. 표시/숨김은 SwiftUI 상태가 아니라 Core가 `overlayContentView.isHidden`(AppKit 레이어)으로 직접 제어.
- **공유 SSOT**: `OverlaySizing`을 레이아웃·윈도우 크기·히트테스트 3곳이 공유. 버튼 렌더 순서와 히트테스트 순서, `@AppStorage` 키·기본값이 1:1 대응해야 좌표 어긋남이 없다.
- **SettingsDefaults**가 17개 UserDefaults 키의 SSOT: showMenuBarIcon(true), showQuitButton(false), showCloseButton(true), showMinimizeButton(true), showZoomButton(true), overlayTheme(macOS 26+ liquidGlass, 미만 classic), overlayButtonScale(1.0), updateDuration(0.1), mouseUpdateDuration(0.1), shortcutQuit/Close/Minimize/Maximize(false), shortcutActivateWindow(true), rightClickAction(.none), middleClickAction(.none).
- **설정창**: `SettingsViewManager.shared.showSettings()` — 560×600(min 520×560) NSWindow + NSHostingController, `isReleasedWhenClosed=true` + `windowWillClose`에서 controller=nil(댕글링 크래시 방지 + 재오픈 시 최신 설정 반영). 열 때 `center + makeKeyAndOrderFront + NSApp.activate(ignoringOtherApps: true)`. SettingsView는 4탭(General/Overlay/Shortcuts/About), @AppStorage 바인딩, AccessibilityRow는 1초 폴링으로 `AXIsProcessTrusted()` 갱신.
- **로그인 시 실행**: macOS 13+ `SMAppService.mainApp`, 미만 LaunchAgents plist + launchctl.

---

## 3. 함정 목록 (통합)

### 앱 수명주기
1. NSApplication delegate는 **weak** — main.swift처럼 `withExtendedLifetime`으로 유지하지 않으면 AppDelegate 해제.
2. AX 승인은 즉시 반영 안 됨 — 1초 폴링으로 감지하고 승인 시 앱 재시작(`open -n` + terminate)하는 핸드셰이크 필요.

### 좌표계
3. CGWindow/CGEvent는 **좌상단 원점**, NSWindow는 **좌하단 원점**: `convertedY = screenHeight - y - windowHeight`. 멀티 스크린 정확도를 원하면 창이 속한 스크린 기준으로 변환.
4. `overlayRect`(CG 좌표, x+margin/y+margin)는 시각 위치와 별도 저장 — 히트 판정과 시각 위치가 어긋나면 클릭이 밀림.

### 오버레이 윈도우
5. 오버레이는 **MC 시작 전에** `orderFrontRegardless()`로 떠 있어야 WindowServer가 MC 위로 올려줌 — 늦으면 MC 아래에 깔림(macOS 27은 MC 시작 후 새 윈도우 편입 불가).
6. `.screenSaver` level + `[.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]` + `isReleasedWhenClosed=false` 필수.
7. **`ignoresMouseEvents=true` 필수** — 클릭 소비는 CGEvent tap이 담당; 창이 마우스를 받으면 중복/실패.
8. macOS 27+는 `NSWindow.setFrame`이 MC 네이티브 애니메이션을 유발 → `SLSSetWindowTransform`으로 **역 변환**(`-cgOrigin`)만 적용해 presentation 이동. 부호 반대로 하면 오버레이가 반대편에 나타남. 실패 시 setFrame 폴백 필수. `window.windowNumber > 0` 검증 필요.
9. transform 성공 시 contentView는 백킹 서피스 좌상단 기준으로 재배치(`y: window.frame.height - frame.height`).

### 안정화/폴링
10. MC 진입 직후 창 프레임이 애니메이션 중 → **연속 2회 스냅샷 동일**까지 오버레이 숨김. 생략하면 애니메이션 중 잘못된 위치에 표시.
11. 마우스 버튼 눌린 동안(`isMouseEventActive`)은 move/오버레이 갱신 스킵 — 클릭 중 위치 점프·깜빡임 방지. 마우스 down 시 콘텐츠 `isHidden=true` + stale 갱신 이중 가드.
12. MC 빠른 재진입 시 AXExpose* 순서 뒤엪음 — macOS 27+에선 AX 상태를 믿지 말고 WindowManager 서피스 실측으로 재조정.

### Mission Control 감지
13. macOS 27+에서 Dock이 AXExpose*를 게시하지 않음 — AXObserver만으론 불가. WindowManager layer 19/18/14 실측 필요(비공식 계약이라 폴백 유지).
14. `SLSRequestNotificationsForWindows`는 **최소 1개 창 구독**이 있어야 connection-wide 이벤트조차 전달 시작 — layer-0 일반 창 + 자기 PID 창 + MC 서피스로 시딩, Set 비교로 불변 시 재호출 생략.
15. WindowServer 콜백은 알림 스레드에서 호출 — 콜백 안에서 상태/UI 접근 금지, 메인 큐로만 넘기고 0.15초 debounce.
16. `Unmanaged.passUnretained(self).toOpaque()` refcon 패턴은 싱글턴이 앱 수명 동안 살아있어야 안전.

### 입력
17. `.defaultTap` tapCreate는 접근성 권한 필요 — 실패 시 앱은 계속 동작하되 사용자 안내. `tapDisabledByTimeout/UserInput` 시 콜백에서 재활성화 안 하면 무음으로 죽음.
18. keyDown nil 반환 = 이벤트 소비. 소비된 keyDown의 keyUp은 그대로 통과(이중 트리거 주의).
19. stop() 직후 소비된 press의 release 처리를 위해 tap 종료를 `consumedMouseButtons.isEmpty` + main.async로 지연 — 아니면 마우스 '붙는' 버그.
20. move는 NSEvent 글로벌 모니터(소비 불가, 자기 앱 윈도우 내부는 미수신). 스로틀에 `last==0`·시간 역행 통과 조건 명시해 이상 타임스탬프에 영원히 막히지 않게.
21. NSEvent monitor는 생성/제거를 같은 스레드에서.

### AX 액션
22. `_AXUIElementGetWindow`, `CoreDockSendNotification`, `CGSMainConnectionID`, SLS* 모두 비공개 — 실패(nil/.cannotComplete 외)는 조용히 무시하되 로깅. `.cannotComplete`만 throw(재시도), 무한 재시도 금지(응답 없는 앱에서 멈춤).
23. 같은 앱의 여러 창 구분은 반드시 CGWindowID 매칭으로. 버튼 attribute는 창에 버튼이 없으면 nil — 정확히 로깅.
24. zoom 순서: `com.apple.expose.awake` → hideOverlay(keepInputMonitoring: true) → AX press.

### UI/설정
25. 버튼 렌더 순서(quit→close→minimize→zoom)와 히트테스트 currentX 누적이 반드시 일치 — 버튼 일부 숨김 설정에서 좌표 어긋남. `width(buttonCount:)`의 `max(0, count-1)*spacing`도 동일 공식.
26. margin(8)은 scale 비율 아님 — 윈도우 크기(+2*margin)와 히트 rect 양쪽에 동일하게 더해야 glass/그림자 잘림·히트 불일치 방지.
27. liquidGlass 테마는 macOS 26+에서만 allCases에 포함; 미만은 classic 폴백. rawValue 불일치 시 기본값 폴백 필요.
28. SettingsViewManager의 `windowWillClose → controller = nil` 누락 시 `isReleasedWhenClosed=true` 창의 댕글링 참조 크래시.
29. 설정창 표시 시 `NSApp.activate(ignoringOtherApps: true)` 없으면 백그라운드 메뉴바 앱에서 창이 키를 못 받음.

---

## 4. 모듈 구성 (권장)

| 모듈 | 책임 |
|---|---|
| `main.swift` | 단일 인스턴스 강제 + 재시작 핸드셰이크 + NSApplicationMain |
| `AppDelegate` | AX 프롬프트, Core start/stop, 상태항목, reopen |
| `Core` (싱글턴 ObservableObject) | 파이프라인 총괄: fetchWindows, 오버레이 사이클, 호버/클릭, 액션 |
| `MissionControlMonitor` | AX + SkyLight + 폴링 3중 MC 감지 |
| `InputEventMonitor` | CGEvent tap(소비) + move 모니터(스로틀) |
| `OverlayWindowPositioner` | SLSSetWindowTransform / setFrame 폴백 |
| `OverlaySizing` | scale 기반 치수 SSOT (margin=8 고정, buttonSize=24·scale, stride, width(buttonCount:)) |
| `OverlayView` + 테마 4종 + `OverlayIcon`/`FullscreenGlyph` | 렌더 전용 (입력 없음) |
| `AXUIElement 확장` | attribute/cgWindowId/windows/performAction + `_AXUIElementGetWindow` |
| `SettingsDefaults` / `SettingsView` / `SettingsViewManager` | 17키 SSOT, 4탭 설정, 창 수명 |
| `LaunchAtLoginManager` | SMAppService(13+) / plist+launchctl 폴백 |

## 5. 핵심 비공개 API 목록
- `CoreDockSendNotification(CFString, Int32) -> CGError` (@_silgen_name) — zoom 전 MC 각성
- `_AXUIElementGetWindow(AXUIElement, inout CGWindowID) -> AXError` (@_silgen_name) — AX↔CGWindow 매칭
- `CGSMainConnectionID()` (@_silgen_name) + `dlopen(SkyLight)`: `SLSRegisterConnectionNotifyProc`, `SLSRequestNotificationsForWindows`, `SLSSetWindowTransform`
