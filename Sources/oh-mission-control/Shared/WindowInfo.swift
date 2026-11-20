import CoreGraphics
import Foundation

/// CGWindowList에서 얻은 단일 창 정보.
/// fetchWindows의 결과이자 Core가 오버레이·입력·액션 사이에서 주고받는 도메인 객체다.
struct WindowInfo: Equatable {
    /// CGWindowID (kCGWindowNumber). AX 창과 매칭하는 SSOT 키.
    let cgWindowID: CGWindowID
    let processIdentifier: pid_t
    let ownerApplicationName: String
    let windowTitle: String
    /// CG 좌상단 원점 기준 창 프레임 (kCGWindowBounds).
    let frame: CGRect
    let layer: Int
}

/// Mission Control 노출 상태. MissionControlMonitor가 판정하고 Core가 소비한다.
enum MissionControlState: Equatable {
    case showAllWindows
    case showFrontWindows
    case showDesktop
    case inactive

    var isActive: Bool { self != .inactive }
}
