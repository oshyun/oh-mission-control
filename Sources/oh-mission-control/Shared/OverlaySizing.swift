import Foundation

/// 오버레이 치수의 SSOT.
/// 오버레이 레이아웃(SwiftUI), 윈도우 크기 계산, 클릭 히트테스트가
/// 반드시 이 타입의 동일한 공식만 사용한다. 세 곳 중 어느 한 곳이라도
/// 자체 상수를 두면 좌표가 어긋난다.
struct OverlaySizing {
    static let scaleRange: ClosedRange<Double> = 0.5...1.5
    static let scaleStep: Double = 0.05

    let scale: CGFloat

    init(scale: Double) { self.scale = CGFloat(scale) }

    var margin: CGFloat { 8 }
    var buttonSize: CGFloat { 24 * scale }
    var spacing: CGFloat { 8 * scale }
    var horizontalPadding: CGFloat { 10 * scale }
    var verticalPadding: CGFloat { 8 * scale }
    var borderWidth: CGFloat { scale }
    var shadowRadius: CGFloat { 3 * scale }
    var shadowYOffset: CGFloat { scale }
    var buttonStride: CGFloat { buttonSize + spacing }
    var height: CGFloat { buttonSize + 2 * verticalPadding }
    /// 버튼 아래 액션 이름 표시 영역 높이. 오버레이 윈도우 높이에 포함되며,
    /// 표시 영역이 늘어나도 표시 대상 rect와 히트테스트가 그대로 유지된다.
    var tooltipHeight: CGFloat { 15 * scale }

    func width(buttonCount: Int) -> CGFloat {
        2 * horizontalPadding + CGFloat(buttonCount) * buttonSize + CGFloat(max(0, buttonCount - 1))
            * spacing
    }
}
