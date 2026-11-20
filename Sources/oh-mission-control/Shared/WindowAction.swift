import Foundation

/// 창에 적용 가능한 액션 전체 목록.
/// 버튼 표시 설정, 마우스 단축키 할당, 키보드 단축키가 모두 이 단일 enum을 SSOT으로 사용한다.
enum WindowAction: String, CaseIterable {
    case quit
    case close
    case minimize
    case zoom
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
