import AppKit
import ApplicationServices
import os.log
import SwiftUI

// MARK: - Tab Definition

/// 설정창의 3개 탭.
private enum SettingsTab: Hashable {
    case general
    case overlay
    case shortcuts
}

// MARK: - Reusable Rows

/// 접근성 권한 상태를 1초 간격으로 폴링해 표시하는 행.
private struct AccessibilityPermissionRow: View {
    @State private var isAccessibilityTrusted: Bool = AXIsProcessTrusted()
    @State private var pollingTimer: Timer?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(isAccessibilityTrusted ? Color.green : Color.orange)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text("Accessibility Permission")
                    .font(.body)
                Text(
                    isAccessibilityTrusted
                        ? "Granted — window actions and input capture work."
                        : "Required to detect Mission Control and control windows."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            if isAccessibilityTrusted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.green)
            } else {
                Button("Open System Settings") {
                    openAccessibilitySettings()
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .onAppear(perform: startPolling)
        .onDisappear(perform: stopPolling)
    }

    private func startPolling() {
        // 1초 폴링: 시스템 설정에서 권한을 승인해도 앱 재시작 없이 상태가 반영되도록 한다.
        pollingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                isAccessibilityTrusted = AXIsProcessTrusted()
            }
        }
    }

    private func stopPolling() {
        pollingTimer?.invalidate()
        pollingTimer = nil
    }

    private func openAccessibilitySettings() {
        let accessibilityPane = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let settingsURL = URL(string: accessibilityPane) {
            NSWorkspace.shared.open(settingsURL)
        }
    }
}

/// Secure Event Input 상태를 1초 간격으로 폴링해 표시하는 행.
/// 어떤 프로세스가 Secure Input을 점유 중이면 macOS가 CGEvent tap에 keyDown을
/// 전달하지 않아 전역 키보드 단축키가 전멸한다(점유자 = 보통 비밀번호 필드).
private struct SecureInputRow: View {
    @State private var isEnabled: Bool = SecureInputMonitor.shared.isEnabled
    @State private var holderName: String? = SecureInputMonitor.shared.holderName
    @State private var holderPID: pid_t? = SecureInputMonitor.shared.holderPID
    @State private var pollingTimer: Timer?

    private var detailText: String {
        if !isEnabled { return "Not active — keyboard shortcuts work normally." }
        let holder = holderPID.map { "\(holderName ?? "pid \($0)") (pid \($0))" } ?? "another process"
        return "Held by \(holder) — keyboard shortcuts are blocked. Close the password field "
            + "or lock/unlock the screen to reset."
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isEnabled ? "lock.fill" : "lock.open.fill")
                .foregroundStyle(isEnabled ? Color.orange : Color.green)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text("Secure Event Input")
                    .font(.body)
                Text(detailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: isEnabled ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isEnabled ? Color.orange : Color.green)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .onAppear(perform: startPolling)
        .onDisappear(perform: stopPolling)
    }

    private func startPolling() {
        // SecureInputMonitor가 1초 폴링으로 갱신한 값을 그대로 읽는다.
        pollingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                isEnabled = SecureInputMonitor.shared.isEnabled
                holderName = SecureInputMonitor.shared.holderName
                holderPID = SecureInputMonitor.shared.holderPID
            }
        }
    }

    private func stopPolling() {
        pollingTimer?.invalidate()
        pollingTimer = nil
    }
}

/// 아이콘 + 제목 + 부제목 + 토글 스위치로 구성된 설정 행.
private struct SettingsToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// 제목 + Picker로 구성된 설정 행.
private struct SettingsPickerRow<Value>: View where Value: Hashable & CaseIterable {
    let title: String
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.body)

            Spacer()

            Picker(title, selection: $selection) {
                ForEach(Array(Value.allCases), id: \.self) { value in
                    pickerLabel(for: value).tag(value)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 190)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func pickerLabel(for value: Value) -> some View {
        if let windowAction = value as? WindowAction {
            Text(windowAction.displayName)
        } else {
            Text(String(describing: value))
        }
    }
}

