//
//  OverlayWindowPositioner.swift
//  OpenMissionControl
//
//  Created by Travis XU on 16/10/2026.
//

import AppKit
import CoreGraphics

// CGSMainConnectionID·SLSSetWindowTransform은 Shared/PrivateAPIs.swift(비공개 심볼 선언 SSOT)의
// 선언을 재사용한다.

enum OverlayWindowPositioner {
    private static var usesWindowTransforms: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
            && SLSSetWindowTransform != nil
    }

    static var initialWindowSize: CGSize {
        guard usesWindowTransforms else { return CGSize(width: 1, height: 1) }

        let sizing = OverlaySizing(scale: OverlaySizing.scaleRange.upperBound)
        // 너비는 6버튼(quit/close/minimize/zoom/fill/fullscreen) 기준으로 여유를 둔다.
        return CGSize(
            width: sizing.width(buttonCount: 6) + 2 * sizing.margin,
            height: sizing.height + 2 * sizing.margin + sizing.tooltipHeight)
    }

    static func setFrame(_ frame: NSRect, for window: NSWindow, cgOrigin: CGPoint) -> Bool {
        if usesWindowTransforms, let setWindowTransform = SLSSetWindowTransform,
            window.windowNumber > 0
        {
            // Mission Control은 macOS 27에서 AppKit 애니메이션 플래그와 무관하게
            // 네이티브 이동·리사이즈를 애니메이션한다. 백킹 윈도우는 고정하고 presentation만 이동한다.
            // WindowServer가 화면 좌표를 윈도우 버퍼로 역매핑하므로, 원하는 좌상단 위치의 역 변환을 쓴다.
            let transform = CGAffineTransform(translationX: -cgOrigin.x, y: -cgOrigin.y)
            let result = setWindowTransform(
                CGSMainConnectionID(), CGWindowID(window.windowNumber), transform)
            if result == 0 {
                return true
            }
        }

        window.setFrame(frame, display: false, animate: false)
        return false
    }
}
