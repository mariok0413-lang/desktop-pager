import AppKit
import QuartzCore

/// デスクトップを出している間、画面の周りに付く薄い枠。Mac の「デスクトップを表示」と同じ見た目
@MainActor
final class DesktopFrame {
    private static let width: CGFloat = 16, radius: CGFloat = 20, shade: CGFloat = 0.25
    private var windows: [(window: NSWindow, shape: CAShapeLayer)] = []
    private var closing: Task<Void, Never>?
    private(set) var isOn = false
    /// 枠は画面全体を覆うので、壁紙の上かどうかを見る時に数えないようにする
    var ids: Set<CGWindowID> { Set(windows.map { CGWindowID($0.window.windowNumber) }) }

    func set(_ on: Bool) {
        // 出している間に画面の数や広さが変わったら、作り直す
        if on, isOn, windows.map(\.window.frame) != NSScreen.screens.map(\.frame) { isOn = false }
        guard on != isOn else { return }
        isOn = on
        closing?.cancel()
        if on {
            clear()
            windows = NSScreen.screens.map(Self.make)
        }
        for (window, shape) in windows {
            guard let screen = window.screen ?? NSScreen.screens.first else { continue }
            Self.animate(shape, on: on, size: window.frame.size, top: screen.frame.maxY - screen.visibleFrame.maxY)
        }
        guard !on else { return }
        closing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            if !Task.isCancelled { self?.clear() }
        }
    }

    private func clear() {
        windows.forEach { $0.window.orderOut(nil) }
        windows = []
    }

    private static func make(_ screen: NSScreen) -> (NSWindow, CAShapeLayer) {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        // Mac の枠と同じ高さ。メニューバーやドックよりは奥になる
        window.level = NSWindow.Level(rawValue: 18)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size)), shape = CAShapeLayer()
        view.wantsLayer = true
        view.setAccessibilityElement(false)
        shape.frame = view.bounds
        shape.fillRule = .evenOdd
        shape.fillColor = NSColor.black.cgColor
        shape.opacity = 0
        shape.path = path(view.bounds.size, inset: 0, top: 0)
        view.layer?.addSublayer(shape)
        window.contentView = view
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        return (window, shape)
    }

    private static func path(_ size: CGSize, inset: CGFloat, top: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(CGRect(origin: .zero, size: size))
        path.addRoundedRect(in: CGRect(x: inset, y: inset, width: size.width - inset * 2, height: size.height - inset - top), cornerWidth: radius, cornerHeight: radius)
        return path
    }

    private static func animate(_ shape: CAShapeLayer, on: Bool, size: CGSize, top: CGFloat) {
        let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let full = path(size, inset: width, top: max(width, top + 1)), none = path(size, inset: 0, top: 0)
        let now = shape.presentation() ?? shape, fade = CABasicAnimation(keyPath: "opacity"), grow = CABasicAnimation(keyPath: "path")
        (fade.fromValue, grow.fromValue) = (now.opacity, now.path)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.opacity = on ? Float(shade) : 0
        shape.path = on || isStill ? full : none
        CATransaction.commit()
        for move in isStill ? [fade] : [fade, grow] {
            move.duration = on ? 0.27 : 0.2
            move.timingFunction = on ? CAMediaTimingFunction(controlPoints: 0.1, 0.65, 0.3, 1) : CAMediaTimingFunction(name: .easeOut)
            shape.add(move, forKey: move.keyPath)
        }
    }
}
