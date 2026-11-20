//
//  MissionControlMonitor.swift
//  oh-mission-control
//
//  Mission Control 진출입을 3중 구조로 감지한다.
//  (A) AXObserver 경로 — Dock의 AXExpose* 알림 (macOS ≤26 주 경로)
//  (B) SkyLight 경로 — WindowManager 서피스 실측 (macOS 27+ 주 경로, authoritative)
//  (C) 0.25초 폴링 폴백 — (B) 실패 시
//
//  Based on approaches from lwouis's alt-tab-macos (GNU GPL v3.0).
//  재작성: oh-mission-control 프로젝트용. 계약은 ARCHITECTURE.md Phase 3.
//

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import os

final class MissionControlMonitor {

    static let shared = MissionControlMonitor()

    // MARK: - 상수 (WindowManager 서피스 판정 기준)

    private let windowManagerProcessName = "WindowManager"
    /// expose shield — Mission Control 창 배치 배경
    private let exposeShieldLayer = 19
    /// showDesktop 오버레이
    private let showDesktopOverlayLayer = 18
    /// 스페이스 바 (showAllWindows 판정 보조)
    private let spacesBarLayer = 14
    /// WindowServer 이벤트 → 재판정 debounce 지연
    private let stateUpdateDebounceInterval: TimeInterval = 0.15
    /// 폴링 폴백 주기
    private let fallbackPollingInterval: TimeInterval = 0.25

    private enum WindowServerEvent: UInt32, CaseIterable {
        case windowDestroyed = 804
        case windowCreated = 811
        case windowOrderedIn = 815
        case windowOrderedOut = 816
    }

    // MARK: - 상태

    private let logger = Logger(
        subsystem: "app.ohyun.oh-mission-control", category: "MissionControlMonitor")

    private(set) var currentState: MissionControlState = .inactive

    private var axElement: AXUIElement?
    private var axObserver: AXObserver?
    private var fallbackPollingTimer: Timer?
    private var stateUpdateWorkItem: DispatchWorkItem?
    private var areWindowServerNotificationsRegistered = false
    private var isSkyLightEventMonitoring = false
    private var isSkyLightStateAuthoritative = false
    private var subscribedWindowIDs = Set<CGWindowID>()
    private var isMonitoring = false

    // MARK: - 시작 / 중지

    func start() {
        guard !isMonitoring else { return }

        let isMacOS27OrLater = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
        let isAXMonitoring = startAXMonitoring()

        let isSkyLightMonitoring = isMacOS27OrLater ? startSkyLightMonitoring() : false
        isSkyLightStateAuthoritative = isMacOS27OrLater && isSkyLightMonitoring

        guard isAXMonitoring || isSkyLightMonitoring else {
            logger.error("Mission Control 감시를 시작할 수 없다.")
            return
        }

        isMonitoring = true
        logger.info(
            "Mission Control 감시 시작 (AX: \(isAXMonitoring), SkyLight 이벤트: \(self.isSkyLightEventMonitoring), 폴링 폴백: \(self.fallbackPollingTimer != nil))"
        )
    }

    func stop() {
        guard isMonitoring else { return }

        if let axObserver, let axElement {
            for notificationName in [
                "AXExposeShowAllWindows", "AXExposeShowFrontWindows",
                "AXExposeShowDesktop", "AXExposeExit",
            ] {
                AXObserverRemoveNotification(axObserver, axElement, notificationName as CFString)
            }
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(), AXObserverGetRunLoopSource(axObserver), .commonModes)
        }

