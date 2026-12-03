//
//  SecureInputMonitor.swift
//  oh-mission-control
//

import AppKit
import CoreGraphics
import Darwin
import Foundation
import os

/// Secure Event Input 상태와 점유 프로세스를 감시한다.
///
/// 어떤 프로세스든 Secure Event Input(`IsSecureEventInputEnabled`)을 켜 두면 macOS는
/// 키로깅 방지를 위해 다른 모든 프로세스의 CGEvent tap에 keyDown을 전달하지 않는다.
/// 이 앱의 키보드 단축키는 전부 tap 기반이므로, Secure Input이 켜져 있는 동안 전멸한다.
///
/// 특히 loginwindow가 화면 잠금 해제·fast user switching 이후에도 Secure Input을
/// 놓지 않는 시스템 버그 상태가 있어, "맥마다 단축키가 되고 안 되고"가 갈린다.
/// 점유자 PID는 콘솔 세션 사전(`CGSessionCopyCurrentDictionary`)의
/// `kCGSSessionSecureInputPID`로 전역 상태를 그대로 읽어 판정한다.
final class SecureInputMonitor {
    static let shared = SecureInputMonitor()

    // MARK: - Properties

    private let logger = Logger(
        subsystem: "app.ohyun.oh-mission-control", category: "SecureInputMonitor")

    /// 현재 Secure Input이 활성인지(전역 점유자가 존재하는지).
    private(set) var isEnabled: Bool = false

    /// 점유 프로세스의 PID. 비활성이면 nil.
    private(set) var holderPID: pid_t?

    /// 점유 프로세스 표시 이름(앱 이름 또는 실행 파일명). 비활성이면 nil.
    private(set) var holderName: String?

    private var timer: Timer?

    // MARK: - Lifecycle

    func start() {
        guard timer == nil else { return }

        // 1초 폴링: Core의 axTrustedTimer와 같은 주기. Secure Input 전환은
        // 비밀번호 입력 시작/종료 순간이라 푸시 알림이 없어 폴링이 유일한 수단.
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
        let pid = Self.holderPID()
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

        isEnabled = pid != nil
        holderPID = pid
        holderName = name
    }

    /// 현재 콘솔 세션의 kCGSSessionSecureInputPID를 조회한다.
    /// 점유자가 없으면 nil. 세션 사전 접근 실패도 nil(비활성)로 취급한다.
    private static func holderPID() -> pid_t? {
        guard let session = CGSessionCopyCurrentDictionary() else { return nil }
        return (session as NSDictionary)["kCGSSessionSecureInputPID"] as? pid_t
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
