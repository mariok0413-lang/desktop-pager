import SwiftUI

/// 画面の部品で共通に使う動きと見た目
enum Motion {
    static let glide = Animation.timingCurve(0.22, 0.9, 0.25, 1, duration: 0.4)
}
