//
//  OverlayView.swift
//  oh-mission-control
//

import SwiftUI

/// Mission Control 오버레이의 통합 뷰.
///
/// 렌더만 담당한다. 입력 처리(클릭·키)는 오버레이 윈도우가 `ignoresMouseEvents`이므로
/// CGEvent tap 쪽(Core.handleOverlayClick)이 전담하며, 이 뷰는 Core의 @Published 상태를
/// 구독해 화면을 그릴 뿐이다.
///
/// 참조 레포의 4종 테마(classic/minimal/coloredMinimal/liquidGlass)를 복사하지 않고
/// 하나의 통합 디자인으로 재설계했다:
/// - 반투명 캡슐 배경. macOS 26+에서는 `.glassEffect`(사용 가능 시), 그 미만에서는
///   SwiftUI material로 폴백한다.
/// - 활성 버튼은 quit → close → minimize → zoom 순서로 고정이며, 이 순서는
///   Core.handleOverlayClick의 히트테스트 순서와 반드시 일치해야 한다(계약서 함정 25).
/// - 모든 치수는 `OverlaySizing` 공식만 사용한다. 자체 상수를 두지 않는다(함정 25·26).
/// - 방향키 탐색 커서(`selectedWindowIndex`)가 가리키는 창 위에 오버레이가 떠 있으면
///   테두리 색으로 일반 hover와 구분한다.
struct OverlayView: View {
    @ObservedObject private var core = Core.shared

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

    var body: some View {
        if let sizing = core.overlaySizing {
            VStack(spacing: 2) {
                content(with: sizing)
                buttonTooltip(sizing: sizing)
            }
            // 유리 효과와 그림자가 호스팅 윈도우 안에 잘리지 않도록 margin만큼 여유를 남긴다.
            // Core가 계산하는 overlayRect·윈도우 크기도 같은 margin을 더하므로 정렬이 유지된다.
            .padding(sizing.margin)
            .opacity(core.isOverlayShown ? 1 : 0)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func content(with sizing: OverlaySizing) -> some View {
        HStack(spacing: sizing.spacing) {
            // 렌더 순서 고정: quit → close → minimize → zoom → fill → fullscreen.
            // 히트테스트(Core.handleOverlayClick)의 currentX 누적 순서와 1:1 대응이다.
            if showQuitButton {
                OverlayActionButton(
                    sizing: sizing, action: .quit,
                    tint: Color(red: 0.72, green: 0.45, blue: 0.94))
            }
            if showCloseButton {
                OverlayActionButton(
                    sizing: sizing, action: .close,
                    tint: Color(red: 0.96, green: 0.30, blue: 0.28))
            }
            if showMinimizeButton {
                OverlayActionButton(
                    sizing: sizing, action: .minimize,
                    tint: Color(red: 0.99, green: 0.78, blue: 0.25))
            }
            if showZoomButton {
                OverlayActionButton(
                    sizing: sizing, action: .zoom,
                    tint: Color(red: 0.26, green: 0.78, blue: 0.42))
            }
            if showFillButton {
                OverlayActionButton(
                    sizing: sizing, action: .fill,
                    tint: Color(red: 0.30, green: 0.60, blue: 0.95))
            }
            if showFullscreenButton {
                OverlayActionButton(
                    sizing: sizing, action: .fullscreen,
                    tint: Color(red: 0.20, green: 0.70, blue: 0.80))
            }
        }
        .padding(.horizontal, sizing.horizontalPadding)
        .padding(.vertical, sizing.verticalPadding)
        .modifier(OverlayBackgroundModifier(sizing: sizing, isSelected: isSelectedWindowHovered))
        .shadow(
            color: Color.black.opacity(0.25), radius: sizing.shadowRadius, x: 0,
            y: sizing.shadowYOffset)
    }

    /// 버튼 아래 액션 이름 표시. 커서가 버튼 위에 있을 때만 나타난다.
    /// 영역 자체는 항상 tooltipHeight를 차지해 레이아웃이 흔들리지 않게 한다.
    @ViewBuilder
    private func buttonTooltip(sizing: OverlaySizing) -> some View {
        ZStack {
            Color.clear.frame(height: sizing.tooltipHeight)
            if let action = core.hoveredButtonAction {
                Text(action.overlayButtonLabel)
                    .font(.system(size: 10 * sizing.scale, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.thinMaterial, in: Capsule())
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.12), value: core.hoveredButtonAction)
    }

    /// 현재 hover 중인 창이 방향키 탐색 커서가 가리키는 창과 같은지.
    /// 같다면 테두리 색을 달리해 키보드 선택 대상임을 구분한다.
    private var isSelectedWindowHovered: Bool {
        guard let hoveredWindow = core.hoveredWindow, let selectedIndex = core.selectedWindowIndex
        else { return false }
        let windows = core.windows
        guard windows.indices.contains(selectedIndex) else { return false }
        return windows[selectedIndex].cgWindowID == hoveredWindow.cgWindowID
    }
}

// MARK: - Background

/// 오버레이 배경. macOS 26+에서 Liquid Glass, 그 미만에서 SwiftUI material 폴백.
private struct OverlayBackgroundModifier: ViewModifier {
    let sizing: OverlaySizing
    let isSelected: Bool

    func body(content: Content) -> some View {
        let capsule = Capsule()
        let borderShape = capsule
        let selectionBorder = Color.accentColor
        let hoverBorder = Color.primary.opacity(0.2)

        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: capsule)
                .overlay(
                    borderShape.stroke(
                        isSelected ? selectionBorder : hoverBorder,
                        lineWidth: sizing.borderWidth
                    )
                )
        } else {
            content
                .background(
                    capsule
                        .fill(Color(NSColor.windowBackgroundColor).opacity(0.85))
                )
                .background(capsule.fill(.ultraThinMaterial))
                .overlay(
                    borderShape.stroke(
                        isSelected ? selectionBorder : hoverBorder,
                        lineWidth: sizing.borderWidth
                    )
                )
        }
    }
}

// MARK: - Fill Action Icon

/// fill 액션 아이콘: 뷰파인더 코너 브래킷 + 대각선 확장 화살표.
/// SF Symbol에 브래킷+확장 조합이 없어 코너 브래킷을 직접 그린다.
/// 코너는 lineJoin .round로 plus.viewfinder와 같은 동글한 마감을 맞춘다.
private struct FillCornerBrackets: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let side = rect.width
        let cornerLength = side * 0.34
        // 좌상 → 우상 → 우하 → 좌하 순서로 각 코너의 L자 두 변.
        path.move(to: CGPoint(x: 0, y: cornerLength))
        path.addLine(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: cornerLength, y: 0))

        path.move(to: CGPoint(x: side - cornerLength, y: 0))
        path.addLine(to: CGPoint(x: side, y: 0))
        path.addLine(to: CGPoint(x: side, y: cornerLength))

        path.move(to: CGPoint(x: side, y: side - cornerLength))
        path.addLine(to: CGPoint(x: side, y: side))
        path.addLine(to: CGPoint(x: side - cornerLength, y: side))

        path.move(to: CGPoint(x: cornerLength, y: side))
        path.addLine(to: CGPoint(x: 0, y: side))
        path.addLine(to: CGPoint(x: 0, y: side - cornerLength))
        return path
    }
}

