//
//  InputEventMonitor.swift
//  oh-mission-control
//

import AppKit
import CoreGraphics
import Foundation
import os

/// 전역 입력 이벤트를 감시하고, 등록된 핸들러에 마우스 down/up/dragged·이동·키보드 이벤트를 전달한다.
/// 소비(이벤트 차단)는 CGEvent tap(.cghidEventTap/.headInsertEventTap/.defaultTap)이 담당하고,
/// 마우스 이동은 소비가 불가능하므로 NSEvent 글로벌 모니터로 별도 관찰한다(스로틀: mouseUpdateDuration).
/// 키 이벤트의 소비 판정은 Core가 등록한 keyHandler가 하며, 이 파일은 판정 결과를 순수하게 전달만 한다.
final class InputEventMonitor {
    static let shared = InputEventMonitor()

    // MARK: - Types

    typealias ClickHandler = (_ location: CGPoint, _ buttonCode: CGMouseButton, _ wasConsumed: Bool)
        -> Void
    typealias MouseDownHandler = (_ location: CGPoint, _ buttonCode: CGMouseButton) -> Bool
    typealias MouseUpHandler = (_ location: CGPoint, _ buttonCode: CGMouseButton, _ wasConsumed: Bool)
        -> Bool
    typealias MoveHandler = (_ location: CGPoint) -> Void
    typealias KeyHandler = (_ flags: CGEventFlags, _ keyCode: CGKeyCode) -> Bool

    // MARK: - Properties

    private let logger = Logger(
        subsystem: "app.ohyun.oh-mission-control", category: "InputEventMonitor")

    private var clickHandler: ClickHandler?
    private var mouseDownHandler: MouseDownHandler?
    private var mouseUpHandler: MouseUpHandler?
    private var moveHandler: MoveHandler?
    private var keyHandler: KeyHandler?

    private(set) var isMonitoring: Bool = false

    // MARK: - Input Monitoring (CGEvent tap)

    fileprivate var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    /// 소비된 press가 아직 release를 기다리는 중인 마우스 버튼들.
    /// stop()은 이 집합이 빌 때까지 tap 종료를 지연시킨다(마우스 '붙는' 버그 방지).
    private var consumedMouseButtons: Set<CGMouseButton> = []

    // MARK: - Move Monitoring (NSEvent)

    private var mouseMoveMonitor: Any?
    private var lastMoveEventTimestamp: TimeInterval = 0

    // MARK: - Public Interface

    func setClickHandler(_ handler: @escaping ClickHandler) { clickHandler = handler }

    func setMouseDownHandler(_ handler: @escaping MouseDownHandler) { mouseDownHandler = handler }

    func setMouseUpHandler(_ handler: @escaping MouseUpHandler) { mouseUpHandler = handler }

    func setMoveHandler(_ handler: @escaping MoveHandler) { moveHandler = handler }

    func setKeyHandler(_ handler: @escaping KeyHandler) { keyHandler = handler }

    func start() {
        guard !isMonitoring else { return }

        isMonitoring = true
        lastMoveEventTimestamp = 0

        if eventTap == nil { startInputMonitoring() }
        startMoveMonitoring()

        logger.info("입력 이벤트 감시를 시작했다.")
    }

    func stop() {
        guard isMonitoring else { return }

        isMonitoring = false
        stopMoveMonitoring()
        // 소비된 press의 release가 아직 남아 있으면 tap을 즉시 끄지 않는다.
        // 남은 release가 콜백에서 폐기된 뒤 consumedMouseButtons가 비면 main.async로 지연 종료한다.
        if consumedMouseButtons.isEmpty { stopInputMonitoring() }
        lastMoveEventTimestamp = 0

        logger.info("입력 이벤트 감시를 중단했다.")
    }

    // MARK: - Private: Input Monitoring (CGEvent tap)

    private func startInputMonitoring() {
        // mouseMoved는 제외 — NSEvent 글로벌 모니터로 별도 관찰한다(스로틀 mouseUpdateDuration).
        let eventMask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.rightMouseUp.rawValue)
            | (1 << CGEventType.otherMouseUp.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.rightMouseDragged.rawValue)
            | (1 << CGEventType.otherMouseDragged.rawValue)
            | (1 << CGEventType.keyDown.rawValue)

