import SwiftUI

/// 画面の部品で共通に使う動きと見た目
enum Motion {
    static let glide = Animation.timingCurve(0.22, 0.9, 0.25, 1, duration: 0.4)
}

extension View {
    func surface(_ fill: some ShapeStyle, radius: CGFloat) -> some View { background(fill, in: .rect(cornerRadius: radius)) }
}

extension Button {
    /// その画面でいちばん使うボタン
    func prominent() -> some View { buttonStyle(.borderedProminent) }
}
