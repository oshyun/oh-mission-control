//
//  SettingsViewManager.swift
//  oh-mission-control
//
//  설정창 수명 관리: 560×600 NSWindowController, 창이 닫히면 controller를 nil로 해서
//  isReleasedWhenClosed=true 창의 댕글링 참조 크래시를 방지하고, 재오픈 시 최신 설정을 반영한다.
//

import AppKit
import Combine
import SwiftUI

final class SettingsViewManager: NSObject, ObservableObject {
    static let shared = SettingsViewManager()

    private var settingsWindowController: NSWindowController?

    func showSettings() {
        if settingsWindowController == nil {
            let settingsView = SettingsView()
            let hostingController = NSHostingController(rootView: settingsView)

            let settingsWindow = NSWindow(
                contentRect: NSRect(origin: .zero, size: NSSize(width: 560, height: 600)),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false)

            settingsWindow.minSize = NSSize(width: 520, height: 560)
            settingsWindow.contentViewController = hostingController
            settingsWindow.isReleasedWhenClosed = true
            settingsWindow.delegate = self
            settingsWindow.title =
                Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String
                ?? "oh-mission-control"
            // macOS 26+에서 SwiftUI TabView가 탭 바를 타이틀바 영역에 통합 렌더링하므로
            // 창 제목 텍스트를 숨겨 탭 바와 겹치지 않게 한다(시스템 설정 앱과 동일한 배치).
            settingsWindow.titleVisibility = .hidden

            settingsWindowController = NSWindowController(window: settingsWindow)
        }

        // 백그라운드 메뉴바 앱이므로 activate 없이는 창이 키를 받지 못한다.
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.center()
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

extension SettingsViewManager: NSWindowDelegate {
    // isReleasedWhenClosed=true 창이 닫힌 뒤 controller가 참조를 유지하면 댕글링 크래시가 난다.
    // controller를 nil로 해서 다음 오픈 시 SettingsView를 새로 만들게 한다.
    func windowWillClose(_ notification: Notification) {
        settingsWindowController = nil
    }
}
