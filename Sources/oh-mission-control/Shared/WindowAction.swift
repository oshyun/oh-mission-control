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
