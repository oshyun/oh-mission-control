//
//  AppDelegate.swift
//  oh-mission-control
//
//  Phase 1 — AX 권한 프롬프트, Core 시작/정지, 메뉴바 상태항목, reopen 처리.
//

import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var userDefaultsObserver: NSObjectProtocol?
    private let openSettingsOnLaunch: Bool

    init(openSettingsOnLaunch: Bool = false) {
        self.openSettingsOnLaunch = openSettingsOnLaunch
        super.init()
    }

    // MARK: - NSApplicationDelegate

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 접근성 권한 시스템 프롬프트를 트리거한다. 승인 여부의 실제 감지와
        // 승인 시 재시작 핸드셰이크는 Core의 1초 폴링이 담당한다.
        let promptOptions = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true,
        ] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(promptOptions)

        Core.shared.start()
        observeUserDefaults()
        setupStatusItem()

        if openSettingsOnLaunch {
            SettingsViewManager.shared.showSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 메뉴바 앱은 Dock 아이콘 클릭 등 reopen 시 설정창을 띄운다.
        SettingsViewManager.shared.showSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let userDefaultsObserver {
            NotificationCenter.default.removeObserver(userDefaultsObserver)
        }
        Core.shared.stop()
    }

    // MARK: - 메뉴바 상태항목

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusItemVisibility()

        let applicationName =
            Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String
            ?? "oh-mission-control"
        let applicationVersion =
            Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let applicationBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"

        if let button = statusItem?.button {
            button.image = NSImage(
                systemSymbolName: "rectangle.3.group.fill",
                accessibilityDescription: applicationName)
        }

        let menu = NSMenu()

        let titleItem = NSMenuItem(
            title: "\(applicationName) v\(applicationVersion) (\(applicationBuild))",
            action: nil,
            keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "Settings",
            action: #selector(openSettings),
            keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit",
            action: #selector(quitApplication),
            keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    // MARK: - UserDefaults 감시

    private func observeUserDefaults() {
        userDefaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateStatusItemVisibility()
                }
            }
    }

    /// showMenuBarIcon 토글을 상태항목 가시성에 즉시 반영한다.
    private func updateStatusItemVisibility() {
        let showMenuBarIcon =
            UserDefaults.standard.object(forKey: SettingsDefaults.Key.showMenuBarIcon) as? Bool
            ?? SettingsDefaults.showMenuBarIcon
        statusItem?.isVisible = showMenuBarIcon
    }

    // MARK: - 메뉴 액션

    @objc private func openSettings() {
        SettingsViewManager.shared.showSettings()
    }

    @objc private func quitApplication() {
        NSApplication.shared.terminate(nil)
    }
}