/// 제목 + 현재값 + 슬라이더로 구성된 설정 행.
private struct SettingsSliderRow: View {
    let title: String
    let range: ClosedRange<Double>
    let step: Double
    let valueFormat: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.body)
                Spacer()
                Text(String(format: valueFormat, value))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Slider(value: $value, in: range, step: step)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

// MARK: - SettingsView

struct SettingsView: View {
    private let logger = Logger(subsystem: "app.ohyun.oh-mission-control", category: "SettingsView")

    // MARK: General

    @AppStorage(SettingsDefaults.Key.showMenuBarIcon) private var showMenuBarIcon: Bool =
        SettingsDefaults.showMenuBarIcon

    @State private var launchAtLogin: Bool = LaunchAtLoginManager.isEnabled

    // MARK: Overlay

    @AppStorage(SettingsDefaults.Key.showQuitButton) private var showQuitButton: Bool =
        SettingsDefaults.showQuitButton
    @AppStorage(SettingsDefaults.Key.showCloseButton) private var showCloseButton: Bool =
        SettingsDefaults.showCloseButton
    @AppStorage(SettingsDefaults.Key.showMinimizeButton) private var showMinimizeButton: Bool =
        SettingsDefaults.showMinimizeButton
    @AppStorage(SettingsDefaults.Key.showZoomButton) private var showZoomButton: Bool =
        SettingsDefaults.showZoomButton
    @AppStorage(SettingsDefaults.Key.showFillButton) private var showFillButton: Bool =
        SettingsDefaults.showFillButton
    @AppStorage(SettingsDefaults.Key.showFullscreenButton) private var showFullscreenButton: Bool =
        SettingsDefaults.showFullscreenButton
    // Theme Picker는 제거했다: 오버레이는 통합 디자인(OverlayView 문서 참조)으로 재설계돼
    // overlayTheme를 소비하는 렌더 경로가 없다. 값을 바꿔도 변하지 않는 죽은 설정을 두지 않는다.
    @AppStorage(SettingsDefaults.Key.overlayButtonScale) private var overlayButtonScale: Double =
        SettingsDefaults.overlayButtonScale

    // MARK: Shortcuts

    @AppStorage(SettingsDefaults.Key.shortcutQuit) private var shortcutQuit: Bool =
        SettingsDefaults.shortcutQuit
    @AppStorage(SettingsDefaults.Key.shortcutClose) private var shortcutClose: Bool =
        SettingsDefaults.shortcutClose
    @AppStorage(SettingsDefaults.Key.shortcutMinimize) private var shortcutMinimize: Bool =
        SettingsDefaults.shortcutMinimize
    @AppStorage(SettingsDefaults.Key.shortcutMaximize) private var shortcutMaximize: Bool =
        SettingsDefaults.shortcutMaximize
    @AppStorage(SettingsDefaults.Key.shortcutFullscreen) private var shortcutFullscreen: Bool =
        SettingsDefaults.shortcutFullscreen
    @AppStorage(SettingsDefaults.Key.shortcutActivateWindow) private var shortcutActivateWindow: Bool =
        SettingsDefaults.shortcutActivateWindow
    @AppStorage(SettingsDefaults.Key.arrowKeyNavigation) private var arrowKeyNavigation: Bool =
        SettingsDefaults.arrowKeyNavigation
    @AppStorage(SettingsDefaults.Key.rightClickAction) private var rightClickAction: WindowAction =
        SettingsDefaults.rightClickAction
    @AppStorage(SettingsDefaults.Key.middleClickAction) private var middleClickAction: WindowAction =
        SettingsDefaults.middleClickAction

    @State private var selectedTab: SettingsTab = .general