        guard
            let tap = CGEvent.tapCreate(
                tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: eventMask, callback: inputEventMonitorCallback, userInfo: nil)
        else {
            // .defaultTap tapCreate에는 접근성 권한이 필요하다. 실패해도 앱은 계속 동작한다.
            logger.error("입력 이벤트 tap 생성 실패 — 접근성 권한을 확인해야 한다.")
            return
        }

        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)

        if let source = runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        }

        CGEvent.tapEnable(tap: tap, enable: true)
        logger.info("입력 이벤트 tap을 시작했다.")
    }

    private func stopInputMonitoring() {
        guard let tap = eventTap else { return }

        CGEvent.tapEnable(tap: tap, enable: false)

        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
        }

        eventTap = nil
        runLoopSource = nil
        logger.info("입력 이벤트 tap을 중단했다.")
    }

    // MARK: - Private: Move Monitoring (NSEvent)

    private func startMoveMonitoring() {
        guard mouseMoveMonitor == nil else { return }

        // 생성/제거는 반드시 같은 스레드에서 이뤄져야 한다(둘 다 Core.start()/stop() 호출 경로).
        mouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) {
            [weak self] event in
            guard let self, let cgEvent = event.cgEvent else { return }
            self.handleMove(to: cgEvent.location, timestamp: event.timestamp)
        }

        if mouseMoveMonitor == nil {
            logger.error("전역 마우스 이동 모니터 생성 실패.")
        }
    }

    private func stopMoveMonitoring() {
        guard let mouseMoveMonitor else { return }

        NSEvent.removeMonitor(mouseMoveMonitor)
        self.mouseMoveMonitor = nil
    }

    // MARK: - Private Helpers

    // 마우스 down은 핸들러(Core.handleMouseDown)가 true를 반환하면 소비 대상에 추가한다.
    fileprivate func handleMouseDown(at location: CGPoint, with button: CGMouseButton) -> Bool {
        // 지연 종료 대기 중(isMonitoring == false, tap 생존)에는 소비 판정을 하지 않는다.
        // 남아 있는 consumedMouseButtons는 그 pending release만을 위한 것이다.
        guard isMonitoring else { return false }
        if mouseDownHandler?(location, button) == true {
            consumedMouseButtons.insert(button)
        }
        return consumedMouseButtons.contains(button)
    }

    fileprivate func handleMouseUp(at location: CGPoint, with button: CGMouseButton) -> Bool {
        let wasConsumed = consumedMouseButtons.remove(button) != nil
        if isMonitoring {
            _ = mouseUpHandler?(location, button, wasConsumed)
            clickHandler?(location, button, wasConsumed)
        } else if wasConsumed, consumedMouseButtons.isEmpty {
            // 콜백이 이 release를 폐기할 수 있게 한 뒤에 tap을 꺼야 한다.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isMonitoring, self.consumedMouseButtons.isEmpty else {
                    return
                }
                self.stopInputMonitoring()
            }
        }
        return wasConsumed
    }

    fileprivate func shouldConsumeMouseDrag(for button: CGMouseButton) -> Bool {
        consumedMouseButtons.contains(button)
    }

    /// 마우스 이동은 mouseUpdateDuration으로 스로틀한다.
    /// `last == 0`(첫 이벤트)과 `timestamp < last`(시간 역행)은 통과시켜,
    /// 이상 타임스탬프 때문에 영원히 막히는 일이 없게 한다.
    private func handleMove(to location: CGPoint, timestamp: TimeInterval) {
        // 설정값은 이벤트마다 UserDefaults에서 읽는다(설정 변경을 즉시 반영).
        // 저장된 값이 없으면 SSOT 기본값을 쓴다.
        let storedInterval = UserDefaults.standard.double(
            forKey: SettingsDefaults.Key.mouseUpdateDuration)
        let minimumInterval = storedInterval > 0
            ? max(0, storedInterval) : SettingsDefaults.mouseUpdateDuration
        guard
            lastMoveEventTimestamp == 0 || timestamp < lastMoveEventTimestamp
                || timestamp - lastMoveEventTimestamp >= minimumInterval
        else { return }

        lastMoveEventTimestamp = timestamp
        moveHandler?(location)
    }

    /// 키 소비 판정은 keyHandler(Core)가 하고, 이 파일은 결과를 전달만 한다.
    /// true 반환 = 통과, false 반환 = 콜백에서 이벤트(nil 반환) 소비.
    @discardableResult fileprivate func handleKey(flags: CGEventFlags, keyCode: CGKeyCode) -> Bool {
        guard isMonitoring else { return true }
        return keyHandler?(flags, keyCode) ?? true
    }

    // MARK: - Lifecycle

    deinit { stop() }
}

// MARK: - C Callback for Input Events

private func inputEventMonitorCallback(
    proxy _: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon _: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    let monitor = InputEventMonitor.shared

    // 타임아웃/사용자 입력으로 tap이 꺼졌으면 콜백에서 재활성화하지 않으면 무음으로 죽는다.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = monitor.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
        return Unmanaged.passUnretained(event)
    }

    if type == .keyDown {
        let flags = event.flags
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        // keyHandler가 false를 반환하면 이벤트를 소비(nil 반환)한다.
        if !monitor.handleKey(flags: flags, keyCode: keyCode) { return nil }
        return Unmanaged.passUnretained(event)
    }

    let mouseButton: CGMouseButton?
    switch type {
    case .leftMouseDown, .leftMouseUp, .leftMouseDragged:
        mouseButton = .left
    case .rightMouseDown, .rightMouseUp, .rightMouseDragged:
        mouseButton = .right
    case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
        mouseButton = CGMouseButton(
            rawValue: UInt32(event.getIntegerValueField(.mouseEventButtonNumber)))
    default:
        mouseButton = nil
    }
    guard let button = mouseButton else { return Unmanaged.passUnretained(event) }

    let wasConsumed: Bool
    switch type {
    case .leftMouseDown, .rightMouseDown, .otherMouseDown:
        wasConsumed = monitor.handleMouseDown(at: event.location, with: button)
    case .leftMouseUp, .rightMouseUp, .otherMouseUp:
        wasConsumed = monitor.handleMouseUp(at: event.location, with: button)
    default:
        wasConsumed = monitor.shouldConsumeMouseDrag(for: button)
    }
    return wasConsumed ? nil : Unmanaged.passUnretained(event)
}