        axObserver = nil
        axElement = nil
        isSkyLightEventMonitoring = false
        isSkyLightStateAuthoritative = false
        areWindowServerNotificationsRegistered = false
        subscribedWindowIDs.removeAll()
        stateUpdateWorkItem?.cancel()
        stateUpdateWorkItem = nil
        fallbackPollingTimer?.invalidate()
        fallbackPollingTimer = nil
        isMonitoring = false
        currentState = .inactive
        logger.info("Mission Control 감시 중단.")
    }

    // MARK: - (A) AX 경로

    private func startAXMonitoring() -> Bool {
        guard let dockProcessIdentifier = findDockProcessIdentifier() else {
            logger.error("Dock 프로세스를 찾을 수 없다.")
            return false
        }

        let dockElement = AXUIElementCreateApplication(dockProcessIdentifier)
        var observer: AXObserver?
        let createResult = AXObserverCreate(dockProcessIdentifier, axObserverCallback, &observer)
        guard createResult == .success, let observer else {
            logger.error("Dock AXObserver 생성 실패: \(createResult.rawValue).")
            return false
        }

        // 싱글턴이 앱 수명 동안 살아있으므로 passUnretained refcon이 안전하다.
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for notificationName in [
            "AXExposeShowAllWindows", "AXExposeShowFrontWindows",
            "AXExposeShowDesktop", "AXExposeExit",
        ] {
            let addResult = AXObserverAddNotification(
                observer, dockElement, notificationName as CFString, refcon)
            if addResult != .success {
                logger.warning(
                    "\(notificationName, privacy: .public) 관찰 등록 실패: \(addResult.rawValue).")
            }
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        axElement = dockElement
        axObserver = observer
        return true
    }

    private func findDockProcessIdentifier() -> pid_t? {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.dock" }?
            .processIdentifier
    }

    /// AX 알림 콜백 (메인 루프에서 수신). macOS 27+에서 SkyLight가 authoritative면
    /// AX 상태를 믿지 않고 실제 WindowManager 서피스와 재조정한다(빠른 닫음→재오픈 순서 뒤엪음 방지).
    fileprivate func axStateChanged(to newState: MissionControlState) {
        guard isSkyLightStateAuthoritative else {
            publishStateIfChanged(newState)
            return
        }
        reconcileFromWindowServerSurfaces()
    }

    // MARK: - (B) SkyLight 경로

    private func startSkyLightMonitoring() -> Bool {
        if registerWindowServerNotificationProc() {
            isSkyLightEventMonitoring = true
            updateStateFromWindowManagerSurfaces()
            if !subscribedWindowIDs.isEmpty { return true }

            // 알림 프로시저 등록은 성공했으나 창 구독 시딩에 실패했다면
            // connection-wide 이벤트조차 전달되지 않으므로 이벤트 경로를 포기한다.
            isSkyLightEventMonitoring = false
            logger.error("WindowServer 창 구독 실패 — 폴링 폴백으로 전환.")
        }

        // 향후 macOS에서 비공개 알림 API가 사라졌을 때의 호환 폴백.
        updateStateFromWindowManagerSurfaces()
        let pollingTimer = Timer(timeInterval: fallbackPollingInterval, repeats: true) {
            [weak self] _ in
            self?.updateStateFromWindowManagerSurfaces()
        }
        RunLoop.main.add(pollingTimer, forMode: .common)
        fallbackPollingTimer = pollingTimer
        return true
    }

    private func registerWindowServerNotificationProc() -> Bool {
        guard !areWindowServerNotificationsRegistered else { return true }
        guard let registerNotifyProc = SLSRegisterConnectionNotifyProc else {
            logger.error("SkyLight SLSRegisterConnectionNotifyProc unavailable; polling fallback only.")
            return false
        }

        let connection = CGSMainConnectionID()
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var didRegisterAllEvents = true

        // SLSRegisterConnectionNotifyProc은 이벤트 하나당 한 번 등록한다.
        for event in WindowServerEvent.allCases {
            let result = registerNotifyProc(
                connection, windowServerNotificationCallback, event.rawValue, refcon)
            if result != 0 {
                didRegisterAllEvents = false
                logger.error(
                    "WindowServer 이벤트 \(event.rawValue) 등록 실패: \(result).")
            }
        }

        areWindowServerNotificationsRegistered = didRegisterAllEvents
        return didRegisterAllEvents
    }

    /// WindowServer 알림 또는 AX 재조정 진입점. 판정은 메인 큐에서 0.15초 debounce 후 수행한다.
    fileprivate func reconcileFromWindowServerSurfaces() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isSkyLightEventMonitoring else { return }

            self.stateUpdateWorkItem?.cancel()
            let workItem = DispatchWorkItem { [weak self] in
                guard let self, self.isSkyLightEventMonitoring else { return }
                self.stateUpdateWorkItem = nil
                self.updateStateFromWindowManagerSurfaces()
            }
            self.stateUpdateWorkItem = workItem
            DispatchQueue.main.asyncAfter(
                deadline: .now() + self.stateUpdateDebounceInterval, execute: workItem)
        }
    }

    private func updateStateFromWindowManagerSurfaces() {
        let windowList =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
                as? [[String: Any]] ?? []

        updateWindowServerSubscriptions(from: windowList)

        var hasExposeShield = false
        var hasSpacesBar = false
        var hasShowDesktopOverlay = false

        for window in windowList {
            guard window[kCGWindowOwnerName as String] as? String == windowManagerProcessName,
                let layer = window[kCGWindowLayer as String] as? Int
            else { continue }

            switch layer {
            case exposeShieldLayer: hasExposeShield = true
            case showDesktopOverlayLayer: hasShowDesktopOverlay = true
            case spacesBarLayer: hasSpacesBar = true
            default: continue
            }
        }

        let newState: MissionControlState
        if hasExposeShield {
            newState = hasSpacesBar ? .showAllWindows : .showFrontWindows
        } else {
            newState = hasShowDesktopOverlay ? .showDesktop : .inactive
        }

        publishStateIfChanged(newState)
    }

    /// SLSRequestNotificationsForWindows 시딩. 최소 1개 창 구독이 있어야
    /// connection-wide 이벤트조차 전달되므로 layer-0 일반 창 + 자기 PID 창 + MC 서피스로 시딩한다.
    /// Set 비교로 목록이 불변이면 재호출을 생략한다.
    private func updateWindowServerSubscriptions(from windowList: [[String: Any]]) {
        guard isSkyLightEventMonitoring else { return }

        let currentProcessIdentifier = getpid()
        let observableWindowIDs = Set(
            windowList.compactMap { window -> CGWindowID? in
                guard let windowID = window[kCGWindowNumber as String] as? CGWindowID,
                    let layer = window[kCGWindowLayer as String] as? Int
                else { return nil }

                let ownerName = window[kCGWindowOwnerName as String] as? String
                let ownerProcessIdentifier = window[kCGWindowOwnerPID as String] as? pid_t
                let isMissionControlSurface =
                    ownerName == windowManagerProcessName
                    && [exposeShieldLayer, showDesktopOverlayLayer, spacesBarLayer].contains(layer)

                return layer == 0 || ownerProcessIdentifier == currentProcessIdentifier
                    || isMissionControlSurface ? windowID : nil
            })

        guard !observableWindowIDs.isEmpty, observableWindowIDs != subscribedWindowIDs else {
            return
        }

        guard let requestNotifications = SLSRequestNotificationsForWindows else {
            logger.error("SkyLight SLSRequestNotificationsForWindows unavailable; polling fallback only.")
            return
        }

        var windowIDList = Array(observableWindowIDs)
        let result = requestNotifications(
            CGSMainConnectionID(), &windowIDList, Int32(windowIDList.count))
        if result == 0 {
            subscribedWindowIDs = observableWindowIDs
        } else {
            logger.error("WindowServer 창 구독 실패: \(result).")
        }
    }

    // MARK: - 상태 발행 (중복 억제)

    private func publishStateIfChanged(_ newState: MissionControlState) {
        guard currentState != newState else { return }
        currentState = newState
        Core.shared.missionControlStateDidChange(newState)
    }
}

