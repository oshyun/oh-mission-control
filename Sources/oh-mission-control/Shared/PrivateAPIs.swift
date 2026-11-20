import CoreGraphics
import Darwin
import Foundation

/// 비공개 API 선언의 SSOT.
/// 프로젝트에서 쓰는 모든 비공개 심볼은 이 파일에만 선언한다.
/// 실패해도 앱 전체가 죽지 않아야 하므로, 호출부는 반환 오류를 로깅 후 조용히 무시한다.
/// `.cannotComplete`만 재시도 가능 오류로 취급하며, 무한 재시도는 금지한다(응답 없는 앱에서 멈춤).

// MARK: - AppKit / AX 비공개 심볼

/// Mission Control(exposé)을 강제로 깨운다. zoom 액션 수행 직전에 호출한다.
@_silgen_name("CoreDockSendNotification")
func CoreDockSendNotification(_ notification: CFString, _ unknown: Int32) -> CGError

/// AXUIElement를 CGWindowID로 매핑한다. 같은 앱의 여러 창을 구분하는 유일한 수단.
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ window: AXUIElement, _ cgWindowID: inout CGWindowID) -> AXError

// MARK: - SkyLight (dlopen으로 로드, macOS 27+ 주 경로)

/// WindowServer 메인 연결 ID. SLS* 함수들의 첫 인자로 쓴다.
@_silgen_name("CGSMainConnectionID")
func CGSMainConnectionID() -> UInt32

/// connection-wide 알림 프로시저 등록. MissionControlMonitor가 사용한다.
typealias WindowServerNotificationCallback =
    @convention(c) (UInt32, UInt32, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void

/// 오버레이 윈도우 presentation을 이동한다. macOS 27+에서 NSWindow.setFrame이
/// Mission Control 네이티브 애니메이션을 유발하므로 역 변환(translationX: -cgOrigin)만 적용한다.
/// CG 좌표 원점 변환: 지정 변환은 (0, 0)으로 만들 위치의 음수 값이어야 한다.
let SLSSetWindowTransform: @convention(c) (UInt32, CGWindowID, CGAffineTransform) -> Int32 =
    loadSkyLightFunction("SLSSetWindowTransform")!

/// 창 ID 구독을 요청한다. 최소 1개 창 구독이 있어야 connection-wide 이벤트가 전달되기 시작한다.
let SLSRequestNotificationsForWindows:
    @convention(c) (UInt32, UnsafeMutablePointer<CGWindowID>?, Int) -> Int32 =
    loadSkyLightFunction("SLSRequestNotificationsForWindows")!

/// connection 알림 콜백을 등록한다. 콜백은 알림 스레드에서 호출되므로
/// 콜백 안에서는 절대 상태/UI에 접근하지 말고 메인 큐로 넘기기만 한다.
let SLSRegisterConnectionNotifyProc:
    @convention(c) (UInt32, WindowServerNotificationCallback?, [Int32]?, UnsafeMutableRawPointer?)
        -> Int32 = loadSkyLightFunction("SLSRegisterConnectionNotifyProc")!

/// 창들을 지정 스페이스로 이동한다. Space 이동 액션에서 사용한다.
let CGSMoveWindowsToManagedSpace:
    @convention(c) (UInt32, [CGWindowID]?, UInt64) -> Int32 = loadSkyLightFunction(
        "CGSMoveWindowsToManagedSpace")!

/// 스페이스 목록을 CFArray(NSNumber: spaceID)로 반환한다. spaceId 조회용.
let CGSCopySpaces: @convention(c) (UInt32, Int32) -> CFArray? = loadSkyLightFunction(
    "CGSCopySpaces")!

private func loadSkyLightFunction<T>(_ symbolName: String) -> T? {
    enum SkyLightLibrary {
        static let handle: UnsafeMutableRawPointer? = dlopen(
            "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    }

    guard let handle = SkyLightLibrary.handle else { return nil }
    guard let symbolPointer = dlsym(handle, symbolName) else { return nil }
    return unsafeBitCast(symbolPointer, to: T.self)
}
