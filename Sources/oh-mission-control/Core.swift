//
//  Core.swift
//  oh-mission-control
//
//  파이프라인 총괄 싱글턴. ARCHITECTURE.md의 Core 표면을 그대로 구현한다.
//  DESIGN.md Phase 2(오버레이 사전 생성) / Phase 4(창 수집·안정화) /
//  Phase 5(호버 배치) / Phase 7(히트테스트·액션) / Phase 8(해제·재진입) 담당.
//  신규 확장: 방향키 탐색, ⌃⌘F 전체화면, Space 이동.
//

import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation
import SwiftUI
import os

final class Core: ObservableObject {
    static let shared = Core()

    private let logger = Logger(subsystem: "app.ohyun.oh-mission-control", category: "Core")

    // MARK: - 뷰가 구독하는 상태

    @Published private(set) var isOverlayShown: Bool = false
    @Published private(set) var hoveredWindow: WindowInfo?
    @Published private(set) var overlayRect: CGRect?
    @Published private(set) var overlaySizing: OverlaySizing?
    /// 오버레이 버튼 위에 커서가 있으면 해당 액션. 버튼 hover 표시용.
    @Published private(set) var hoveredButtonAction: WindowAction?
    /// 방향키 탐색 커서(windows 배열 인덱스). nil이면 아직 탐색을 시작하지 않은 상태.
    @Published var selectedWindowIndex: Int?

    /// fetchWindows 결과 (읽기 전용 접근자).
    var windows: [WindowInfo] { fetchedWindows }

    // MARK: - 설정 바인딩

    @AppStorage(SettingsDefaults.Key.updateDuration) private var updateDuration: Double =
        SettingsDefaults.updateDuration
    @AppStorage(SettingsDefaults.Key.overlayButtonScale) private var overlayButtonScale: Double =
        SettingsDefaults.overlayButtonScale
    @AppStorage(SettingsDefaults.Key.shortcutQuit) private var shortcutQuit: Bool =
        SettingsDefaults.shortcutQuit
    @AppStorage(SettingsDefaults.Key.shortcutClose) private var shortcutClose: Bool =
        SettingsDefaults.shortcutClose
    @AppStorage(SettingsDefaults.Key.shortcutMinimize) private var shortcutMinimize: Bool =
        SettingsDefaults.shortcutMinimize
    @AppStorage(SettingsDefaults.Key.shortcutMaximize) private var shortcutMaximize: Bool =
        SettingsDefaults.shortcutMaximize
    @AppStorage(SettingsDefaults.Key.shortcutFullscreen) private var shortcutFullscreen: Bool =
        SettingsDefaults.shortcutFullscreen
    @AppStorage(SettingsDefaults.Key.shortcutActivateWindow) private var shortcutActivateWindow:
        Bool = SettingsDefaults.shortcutActivateWindow
    @AppStorage(SettingsDefaults.Key.arrowKeyNavigation) private var arrowKeyNavigation: Bool =
        SettingsDefaults.arrowKeyNavigation
    @AppStorage(SettingsDefaults.Key.rightClickAction) private var rightClickAction: WindowAction =
        SettingsDefaults.rightClickAction
    @AppStorage(SettingsDefaults.Key.middleClickAction) private var middleClickAction:
        WindowAction = SettingsDefaults.middleClickAction

    private func booleanSetting(_ key: String, default defaultValue: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? defaultValue
    }

    // MARK: - 내부 상태

    private var fetchedWindows: [WindowInfo] = []
    private var isMissionControlSurfaceVisible = false
    private var lastKnownMissionControlState: MissionControlState = .inactive
    private var windowFetchTimer: Timer?
    private var previousWindowFrameSnapshot: [CGWindowID: CGRect]?
    /// 디스플레이마다 하나씩 미리 만든 오버레이 backing 창과 콘텐츠.
    /// WindowServer가 SLSSetWindowTransform으로 이동한 프레젠테이션을 backing 창이
    /// 속한 디스플레이로 클리핑하므로, 디스플레이별 backing 창이 필요하다(멀티 모니터 대응).
    private var overlaySurfaces: [(window: NSWindow, contentView: NSHostingView<OverlayView>)] = []

    private var activeMouseButtons: Set<CGMouseButton> = []
    private var isMouseEventActive: Bool { !activeMouseButtons.isEmpty }

    private var axTrustedTimer: Timer?
    private var wasAXTrusted: Bool = AXIsProcessTrusted()
    private var isRunning: Bool = false

    private var missionControlStateObservation: NSObjectProtocol?

    // MARK: - 수명주기

    func start() {
        guard !isRunning else { return }
        isRunning = true
        activeMouseButtons.removeAll()

        // AX 권한 감시: false→true 전환 시 재시작 핸드셰이크(DESIGN.md 함정 2).
        wasAXTrusted = AXIsProcessTrusted()
        axTrustedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) {
            [weak self] _ in
            guard let self else { return }
            let isTrusted = AXIsProcessTrusted()
            if !self.wasAXTrusted, isTrusted { self.restartApp() }
            self.wasAXTrusted = isTrusted
        }

        // macOS 27+는 Mission Control 시작 후 새 윈도우를 편입시키지 않으므로
        // MC 진입 전에 오버레이 서피스를 띄워둬야 한다(DESIGN.md 함정 5).
        prepareOverlayWindow()

        // MC 감시 시작(Phase 3). 재시작 핸드셰이크 후 재호출돼도 isRunning 가드로 1회만 시작된다.
        MissionControlMonitor.shared.start()

        // Secure Input 감시: 점유자가 있으면 tap에 keyDown이 배달되지 않아 단축키가 전멸한다.
        // 설정창 Permissions 행에서 점유자와 함께 표시한다.
        SecureInputMonitor.shared.start()