/// 브래킷 안쪽에 대각선 확장 화살표를 얹은 fill 액션 아이콘.
private struct FillActionIcon: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            FillCornerBrackets()
                .stroke(
                    Color.black.opacity(0.55),
                    style: StrokeStyle(lineWidth: max(1.6, size * 0.16), lineCap: .round, lineJoin: .round)
                )
                .frame(width: size * 1.9, height: size * 1.9)
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: size * 1.1, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.55))
                .offset(y: size * 0.04)
        }
    }
}

// MARK: - Button

/// 오버레이 안의 단일 액션 버튼.
/// 렌더 전용이며 어떤 입력도 받지 않는다(클릭은 CGEvent tap이 히트테스트한다).
private struct OverlayActionButton: View {
    let sizing: OverlaySizing
    let action: WindowAction
    let tint: Color

    @ObservedObject private var core = Core.shared

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.9), tint.opacity(0.65)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    Circle().stroke(Color.black.opacity(0.12), lineWidth: sizing.borderWidth)
                }
                .frame(width: sizing.buttonSize, height: sizing.buttonSize)
                .shadow(
                    color: tint.opacity(0.25), radius: 2 * sizing.scale, x: 0,
                    y: sizing.shadowYOffset)

            symbol
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.55))
                .opacity(isHovering ? 1 : 0)
        }
    }

    private var isHovering: Bool {
        core.isOverlayShown && core.hoveredWindow != nil
    }

    /// 버튼별 아이콘 크기(배율 전 scale 반영). 자연스러운 SF Symbol을 사용한다.
    private var iconSize: CGFloat {
        let baseSize: CGFloat
        switch action {
        case .quit: baseSize = 10
        case .close: baseSize = 10
        case .minimize: baseSize = 11
        case .zoom: baseSize = 12
        case .fill: baseSize = 12
        case .fullscreen: baseSize = 13
        case .moveToPreviousSpace, .moveToNextSpace, .none: baseSize = 10
        }
        return baseSize * sizing.scale
    }

    @ViewBuilder
    private var symbol: some View {
        switch action {
        case .quit:
            Image(systemName: "power")
        case .close:
            Image(systemName: "xmark")
        case .minimize:
            Image(systemName: "minus")
        case .zoom:
            // 앱 최적 크기로 확장(줌 인)을 나타내는 뷰파인더 플러스 아이콘.
            Image(systemName: "plus.viewfinder")
        case .fill:
            // 코너까지 확장해 화면을 채움을 나타내는 아이콘.
            // zoom(plus.viewfinder)과 같은 뷰파인더 브래킷 어휘로 "창이 가용 영역을
            // 채우며 확장"을 나타낸다. fullscreen(프레임 없는 대각선)과 구조적으로 구별.
            FillActionIcon(size: iconSize)
        case .fullscreen:
            // 전체화면 진입(⤢ 대각선 양방향 화살표)을 나타내는 아이콘.
            Image(systemName: "arrow.down.left.and.arrow.up.right")
        case .moveToPreviousSpace, .moveToNextSpace, .none:
            // 오버레이 버튼으로 렌더되는 액션은 위 6종뿐이다.
            Image(systemName: "minus")
        }
    }
}
