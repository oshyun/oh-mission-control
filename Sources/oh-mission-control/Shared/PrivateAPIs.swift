import ApplicationServices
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

/// 창의 전체화면 상태 AX 키. ApplicationServices에는 공개 상수가 없어 여기서 선언한다.
let kAXFullScreenAttribute = "AXFullScreen"

/// 창 채우기(옵션+초록 버튼) AX 키. macOS 26+에서 AXZoomButton press는 초록 버튼
/// 단일 클릭(전체화면)과 동일해졌으므로, Zoom 액션은 이 속성 설정으로 수행한다.
let kAXZoomWindowAttribute = "AXZoomWindow"

/// 전체 스페이스 목록 조회용 CGSCopySpaces 플래그 (kCGSSpaceTypeAll 대응).
let CGSSpaceTypeAll: Int32 = 7

/// 현재 활성 스페이스 ID. Space 이동 액션의 기준점이다.
@_silgen_name("CGSGetActiveSpace")
func CGSGetActiveSpace(_ connectionID: UInt32) -> UInt64

/// AXUIElement를 CGWindowID로 매핑한다. 같은 앱의 여러 창을 구분하는 유일한 수단.
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ window: AXUIElement, _ cgWindowID: inout CGWindowID) -> AXError

// MARK: - Secure Event Input

/// 현재 프로세스의 Secure Event Input 활성 여부. Carbon HIToolbox의 공개 함수다.
/// 주의: 호출 프로세스 기준이라, 다른 프로세스가 점유 중인지는 SecureInputMonitor가
/// CGSessionCopyCurrentDictionary의 kCGSSessionSecureInputPID(전역 점유자 PID)로 판정한다.
@_silgen_name("IsSecureEventInputEnabled")
func IsSecureEventInputEnabled() -> Bool

// MARK: - SkyLight (dlopen으로 로드, macOS 27+ 주 경로)

/// WindowServer 메인 연결 ID. SLS* 함수들의 첫 인자로 쓴다.
@_silgen_name("CGSMainConnectionID")
func CGSMainConnectionID() -> UInt32

/// connection-wide 알림 프로시저 등록. MissionControlMonitor가 사용한다.
/// 콜백 시그니처는 WindowServer 계약: (event, data, dataLength, context, connection).
typealias WindowServerNotificationCallback =
    @convention(c) (
        _ event: UInt32, _ data: UnsafeMutableRawPointer?, _ dataLength: Int,
        _ context: UnsafeMutableRawPointer?, _ connection: UInt32
    ) -> Void

// 아래 SkyLight 래퍼는 전부 옵셔널이다. 심볼 로드 실패(dlopen/dlsym)로 앱이 크래시하지 않도록
// 전역 초기화에서 강제 언래핑하지 않으며, 호출부가 guard로 페일세이프 경로를 택한다.
// @convention(c) 자체는 옵셔널을 받을 수 없으므로, 옵셔널은 함수 값 바깥에 둔다.

/// 오버레이 윈도우 presentation을 이동한다. macOS 27+에서 NSWindow.setFrame이
/// Mission Control 네이티브 애니메이션을 유발하므로 역 변환(translationX: -cgOrigin)만 적용한다.
/// CG 좌표 원점 변환: 지정 변환은 (0, 0)으로 만들 위치의 음수 값이어야 한다.
let SLSSetWindowTransform: (@convention(c) (UInt32, CGWindowID, CGAffineTransform) -> Int32)? =
    loadSkyLightFunction("SLSSetWindowTransform")

/// 창 ID 구독을 요청한다. 최소 1개 창 구독이 있어야 connection-wide 이벤트가 전달되기 시작한다.
let SLSRequestNotificationsForWindows:
    (@convention(c) (UInt32, UnsafeMutablePointer<CGWindowID>?, Int32) -> Int32)? =
    loadSkyLightFunction("SLSRequestNotificationsForWindows")

/// connection 알림 콜백을 등록한다. 콜백은 알림 스레드에서 호출되므로
/// 콜백 안에서는 절대 상태/UI에 접근하지 말고 메인 큐로 넘기기만 한다.
/// 이벤트 하나당 한 번 등록하며, 같은 콜백·context를 여러 이벤트에 재사용한다.
let SLSRegisterConnectionNotifyProc:
    (@convention(c) (UInt32, WindowServerNotificationCallback?, UInt32, UnsafeMutableRawPointer?)
        -> Int32)? = loadSkyLightFunction("SLSRegisterConnectionNotifyProc")

/// 창들을 지정 스페이스로 이동한다. Space 이동 액션에서 사용한다.
let CGSMoveWindowsToManagedSpace: (@convention(c) (UInt32, [CGWindowID]?, UInt64) -> Int32)? =
    loadSkyLightFunction("CGSMoveWindowsToManagedSpace")

/// 스페이스 목록을 CFArray(NSNumber: spaceID)로 반환한다. spaceId 조회용.
let CGSCopySpaces: (@convention(c) (UInt32, Int32) -> CFArray)? =
    loadSkyLightFunction("CGSCopySpaces")

private let skyLightLibraryHandle: UnsafeMutableRawPointer? = dlopen(
    "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

private func loadSkyLightFunction<T>(_ symbolName: String) -> T? {
    guard let handle = skyLightLibraryHandle else { return nil }
    guard let symbolPointer = dlsym(handle, symbolName) else { return nil }
    return unsafeBitCast(symbolPointer, to: T.self)
}