        // 입력 이벤트 핸들러 등록 — 뷰/모니터가 Core를 호출하는 유일한 지점.
        InputEventMonitor.shared.setKeyHandler { [weak self] flags, keyCode in
            guard let self else { return true }
            return self.handleKeyPress(flags: flags, keyCode: keyCode)
        }
        InputEventMonitor.shared.setMouseDownHandler { [weak self] location, button in
            guard let self else { return false }
            return self.handleMouseDown(at: location, with: button)
        }
        InputEventMonitor.shared.setMouseUpHandler { [weak self] location, button, wasConsumed in
            guard let self else { return false }
            return self.handleMouseUp(at: location, with: button, wasConsumed: wasConsumed)
        }
        InputEventMonitor.shared.setMoveHandler { [weak self] location in
            self?.handleMouseMove(to: location)
        }
        InputEventMonitor.shared.setClickHandler { [weak self] location, button, wasConsumed in
            self?.handleMouseClick(at: location, with: button, wasConsumed: wasConsumed)
        }

        // 스페이스 전환: 오버레이가 떠 있으면 재수집(DESIGN.md Phase 8).
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activeSpaceDidChange),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)

        // 디스플레이 연결/해제 시 backing 창을 다시 준비한다(멀티 모니터 대응).
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenConfigurationDidChange),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        logger.info("Core started.")
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false

        axTrustedTimer?.invalidate()
        axTrustedTimer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        MissionControlMonitor.shared.stop()
        hideOverlay()
        destroyOverlayWindow()

        logger.info("Core stopped.")
    }

    deinit { stop() }

    // MARK: - Mission Control 상태 (MissionControlMonitor가 보고)

    /// 중복 억제는 모니터 쪽 책임이다. 여기서는 활성/비활성만 분기한다.
    func missionControlStateDidChange(_ state: MissionControlState) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lastKnownMissionControlState = state
            // MC 종료: 시각·상태만 초기화하고 입력 감시는 유지한다(빠른 재진입 대응, DESIGN.md Phase 8).
            // 타이머·모니터의 완전 해제는 Core.stop()에서만 수행한다.
            if state.isActive { self.showOverlay() } else { self.hideOverlay(keepInputMonitoring: true) }
        }
    }

    /// 디스플레이 구성이 바뀌면 backing 창을 스크린 구성에 맞춰 다시 만든다.
    /// MC 활성 중 재생성된 창은 현재 MC 세션에 편입되지 않으므로 다음 진입부터 적용된다.
    @objc private func screenConfigurationDidChange() {
        destroyOverlayWindow()
        prepareOverlayWindow()
        logger.info("Screens changed; overlay windows re-prepared.")
    }

    @objc private func activeSpaceDidChange() {
        guard isOverlayShown else { return }
        logger.info("Active space changed, recreating overlay.")
        recreateOverlay()
    }

    // MARK: - 마우스 입력

    private func handleMouseMove(to location: CGPoint) {
        guard !isMouseEventActive else { return }
        updateOverlay(at: location)
    }

    private func handleMouseDown(at location: CGPoint, with button: CGMouseButton) -> Bool {
        activeMouseButtons.insert(button)

        // 드래그 중 오버레이 재등장 방지: 시각 요소만 숨기고 히트테스트 상태는 유지.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isMouseEventActive, self.isOverlayShown,
                let rect = self.overlayRect, !rect.contains(location)
            else { return }
            self.setOverlayContentHidden(true)
        }

        guard isOverlayShown else { return false }
        if let rect = overlayRect, rect.contains(location) { return button == .left }

        // 오버레이 밖 우/중클릭: 확장 액션(rightClickAction/middleClickAction)이
        // 할당돼 있고 대상 창이 있을 때만 소비한다.
        guard hoveredWindow != nil || actionTarget != nil else { return false }
        switch button {
        case .right: return rightClickAction != .none
        case .center: return middleClickAction != .none
        default: return false
        }
    }

    private func handleMouseUp(
        at location: CGPoint, with button: CGMouseButton, wasConsumed: Bool
    ) -> Bool {
        activeMouseButtons.remove(button)
        guard isOverlayShown else { return false }
        return wasConsumed
    }

    private func handleMouseClick(
        at location: CGPoint, with button: CGMouseButton, wasConsumed: Bool
    ) {
        guard isOverlayShown else { return }

        if let rect = overlayRect, rect.contains(location) {
            if button == .left, wasConsumed { handleOverlayClick(at: location) }
            return
        }

        if wasConsumed {
            // 오버레이 밖 우/중클릭 → 마우스 단축키 액션(대상: hover 우선, 선택 창 폴백).
            guard let window = actionTarget else { return }
            switch button {
            case .right: performWindowAction(window: window, action: rightClickAction)
            case .center: performWindowAction(window: window, action: middleClickAction)
            default: break
            }
        } else if button == .left {
            hideOverlay(keepInputMonitoring: true)
        }
    }

    // MARK: - 키 입력 (방향키 탐색 · 활성화 · 단축키)

    private func handleKeyPress(flags: CGEventFlags, keyCode: CGKeyCode) -> Bool {
        guard isOverlayShown else { return true }

        let isReturnKey =
            keyCode == KeyboardKey.return.rawValue
            || keyCode == KeyboardKey.keypadEnter.rawValue
        let hasActionModifier =
            flags.contains(.maskCommand) || flags.contains(.maskControl)
            || flags.contains(.maskAlternate) || flags.contains(.maskShift)

        // Return / keypadEnter: 활성화(커서 위치 클릭 시뮬레이션).
        if shortcutActivateWindow, isReturnKey, !hasActionModifier {
            if let window = actionTarget { activateWindow(window) }
            return false
        }

        // 방향키 탐색: MC 활성 중 ←/→/↑/↓로 선택 커서 이동.
        if arrowKeyNavigation, !hasActionModifier {
            switch KeyboardKey(rawValue: keyCode) {
            case .leftArrow: moveSelectionInDirection(deltaX: -1, deltaY: 0); return false
            case .rightArrow: moveSelectionInDirection(deltaX: 1, deltaY: 0); return false
            case .upArrow: moveSelectionInDirection(deltaX: 0, deltaY: -1); return false
            case .downArrow: moveSelectionInDirection(deltaX: 0, deltaY: 1); return false
            default: break
            }
        }

        guard flags.contains(.maskCommand) else { return true }

        // ⌃⌘F 전체화면 토글(신규).
        if flags.contains(.maskControl), KeyboardKey(rawValue: keyCode) == .f {
            if shortcutFullscreen {
                if let window = actionTarget { performWindowAction(window: window, action: .fullscreen) }
                return false
            }
        }

        guard let window = actionTarget else { return true }

        switch KeyboardKey(rawValue: keyCode) {
        case .q:
            if shortcutQuit { performWindowAction(window: window, action: .quit); return false }
        case .w:
            if shortcutClose { performWindowAction(window: window, action: .close); return false }
        case .m:
            if shortcutMinimize {
                performWindowAction(window: window, action: .minimize); return false
            }
        case .f:
            // ⌃⌘F는 위의 전체화면 분기에서 처리한다. 전체화면 단축키가 꺼져 있어도
            // 여기로 떨어져 zoom이 실행되지 않게 한다(함정: ⌃⌘F → 의도치 않은 zoom).
            if shortcutMaximize, !flags.contains(.maskControl) {
                performWindowAction(window: window, action: .zoom); return false
            }
        default: break
        }

        return true
    }

    /// Return 단축키로 창을 활성화한다: 대상 창 중심으로 커서를 옮긴 뒤 leftMouseDown/Up을 게시한다.
    /// 커서를 옮기지 않으면 hover 없이 키보드로 선택한 창이 아니라 커서 아래 요소가 클릭된다.
    private func activateWindow(_ window: WindowInfo) {
        let windowCenter = Self.center(of: window.frame)
        guard CGWarpMouseCursorPosition(windowCenter) == .success else {
            logger.error("Failed to warp cursor to window \(window.cgWindowID)")
            return
        }
        guard let location = CGEvent(source: nil)?.location else { return }
        logger.info("Activating window \(window.cgWindowID) (\(window.ownerApplicationName))")

        hideOverlay(keepInputMonitoring: true)

        let source = CGEventSource(stateID: .hidSystemState)
        let mouseDown = CGEvent(
            mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: location,
            mouseButton: .left)
        let mouseUp = CGEvent(
            mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: location,
            mouseButton: .left)
        mouseDown?.post(tap: .cghidEventTap)
        mouseUp?.post(tap: .cghidEventTap)
    }

    // MARK: - 방향키 탐색 (신규)

    /// 액션 대상: hover 창 우선, 없으면 방향키로 선택한 창.
    private var actionTarget: WindowInfo? {
        if let hovered = hoveredWindow { return hovered }
        if let index = selectedWindowIndex, windows.indices.contains(index) {
            return windows[index]
        }
        return nil
    }

    /// 현재 선택(또는 hover) 창 중심에서 지정 방향으로 가장 가까운 창을 찾아 커서를 옮긴다.
    /// deltaX/deltaY는 AppKit 방향 부호(+y가 위)이며, 내부에서 CG 좌표계(아래로 +y)로 변환한다.
    private func moveSelectionInDirection(deltaX: CGFloat, deltaY: CGFloat) {
        guard !windows.isEmpty else { return }

        let anchor: WindowInfo?
        if let index = selectedWindowIndex, windows.indices.contains(index) {
            anchor = windows[index]
        } else if let hovered = hoveredWindow {
            anchor = hovered
        } else {
            anchor = windows.first
        }
        guard let anchor else { return }

        let anchorCenter = Self.center(of: anchor.frame)
        var bestIndex: Int?
        var bestScore: CGFloat = .greatestFiniteMagnitude

        for (index, candidate) in windows.enumerated()
        where candidate.cgWindowID != anchor.cgWindowID {
            let candidateCenter = Self.center(of: candidate.frame)
            let delta = CGVector(
                dx: candidateCenter.x - anchorCenter.x,
                dy: candidateCenter.y - anchorCenter.y)

            // 방향 성분: CG 좌표계에서 지정 방향 성분이 양수여야 후보다.
            // deltaX/deltaY는 AppKit 방향 부호(위 = -1)이고 CG dy는 아래가 +y이므로,
            // 그대로 곱하면 위쪽 후보(dy < 0)가 양수가 된다(부호 뒤집기 없음).
            let projection = delta.dx * deltaX + delta.dy * deltaY
            guard projection > 0 else { continue }

            // 직교 성분(정렬 축에서 벗어난 정도)을 우선, 투영 거리를 다음 기준으로 삼는다.
            let perpendicular = abs(delta.dx * deltaY - delta.dy * deltaX)
            let score = perpendicular * 2 + projection
            if score < bestScore {
                bestScore = score
                bestIndex = index
            }
        }

        if let index = bestIndex {
            selectedWindowIndex = index
            // 키보드 탐색이 시각·동작 모두 유효하게: hover가 남아 있으면 actionTarget이
            // hover를 우선해 선택이 무시되므로 hover를 선택 창으로 옮기고 오버레이를 재배치한다.
            let selectedWindow = windows[index]
            DispatchQueue.main.async { [weak self] in
                self?.placeOverlay(over: selectedWindow)
            }
        }
    }

    private static func center(of frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }

    // MARK: - 창 수집 (Phase 4)

    private func fetchWindows() {
        let windowList =
            CGWindowListCopyWindowInfo(CGWindowListOption.optionOnScreenOnly, kCGNullWindowID)
            as? [[String: Any]] ?? []

        if #available(macOS 27.0, *) {
            // macOS 27+는 WindowManager 노출 서피스가 authoritative다(DESIGN.md 함정 13).
            // 19: expose shield(Mission Control), 18: showDesktop 오버레이 — 둘 다 MC 서피스다.
            // 18을 빠뜨리면 showDesktop 상태에서 오버레이가 영원히 표시되지 않는다.
            isMissionControlSurfaceVisible = windowList.contains { window in
                guard window[kCGWindowOwnerName as String] as? String == "WindowManager",
                    let layer = window[kCGWindowLayer as String] as? Int
                else { return false }
                return layer == 19 || layer == 18
            }
        } else {
            isMissionControlSurfaceVisible = lastKnownMissionControlState.isActive
        }

        let regularWindows = windowList.compactMap { dictionary -> WindowInfo? in
            guard dictionary[kCGWindowLayer as String] as? Int == 0 else { return nil }

            let owner = dictionary[kCGWindowOwnerName as String] as? String ?? ""
            guard owner != "Dock", owner != "WindowManager" else { return nil }

            guard let cgWindowID = dictionary[kCGWindowNumber as String] as? CGWindowID,
                let processIdentifier = dictionary[kCGWindowOwnerPID as String] as? pid_t,
                let bounds = dictionary[kCGWindowBounds as String] as? [String: CGFloat],
                let x = bounds["X"], let y = bounds["Y"],
                let width = bounds["Width"], let height = bounds["Height"]
            else { return nil }

            return WindowInfo(
                cgWindowID: cgWindowID,
                processIdentifier: processIdentifier,
                ownerApplicationName: owner,
                windowTitle: dictionary[kCGWindowName as String] as? String ?? "",
                frame: CGRect(x: x, y: y, width: width, height: height),
                layer: dictionary[kCGWindowLayer as String] as? Int ?? 0)
        }

        if !NSArray(array: fetchedWindows).isEqual(to: regularWindows) {
            fetchedWindows = regularWindows
        }
    }

    /// MC 서피스가 보일 때만 의미 있는 스냅샷. 연속 2회 동일해야 표시한다(Phase 4.3).
    private func windowFrameSnapshot() -> [CGWindowID: CGRect] {
        guard isMissionControlSurfaceVisible else { return [:] }
        return [CGWindowID: CGRect](
            uniqueKeysWithValues: fetchedWindows.map { ($0.cgWindowID, $0.frame) })
    }

    // MARK: - 오버레이 표시 사이클 (Phase 4 · 8)

    private func showOverlay() {
        prepareOverlayWindow()

        if windowFetchTimer == nil {
            previousWindowFrameSnapshot = nil
            windowFetchTimer = Timer.scheduledTimer(
                withTimeInterval: updateDuration, repeats: true
            ) { [weak self] _ in
                self?.refreshOverlayAfterWindowFetch()
            }
        }

        InputEventMonitor.shared.start()
        refreshOverlayAfterWindowFetch()
    }

    private func refreshOverlayAfterWindowFetch() {
        fetchWindows()

        // MC 축소 애니메이션 중 오배치를 막기 위해 연속 2회 프레임 스냅샷이 동일해야 표시한다.
        let currentSnapshot = windowFrameSnapshot()
        let framesAreStable =
            !currentSnapshot.isEmpty && previousWindowFrameSnapshot == currentSnapshot
        previousWindowFrameSnapshot = currentSnapshot.isEmpty ? nil : currentSnapshot
        isOverlayShown = framesAreStable

        guard framesAreStable else {
            setOverlayContentHidden(true)
            overlayRect = nil
            hoveredWindow = nil
            selectedWindowIndex = nil
            return
        }

        if let mouseLocation = CGEvent(source: nil)?.location { updateOverlay(at: mouseLocation) }
    }

    /// 모든 디스플레이의 오버레이 콘텐츠 표시 여부를 한 번에 설정한다.
    private func setOverlayContentHidden(_ hidden: Bool) {
        for surface in overlaySurfaces { surface.contentView.isHidden = hidden }
    }

    func hideOverlay(keepInputMonitoring: Bool = false) {
        previousWindowFrameSnapshot = nil
        isOverlayShown = false
        setOverlayContentHidden(true)
        overlayRect = nil
        hoveredWindow = nil
        hoveredButtonAction = nil
        selectedWindowIndex = nil

        if keepInputMonitoring { return }

        activeMouseButtons.removeAll()
        windowFetchTimer?.invalidate()
        windowFetchTimer = nil
        InputEventMonitor.shared.stop()
    }

    private func recreateOverlay() {
        hideOverlay(keepInputMonitoring: true)
        showOverlay()
    }

    // MARK: - 호버 배치 (Phase 5)

    private func updateOverlay(at mouseLocation: CGPoint) {
        guard isOverlayShown, !isMouseEventActive else { return }

        DispatchQueue.main.async { [self] in
            // 클릭으로 오버레이가 숨겨진 뒤 큐에 남아 있던 stale 갱신이
            // 콘텐츠를 되살리지 못하도록 이중 가드를 둔다(DESIGN.md 함정 11).
            guard isOverlayShown, !isMouseEventActive else { return }

            // 이미 오버레이 위면 재배치하지 않는다(창 위 고정). 대신 hover 중인
            // 버튼을 갱신해 액션 이름 표시를 업데이트한다.
            if let rect = overlayRect, hoveredWindow != nil, rect.contains(mouseLocation) {
                hoveredButtonAction = overlayButtonAction(at: mouseLocation)
                return
            }

            hoveredButtonAction = nil

            guard
                let window = fetchedWindows.first(where: { $0.frame.contains(mouseLocation) })
            else {
                hoveredWindow = nil
                overlayRect = nil
                setOverlayContentHidden(true)
                return
            }

            placeOverlay(over: window)
        }
    }

    /// 창 위에 오버레이를 배치하고 hover·선택 상태를 갱신한다.
    /// 마우스 호버 경로(updateOverlay)와 방향키 탐색 경로(moveSelectionInDirection)가 함께 쓴다.
    private func placeOverlay(over window: WindowInfo) {
        guard isOverlayShown else { return }

        // 설정 배율이 SSOT 범위를 벗어나지 않게 클램프한다(함정 25·26).
        let clampedScale = min(
            max(overlayButtonScale, OverlaySizing.scaleRange.lowerBound),
            OverlaySizing.scaleRange.upperBound)
        let sizing = OverlaySizing(scale: clampedScale)
        let buttonCount = activeButtonActions.count
        let overlayWidth = sizing.width(buttonCount: buttonCount)
        let windowWidth = overlayWidth + 2 * sizing.margin
        // 윈도우 높이에 액션 이름 표시 영역(tooltipHeight)을 포함한다. 표시 rect와
        // 히트테스트(overlayRect)는 버튼 막대 기준이므로 그대로 유지된다.
        let windowHeight = sizing.height + 2 * sizing.margin + sizing.tooltipHeight

        // CG 좌상단 원점 → AppKit 좌하단 원점 변환(DESIGN.md 함정 3).
        // 변환 기준은 반드시 원점(0, 0)을 가진 프라이머리 스크린 높이다.
        // NSScreen.screens.first는 프라이머리가 아닐 수 있어 멀티 스크린에서 어긋난다.
        let primaryScreenHeight =
            NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.screens.first?.frame.height ?? 0
        let convertedY = primaryScreenHeight - window.frame.minY - windowHeight
        let newFrame = CGRect(
            x: window.frame.minX, y: convertedY, width: windowWidth, height: windowHeight)

        // 대상 창이 속한 디스플레이의 backing 창을 사용한다. 프레젠테이션은
        // backing 창의 디스플레이로 클리핑되므로 디스플레이별 창이 필수다.
        guard let surface = overlaySurface(for: window.frame) else { return }
        let overlayWindow = surface.window
        let overlayContentView = surface.contentView

        if #available(macOS 27.0, *) {
            let positioned = OverlayWindowPositioner.setFrame(
                newFrame, for: overlayWindow,
                cgOrigin: CGPoint(x: window.frame.minX, y: window.frame.minY))
            if positioned {
                // transform 성공 시 콘텐츠는 백킹 서피스 좌상단 기준 상단 정렬(함정 9).
                overlayContentView.frame = NSRect(
                    x: 0, y: overlayWindow.frame.height - newFrame.height,
                    width: newFrame.width, height: newFrame.height)
            } else {
                overlayWindow.setFrame(newFrame, display: false, animate: false)
                overlayContentView.frame = NSRect(
                    origin: .zero, size: newFrame.size)
            }
        } else {
            overlayWindow.setFrame(newFrame, display: false, animate: false)
            overlayContentView.frame = NSRect(origin: .zero, size: newFrame.size)
        }
        overlayContentView.isHidden = false
        overlayContentView.needsDisplay = true

        overlaySizing = sizing
        overlayRect = CGRect(
            x: window.frame.minX + sizing.margin, y: window.frame.minY + sizing.margin,
            width: overlayWidth, height: sizing.height)
        hoveredWindow = window
        if let index = fetchedWindows.firstIndex(where: {
            $0.cgWindowID == window.cgWindowID
        }) {
            selectedWindowIndex = index
        }
    }

    /// 대상 창 프레임이 속한 디스플레이의 오버레이 backing 표면을 반환한다.
    private func overlaySurface(
        for targetFrame: CGRect
    ) -> (window: NSWindow, contentView: NSHostingView<OverlayView>)? {
        guard !overlaySurfaces.isEmpty else { return nil }

        // CG(좌상단) → AppKit(좌하단) 전역 변환(함정 3) 후 창 중심이 속한 스크린을 찾는다.
        let primaryScreenHeight =
            NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.screens.first?.frame.height ?? 0
        let appKitFrame = CGRect(
            x: targetFrame.minX, y: primaryScreenHeight - targetFrame.maxY,
            width: targetFrame.width, height: targetFrame.height)
        let targetCenter = CGPoint(x: appKitFrame.midX, y: appKitFrame.midY)
        let targetScreen = NSScreen.screens.first { $0.frame.contains(targetCenter) }

        guard let targetScreen else { return overlaySurfaces.first }
        return overlaySurfaces.first { $0.window.screen == targetScreen } ?? overlaySurfaces.first
    }

    // MARK: - 클릭 히트테스트 (Phase 7)

    /// 오버레이 내 좌표가 어느 버튼 위인지 판정한다. 클릭 처리와 hover 표시가
    /// 이 단일 구현을 공유한다(버튼 순서·치수 SSOT).
    func overlayButtonAction(at location: CGPoint) -> WindowAction? {
        guard let rect = overlayRect, let sizing = overlaySizing else { return nil }

        let localX = location.x - rect.minX
        var currentX = sizing.horizontalPadding

        for action in activeButtonActions {
            if localX >= currentX, localX <= currentX + sizing.buttonSize {
                return action
            }
            currentX += sizing.buttonStride
        }
        return nil
    }

    func handleOverlayClick(at location: CGPoint) {
        guard let window = hoveredWindow else { return }
        guard let action = overlayButtonAction(at: location), action != .none else { return }
        performWindowAction(window: window, action: action)
    }

    /// 버튼 표시 설정을 활성 버튼 순서(Quit → Close → Minimize → Zoom → Fill → Fullscreen)로 반환한다.
    /// OverlayView 렌더 순서와 반드시 일치해야 좌표가 어긋나지 않는다(DESIGN.md 함정 25).
    private var activeButtonActions: [WindowAction] {
        let defaults = UserDefaults.standard
        func isEnabled(_ key: String, _ defaultValue: Bool) -> Bool {
            defaults.object(forKey: key) as? Bool ?? defaultValue
        }
        var actions: [WindowAction] = []
        if isEnabled(SettingsDefaults.Key.showQuitButton, SettingsDefaults.showQuitButton) {
            actions.append(.quit)
        }
        if isEnabled(SettingsDefaults.Key.showCloseButton, SettingsDefaults.showCloseButton) {
            actions.append(.close)
        }
        if isEnabled(
            SettingsDefaults.Key.showMinimizeButton, SettingsDefaults.showMinimizeButton)
        {
            actions.append(.minimize)
        }
        if isEnabled(SettingsDefaults.Key.showZoomButton, SettingsDefaults.showZoomButton) {
            actions.append(.zoom)
        }
        if isEnabled(SettingsDefaults.Key.showFillButton, SettingsDefaults.showFillButton) {
            actions.append(.fill)
        }
        if isEnabled(
            SettingsDefaults.Key.showFullscreenButton, SettingsDefaults.showFullscreenButton)
        {
            actions.append(.fullscreen)
        }
        return actions
    }

    // MARK: - 창 액션 (Phase 7 + 신규 확장)

    func performWindowAction(window: WindowInfo, action: WindowAction) {
        let windowName = window.windowTitle

        switch action {
        case .quit:
            logger.info("Quit triggered on window: \(windowName)")
            // AX 미사용 — 확인 대화상자 회피(DESIGN.md Phase 7).
            if let application = NSRunningApplication(
                processIdentifier: window.processIdentifier)
            {
                application.terminate()
            } else {
                logger.error(
                    "Failed to get NSRunningApplication for PID \(window.processIdentifier)")
            }
        case .close:
            logger.info("Close triggered on window: \(windowName)")
            performOSWindowAction(window: window, attributeKey: kAXCloseButtonAttribute)
        case .minimize:
            logger.info("Minimize triggered on window: \(windowName)")
            performOSWindowAction(window: window, attributeKey: kAXMinimizeButtonAttribute)
        case .zoom:
            logger.info("Zoom triggered on window: \(windowName)")
            // Zoom은 실제 창 위 초록 버튼에 ⌥+클릭을 시뮬레이션하므로 MC 위에서는
            // 클릭이 MC 배경에 맞는다. 먼저 MC를 닫은 뒤 수행한다.
            hideOverlay(keepInputMonitoring: true)
            exitMissionControlWithEscapeKey()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.optionClickZoomButton(window: window)
            }
        case .fill:
            logger.info("Fill triggered on window: \(windowName)")
            // fill도 zoom과 마찬가지로 MC 위에서 실행하면 결과를 볼 수 없으므로 먼저 닫는다.
            hideOverlay(keepInputMonitoring: true)
            exitMissionControlWithEscapeKey()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.performFillAction(window: window)
            }
        case .fullscreen:
            logger.info("Fullscreen triggered on window: \(windowName)")
            performFullScreenAction(window: window)
        case .moveToPreviousSpace:
            logger.info("Move to previous space triggered on window: \(windowName)")
            moveWindowToAdjacentSpace(window: window, offset: -1)
        case .moveToNextSpace:
            logger.info("Move to next space triggered on window: \(windowName)")
            moveWindowToAdjacentSpace(window: window, offset: 1)
        case .none:
            break
        }
    }

    /// Zoom(옵션+초록 버튼): 창의 zoom 버튼 위치를 AX로 읽어 ⌥+클릭을 게시한다.
    /// 진짜 Zoom은 화면 채우기(fill)가 아니라 앱이 정한 최적 크기로의 토글 확장이며,
    /// macOS 27에서 AXZoomWindow 속성은 미지원(-25205), AXZoomButton press는
    /// 전체화면이라 이벤트 시뮬레이션이 유일하게 정확한 수단이다(실증 테스트로 확인).
    private func performZoomAction(window: WindowInfo) {
        hideOverlay(keepInputMonitoring: true)
        exitMissionControlWithEscapeKey()

        // MC 종료 애니메이션이 끝나 창 프레임이 안정된 뒤에야 버튼 좌표를 읽을 수 있다.
        // 애니메이션 중 좌표를 읽으면 유동 좌표가 나와 엉뚱한 곳을 클릭한다(실측 확인).
        waitForWindowFrameToSettle(window: window) { [weak self] in
            self?.optionClickZoomButton(window: window)
        }
    }

    /// 창의 CG 프레임이 연속 2회 동일해질 때까지 폴링한 뒤 작업을 실행한다.
    /// MC 종료 애니메이션 완료 감지용. 2초 내에 안정되지 않으면 실행을 포기한다.
    private func waitForWindowFrameToSettle(
        window: WindowInfo, previousFrame: CGRect? = nil, attempt: Int = 0,
        then perform: @escaping () -> Void
    ) {
        let maxAttempts = 20
        guard attempt < maxAttempts else {
            logger.error("Window \(window.cgWindowID) frame did not settle; giving up action.")
            return
        }

        let currentFrame = Self.currentCGWindowFrame(of: window.cgWindowID)
        if let previousFrame, let currentFrame, !currentFrame.isEmpty,
            previousFrame == currentFrame
        {
            perform()
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.waitForWindowFrameToSettle(
                window: window, previousFrame: currentFrame, attempt: attempt + 1,
                then: perform)
        }
    }

    /// CGWindowList에서 지정 창의 현재 프레임(CG 좌상단 원점)을 조회한다. 없으면 nil.
    private static func currentCGWindowFrame(of targetWindowID: CGWindowID) -> CGRect? {
        let windowList =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
                as? [[String: Any]] ?? []
        for window in windowList {
            guard let windowID = window[kCGWindowNumber as String] as? CGWindowID,
                windowID == targetWindowID,
                let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                let x = bounds["X"], let y = bounds["Y"],
                let width = bounds["Width"], let height = bounds["Height"]
            else { continue }
            return CGRect(x: x, y: y, width: width, height: height)
        }
        return nil
    }

    /// Fill: 대상 창이 속한 스크린의 visibleFrame(메뉴바·Dock 제외)에 창을 정확히 채운다.
    /// Zoom과 달리 앱의 최적 크기를 따르지 않고 화면을 강제로 채운다.
    private func performFillAction(window: WindowInfo) {
        let application = AXUIElementCreateApplication(window.processIdentifier)
        for applicationWindow in application.windows() {
            guard let axWindowID = applicationWindow.cgWindowId(),
                axWindowID == window.cgWindowID
            else { continue }

            let primaryScreenHeight =
                NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
                ?? NSScreen.screens.first?.frame.height ?? 0
            let appKitFrame = CGRect(
                x: window.frame.minX, y: primaryScreenHeight - window.frame.maxY,
                width: window.frame.width, height: window.frame.height)
            let targetCenter = CGPoint(x: appKitFrame.midX, y: appKitFrame.midY)
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(targetCenter) })
            else {
                logger.error("Could not find the screen for window \(window.cgWindowID).")
                return
            }

            let visibleFrame = screen.visibleFrame
            var position = CGPoint(
                x: visibleFrame.minX, y: primaryScreenHeight - visibleFrame.maxY)
            var size = visibleFrame.size
            guard let positionValue = AXValueCreate(.cgPoint, &position),
                let sizeValue = AXValueCreate(.cgSize, &size)
            else {
                logger.error("Failed to create AXValue for fill.")
                return
            }

            let positionResult = AXUIElementSetAttributeValue(
                applicationWindow, kAXPositionAttribute as CFString, positionValue)
            let sizeResult = AXUIElementSetAttributeValue(
                applicationWindow, kAXSizeAttribute as CFString, sizeValue)
            if positionResult == .success, sizeResult == .success {
                logger.info("Filled screen via AXPosition/AXSize on window \(window.cgWindowID)")
            } else {
                logger.error(
                    "Fill failed: position=\(positionResult.rawValue) size=\(sizeResult.rawValue)."
                )
            }
            return
        }

        logger.warning(
            "No matching AXUIElement found for fill on window \(window.cgWindowID) (PID \(window.processIdentifier))"
        )
    }

    /// 대상 창의 zoom 버튼 중심에 ⌥ 수정자를 붙인 클릭을 게시한다.
    private func optionClickZoomButton(window: WindowInfo) {
        let application = AXUIElementCreateApplication(window.processIdentifier)
        for applicationWindow in application.windows() {
            guard let axWindowID = applicationWindow.cgWindowId(),
                axWindowID == window.cgWindowID
            else { continue }

            guard
                let zoomButton = (try? applicationWindow.attribute(
                    kAXZoomButtonAttribute, as: AXUIElement.self)) ?? nil,
                let buttonPosition = zoomButton.axPosition(),
                let buttonSize = zoomButton.axSize()
            else {
                logger.error(
                    "Zoom button unavailable on window \(window.cgWindowID); falling back to AXZoomWindow."
                )
                fallbackZoomWindowAttribute(window: window, axWindow: applicationWindow)
                return
            }

            let buttonCenter = CGPoint(
                x: buttonPosition.x + buttonSize.width / 2,
                y: buttonPosition.y + buttonSize.height / 2)
            postOptionClick(at: buttonCenter)
            logger.info("Option-clicked zoom button at \(String(describing: buttonCenter), privacy: .public) on window \(window.cgWindowID)")
            return
        }

        logger.warning(
            "No matching AXUIElement found for zoom on window \(window.cgWindowID) (PID \(window.processIdentifier))"
        )
    }

    /// zoom 버튼이 없는 앱용 폴백: AXZoomWindow 속성 설정(지원 앱은 진짜 Zoom으로 토글된다).
    private func fallbackZoomWindowAttribute(window: WindowInfo, axWindow: AXUIElement) {
        let result = AXUIElementSetAttributeValue(
            axWindow, kAXZoomWindowAttribute as CFString, kCFBooleanTrue)
        if result == .success {
            logger.info("Set AXZoomWindow on window \(window.cgWindowID)")
        } else {
            logger.error("AXZoomWindow set failed: \(result.rawValue) on window \(window.cgWindowID).")
        }
    }

    /// 지정 좌표에 ⌥(Option) 수정자가 포함된 좌클릭 down/up을 게시한다.
    private func postOptionClick(at point: CGPoint) {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            logger.error("Failed to create CGEventSource for option click.")
            return
        }
        let mouseDown = CGEvent(
            mouseEventSource: source, mouseType: .leftMouseDown,
            mouseCursorPosition: point, mouseButton: .left)
        let mouseUp = CGEvent(
            mouseEventSource: source, mouseType: .leftMouseUp,
            mouseCursorPosition: point, mouseButton: .left)
        mouseDown?.flags = .maskAlternate
        mouseUp?.flags = .maskAlternate
        mouseDown?.post(tap: .cghidEventTap)
        mouseUp?.post(tap: .cghidEventTap)
    }

    /// AX 버튼 attribute(kAXClose/Minimize/ZoomButtonAttribute)를 찾아 press한다.
    /// 같은 앱의 여러 창 구분은 반드시 CGWindowID 매칭으로 한다(DESIGN.md 함정 23).
    private func performOSWindowAction(window: WindowInfo, attributeKey: String) {
        let application = AXUIElementCreateApplication(window.processIdentifier)
        let applicationWindows = application.windows()
        guard !applicationWindows.isEmpty else {
            logger.error("Failed to get AX windows for PID \(window.processIdentifier)")
            return
        }

        for applicationWindow in applicationWindows {
            guard let axWindowID = applicationWindow.cgWindowId() else { continue }
            guard axWindowID == window.cgWindowID else { continue }

            guard let button = (try? applicationWindow.attribute(attributeKey, as: AXUIElement.self))
                ?? nil
            else {
                logger.error(
                    "Failed to get \(attributeKey) for window \(window.cgWindowID) (PID \(window.processIdentifier))"
                )
                return
            }

            do {
                try button.performAction(kAXPressAction)
                logger.info(
                    "Performed \(attributeKey) on window \(window.cgWindowID) (PID \(window.processIdentifier))"
                )
            } catch {
                logger.error(
                    "Failed to press \(attributeKey) on window \(window.cgWindowID): \(String(describing: error))"
                )
            }
            return
        }

        logger.warning(
            "No matching AXUIElement found for window \(window.cgWindowID) (PID \(window.processIdentifier))"
        )
    }

    /// ⌃⌘F 전체화면: hover/선택 창의 AX 창에 kAXFullScreenAttribute를 토글한다.
    /// AXFullScreen은 Mission Control이 활성 동안에는 적용되지 않으므로
    /// 먼저 Escape 키 이벤트를 게시해 MC를 닫은 뒤 토글한다.
    /// 실패 시 로깅만 한다(ARCHITECTURE.md 신규 확장 1).
    private func performFullScreenAction(window: WindowInfo) {
        hideOverlay(keepInputMonitoring: true)
        exitMissionControlWithEscapeKey()

        // MC 종료 애니메이션이 끝난 뒤에야 AXFullScreen이 적용된다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.toggleAXFullScreen(window: window)
        }
    }

    /// Escape 키 이벤트를 게시해 Mission Control을 닫는다. Dock의 AXExposeExit는
    /// 액션 미지원(-25206)이라 시스템 표준인 Escape이 가장 확실한 종료 수단이다.
    private func exitMissionControlWithEscapeKey() {
        let escapeKeyCode: CGKeyCode = 53
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            logger.error("Failed to create CGEventSource for Escape key.")
            return
        }
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: escapeKeyCode, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: escapeKeyCode, keyDown: false)
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }

    private func toggleAXFullScreen(window: WindowInfo) {
        let application = AXUIElementCreateApplication(window.processIdentifier)
        let applicationWindows = application.windows()
        guard !applicationWindows.isEmpty else {
            logger.error("Failed to get AX windows for PID \(window.processIdentifier)")
            return
        }

        for applicationWindow in applicationWindows {
            guard let applicationWindowID = applicationWindow.cgWindowId(),
                applicationWindowID == window.cgWindowID
            else { continue }

            // 토글: 현재값을 읽어 반전한다. 항상 true만 설정하면 전체화면 해제가 불가능하다.
            let isCurrentlyFullScreen = ((try? applicationWindow.attribute(
                kAXFullScreenAttribute, as: NSNumber.self)) ?? nil)?.boolValue ?? false
            let targetValue: CFBoolean = isCurrentlyFullScreen ? kCFBooleanFalse : kCFBooleanTrue
            let result = AXUIElementSetAttributeValue(
                applicationWindow, kAXFullScreenAttribute as CFString, targetValue)
            if result == .success {
                logger.info(
                    "Toggled fullscreen \(isCurrentlyFullScreen ? "off" : "on") on window \(window.cgWindowID)"
                )
            } else {
                logger.error(
                    "Failed to set AXFullScreen on window \(window.cgWindowID): \(result.rawValue)"
                )
            }
            return
        }

        logger.warning(
            "No matching AXUIElement found for fullscreen on window \(window.cgWindowID)")
    }

    /// Space 이동: 현재 스페이스 인덱스에서 ±1인 스페이스로 창을 옮긴다.
    /// 실패 시 로깅 후 무시한다(ARCHITECTURE.md 신규 확장 3).
    private func moveWindowToAdjacentSpace(window: WindowInfo, offset: Int) {
        guard let copySpaces = CGSCopySpaces, let moveWindows = CGSMoveWindowsToManagedSpace else {
            logger.error("SkyLight space functions unavailable; skipping space move.")
            return
        }

        let connectionID = CGSMainConnectionID()
        guard let spaceList = copySpaces(connectionID, CGSSpaceTypeAll) as? [UInt64],
            !spaceList.isEmpty
        else {
            logger.error("Failed to copy spaces for window move.")
            return
        }

        let currentSpaceID = CGSGetActiveSpace(connectionID)
        guard let currentIndex = spaceList.firstIndex(of: currentSpaceID) else {
            logger.error("Active space \(currentSpaceID) not found in space list.")
            return
        }

        let targetIndex = currentIndex + offset
        guard spaceList.indices.contains(targetIndex) else {
            logger.info("No space at offset \(offset) from index \(currentIndex).")
            return
        }

        let result = moveWindows(
            connectionID, [window.cgWindowID], spaceList[targetIndex])
        if result == 0 {
            logger.info("Moved window \(window.cgWindowID) to space \(spaceList[targetIndex])")
        } else {
            logger.error(
                "CGSMoveWindowsToManagedSpace failed for window \(window.cgWindowID): \(result)"
            )
        }
    }

    // MARK: - 오버레이 윈도우 (Phase 2)

    private func prepareOverlayWindow() {
        guard overlaySurfaces.isEmpty else { return }
        guard !NSScreen.screens.isEmpty else {
            logger.error("Could not determine the screens for overlay windows.")
            return
        }

        // 초기 크기는 OverlayWindowPositioner.initialWindowSize SSOT만 사용한다(함정 25·26).
        let initialSize = OverlayWindowPositioner.initialWindowSize

        // 디스플레이마다 backing 창을 하나씩 만들고 각 스크린 좌상단에 둔다.
        // 프레젠테이션이 backing 창의 디스플레이로 클리핑되므로(멀티 모니터 함정)
        // 대상 창의 디스플레이에 backing 창이 있어야 오버레이가 보인다.
        for screen in NSScreen.screens {
            let initialFrame = CGRect(
                x: screen.frame.minX, y: screen.frame.maxY - initialSize.height,
                width: initialSize.width, height: initialSize.height)
            let window = NSWindow(
                contentRect: initialFrame, styleMask: [.borderless], backing: .buffered,
                defer: false)
            window.level = .screenSaver
            window.collectionBehavior = [
                .canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle
            ]
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.animationBehavior = .none
            // 클릭 소비는 CGEvent tap이 담당한다. 창이 마우스를 받으면 중복/실패한다(함정 7).
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false

            let contentView = NSView(frame: NSRect(origin: .zero, size: initialSize))
            contentView.wantsLayer = true
            contentView.layer?.backgroundColor = NSColor.clear.cgColor
            window.contentView = contentView

            let hostingView = NSHostingView(rootView: OverlayView())
            hostingView.isHidden = true
            contentView.addSubview(hostingView)

            overlaySurfaces.append((window: window, contentView: hostingView))

            // MC 시작 전에 떠 있어야 WindowServer가 MC 위로 올려준다(함정 5).
            window.orderFrontRegardless()
        }
        logger.info("Overlay windows prepared for \(self.overlaySurfaces.count) display(s).")
    }

    private func destroyOverlayWindow() {
        for surface in overlaySurfaces {
            surface.contentView.removeFromSuperview()
            surface.window.close()
        }
        overlaySurfaces.removeAll()
    }

    // MARK: - 재시작 핸드셰이크 (Phase 2.2)

    private func restartApp() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", Bundle.main.bundlePath]
        try? process.run()
        NSApplication.shared.terminate(nil)
    }
}
