//
//  LaunchAtLoginManager.swift
//  oh-mission-control
//
//  로그인 시 실행 관리. macOS 13+는 SMAppService.mainApp, 미만은
//  LaunchAgents plist + launchctl 폴백을 사용한다.
//

import Foundation
import ServiceManagement

enum LaunchAtLoginManager {
    // MARK: - Public API

    static var isEnabled: Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        } else {
            return FileManager.default.fileExists(atPath: launchAgentPlistURL.path)
        }
    }

    static func enable() throws {
        if #available(macOS 13.0, *) {
            try SMAppService.mainApp.register()
        } else {
            let plistContent = buildLaunchAgentPlist()
            try plistContent.write(to: launchAgentPlistURL, atomically: true, encoding: .utf8)
            try runLaunchctl("load", "-w", launchAgentPlistURL.path)
        }
    }

    static func disable() throws {
        if #available(macOS 13.0, *) {
            try SMAppService.mainApp.unregister()
        } else {
            if isEnabled {
                try runLaunchctl("unload", "-w", launchAgentPlistURL.path)
                try FileManager.default.removeItem(at: launchAgentPlistURL)
            }
        }
    }

    // MARK: - Internals

    private static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "app.ohyun.oh-mission-control"
    }

    private static var executablePath: String { Bundle.main.executablePath ?? "" }

    private static var launchAgentsDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/LaunchAgents")
    }

    private static var launchAgentPlistURL: URL {
        launchAgentsDirectoryURL.appendingPathComponent("\(bundleIdentifier).plist")
    }

    private static func buildLaunchAgentPlist() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(bundleIdentifier)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(executablePath)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <false/>
        </dict>
        </plist>
        """
    }

    @discardableResult
    private static func runLaunchctl(_ arguments: String...) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        try process.run()
        process.waitUntilExit()

        let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: outputData, encoding: .utf8) ?? ""
    }
}
