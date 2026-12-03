//
//  SecureInputMonitor.swift
//  oh-mission-control
//

import AppKit
import CoreGraphics
import Darwin
import Foundation
import os

/// Secure Event Input 점유자(단일)를 감시한다.
///
/// 어떤 프로세스든 Secure Event Input을 켜 두면 macOS는 키로깅 방지를 위해
/// 다른 모든 프로세스의 CGEvent tap에 keyDown을 전달하지 않는다.
/// 이 앱의 키보드 단축키는 전부 tap 기반이므로, Secure Input이 켜져 있는 동안 전멸한다.
///
/// 점유자 PID는 콘솔 세션 사전(`CGSessionCopyCurrentDictionary`)의
/// `kCGSSessionSecureInputPID`로 전역 상태를 그대로 읽어 판정한다.
final class SecureInputMonitor {
    static let shared = SecureInputMonitor()

    // MARK: - Types

    struct Holder: Equatable {
        let pid: pid_t
        let name: String
    }

    // MARK: - Properties

    private let logger = Logger(
        subsystem: "app.ohyun.oh-mission-control", category: "SecureInputMonitor")

    /// 현재 Secure Input이 활성인지(점유자가 하나라도 존재하는지).
    private(set) var isEnabled: Bool = false

    /// 현재(활성) 콘솔 세션의 점유자. 비활성이면 nil.
    private(set) var holderPID: pid_t?

    /// 활성 세션 점유자의 표시 이름. 비활성이면 nil.
    private(set) var holderName: String?

    /// 콘솔 세션 전체에서 발견한 점유자 목록(fast user switching 등 복수 세션 대응).
    private(set) var holders: [Holder] = []

    private var timer: Timer?
    private var pollCount: Int = 0

    // MARK: - Lifecycle

    func start() {
        guard timer == nil else { return }

        // 1초 폴링: Core의 axTrustedTimer와 같은 주기. Secure Input 전환은
        // 비밀번호 입력 시작/종료 순간이라 푸시 알림이 없어 폴링이 유일한 수단.
        // 전체 세션 스캔(ioreg 서브프로세스 ~0.5s)은 5폴링마다 1회로 줄인다.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.poll()
        }
        poll()

        logger.info("Secure Event Input 감시를 시작했다.")
    }

    func stop() {
        guard let timer else { return }
        timer.invalidate()
        self.timer = nil
        logger.info("Secure Event Input 감시를 중단했다.")
    }

    // MARK: - Polling

    private func poll() {
        pollCount += 1

        // 1) 현재 세션(저비용): CGSessionCopyCurrentDictionary 1회.
        let currentPID = Self.currentSessionHolderPID()

        // 2) 5폴링마다 전체 세션 스캔(고비용)으로 점유자 목록을 갱신한다.
        if pollCount % 5 == 1 || (holders.isEmpty && currentPID != nil) {
            holders = Self.allHolders()
        } else if currentPID == nil, !holders.isEmpty {
            // 활성 세션 점유자가 사라졌으면 목록도 즉시 재계산해 표시가 늦지 않게 한다.
            holders = Self.allHolders()
        }

        let pid = currentPID
        let name = pid.map { Self.displayName(for: $0) }

        // 전환 로그: 점유자가 누구인지 기록해 두면 단축키 사망 신고의 1차 단서가 된다.
        if pid != holderPID {
            if let pid, let name {
                logger.warning(
                    "Secure Event Input이 켜졌다 — \(name, privacy: .public)(pid \(pid)) 점유 중. 전역 키보드 단축키가 차단된다.")
            } else if holderPID != nil {
                logger.info("Secure Event Input이 해제됐다 — 키보드 단축키가 복원된다.")
            }
        }

        isEnabled = pid != nil || !holders.isEmpty
        holderPID = pid
        holderName = name
    }

    /// 현재(활성) 콘솔 세션의 점유자 PID. 점유자가 없으면 nil.
    private static func currentSessionHolderPID() -> pid_t? {
        guard let session = CGSessionCopyCurrentDictionary() else { return nil }
        return (session as NSDictionary)["kCGSSessionSecureInputPID"] as? pid_t
    }

    /// 콘솔 세션 전체의 점유자 목록. IOKit 레지스트리(IOConsoleUsers)를
    /// ioreg 서브프로세스로 조회해 세션별 kCGSSessionSecureInputPID를 모두 수집한다.
    /// 실패하면 빈 배열 — 호출부는 현재 세션 값으로 폴백한다.
    private static func allHolders() -> [Holder] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        process.arguments = ["-k", "kCGSSessionSecureInputPID", "-l", "-w", "0"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return []
        }
        // 레지스트리 덤프는 수백 KB — 끝까지 읽지 않고 종료를 기다린 뒤 한 번에 읽는다.
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return [] }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return [] }

        var pids: Set<pid_t> = []
        let marker = "kCGSSessionSecureInputPID\"="
        // 정규식 대신 문자열 스캔: 마커 뒤의 연속 숫자를 PID로 수집한다.
        var cursor = output.startIndex
        while let range = output.range(of: marker, range: cursor..<output.endIndex) {
            var index = range.upperBound
            var digits = ""
            while index < output.endIndex, output[index].isNumber {
                digits.append(output[index])
                index = output.index(after: index)
            }
            if let value = pid_t(digits) { pids.insert(value) }
            cursor = range.upperBound
        }
        return pids.sorted().map { Holder(pid: $0, name: displayName(for: $0)) }
    }

    /// 점유 PID의 표시 이름. 일반 앱은 앱 이름, 백그라운드 프로세스(loginwindow 등)는
    /// 실행 파일명을 쓴다. 둘 다 실패하면 pid 문자열로라도 식별한다.
    private static func displayName(for pid: pid_t) -> String {
        if let app = NSRunningApplication(processIdentifier: pid), let name = app.localizedName {
            return name
        }
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        if proc_pidpath(pid, &pathBuffer, UInt32(MAXPATHLEN)) > 0 {
            let path = String(cString: pathBuffer)
            return (path as NSString).lastPathComponent
        }
        return "pid \(pid)"
    }
}
