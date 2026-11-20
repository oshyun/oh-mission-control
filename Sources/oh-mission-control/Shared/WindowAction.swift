import Foundation

/// 창에 적용 가능한 액션 전체 목록.
/// 버튼 표시 설정, 마우스 단축키 할당, 키보드 단축키가 모두 이 단일 enum을 SSOT으로 사용한다.
enum WindowAction: String, CaseIterable {
    case quit
    case close
    case minimize
    /// 앱이 정한 최적 크기로의 토글 확장(옵션+초록 버튼). 화면을 꽉 채우지 않는다.
    case zoom
    /// 창을 스크린 visibleFrame(메뉴바·Dock 제외)에 정확히 채운다.
    case fill
    /// 전체화면 Space로 진입(초록 버튼 단일 클릭).
    case fullscreen
    case moveToPreviousSpace
    case moveToNextSpace
    case none
}

/// 오버레이 테마. liquidGlass는 macOS 26+에서만 유효하며, 그 미만은 classic으로 폴백한다.
enum OverlayTheme: String, CaseIterable {
    case classic
    case minimal
    case liquidGlass
}

extension WindowAction {
    /// 설정창 등 상세 표시용 이름.
    var displayName: String {
        switch self {
        case .quit: return "Quit Application"
        case .close: return "Close Window"
        case .minimize: return "Minimize Window"
        case .zoom: return "Zoom Window"
        case .fill: return "Fill Screen"
        case .fullscreen: return "Toggle Fullscreen"
        case .moveToPreviousSpace: return "Move to Previous Space"
        case .moveToNextSpace: return "Move to Next Space"
        case .none: return "No Action"
        }
    }

    /// 오버레이 버튼 hover 표시용 짧은 이름.
    var overlayButtonLabel: String {
        switch self {
        case .quit: return "Quit"
        case .close: return "Close"
        case .minimize: return "Minimize"
        case .zoom: return "Zoom"
        case .fill: return "Fill"
        case .fullscreen: return "Fullscreen"
        case .moveToPreviousSpace: return "← Previous Space"
        case .moveToNextSpace: return "Next Space →"
        case .none: return ""
        }
    }
}
