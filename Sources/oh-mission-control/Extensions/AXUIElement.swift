//
//  AXUIElement.swift
//  oh-mission-control
//

import ApplicationServices
import Foundation
import os

/// AX 호출 오류. `.cannotComplete`는 대상 앱이 일시적으로 응답하지 않는 상황이므로
/// 호출부가 재시도를 판단할 수 있게 유일하게 throw하는 오류다. 그 외 오류는 재시도해도 무의미하므로
/// nil로 조용히 처리한다(무한 재시도 금지 — 응답 없는 앱에서 멈추지 않게).
enum AXRuntimeError: Error {
    /// 대상 앱이 응답하지 않아 호출이 완료되지 못했다(.cannotComplete).
    case cannotComplete
}

extension AXUIElement {
    private static let logger = Logger(
        subsystem: "app.ohyun.oh-mission-control", category: "AXUIElement")

    // MARK: - Core AX 호출 래퍼

    /// AXError를 판정한다. 성공 시 값을, `.cannotComplete`는 throw, 그 외 오류는 nil을 반환한다.
    /// `successValue`는 성공 시 채워져 있어야 하는 inout 값이다.
    private func resolveAXResult<T>(_ result: AXError, _ successValue: inout T) throws -> T? {
        switch result {
        case .success:
            return successValue
        case .cannotComplete:
            // 응답 없는 앱 — 재시도 가능 오류. 호출부가 재시도 횟수를 제한해야 한다.
            throw AXRuntimeError.cannotComplete
        default:
            Self.logger.debug("AX 호출 실패(\(result.rawValue, privacy: .public)) — 조용히 무시한다.")
            return nil
        }
    }

    /// 지정 속성값을 읽어 반환한다. `.cannotComplete`만 throw하고 그 외 실패는 nil을 반환한다.
    func attribute(_ name: String) throws -> CFTypeRef? {
        var value: CFTypeRef?
        return try resolveAXResult(
            AXUIElementCopyAttributeValue(self, name as CFString, &value), &value).flatMap { $0 }
    }

    /// 지정 속성값을 지정 타입으로 캐스팅해 반환한다. 캐스팅 실패는 nil이다.
    func attribute<T>(_ name: String, as targetType: T.Type) throws -> T? {
        try attribute(name).flatMap { $0 as? T }
    }

    /// 속성값을 AXValue에서 꺼내 지정 타입으로 반환한다(kAXPosition/kAXSize 등).
    private func axValue<T>(_ name: String, as valueType: AXValueType, initial: T) -> T? {
        guard let axValue = try? attribute(name, as: AXValue.self) else { return nil }
        var extracted = initial
        let succeeded = withUnsafeMutablePointer(to: &extracted) { pointer in
            AXValueGetValue(axValue, valueType, pointer)
        }
        return succeeded ? extracted : nil
    }

    /// 이 요소의 위치(CG 좌표). 실패 시 nil.
    func axPosition() -> CGPoint? {
        axValue(kAXPositionAttribute as String, as: .cgPoint, initial: CGPoint.zero)
    }

    /// 이 요소의 크기. 실패 시 nil.
    func axSize() -> CGSize? {
        axValue(kAXSizeAttribute as String, as: .cgSize, initial: CGSize.zero)
    }

    // MARK: - CGWindowID 매칭 (비공개 _AXUIElementGetWindow 기반)

    /// 이 AX 요소의 CGWindowID. 비공개 `_AXUIElementGetWindow` 호출이 실패하거나
    /// 결과 언래핑에 실패하면 nil을 반환한다. 같은 앱의 여러 창을 구분하는 유일한 수단이다.
    func cgWindowId() -> CGWindowID? {
        var windowID = CGWindowID(0)
        do {
            return try resolveAXResult(_AXUIElementGetWindow(self, &windowID), &windowID)
        } catch {
            // .cannotComplete — 재시도는 호출부가 담당하고, 여기서는 nil로 전달만 한다.
            return nil
        }
    }

    /// 같은 앱의 AX 창들 중 지정 CGWindowID와 일치하는 첫 번째 창을 반환한다.
    /// 매칭은 반드시 CGWindowID 기준으로 해야 서로 다른 창을 구분할 수 있다.
    func window(matching targetWindowID: CGWindowID) -> AXUIElement? {
        guard targetWindowID != kCGNullWindowID else { return nil }
        return windows().first { $0.cgWindowId() == targetWindowID }
    }

    // MARK: - 창 목록

    /// 이 앱 요소의 AX 창 목록. 실패하면 빈 배열을 반환한다(호출부 try? 부담 제거).
    func windows() -> [AXUIElement] {
        guard let windowElements = try? attribute(kAXWindowsAttribute, as: [AXUIElement].self)
        else { return [] }
        return windowElements ?? []
    }

    // MARK: - 액션 수행

    /// 이 요소에 AX 액션을 수행한다. `.cannotComplete`만 throw한다.
    func performAction(_ action: String) throws {
        var unused: Void = ()
        _ = try resolveAXResult(AXUIElementPerformAction(self, action as CFString), &unused)
    }

    /// 이 요소(버튼)에 kAXPressAction을 수행한다. 실패 시 false.
    @discardableResult
    func performPress() -> Bool {
        do {
            try performAction(kAXPressAction)
            return true
        } catch {
            return false
        }
    }

    /// 이 AX 창에서 지정 버튼 속성(kAXCloseButtonAttribute 등)을 찾아 press 액션을 수행한다.
    /// 창에 해당 버튼이 없거나(버튼 attribute가 nil) press가 실패하면 false를 반환한다.
    @discardableResult
    func performPress(onButton buttonAttribute: String) -> Bool {
        guard let button = try? attribute(buttonAttribute, as: AXUIElement.self) else {
            Self.logger.debug("버튼 속성 없음: \(buttonAttribute, privacy: .public)")
            return false
        }
        return button.performPress()
    }
}