// MARK: - WindowServer 알림 콜백

/// WindowServer가 알림 스레드에서 호출한다. 콜백 안에서 상태/UI에 접근하지 말고
/// 메인 큐로 넘기기만 한다 (0.15초 debounce는 reconcileFromWindowServerSurfaces에서 처리).
private let windowServerNotificationCallback: WindowServerNotificationCallback = {
    _, _, _, context, _ in
    guard let context else { return }
    let monitor = Unmanaged<MissionControlMonitor>.fromOpaque(context).takeUnretainedValue()
    monitor.reconcileFromWindowServerSurfaces()
}

// MARK: - AXObserver 콜백

/// AXObserverCreate가 요구하는 최상위 C 함수 포인터. refcon에서 인스턴스를 복원해
/// 알림 문자열을 MissionControlState로 매핑한다.
private func axObserverCallback(
    _: AXObserver, _: AXUIElement, _ notificationName: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let monitor = Unmanaged<MissionControlMonitor>.fromOpaque(refcon).takeUnretainedValue()

    let newState: MissionControlState
    switch notificationName as String {
    case "AXExposeShowAllWindows": newState = .showAllWindows
    case "AXExposeShowFrontWindows": newState = .showFrontWindows
    case "AXExposeShowDesktop": newState = .showDesktop
    case "AXExposeExit": newState = .inactive
    default: return
    }
    monitor.axStateChanged(to: newState)
}
