import Foundation

/// UserDefaults 키와 기본값의 SSOT.
/// 설정 UI(@AppStorage), Core, 오버레이 뷰가 모두 이곳의 키·기본값만 참조한다.
/// 새 설정을 추가할 때는: (1) 키 상수, (2) 기본값, (3) SettingsView의 바인딩을 같은 커밋에 반영한다.
enum SettingsDefaults {
    // MARK: - Keys

    enum Key {
        static let showMenuBarIcon = "showMenuBarIcon"
        static let showQuitButton = "showQuitButton"
        static let showCloseButton = "showCloseButton"
        static let showMinimizeButton = "showMinimizeButton"
        static let showZoomButton = "showZoomButton"
        static let showFillButton = "showFillButton"
        static let showFullscreenButton = "showFullscreenButton"

        static let overlayTheme = "overlayTheme"
        static let overlayButtonScale = "overlayButtonScale"

        static let updateDuration = "updateDuration"
        static let mouseUpdateDuration = "mouseUpdateDuration"

        static let shortcutQuit = "shortcutQuit"
        static let shortcutClose = "shortcutClose"
        static let shortcutMinimize = "shortcutMinimize"
        static let shortcutMaximize = "shortcutMaximize"
        static let shortcutFullscreen = "shortcutFullscreen"
        static let shortcutActivateWindow = "shortcutActivateWindow"

        static let arrowKeyNavigation = "arrowKeyNavigation"

        static let rightClickAction = "rightClickAction"
        static let middleClickAction = "middleClickAction"
    }

    // MARK: - Defaults

    static let showMenuBarIcon: Bool = true
    static let showQuitButton: Bool = true
    static let showCloseButton: Bool = true
    static let showMinimizeButton: Bool = true
    static let showZoomButton: Bool = true
    static let showFillButton: Bool = true
    static let showFullscreenButton: Bool = true

    static var overlayTheme: OverlayTheme {
        if #available(macOS 26.0, *) { return .liquidGlass }

        return .classic
    }
    static let overlayButtonScale: Double = 1.0

    static let updateDuration: Double = 0.1
    static let mouseUpdateDuration: Double = 0.1

    static let shortcutQuit: Bool = false
    static let shortcutClose: Bool = false
    static let shortcutMinimize: Bool = false
    static let shortcutMaximize: Bool = true
    static let shortcutFullscreen: Bool = true
    static let shortcutActivateWindow: Bool = true

    static let arrowKeyNavigation: Bool = true

    static let rightClickAction: WindowAction = .none
    static let middleClickAction: WindowAction = .none
}