    var body: some View {
        TabView(selection: $selectedTab) {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)

            overlayTab
                .tabItem { Label("Overlay", systemImage: "rectangle.on.rectangle") }
                .tag(SettingsTab.overlay)

            shortcutsTab
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
                .tag(SettingsTab.shortcuts)
        }
        .frame(minWidth: 520, minHeight: 560)
        // 타이틀바와 탭 바가 겹치는 것을 방지: 탭 바를 타이틀바 아래로 내린다.
        .padding(.top, 24)
    }

    // MARK: General Tab

    private var generalTab: some View {
        Form {
            Section("Mission Control") {
                SettingsToggleRow(
                    title: "Show Menu Bar Icon",
                    subtitle: "Keep quick access to Settings and Quit.",
                    isOn: $showMenuBarIcon)

                SettingsToggleRow(title: "Launch at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { newValue in
                        do {
                            if newValue {
                                try LaunchAtLoginManager.enable()
                            } else {
                                try LaunchAtLoginManager.disable()
                            }
                        } catch {
                            launchAtLogin = !newValue
                            logger.error("Failed to update login item: \(String(describing: error))")
                        }
                    }
            }

            Section("Permissions") {
                AccessibilityPermissionRow()
                SecureInputRow()
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Overlay Tab

    private var overlayTab: some View {
        Form {
            Section("Buttons") {
                SettingsToggleRow(title: "Quit Button", subtitle: "Terminate the app behind the window.", isOn: $showQuitButton)
                SettingsToggleRow(title: "Close Button", subtitle: "Close the hovered window.", isOn: $showCloseButton)
                SettingsToggleRow(title: "Minimize Button", subtitle: "Minimize the hovered window.", isOn: $showMinimizeButton)
                SettingsToggleRow(title: "Zoom Button", subtitle: "Fill the screen with the hovered window (option-click green button).", isOn: $showZoomButton)
                SettingsToggleRow(title: "Fill Button", subtitle: "Fill the visible screen with the hovered window (ignores the app's ideal size).", isOn: $showFillButton)
                SettingsToggleRow(title: "Fullscreen Button", subtitle: "Enter full screen for the hovered window (green button).", isOn: $showFullscreenButton)
            }

            Section("Appearance") {
                // Button Scale은 OverlaySizing.scaleRange SSOT만 사용한다(함정 25·26).
                // 상한을 벗어나면 macOS 27+ 백킹 서피스(상한 기준 프리사이즈)에서 콘텐츠가 잘린다.
                SettingsSliderRow(
                    title: "Button Scale",
                    range: OverlaySizing.scaleRange,
                    step: OverlaySizing.scaleStep,
                    valueFormat: "%.2f×",
                    value: $overlayButtonScale)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Shortcuts Tab

    private var shortcutsTab: some View {
        Form {
            Section("Keyboard Shortcuts") {
                SettingsToggleRow(title: "Quit (⌘Q)", subtitle: "Quit the app of the hovered window.", isOn: $shortcutQuit)
                SettingsToggleRow(title: "Close (⌘W)", subtitle: "Close the hovered window.", isOn: $shortcutClose)
                SettingsToggleRow(title: "Minimize (⌘M)", subtitle: "Minimize the hovered window.", isOn: $shortcutMinimize)
                SettingsToggleRow(title: "Maximize (⌘F)", subtitle: "Zoom the hovered window.", isOn: $shortcutMaximize)
                SettingsToggleRow(title: "Fullscreen (⌃⌘F)", subtitle: "Toggle fullscreen of the hovered window.", isOn: $shortcutFullscreen)
                SettingsToggleRow(title: "Activate (Enter)", subtitle: "Activate the hovered window under the cursor.", isOn: $shortcutActivateWindow)
                SettingsToggleRow(title: "Arrow Key Navigation", subtitle: "Move the selection with ←/→/↑/↓ during Mission Control.", isOn: $arrowKeyNavigation)
            }

            Section("Mouse Shortcuts") {
                SettingsPickerRow(
                    title: "Right Click",
                    selection: $rightClickAction)
                SettingsPickerRow(
                    title: "Middle Click",
                    selection: $middleClickAction)
            }
        }
        .formStyle(.grouped)
    }
}
