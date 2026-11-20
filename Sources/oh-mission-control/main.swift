//
//  main.swift
//  oh-mission-control
//
//  Phase 0 — 프로세스 기동: 단일 인스턴스 강제 + NSApplicationMain.
//

import AppKit

/// 자기 bundle id와 .debug 변형. DESIGN.md Phase 0.
private let bundleIdentifiers = [
    "app.ohyun.oh-mission-control",
    "app.ohyun.oh-mission-control.debug",
]

let runningApplications = bundleIdentifiers.flatMap {
    NSRunningApplication.runningApplications(withBundleIdentifier: $0)
}
let currentProcessIdentifier = ProcessInfo.processInfo.processIdentifier
let existingApplications = runningApplications.filter { $0.processIdentifier != currentProcessIdentifier }

/// 종료 신호를 보낸 인스턴스들이 실제로 종료될 때까지 짧은 간격으로 폴링한다.
private func waitForTermination(of applications: [NSRunningApplication], timeout: TimeInterval) {
    let deadline = Date().addingTimeInterval(timeout)

    while applications.contains(where: { !$0.isTerminated }), Date() < deadline {
        Thread.sleep(forTimeInterval: 0.05)
    }
}

if !existingApplications.isEmpty {
    existingApplications.forEach { $0.terminate() }
    waitForTermination(of: existingApplications, timeout: 1.5)

    // 우아한 종료가 시간 내에 끝나지 않으면 강제 종료한다.
    let remainingApplications = existingApplications.filter { !$0.isTerminated }
    remainingApplications.forEach { $0.forceTerminate() }
    waitForTermination(of: remainingApplications, timeout: 0.5)
}

// 교체 기동된 새 인스턴스는 설정창을 열어 사용자에게 정상 재시작을 알린다.
MainActor.assumeIsolated {
    let appDelegate = AppDelegate(openSettingsOnLaunch: !existingApplications.isEmpty)
    NSApplication.shared.delegate = appDelegate

    // NSApplication은 delegate를 weak으로 보관하므로 앱 수명 동안 강제로 살려둔다.
    withExtendedLifetime(appDelegate) {
        _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
    }
}
